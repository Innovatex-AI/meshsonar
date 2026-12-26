// The Planner's My spot mode (Planner round 6, Dec 2026; the website's "My spot" tool, meshcore-insights
// src/components/planner/reach-panel.tsx): "Can I reach the mesh from here?". One place against the repeaters around it
// through POST plan-reach (PlanApi.reach, which asks once more for repeaters the server had not finished):
//   * the place is the phone's position when location is allowed and known, else a spot the person picks by pressing and
//     holding the map (the planner's own gesture; a plain tap opens the map's inspector) or the middle of the map;
//   * the antenna height chips 5, 15, 25, 35, 60 ft (default 15; a tap on the height chart sets any tried height);
//   * the server's headline, the counts, the repeaters best first (distance and compass direction, the verdict word
//     Clear / Good day / Blocked with the margin, "heard here N×" from drives near the place), rays on the map in the
//     verdict colours, and for the row picked the height chart (height_chart.dart) with "See the terrain between" (Link mode on
//     that repeater) and "Add both to my plan".
// Nothing is added to the plan until the person asks. The place goes to the server rounded to about 10 m
// (PlanReachRequest), without a name or any identifier; the server neither stores nor logs it.
//
// Keys: 'plan-mode-reach' (body), 'reach-where', 'reach-use-phone', 'reach-allow-location', 'reach-use-centre',
// 'reach-height-<ft>', 'reach-loading', 'reach-error', 'reach-retry', 'reach-result', 'reach-headline', 'reach-counts',
// 'reach-try-<ft>', 'reach-pending', 'reach-empty', 'reach-row-<key>', 'reach-more-<key>', 'reach-heights-<key>',
// 'reach-link-<key>', 'reach-add-<key>', 'reach-foot'. Map targets: 'reach-me', 'reach-<key>'.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../../../app/app_state.dart' show AppState;
import '../../../core/heard.dart' show compass;
import '../../../core/plan/plan_api.dart';
import '../../../core/plan/plan_controller.dart' show PlanFullException;
import '../../../core/plan/my_radio_defaults.dart';
import '../../../core/plan/plan_model.dart';
import '../../../core/plan_contract.dart';
import '../../../core/startup_location.dart' show LocationAccess, LocationAction;
import '../../../core/time_format.dart' show relativeTime;
import '../../../core/units.dart' show Units, feetToMetres, metresToFeet;
import '../../app.dart';
import '../../design/adaptive_tiles.dart' show largeAccessibilityText, nameToWrap;
import '../../design/app_haptics.dart';
import '../../design/app_surfaces.dart';
import '../../design/app_symbols.dart';
import '../../design/tokens.dart';
import '../../map/layers/plan_overlay.dart' show PlanOverlayLink;
import '../../map/main_map_focus.dart' show MapFocusTarget;
import '../plan_modes.dart';
import 'height_chart.dart';

/// The antenna heights offered as chips, feet above ground.
const List<int> reachHeightChipsFt = [5, 15, 25, 35, 60];

/// The same for someone who uses meters: 1.5, 5, 8, 10 and 18 m, kept in feet like every height here.
const List<int> reachHeightChipsM = [5, 16, 26, 33, 59];

const int reachDefaultFt = 15;

class ReachMode extends PlanMode {
  const ReachMode();
  @override
  PlanModeId get id => PlanModeId.reach;
  @override
  String get label => 'My spot';
  @override
  AppSymbol get symbol => AppSymbols.location;
  @override
  String get hint => 'Which repeaters you can reach from where you are, or from a spot you pick on the map.';
  @override
  String get what => 'Can I reach the mesh from here?';
  @override
  bool get needsNodes => false;
  @override
  Widget buildSheet(PlanModeContext context) => ReachModeBody(context, key: const ValueKey('plan-mode-body-reach'));
}

class ReachModeBody extends StatefulWidget {
  final PlanModeContext ctx;
  const ReachModeBody(this.ctx, {super.key});
  @override
  State<ReachModeBody> createState() => ReachModeBodyState();
}

class ReachModeBodyState extends State<ReachModeBody> {
  /// A spot the person picked; null = the phone's position.
  PlanPoint? _picked;
  int _heightFt = reachDefaultFt;
  bool _loading = false;
  PlanResult<PlanReachResult>? _res;
  PlanReachRequest? _asked;
  String? _selected;
  int _seq = 0;
  String _shown = '';

  PlanModeContext get ctx => widget.ctx;

  @visibleForTesting
  int get heightFt => _heightFt;
  @visibleForTesting
  PlanPoint? get place => _place(AppScope.read(context));

  @override
  void initState() {
    super.initState();
    ctx.hooks.onMapPoint = _onMapPoint;
    ctx.hooks.onNodeTap = _onNodeTap;
    ctx.setOverlay(PlanModeOverlay.empty);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Start at the height saved with this radio's antenna, when there is one.
      final saved = _mine.heightM;
      if (saved != null && saved > 0) setState(() => _heightFt = metresToFeet(saved).round().clamp(2, 328));
      if (_place(AppScope.read(context)) != null) unawaited(_run());
    });
  }

  @override
  void dispose() {
    if (ctx.hooks.onMapPoint == _onMapPoint) ctx.hooks.onMapPoint = null;
    if (ctx.hooks.onNodeTap == _onNodeTap) ctx.hooks.onNodeTap = null;
    super.dispose();
  }

  // ------------------------------------------------------------------------------------------------ the place

  /// The phone's position counts when it is known and location is allowed (unknown = the platform could not say).
  static bool _phoneUsable(AppState s) =>
      s.phoneFix != null && const {LocationAccess.granted, LocationAccess.approximate, LocationAccess.unknown}.contains(s.locationAccess);

  PlanPoint? _phonePoint(AppState s) {
    if (!_phoneUsable(s)) return null;
    final f = s.phoneFix!.fix;
    return PlanPoint(f.lat, f.lon);
  }

  final _rowKeys = <String, GlobalKey>{};

  /// The answer, or why there is none. On a phone it is under the edge of the sheet, so a new spot or height seemed to do nothing.
  final _answerKey = GlobalKey();
  void _showAnswer() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final at = _answerKey.currentContext;
        if (!mounted || at == null) return;
        unawaited(Scrollable.ensureVisible(at,
            duration: Motion.of(context, const Duration(milliseconds: 250)), curve: Curves.easeOut, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd));
      });

  PlanPoint? _place(AppState s) => _picked ?? _phonePoint(s);

  MyRadioDefaults get _mine {
    final s = AppScope.maybeOf(context);
    return myRadioDefaults(s?.antennaProfile, s?.selfInfo?.radio.txDbm);
  }

  bool _onMapPoint(PlanPoint at) {
    setState(() {
      _picked = at;
      _selected = null;
    });
    unawaited(AppHaptics.selection());
    unawaited(_run());
    return true;
  }

  bool _onNodeTap(String id) {
    if (id == 'reach-me') return true;
    if (!id.startsWith('reach-')) return false;
    final key = id.substring('reach-'.length);
    if (_res?.data?.reach.any((r) => r.key == key) != true) return false;
    setState(() => _selected = key);
    unawaited(AppHaptics.selection());
    _publish();
    // The row that opens may be far down the list, or the sheet still on its way up.
    WidgetsBinding.instance.addPostFrameCallback((_) => _showRow(key));
    return true;
  }

  Future<void> _showRow(String key) async {
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final row = _rowKeys[key]?.currentContext;
    if (!mounted || row == null || !row.mounted) return;
    await Scrollable.ensureVisible(row, alignment: 0.1, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  void _usePhone() {
    setState(() {
      _picked = null;
      _selected = null;
    });
    unawaited(_run());
  }

  void _useCentre() {
    final b = ctx.visibleBounds();
    if (b == null) return;
    _onMapPoint(PlanPoint((b.south + b.north) / 2, (b.west + b.east) / 2));
  }

  Future<void> _allowLocation() async {
    final s = AppScope.read(context);
    await s.resolveLocationNote();
    if (!mounted) return;
    setState(() {});
    if (_picked == null && _phonePoint(s) != null) unawaited(_run());
  }

  void _setHeight(int ft) {
    if (ft == _heightFt) return;
    setState(() => _heightFt = ft);
    unawaited(AppHaptics.selection());
    unawaited(_run());
  }

  // ------------------------------------------------------------------------------------------------ asking

  PlanReachRequest? _request() {
    final s = AppScope.read(context);
    final at = _place(s);
    if (at == null) return null;
    final p = ctx.controller.plan;
    // Gain and power come from the connected radio and the antenna saved for it; the server uses its own defaults without them.
    return PlanReachRequest(at: at, heightM: feetToMetres(_heightFt), radio: p.radio, gainDbi: _mine.gainDbi, txDbm: _mine.txDbm);
  }

  Future<void> _run() async {
    final r = _request();
    if (r == null) return;
    final n = ++_seq;
    setState(() {
      _loading = true;
      _asked = r;
    });
    _publish();
    PlanResult<PlanReachResult> res;
    try {
      res = await ctx.api.reach(r);
    } catch (_) {
      // A client without plan-reach at all (an older fake or build): the same words as a server without it.
      res = const PlanResult.fail('This server does not offer that tool.', unavailable: true);
    }
    if (!mounted || n != _seq) return;
    setState(() {
      _loading = false;
      _res = res;
      if (_selected != null && res.data?.reach.any((x) => x.key == _selected) != true) _selected = null;
    });
    _publish();
    _showAnswer();
  }

  // ------------------------------------------------------------------------------------------------ the map

  void _publish() {
    if (!mounted) return;
    final s = AppScope.read(context);
    final at = _res?.data?.at ?? _place(s);
    final rows = _res?.data?.reach ?? const <PlanReachRow>[];
    final units = s.units;
    final sig = '${at?.lat},${at?.lon}|$_selected|${[for (final r in rows) '${r.key}${r.verdict.wire}'].join(',')}';
    if (sig == _shown) return;
    _shown = sig;
    if (at == null) {
      ctx.setOverlay(PlanModeOverlay.empty);
      return;
    }
    ctx.setOverlay(PlanModeOverlay(
      targets: [
        MapFocusTarget(id: 'reach-me', at: LatLng(at.lat, at.lon), label: _picked == null ? 'You' : 'Your spot'),
        for (final r in rows)
          MapFocusTarget(id: 'reach-${r.key}', at: LatLng(r.at.lat, r.at.lon), label: r.key == _selected ? '${r.name} · ${units.distance(r.km * 1000)}' : r.name),
      ],
      links: [for (final r in rows) PlanOverlayLink(fromId: 'reach-me', toId: 'reach-${r.key}', verdict: overlayVerdict(r.verdict))],
    ));
  }

  // ------------------------------------------------------------------------------------------------ actions

  /// The person's spot and the repeater as plan nodes (an existing one is reused), or null when the plan is full.
  (PlanNode, PlanNode)? _addBoth(PlanReachRow r) {
    final c = ctx.controller;
    final at = _res?.data?.at ?? _asked?.at;
    if (at == null) return null;
    final phone = _picked == null;
    try {
      final hM = feetToMetres(_heightFt);
      final me = c.nodes.where((n) => n.lat == at.lat && n.lon == at.lon && n.existingKey == null).firstOrNull ??
          c.addNode(
              name: phone ? 'My location' : 'My spot',
              lat: at.lat,
              lon: at.lon,
              mine: phone,
              role: PlanNodeRole.handheld,
              heightM: hM,
              // The height is the one picked above; gain and power come from the connected radio and its saved antenna.
              gainDbi: _mine.gainDbi,
              txDbm: _mine.txDbm);
      final rep = c.addNode(name: r.name, lat: r.at.lat, lon: r.at.lon, status: PlanNodeStatus.existing, existingKey: r.key);
      return (me, rep);
    } on PlanFullException catch (e) {
      showAppToast(context, e.toString(), kind: AppToastKind.error);
      return null;
    }
  }

  void _add(PlanReachRow r) {
    final before = ctx.controller.nodes.length;
    final both = _addBoth(r);
    if (both == null) return;
    final added = ctx.controller.nodes.length - before;
    unawaited(AppHaptics.success());
    showAppToast(
      context,
      added == 0 ? '${both.$1.name} and ${r.name} are already in the plan.' : 'Added ${both.$1.name} and ${r.name} to the plan.',
      kind: AppToastKind.success,
      actionLabel: added == 0 ? null : 'Undo',
      onAction: added == 0
          ? null
          : () {
              for (var i = 0; i < added; i++) {
                ctx.controller.undo();
              }
            },
    );
  }

  void _openLink(PlanReachRow r) {
    final both = _addBoth(r);
    if (both == null) return;
    final start = ctx.startIntent;
    if (start != null) {
      start(PlanModeIntentKind.linkPair, both.$1.id, otherId: both.$2.id);
    } else {
      ctx.switchMode(PlanModeId.link);
    }
  }

  // ------------------------------------------------------------------------------------------------ build

  static String _miles(Units u, double km) => u.distance(km * 1000);

  String _rowLine(PlanReachRow r, Units units) {
    final nb = r.nearby;
    final heard = nb != null && nb.pings > 0 ? ' · heard here ${nb.pings}×${nb.bestSnr == null ? '' : ', best ${nb.bestSnr!.round()} dB (SNR)'}' : '';
    return '${_miles(units, r.km)} ${compass(r.bearingDeg)}$heard';
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final units = AppScope.unitsOf(context);
    final chips = units.heightImperial ? reachHeightChipsFt : reachHeightChipsM, nowAt = reachHeightText(units, _heightFt);
    final t = Theme.of(context);
    final at = _place(s);
    final r = _res;
    final d = r?.data;
    // A phone fix that arrived after the mode opened: ask once for it.
    if (at != null && _asked == null && !_loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _asked == null && !_loading) unawaited(_run());
      });
    }
    final canAsk = s.locationNote?.action == LocationAction.ask;
    return Column(key: const Key('plan-mode-reach'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PlanLine(
        _picked == null ? AppSymbols.locationFill : AppSymbols.map,
        at == null
            ? 'Press and hold the map on the spot you want to check, or use the middle of the map.'
            : _picked == null
                ? 'From where you are now.${s.phoneFixNote == null ? '' : ' ${s.phoneFixNote}.'}'
                : 'From the spot you picked. Press and hold the map to pick another.',
        key: const Key('reach-where'),
      ),
      Wrap(spacing: Gap.s, runSpacing: 0, children: [
        if (_picked != null && _phonePoint(s) != null)
          TextButton.icon(
            key: const Key('reach-use-phone'),
            style: TextButton.styleFrom(minimumSize: const Size(Hit.min, Hit.min)),
            onPressed: _usePhone,
            icon: const AppSymbolIcon(AppSymbols.locationFill, size: 18),
            label: const Text('Use my location'),
          ),
        if (_phonePoint(s) == null && canAsk)
          TextButton.icon(
            key: const Key('reach-allow-location'),
            style: TextButton.styleFrom(minimumSize: const Size(Hit.min, Hit.min)),
            onPressed: () => unawaited(_allowLocation()),
            icon: const AppSymbolIcon(AppSymbols.location, size: 18),
            label: const Text('Use my location'),
          ),
        TextButton.icon(
          key: const Key('reach-use-centre'),
          style: TextButton.styleFrom(minimumSize: const Size(Hit.min, Hit.min)),
          onPressed: _useCentre,
          icon: const AppSymbolIcon(AppSymbols.map, size: 18),
          label: const Text('Use the middle of the map'),
        ),
      ]),
      const SizedBox(height: Gap.xs),
      Text('Antenna height', style: t.textTheme.titleSmall),
      const SizedBox(height: Gap.xs),
      Wrap(spacing: Gap.s, runSpacing: Gap.xs, children: [
        for (final ft in chips)
          ChoiceChip(
            key: Key('reach-height-$ft'),
            label: Text(reachHeightText(units, ft)),
            selected: reachHeightText(units, ft) == nowAt,
            onSelected: (_) => _setHeight(ft),
          ),
      ]),
      if (!chips.any((ft) => reachHeightText(units, ft) == nowAt))
        Padding(
          padding: const EdgeInsets.only(top: Gap.xs),
          child: Text('Now at $nowAt.', style: t.textTheme.bodySmall),
        ),
      const SizedBox(height: Gap.s),
      if (_loading && d == null)
        const Padding(
          key: Key('reach-loading'),
          padding: EdgeInsets.symmetric(vertical: Gap.l),
          child: Center(child: CircularProgressIndicator()),
        ),
      if (_loading && d != null) const LinearProgressIndicator(key: Key('reach-loading')),
      if (!_loading && r != null && !r.ok) ...[
        PlanLine(AppSymbols.exclamationTriangle, r.error ?? 'The planner server did not answer.', key: const Key('reach-error'), color: MeshSonarColors.of(context).warning),
        Align(
          key: _answerKey,
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('reach-retry'),
            style: TextButton.styleFrom(minimumSize: const Size(Hit.min, Hit.min)),
            onPressed: () => unawaited(_run()),
            icon: const AppSymbolIcon(AppSymbols.arrowClockwise, size: 18),
            label: const Text('Try again'),
          ),
        ),
      ],
      if (d != null) _result(context, r!, d, units),
    ]);
  }

  Widget _result(BuildContext context, PlanResult<PlanReachResult> r, PlanReachResult d, Units units) {
    final t = Theme.of(context);
    final sm = d.summary;
    final tone = sm.clear > 0 ? PlanVerdict.likely : (sm.marginal > 0 || sm.heardNearby > 0 ? PlanVerdict.marginal : PlanVerdict.unlikely);
    final stale = _asked != null && (_asked!.heightM - d.heightM).abs() > 0.06 && !_loading;
    return Column(key: const Key('reach-result'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (stale) const PlanLine(AppSymbols.clock, 'This is the last answer; the new height is being checked.'),
      Semantics(
        key: _answerKey,
        liveRegion: true,
        child: PlanLine(
          verdictSymbol(tone),
          sm.headline.isEmpty ? _fallbackHeadline(d, units) : reachWords(units, sm.headline),
          key: const Key('reach-headline'),
          color: verdictColour(context, tone),
          style: t.textTheme.titleMedium,
        ),
      ),
      Text(
        [
          '${sm.clear} clear',
          '${sm.marginal} good day',
          '${sm.blocked} blocked',
          if (sm.heardNearby > 0) '${sm.heardNearby} heard by drivers near here',
        ].join(' · '),
        key: const Key('reach-counts'),
        style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
      ),
      if (sm.clearAtFt != null && sm.clearAtFt != _heightFt)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: Key('reach-try-${sm.clearAtFt}'),
            style: TextButton.styleFrom(minimumSize: const Size(Hit.min, Hit.min)),
            onPressed: () => _setHeight(sm.clearAtFt!),
            icon: const AppSymbolIcon(AppSymbols.arrowUpCircleFill, size: 18),
            label: Text('Try it at ${reachHeightText(units, sm.clearAtFt!)}'),
          ),
        ),
      if (d.pending.isNotEmpty)
        PlanLine(
          AppSymbols.clock,
          '${d.pending.length} more ${d.pending.length == 1 ? 'repeater is' : 'repeaters are'} still being checked. Try again in a moment for the full list.',
          key: const Key('reach-pending'),
        ),
      const SizedBox(height: Gap.s),
      if (d.reach.isEmpty)
        PlanLine(AppSymbols.antenna, 'No live repeater within ${units.about(40000)} of this spot.', key: const Key('reach-empty')),
      for (final row in d.reach) _row(context, row, units),
      const SizedBox(height: Gap.s),
      ...resultNotes(context, r),
      Text(
        'An estimate from terrain and MeshSonar drives. Repeaters are assumed to be ${reachHeightText(units, d.repeaterHeightM == null ? 30 : metresToFeet(d.repeaterHeightM!).round())} up.',
        key: const Key('reach-foot'),
        style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
      ),
    ]);
  }

  String _fallbackHeadline(PlanReachResult d, Units units) {
    final sm = d.summary;
    final h = units.height(d.heightM);
    if (d.reach.isEmpty) return 'No repeater within ${units.about(40000)} of here.';
    if (sm.clear > 0) return 'Yes. From $h you should reach ${sm.clear} ${sm.clear == 1 ? 'repeater' : 'repeaters'} clearly.';
    if (sm.marginal > 0) return 'On a good day. From $h, ${sm.marginal} ${sm.marginal == 1 ? 'repeater is' : 'repeaters are'} within reach but not with a safe margin.';
    return 'Not from $h.';
  }

  /// Two repeaters can carry the same name (owners copy names): tell them apart by the first two bytes of the key, as the site does.
  String _label(PlanReachRow r) {
    final rows = _res?.data?.reach ?? const <PlanReachRow>[];
    final same = rows.where((x) => x.name == r.name).length;
    return same > 1 ? '${r.name} · ${r.key.substring(0, r.key.length < 4 ? r.key.length : 4).toUpperCase()}' : r.name;
  }

  Widget _row(BuildContext context, PlanReachRow r, Units units) {
    final t = Theme.of(context);
    final open = _selected == r.key;
    final colour = verdictColour(context, r.verdict);
    final m = r.marginDb;
    final db = m == null ? null : '${m > 0 ? '+' : m < 0 ? '-' : ''}${m.abs().round()} dB';
    final large = largeAccessibilityText(context); // the verdict goes under the name, which then keeps its words whole
    final verdict = reachVerdictWords(r.verdict);
    return Column(key: _rowKeys[r.key] ??= GlobalKey(), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(
        button: true,
        expanded: open,
        child: InkWell(
          key: Key('reach-row-${r.key}'),
          borderRadius: BorderRadius.circular(Corners.small),
          onTap: () {
            setState(() => _selected = open ? null : r.key);
            unawaited(AppHaptics.selection());
            _publish();
            if (!open) ctx.focusMap(r.at, zoom: 12);
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: Hit.min),
            padding: const EdgeInsets.symmetric(vertical: Gap.xs, horizontal: 2),
            decoration: open ? BoxDecoration(color: t.colorScheme.primary.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(Corners.small)) : null,
            child: Row(children: [
              AppSymbolIcon(verdictSymbol(r.verdict), size: 18, color: colour),
              const SizedBox(width: Gap.s),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(nameToWrap(context, _label(r)), style: t.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
                  Text(_rowLine(r, units), style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                  if (large) Text(db == null ? verdict : '$verdict, $db', style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                ]),
              ),
              if (!large) ...[
                const SizedBox(width: Gap.s),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(verdict, style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                  if (db != null) Text(db, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                ]),
                AppSymbolIcon(open ? AppSymbols.chevronDown : AppSymbols.chevronRight, size: 14, color: t.colorScheme.onSurfaceVariant),
              ],
            ]),
          ),
        ),
      ),
      if (open) _more(context, r, units),
    ]);
  }

  Widget _more(BuildContext context, PlanReachRow r, Units units) {
    final t = Theme.of(context);
    final nb = r.nearby;
    final words = [
      r.los != true
          ? 'Hills or the earth\'s curve sit in the straight line (line of sight); the signal has to bend over them.'
          : r.coverAbove == true
              ? 'No hill is in the way, but trees or buildings rise above the straight line${r.verdict == PlanVerdict.likely ? '; at this distance the signal still gets through' : ''}.'
              : 'Nothing on the ground blocks the straight line.',
      if (r.rssiDbm != null) 'Expected signal about ${r.rssiDbm!.round()} dBm (RSSI).',
      nb != null && nb.pings > 0
          ? 'Drivers within ${AppScope.unitsOf(context).about(600)} of here reached it ${nb.pings} ${nb.pings == 1 ? 'time' : 'times'}${nb.lastAt == null ? '' : ', last ${relativeTime(nb.lastAt)}'}.'
          : 'No drive near here has tested this one yet.',
    ].join(' ');
    return Padding(
      key: Key('reach-more-${r.key}'),
      padding: const EdgeInsets.fromLTRB(Gap.s, Gap.xs, Gap.s, Gap.m),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (r.heights != null)
          HeightChart(key: Key('reach-heights-${r.key}'), sweep: r.heights!, units: units, name: _label(r), nowFt: _heightFt, onPick: _setHeight)
        else
          Text('No height chart for this one (the terrain could not be read).', style: t.textTheme.bodySmall),
        const SizedBox(height: Gap.s),
        Text(words, style: t.textTheme.bodyMedium),
        const SizedBox(height: Gap.xs),
        Wrap(spacing: Gap.s, runSpacing: 0, children: [
          OutlinedButton.icon(
            key: Key('reach-link-${r.key}'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(Hit.min, Hit.min)),
            onPressed: () => _openLink(r),
            icon: const AppSymbolIcon(AppSymbols.route, size: 18),
            label: const Text('See the terrain between'),
          ),
          OutlinedButton.icon(
            key: Key('reach-add-${r.key}'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(Hit.min, Hit.min)),
            onPressed: () => _add(r),
            icon: const AppSymbolIcon(AppSymbols.plus, size: 18),
            label: const Text('Add both to my plan'),
          ),
        ]),
      ]),
    );
  }
}
