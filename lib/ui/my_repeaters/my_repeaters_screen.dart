// My repeaters (app 1.0, build 100): the repeaters and rooms the person claimed or starred, wherever they are, with one status
// word each (Active, Quiet, Not heard lately), the figures an owner checks (last heard, relays, uptime, signal, listening stations), the
// status checks through the person's own radio (lib/app/repeater_checks.dart) and the alert switch. A tap opens the repeater's page (health, neighbours, traffic, reach, battery, clock, and "With your radio" to log in).
//
// Data: `GET /v1/insights/repeaters?keys=` on the hub (every region, one call). The list of keys is sent to the server only for
// that read and, with alerts on, to the repeater watch (lib/app/my_repeater_alerts.dart).
// Remove: the button on each row, or a swipe to the left (removeMyRepeater).
// Entry points: Contacts (top row), Tools, Settings > Alerts, a repeater alert tap, and the Network tab's Analytics row.
import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../app/my_repeater_alerts.dart';
import '../../app/repeater_checks.dart';
import '../../core/node_claim.dart';
import '../../core/repeater_watch_api.dart';
import '../../core/time_format.dart';
import '../../core/units.dart' show Units;
import '../../core/v1/insights_api.dart';
import '../../core/v1/nodes_api.dart' show NodeCheckup, nodesApiFactory;
import '../app.dart';
import '../claims/claim_repeater_screen.dart';
import '../claims/my_radios_screen.dart' show removeRadio;
import '../design/adaptive_tiles.dart';
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../network/network_context.dart';
import '../network/nodes/node_routes.dart';
import '../network/keep_loaded.dart' show refreshFailedText;
import '../network/nodes/node_ui.dart' show UpdatedLine, readableName;
import '../network/packets/packet_ui.dart' show dotJoin, snrText;
import '../region/region_common.dart' show groupInt;
import '../repeaters/own_map.dart';
import 'my_repeaters_common.dart';
import '../network/nodes/checkup_card.dart' show checkupColour;

class MyRepeatersScreen extends StatefulWidget {
  /// Test seam for "heard 4 min ago".
  final DateTime Function() clock;
  const MyRepeatersScreen({super.key, this.clock = DateTime.now});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MyRepeatersScreen(), settings: const RouteSettings(name: 'my-repeaters')));

  @override
  State<MyRepeatersScreen> createState() => _MyRepeatersScreenState();
}

enum _Load { loading, ready, offline, failed }

class _MyRepeatersScreenState extends State<MyRepeatersScreen> {
  _Load _state = _Load.loading;
  List<RepeaterInsight> _rows = const [];

  /// Dec 11 2026: each repeater's check-up (`GET /v1/nodes/{key}/checkup`), read after the rows, at most [_checkupMax].
  Map<String, NodeCheckup> _checkups = const {};
  static const _checkupMax = 20;
  Set<String> _asked = const {};
  DateTime? _loadedAt;
  int _gen = 0;
  MyRepeaterAlerts? _alerts;
  RepeaterChecks? _checks;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final a = myRepeaterAlertsOf(context);
    if (!identical(a, _alerts)) {
      _alerts?.removeListener(_changed);
      _alerts = a..addListener(_changed);
      unawaited(a.load());
    }
    final c = repeaterChecksOf(context);
    if (!identical(c, _checks)) {
      _checks?.removeListener(_changed);
      _checks = c?..addListener(_changed);
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _alerts?.removeListener(_changed);
    _checks?.removeListener(_changed);
    super.dispose();
  }

  Set<String> _keysNow() => myNodesOf(context).keys;

  Future<void> _load({bool quiet = false}) async {
    final keys = _keysNow();
    final g = ++_gen;
    _asked = keys;
    if (keys.isEmpty) {
      setState(() => _state = _Load.ready);
      return;
    }
    if (_state != _Load.ready) setState(() => _state = _Load.loading);
    final api = insightsApiFactory(hubUrlOf(context));
    try {
      final rows = await api.repeatersByKeys(keys);
      if (!mounted || g != _gen) return;
      setState(() {
        _rows = myRepeatersRanked(rows.where((r) => r.role == 'repeater' || r.role == 'room'), widget.clock());
        _loadedAt = widget.clock().toUtc();
        _state = _Load.ready;
      });
      unawaited(_alerts?.setList([for (final r in _rows) (key: r.key, label: _labelOf(r))]));
      unawaited(_loadCheckups(g));
    } on V1NotLive {
      if (mounted && g == _gen) setState(() => _state = _Load.failed);
    } on V1Error catch (e) {
      if (!mounted || g != _gen) return;
      // A failed refresh leaves the list that is there and says so.
      if (_rows.isNotEmpty) {
        setState(() => _state = _Load.ready);
        return quiet ? null : showAppToast(context, refreshFailedText(e));
      }
      setState(() => _state = e.offline ? _Load.offline : _Load.failed);
    } catch (_) {
      if (mounted && g == _gen) setState(() => _state = _Load.failed);
    } finally {
      api.close();
    }
  }

  /// The check-ups of the listed repeaters, in parallel; one that fails is simply not shown.
  Future<void> _loadCheckups(int g) async {
    final api = nodesApiFactory(hubUrlOf(context));
    try {
      final got = await Future.wait([
        for (final r in _rows.take(_checkupMax))
          api.v1.get('nodes/${r.key}/checkup', NodeCheckup.fromJson).then((e) => MapEntry(r.key, e.data)).catchError((_) => MapEntry(r.key, const NodeCheckup(verdict: 'unknown', headline: ''))),
      ]);
      if (!mounted || g != _gen) return;
      setState(() => _checkups = {for (final e in got) if (!e.value.isEmpty) e.key: e.value});
    } finally {
      api.close();
    }
  }

  String _nameOf(String key) {
    final r = _rows.where((r) => r.key == key).firstOrNull;
    return r == null ? key.substring(0, 8) : readableName(_labelOf(r) ?? r.label);
  }

  /// The owner's own name for a claimed repeater, else the network name.
  String? _labelOf(RepeaterInsight r) {
    final AppState? app = AppScope.maybeOf(context);
    for (final NodeClaim c in app?.claims.active ?? const <NodeClaim>[]) {
      if (c.pubkey.toLowerCase() == r.key) return c.label;
    }
    return r.name;
  }

  @override
  Widget build(BuildContext context) => FavouritesListener(builder: (context, _) {
        final keys = _keysNow();
        // First build, or the stars or claims changed: read again after this frame.
        if (_gen == 0 || !setEquals(keys, _asked)) {
          _asked = keys;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_load());
          });
        }
        return Scaffold(
          appBar: AppBar(title: const Text('My repeaters')),
          body: SafeArea(top: false, child: PageColumn(child: _body(context, keys))),
        );
      });

  Widget _body(BuildContext context, Set<String> keys) {
    if (keys.isEmpty) return _Empty(onClaim: () => _claim(context));
    switch (_state) {
      case _Load.loading:
        return const Center(child: CircularProgressIndicator(key: Key('my-repeaters-loading')));
      case _Load.offline:
      case _Load.failed:
        return _Problem(offline: _state == _Load.offline, onRetry: _load);
      case _Load.ready:
        break;
    }
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final a = _alerts;
    // One that was just removed leaves at once, before the list is read again.
    final rows = [for (final r in _rows) if (keys.contains(r.key)) r];
    return RefreshIndicator(
      onRefresh: () async {
        await _load();
        if (a != null && a.enabled) await a.sync();
      },
      child: ListView(
        key: const Key('my-repeaters'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.xl),
        children: [
          if (rows.isNotEmpty) _Summary(rows: rows, now: widget.clock()),
          KeyedSubtree(
            key: const Key('my-repeaters-updated'),
            child: UpdatedLine(at: _loadedAt, clock: widget.clock, onReturn: () => unawaited(_load(quiet: true)), padding: const EdgeInsets.only(top: Gap.xs)),
          ),
          const SizedBox(height: Gap.m),
          if (rows.any((r) => r.lat != null)) ...[
            OwnRepeatersMap(
              repeaters: [
                for (final r in rows)
                  OwnRepeater(
                    key: r.key,
                    name: readableName(_labelOf(r) ?? r.label),
                    role: r.role,
                    lat: r.lat,
                    lon: r.lon,
                    freshness: switch (ownerStatusOf(r, widget.clock())) { OwnerStatus.ok => 'fresh', OwnerStatus.weak => 'recent', _ => 'stale' },
                  ),
              ],
              onOpen: (key) => openNetworkNode(context, baseUrl: hubUrlOf(context), regionSlug: favouriteRegionOf(context, key) ?? 'hub', nodeKey: key, name: _nameOf(key)),
            ),
            const SizedBox(height: Gap.m),
          ],
          if (_checks != null && _checks!.owned().isNotEmpty) ...[
            ChecksCard(checks: _checks!, nameOf: _nameOf),
            const SizedBox(height: Gap.m),
          ],
          if (a != null) AlertsCard(alerts: a),
          const SizedBox(height: Gap.m),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Gap.l),
              child: Text(
                keys.length == 1
                    ? 'The network has not heard the radio you starred or claimed as a repeater or room.'
                    : 'None of the ${keys.length} radios you starred or claimed is a repeater or room the network has heard.',
                key: const Key('my-repeaters-none'),
                style: t.textTheme.bodyMedium,
              ),
            )
          else ...[
            Text('Worst first. Tap one for its page.', style: muted),
            const SizedBox(height: Gap.xs),
            for (final r in rows)
              MyRepeaterTile(
                row: r,
                name: _labelOf(r) ?? r.label,
                watch: a?.enabled == true ? a!.watched(r.key) : null,
                muted: a?.isMuted(r.key) ?? false,
                alertsOn: a?.enabled ?? false,
                clock: widget.clock,
                checkup: _checkups[r.key],
                check: _checks?.owned().contains(r.key) == true ? _checks!.lastOf(r.key) : null,
                checkGaveUp: _checks?.gaveUp(r.key) ?? false,
                onTap: () => openNetworkNode(context, baseUrl: hubUrlOf(context), regionSlug: favouriteRegionOf(context, r.key) ?? 'hub', nodeKey: r.key, name: _nameOf(r.key)),
                onRemove: () => unawaited(removeMyRepeater(context, r.key, readableName(_labelOf(r) ?? r.label))),
              ),
          ],
          const SizedBox(height: Gap.l),
          Text(
            'To add one, tap the star on any repeater\'s page, or claim your own.',
            style: muted,
          ),
          const SizedBox(height: Gap.xs),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('my-repeaters-claim'),
              onPressed: () => _claim(context),
              icon: const Icon(Icons.verified_outlined, size: 18),
              label: const Text('Claim a repeater I run'),
            ),
          ),
        ],
      ),
    );
  }

  void _claim(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ClaimRepeaterScreen()));
}

/// Takes a repeater out of My repeaters. A starred one loses its star and its alert, with Undo; a claimed one asks first, because it leaves
/// My radios too ([removeRadio]).
Future<void> removeMyRepeater(BuildContext context, String key, String name) async {
  final AppState? app = AppScope.maybeOf(context);
  final claim = app?.claims.claimFor(key);
  if (app != null && claim != null) {
    await removeRadio(context, app, claim);
    return;
  }
  final stars = networkFavourites(context), alerts = myRepeaterAlertsOf(context);
  final k = key.toLowerCase();
  final star = stars.favourites.where((f) => f.kind == FavouriteKind.node && f.id == k).firstOrNull;
  if (star == null) return;
  final muted = alerts.isMuted(k);
  await stars.removeFavourite(FavouriteKind.node, k);
  if (context.mounted) {
    showAppToast(context, '$name removed.', actionLabel: 'Undo', onAction: () async {
      if (muted) await alerts.setMuted(k, true);
      await stars.restoreFavourite(star);
      await alerts.addToList((key: k, label: name));
    });
  }
  await alerts.removeFromList(k);
}

class _Summary extends StatelessWidget {
  final List<RepeaterInsight> rows;
  final DateTime now;
  const _Summary({required this.rows, required this.now});

  @override
  Widget build(BuildContext context) {
    int n(OwnerStatus s) => rows.where((r) => ownerStatusOf(r, now) == s).length;
    final quiet = n(OwnerStatus.quiet), weak = n(OwnerStatus.weak), ok = n(OwnerStatus.ok);
    final t = Theme.of(context);
    final head = quiet > 0
        ? '$quiet ${quiet == 1 ? 'repeater' : 'repeaters'} not heard lately'
        : weak > 0
            ? '$weak ${weak == 1 ? 'repeater is' : 'repeaters are'} quiet'
            : ok == 0
                ? 'No data yet'
                : rows.length == 1
                    ? 'Your repeater is active'
                    : ok == rows.length
                        ? 'All $ok repeaters are active'
                        : '$ok of ${rows.length} repeaters ${ok == 1 ? 'is' : 'are'} active';
    final figures = [
      _Figure(id: 'ok', label: ownerStatusWord(OwnerStatus.ok), value: ok, status: OwnerStatus.ok),
      _Figure(id: 'weak', label: ownerStatusWord(OwnerStatus.weak), value: weak, status: OwnerStatus.weak),
      _Figure(id: 'quiet', label: ownerStatusWord(OwnerStatus.quiet), value: quiet, status: OwnerStatus.quiet),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Semantics(header: true, child: Text(head, key: const Key('my-repeaters-head'), style: t.textTheme.titleLarge)),
      const SizedBox(height: Gap.s),
      // Side by side; under each other at the largest text, where a third of the width broke the words.
      if (largeAccessibilityText(context))
        for (final f in figures) Padding(padding: const EdgeInsets.only(bottom: Gap.xs), child: SizedBox(width: double.infinity, child: f))
      else
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (i, f) in figures.indexed) ...[if (i > 0) const SizedBox(width: Gap.s), Expanded(child: f)],
          ]),
        ),
    ]);
  }
}

class _Figure extends StatelessWidget {
  final String id, label;
  final int value;
  final OwnerStatus status;
  const _Figure({required this.id, required this.label, required this.value, required this.status});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = ownerStatusColor(context, status);
    return Semantics(
      label: '$value $label',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.s),
        decoration: BoxDecoration(
          color: t.colorScheme.surface,
          borderRadius: BorderRadius.circular(Corners.card),
          border: Border.all(color: value > 0 && status != OwnerStatus.ok ? c : t.colorScheme.outlineVariant),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(groupInt(value), key: Key('my-repeaters-figure-$id'), style: numberStyle(context, size: 24)),
          Row(children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Flexible(child: Text(label, style: t.textTheme.labelMedium)),
          ]),
        ]),
      ),
    );
  }
}

/// One repeater row: the status word, the name, when it was last heard, and its figures.
class MyRepeaterTile extends StatelessWidget {
  final RepeaterInsight row;
  final String name;
  final WatchedRepeater? watch;
  final bool muted, alertsOn;
  final DateTime Function() clock;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  /// The check-up; its headline shows under the figures when it needs a look or is down.
  final NodeCheckup? checkup;

  /// The last status check over the person's own radio.
  final RepeaterCheck? check;
  final bool checkGaveUp;
  const MyRepeaterTile({
    super.key,
    required this.row,
    required this.name,
    required this.onTap,
    this.onRemove,
    this.watch,
    this.muted = false,
    this.alertsOn = false,
    this.clock = DateTime.now,
    this.checkup,
    this.check,
    this.checkGaveUp = false,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    // "Down: Not heard for 3 days" is left out: the pill and the first line say it, with the exact age.
    final cu = checkup != null && (checkup!.verdict == 'attention' || checkup!.verdict == 'down') && !checkup!.headline.startsWith('Not heard') ? checkup : null;
    final mutedText = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final r = row;
    final s = ownerStatusOf(r, clock());
    final ck = check;
    // The check line carries the battery when it is the newer reading.
    final checkHasBattery = ck?.volts != null && (checkup?.batteryAt == null || !checkup!.batteryAt!.isAfter(ck!.at.add(const Duration(minutes: 1))));
    // Said with "observers": the person's own radio keeps its own time for the same repeater (Contacts), and the two differ.
    final heard = r.lastHeardAt == null ? 'Never heard by an observer' : 'Observers heard it ${relativeTime(r.lastHeardAt, now: clock())}';
    final figures = dotJoin([
      // 0 is what the observers see on message routes, not what the repeater did: it can send thousands of packets a day unseen.
      if (r.relays24h != null && r.relays24h! > 0) '${groupInt(r.relays24h!)} relayed in 24 h',
      if (uptimePercent(r.uptime7d) != null) 'heard ${uptimePercent(r.uptime7d)}% of the last 7 days',
      if (r.observers7d != null && r.observers7d! > 0) 'heard by ${r.observers7d} ${r.observers7d == 1 ? 'observer' : 'observers'}',
      if (r.snrMean7d != null) 'signal ${snrText(r.snrMean7d)}',
      if (checkup?.batteryText != null && !checkHasBattery) 'battery ${checkup!.batteryText}${checkup!.batteryAt == null ? '' : ' ${relativeTime(checkup!.batteryAt, now: clock())}'}',
    ]);
    final alertLine = !alertsOn
        ? null
        : muted
            ? 'No alerts for this one'
            : watch?.quietAfterMin != null
                ? 'Alert after ${quietWords(watch!.quietAfterMin!)} of silence'
                : null;
    final tile = AppListTile(
      key: Key('my-repeater-${r.key}'),
      contentPadding: EdgeInsets.zero,
      minTileHeight: 72,
      title: Row(children: [
        Flexible(child: Text(readableName(name), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.titleMedium)),
        const SizedBox(width: Gap.s),
        OwnerStatusPill(status: s, key: Key('my-repeater-status-${r.key}')),
      ]),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(r.role == 'room' ? '$heard · room' : heard, style: mutedText),
        if (figures.isNotEmpty) Text(figures, style: mutedText),
        if (ck != null) Text(checkLine(ck, clock(), units: AppScope.unitsOf(context), gaveUp: checkGaveUp), key: Key('my-repeater-check-${r.key}'), style: mutedText),
        if (cu != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(key: Key('my-repeater-checkup-${r.key}'), children: [
              Icon(cu.verdict == 'down' ? Icons.cancel_outlined : Icons.warning_amber_rounded, size: 14, color: checkupColour(context, cu.verdict)),
              const SizedBox(width: 4),
              Flexible(child: Text('${cu.word}: ${cu.headline}', maxLines: 2, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall)),
            ]),
          ),
        if (alertLine != null)
          Row(children: [
            Icon(muted ? Icons.notifications_off_outlined : Icons.notifications_active_outlined, size: 14, color: t.colorScheme.onSurfaceVariant),
            const SizedBox(width: 4),
            Flexible(child: Text(alertLine, style: mutedText)),
          ]),
      ]),
      trailing: onRemove == null
          ? const Icon(Icons.chevron_right)
          : IconButton(
              key: Key('my-repeater-remove-${r.key}'),
              tooltip: 'Remove ${readableName(name)}',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: AppSymbolIcon(AppSymbols.trash, size: 20, color: t.colorScheme.onSurfaceVariant),
              onPressed: onRemove,
            ),
      onTap: onTap,
    );
    if (onRemove == null) return tile;
    return Dismissible(
      key: ValueKey('my-repeater-swipe-${r.key}'),
      direction: DismissDirection.endToStart,
      // The row leaves with the list, once it is really removed.
      confirmDismiss: (_) async {
        onRemove!();
        return false;
      },
      background: Container(
        color: t.colorScheme.errorContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: Gap.l),
        child: Text('Remove', style: TextStyle(color: t.colorScheme.onErrorContainer, fontWeight: FontWeight.w700)),
      ),
      child: tile,
    );
  }
}

class _Empty extends StatelessWidget {
  final VoidCallback onClaim;
  const _Empty({required this.onClaim});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return ListView(key: const Key('my-repeaters-empty'), padding: const EdgeInsets.all(Gap.xl), children: [
      Icon(Icons.cell_tower, size: 48, color: t.colorScheme.primary),
      const SizedBox(height: Gap.m),
      Text('No repeaters yet', style: t.textTheme.titleLarge, textAlign: TextAlign.center),
      const SizedBox(height: Gap.s),
      Text(
        'Claim a repeater you run, or star any repeater on its page. It shows up here with whether it is on air, what it relays, '
        'who hears it and its neighbors. Turn on alerts and your phone tells you when one goes quiet.',
        style: t.textTheme.bodyMedium,
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: Gap.l),
      FilledButton.icon(key: const Key('my-repeaters-claim-empty'), onPressed: onClaim, icon: const Icon(Icons.verified_outlined), label: const Text('Claim a repeater I run')),
      const SizedBox(height: Gap.s),
      OutlinedButton.icon(
        key: const Key('my-repeaters-find'),
        onPressed: () => openNodesDirectory(context),
        icon: const Icon(Icons.search),
        label: const Text('Find a repeater to star'),
      ),
    ]);
  }
}

class _Problem extends StatelessWidget {
  final bool offline;
  final Future<void> Function() onRetry;
  const _Problem({required this.offline, required this.onRetry});

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(Gap.xl),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(
              offline ? 'No connection. Your repeaters load when the phone is back online.' : 'Your repeaters did not load.',
              key: const Key('my-repeaters-error'),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: Gap.m),
            FilledButton(key: const Key('my-repeaters-retry'), onPressed: onRetry, child: const Text('Try again')),
          ]),
        ),
      );
}

/// 45 -> "1 min", 3600 -> "1 h", 433921 -> "5 days": a list says it short, the repeater's Status page has the seconds.
String shortUptime(int secs) => secs >= 172800
    ? '${secs ~/ 86400} days'
    : secs >= 3600
        ? '${secs ~/ 3600} h'
        : '${secs < 60 ? 1 : secs ~/ 60} min';

/// "Checked 4 min ago: 4.02 V, 52 °F, up 12 days", or why there is nothing to show.
String checkLine(RepeaterCheck c, DateTime now, {required Units units, bool gaveUp = false}) {
  final ago = relativeTime(c.at, now: now);
  return switch (c.outcome) {
    CheckOutcome.answered => () {
        final f = [if (c.volts != null) '${c.volts!.toStringAsFixed(2)} V', if (c.tempC != null) units.temperature(c.tempC!), if (c.uptimeSecs != null) 'up ${shortUptime(c.uptimeSecs!)}'];
        return f.isEmpty ? 'Checked $ago: it answered' : 'Checked $ago: ${f.join(', ')}';
      }(),
    CheckOutcome.noAnswer => gaveUp ? 'No answer $ago. Daily checks stopped until it answers Check all.' : 'Checked $ago: no answer',
    CheckOutcome.noRoute => 'Not checked: your radio has no path to it. Tap Check all.',
    CheckOutcome.notContact => 'Not checked: it is not a contact on this radio.',
    CheckOutcome.signIn => 'Not checked yet: open it and sign in with this radio.',
  };
}

/// "Check all" and the once-a-day switch, for the repeaters the person claimed.
class ChecksCard extends StatelessWidget {
  final RepeaterChecks checks;
  final String Function(String key) nameOf;
  const ChecksCard({super.key, required this.checks, required this.nameOf});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = checks;
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final n = c.owned().length;
    final line = !c.ready
        ? 'Connect your radio to check them.'
        : c.checking != null
            ? 'Asking ${nameOf(c.checking!)} (${c.done + 1} of ${c.total})'
            : 'Asks ${n == 1 ? 'your claimed repeater' : 'your $n claimed repeaters'} for battery, temperature and uptime.';
    return Material(
      key: const Key('my-repeaters-checks'),
      color: t.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Corners.card), side: BorderSide(color: t.colorScheme.outlineVariant)),
      child: Padding(
        padding: const EdgeInsets.all(Gap.m),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Status check', style: t.textTheme.titleMedium),
                Semantics(liveRegion: true, child: Text(line, key: const Key('my-repeaters-check-line'), style: muted)),
              ]),
            ),
            const SizedBox(width: Gap.s),
            if (c.running)
              OutlinedButton(key: const Key('my-repeaters-check-stop'), onPressed: c.stop, child: const Text('Stop'))
            else
              FilledButton(key: const Key('my-repeaters-check-all'), onPressed: c.ready ? () => unawaited(c.checkAll()) : null, child: const Text('Check all')),
          ]),
          AppSwitchListTile(
            key: const Key('my-repeaters-check-daily'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Check once a day'),
            subtitle: Text('While the app is open and your radio is connected. Uses the path your radio has saved for each one.', style: muted),
            value: c.daily,
            onChanged: (on) => unawaited(c.setDaily(on)),
          ),
        ]),
      ),
    );
  }
}

/// The alerts card: off = what it does and a button; on = the quiet time, with Change and Turn off.
class AlertsCard extends StatelessWidget {
  final MyRepeaterAlerts alerts;
  const AlertsCard({super.key, required this.alerts});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final a = alerts;
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final on = a.enabled;
    return Container(
      key: const Key('my-repeaters-alerts'),
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(
        color: t.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(Corners.card),
        border: Border.all(color: t.colorScheme.outlineVariant),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(on ? Icons.notifications_active : Icons.notifications_none, color: on ? t.colorScheme.primary : t.colorScheme.onSurfaceVariant),
          const SizedBox(width: Gap.s),
          Expanded(child: Text(on ? 'Alerts are on' : 'Get an alert when one goes quiet', style: t.textTheme.titleMedium)),
          if (a.busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
        const SizedBox(height: Gap.xs),
        Text(
          on
              ? 'MeshSonar watches them from every observer, day and night, and tells you when one has been silent for '
                  '${quietWords(a.quietMin)}, and again when it is back. A repeater that is usually heard less often gets a longer wait. '
                  'You also hear when a battery reading is low.'
              : 'MeshSonar watches them from every observer, day and night, even with the app closed.',
          style: muted,
        ),
        if (a.error != null)
          Padding(
            padding: const EdgeInsets.only(top: Gap.xs),
            child: Text(a.error!, key: const Key('my-repeaters-alerts-error'), style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.error)),
          ),
        const SizedBox(height: Gap.s),
        Wrap(spacing: Gap.s, runSpacing: Gap.xs, children: [
          if (!on)
            FilledButton(
              key: const Key('my-repeaters-alerts-on'),
              onPressed: a.busy || !a.supported ? null : () => _turnOn(context),
              child: Text(a.supported ? 'Turn on alerts' : 'Not on this device'),
            )
          else ...[
            OutlinedButton(key: const Key('my-repeaters-alerts-change'), onPressed: () => showQuietTimeSheet(context, a), child: Text('After ${quietWords(a.quietMin)}')),
            TextButton(key: const Key('my-repeaters-alerts-off'), onPressed: a.busy ? null : () => a.setEnabled(false), child: const Text('Turn off')),
          ],
        ]),
      ]),
    );
  }

  Future<void> _turnOn(BuildContext context) async {
    final ok = await alerts.setEnabled(true);
    if (context.mounted && ok) showAppToast(context, 'Alerts on. You will hear from MeshSonar when a repeater goes quiet.');
  }
}

/// Picks how long a repeater must be silent before the alert.
Future<void> showQuietTimeSheet(BuildContext context, MyRepeaterAlerts a) => showAppSheet<void>(
      context,
      detents: const [0.6, 0.92],
      builder: (ctx, controller) => SafeArea(
        child: ListView(controller: controller, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.s),
            child: Text('Alert me when a repeater has been silent for', style: Theme.of(ctx).textTheme.titleMedium),
          ),
          for (final m in quietChoicesMin)
            ListTile(
              key: Key('quiet-$m'),
              title: Text(quietChoiceLabel(m)),
              subtitle: m == quietDefaultMin ? const Text('Recommended') : null,
              trailing: m == a.quietMin ? Icon(Icons.check, color: Theme.of(ctx).colorScheme.primary) : null,
              selected: m == a.quietMin,
              onTap: () {
                unawaited(a.setQuietMin(m));
                Navigator.of(ctx).pop();
              },
            ),
        ]),
      ),
    );
