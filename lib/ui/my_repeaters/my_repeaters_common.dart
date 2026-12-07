// Shared bits of My repeaters (app 1.0): the owner's status words, their colours and pill, the order, figure formats, and where
// the alerts controller lives (one per app, file next to the UI preferences).
import 'dart:io';

import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../app/my_repeater_alerts.dart';
import '../../core/v1/insights_api.dart';
import '../app.dart';
import '../network/network_context.dart';
import '../network/nodes/node_ui.dart' show nodeStatusColor;

/// The three words an owner reads (Andy, 1.0 plan): heard in the last day, heard in the last three days, or longer ago.
enum OwnerStatus { ok, weak, quiet, unknown }

OwnerStatus ownerStatusOf(String insightStatus) => switch (insightStatus) {
      'active' => OwnerStatus.ok,
      'degraded' => OwnerStatus.weak,
      'silent' => OwnerStatus.quiet,
      _ => OwnerStatus.unknown,
    };

String ownerStatusWord(OwnerStatus s) => switch (s) {
      OwnerStatus.ok => 'OK',
      OwnerStatus.weak => 'Weak',
      OwnerStatus.quiet => 'Quiet',
      OwnerStatus.unknown => 'No data',
    };

/// What each word means, for the pill's long-press and screen readers.
String ownerStatusMeaning(OwnerStatus s) => switch (s) {
      OwnerStatus.ok => 'Heard in the last 24 hours',
      OwnerStatus.weak => 'Heard in the last 3 days, not the last 24 hours',
      OwnerStatus.quiet => 'Not heard for more than 3 days',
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

/// Worst first (Quiet, Weak, no data, OK), then by name.
List<RepeaterInsight> myRepeatersRanked(Iterable<RepeaterInsight> rows) {
  int rank(String s) => switch (ownerStatusOf(s)) { OwnerStatus.quiet => 0, OwnerStatus.weak => 1, OwnerStatus.unknown => 2, OwnerStatus.ok => 3 };
  return [...rows]..sort((a, b) {
      final r = rank(a.status).compareTo(rank(b.status));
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
      return MyRepeaterAlerts(
        file: dir == null ? null : File('${dir.path}${Platform.pathSeparator}my_repeater_alerts.json'),
        baseUrl: () => Uri.tryParse(app.settings.serverUrl) ?? Uri.parse('https://meshsonar.com'),
        driverKey: () => app.settings.driverKey,
        ensureKey: app.ensureKey,
      );
    }();
