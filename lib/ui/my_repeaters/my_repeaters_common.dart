// Shared bits of My repeaters (app 1.0): the owner's status words, their colours and pill, the order, figure formats, and where
// the alerts controller lives (one per app, file next to the UI preferences).
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../app/account_sync.dart' show settingAlertQuiet;
import '../../app/app_state.dart';
import '../../app/my_repeater_alerts.dart';
import '../../app/repeater_checks.dart';
import '../../core/app_foreground.dart';
import '../../core/node_claim.dart' show ClaimNodeType;
import '../../core/repeater_watch_api.dart' show quietDefaultMin;
import '../../core/server_url.dart';
import '../../core/v1/insights_api.dart';
import '../../radio/inbound.dart' show RadioContact;
import '../../radio/protocol.dart' show AdvType;
import '../../radio/radio_session_impl.dart' show LinkRadioSession;
import '../../radio/repeater_admin.dart' show RepeaterAdminSession;
import '../app.dart';
import '../network/network_context.dart';
import '../network/nodes/node_ui.dart' show nodeStatusColor;
import '../radios/admin_launcher.dart' show adminVault;
import '../radios/rooms/room_bar.dart' show radioIdOf;

/// How a repeater is doing by when anybody last heard it, in the words the site and the app share: Active within 48 hours, Quiet up to 14 days,
/// then Not heard lately. The names (ok, weak, quiet) are what the car's list reads.
enum OwnerStatus { ok, weak, quiet, unknown }

OwnerStatus ownerStatusOf(RepeaterInsight r, DateTime now) {
  final at = r.lastHeardAt;
  if (at != null) {
    final age = now.toUtc().difference(at.toUtc());
    return age <= const Duration(hours: 48) ? OwnerStatus.ok : (age <= const Duration(days: 14) ? OwnerStatus.weak : OwnerStatus.quiet);
  }
  return switch (r.status) { 'active' => OwnerStatus.ok, 'degraded' => OwnerStatus.weak, 'silent' => OwnerStatus.quiet, _ => OwnerStatus.unknown };
}

String ownerStatusWord(OwnerStatus s) => switch (s) {
      OwnerStatus.ok => 'Active',
      OwnerStatus.weak => 'Quiet',
      OwnerStatus.quiet => 'Not heard lately',
      OwnerStatus.unknown => 'Not known yet',
    };

/// What each word means, for the pill's long-press and screen readers.
String ownerStatusMeaning(OwnerStatus s) => switch (s) {
      OwnerStatus.ok => 'Heard in the last 48 hours',
      OwnerStatus.weak => 'Last heard 2 to 14 days ago',
      OwnerStatus.quiet => 'Not heard for more than 14 days',
      OwnerStatus.unknown => 'Not enough data yet',
    };

Color ownerStatusColor(BuildContext context, OwnerStatus s) => nodeStatusColor(context, switch (s) {
      OwnerStatus.ok => 'active',
      OwnerStatus.weak => 'degraded',
      OwnerStatus.quiet => 'silent',
      OwnerStatus.unknown => 'unknown',
    });

class OwnerStatusPill extends StatelessWidget {
  final OwnerStatus status;
  const OwnerStatusPill({super.key, required this.status});

  @override
  Widget build(BuildContext context) {
    final c = ownerStatusColor(context, status);
    final t = Theme.of(context);
    return Tooltip(
      message: ownerStatusMeaning(status),
      child: Semantics(
        label: '${ownerStatusWord(status)}: ${ownerStatusMeaning(status)}',
        excludeSemantics: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(color: c.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(999), border: Border.all(color: c.withValues(alpha: 0.6))),
          child: Text(ownerStatusWord(status), style: t.textTheme.labelMedium?.copyWith(color: t.colorScheme.onSurface, fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }
}

/// Worst first (Not heard lately, Quiet, no data, Active), then by name.
List<RepeaterInsight> myRepeatersRanked(Iterable<RepeaterInsight> rows, DateTime now) {
  int rank(RepeaterInsight r) => switch (ownerStatusOf(r, now)) { OwnerStatus.quiet => 0, OwnerStatus.weak => 1, OwnerStatus.unknown => 2, OwnerStatus.ok => 3 };
  return [...rows]..sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });
}

/// Uptime over 7 days as a whole percent: the server sends a percent (98.6); an older one sent a fraction (0.986).
int? uptimePercent(double? v) {
  if (v == null || v.isNaN || v < 0) return null;
  final p = v <= 1 ? v * 100 : v;
  return p.clamp(0, 100).round();
}

/// "6 hours", "1 hour", "45 minutes", "2 days".
String quietWords(int min) {
  if (min < 60) return '$min minutes';
  if (min % 1440 == 0 && min >= 2880) return '${min ~/ 1440} days';
  final h = (min / 60).round();
  return h == 1 ? '1 hour' : '$h hours';
}

/// The region a starred node was starred in (its page opens there), else null (the hub).
String? favouriteRegionOf(BuildContext context, String key) {
  final k = key.toLowerCase();
  for (final f in networkFavourites(context).favourites) {
    if (f.kind == FavouriteKind.node && f.id == k && f.region != null && f.region!.isNotEmpty) return f.region;
  }
  return null;
}

/// The Network tab's list of radios, to find one to star.
void openNodesDirectory(BuildContext context) {
  final shell = ShellController.of(context);
  if (shell == null) return;
  Navigator.of(context).popUntil((r) => r.isFirst);
  shell.openNetwork(const NetworkRequest.section(NetworkSection.nodes));
}

final Expando<MyRepeaterAlerts> _alerts = Expando('myRepeaterAlerts');
MyRepeaterAlerts? _memoryAlerts;

/// Tests: replace the alerts controller used when there is no app above.
void debugSetMyRepeaterAlerts(MyRepeaterAlerts? a) => _memoryAlerts = a;

/// The app's one alerts controller (file my_repeater_alerts.json next to the UI preferences).
MyRepeaterAlerts myRepeaterAlertsOf(BuildContext context) {
  final AppState? app = AppScope.maybeOf(context);
  if (app == null) return _memoryAlerts ??= MyRepeaterAlerts(baseUrl: () => Uri.parse('https://meshsonar.com'), driverKey: () => null);
  return myRepeaterAlertsFor(app);
}

MyRepeaterAlerts myRepeaterAlertsFor(AppState app) => _alerts[app] ??= () {
      final dir = app.services.uiPrefsFile?.parent;
      final alerts = MyRepeaterAlerts(
        file: dir == null ? null : File('${dir.path}${Platform.pathSeparator}my_repeater_alerts.json'),
        baseUrl: () => Uri.tryParse(app.settings.serverUrl) ?? Uri.parse('https://meshsonar.com'),
        driverKey: () => app.settings.driverKey,
        ensureKey: app.ensureKey,
      );
      unawaited(_followAccount(app, alerts));
      return alerts;
    }();

/// The repeaters and rooms the person claimed, as the alerts list takes them.
List<WatchEntry> claimedRelays(AppState app) => [
      for (final c in app.claims.active)
        if (c.nodeType == ClaimNodeType.repeater || c.nodeType == ClaimNodeType.room) (key: c.pubkey.toLowerCase(), label: c.label),
    ];

/// Keeps the alerts the same as the account: mutes and quiet time, and which repeaters are still the person's own.
Future<void> _followAccount(AppState app, MyRepeaterAlerts alerts) async {
  final account = app.accountSync;
  await account.load();
  await alerts.load();
  // Chosen before they were kept on the account: they go up with the first sync, where the account's own choice wins.
  if (!account.known) {
    account.adopt(mutes: alerts.muted, settings: {if (alerts.quietMin != quietDefaultMin) settingAlertQuiet: '${alerts.quietMin}'});
  }
  alerts
    ..onMuted = account.recordMute
    ..onQuietMin = ((min) => account.recordSetting(settingAlertQuiet, '$min'));
  DateTime? took;
  void changed() {
    if (account.syncedAt != took) {
      took = account.syncedAt;
      unawaited(alerts.takeAccount(account.mutes, account.alertQuietMin));
    }
    // Only when both lists are known: a phone that is offline never empties its alerts.
    if (!app.claims.loadedOnce || !app.stars.loaded || app.claims.error != null) return;
    unawaited(alerts.follow(
      keep: {...app.stars.favouriteNodeKeys, for (final c in app.claims.active) c.pubkey.toLowerCase()},
      claimed: claimedRelays(app),
    ));
  }

  account.addListener(changed);
  app.claims.addListener(changed);
  app.stars.addListener(changed);
  changed();
}

final Expando<RepeaterChecks> _checks = Expando('repeaterChecks');
RepeaterChecks? _memoryChecks;

/// Tests: the checks used when there is no app above.
void debugSetRepeaterChecks(RepeaterChecks? c) => _memoryChecks = c;

/// The app's one set of status checks, or null without an app.
RepeaterChecks? repeaterChecksOf(BuildContext context) {
  final AppState? app = AppScope.maybeOf(context);
  return app == null ? _memoryChecks : repeaterChecksFor(app);
}

/// File repeater_checks.json next to the UI preferences. The home shell starts it, so the once-a-day check does not wait for the screen.
RepeaterChecks repeaterChecksFor(AppState app) => _checks[app] ??= () {
      final dir = app.services.uiPrefsFile?.parent;
      final c = RepeaterChecks(
        file: dir == null ? null : File('${dir.path}${Platform.pathSeparator}repeater_checks.json'),
        radio: () {
          final s = app.radioSession;
          return s == null || !s.isConnected || !s.supportsRepeaterAdmin ? null : _SessionCheckRadio(s);
        },
        owned: () => {
          for (final c in app.claims.active)
            if (c.nodeType == ClaimNodeType.repeater || c.nodeType == ClaimNodeType.room) c.pubkey.toLowerCase(),
        },
        idle: () => AppForeground.inForeground && !app.driving,
        onReading: (key, at, volts, tempC) => unawaited(app.repeaterReadings.add(key, at, volts: volts, tempC: tempC)),
        clock: app.services.clock,
      );
      app.repeaterReadings.onReading = c.noteReading;
      return c;
    }();

class _SessionCheckRadio implements CheckRadio {
  final LinkRadioSession s;
  const _SessionCheckRadio(this.s);

  @override
  Future<List<RadioContact>> contacts() async => (await s.getContacts()).contacts;

  @override
  RepeaterAdminSession session(RadioContact c) => RepeaterAdminSession(
      radio: s, keyHex: c.publicKeyHex, nodeType: c.type == AdvType.room ? AdvType.room : AdvType.repeater, contactName: c.name, queue: s.remoteQueue, readRetries: 0);

  @override
  Future<String?> password(String keyHex, {required bool ask}) async {
    final v = adminVault()..radioId = radioIdOf(s.selfPublicKey);
    if (!ask && await v.faceIdOn()) return null;
    return await v.hasSaved(keyHex) ? v.recall(keyHex) : null;
  }

  @override
  Future<void> resetRoute(String keyHex) async => s.resetContactPath(keyHex);

  @override
  Future<void> restoreRoute(RadioContact before) async {
    try {
      final c = await s.getContact(before.publicKeyHex);
      if (c == null || c.pathKnown) return;
      await s.addOrUpdateContact(c.withRoute(before.outPathLen, before.outPath));
    } catch (_) {
      // The radio went away: it floods the next request and learns a route again.
    }
  }
}

/// The hub (all regions) URL of the server this app talks to.
String hubUrlOf(BuildContext context) {
  final AppState? app = AppScope.maybeOf(context);
  final u = Uri.tryParse(app?.settings.serverUrl ?? defaultServerUrl);
  if (u == null || u.host.isEmpty) return defaultServerUrl;
  return u.replace(path: '', query: null, fragment: null).toString();
}
