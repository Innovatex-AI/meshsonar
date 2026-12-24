// Analytics pages drawn by the app (build 88), in place of the website pages they replace: RF / Signal, Node counts,
// Roles, RF Health and Clock Health. Phone first: one column, figures that wrap, bars instead of wide charts, no
// sideways scrolling. Each page loads when shown and on pull to refresh, never by polling, and says plainly when the
// server is offline or the region has no such figures yet.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/v1/insights_pages_api.dart';
import '../../../core/v1/nodes_api.dart' show nodeRoleLabel, nodeStatusLabel;
import '../../../core/v1/packet_models.dart' show packetTypeLabel;
import '../../../core/region_overview_api.dart' show RegionDataState;
import '../../design/sparkline.dart';
import '../../region/region_common.dart' show RegionOfflineEmpty, groupInt;
import '../../theme.dart';
import '../../design/app_surfaces.dart' show showAppToast;
import '../keep_loaded.dart' show refreshFailedText;
import '../nodes/node_routes.dart';
import '../nodes/node_ui.dart' show UpdatedLine, readableName;
import 'analytics_section.dart' show AnalyticsNativeRow;

/// The native rows for a region; the Analytics list shows them in place of the website rows with the same slug.
List<AnalyticsNativeRow> insightsNativeRows({required String baseUrl, required String regionSlug}) => [
      AnalyticsNativeRow(
        slug: 'rf-signal',
        label: 'Signal',
        about: 'How strong packets arrive, and the background noise',
        builder: (_) => SignalPanel(baseUrl: baseUrl),
      ),
      AnalyticsNativeRow(
        slug: 'rf-health',
        label: 'Noise and airtime',
        about: 'How busy and how noisy it is at each observer',
        builder: (_) => RfHealthPanel(baseUrl: baseUrl),
      ),
      AnalyticsNativeRow(
        slug: 'nodes',
        label: 'Node counts',
        about: 'Node counts by role and status, busiest nodes',
        builder: (_) => NodeCountsPanel(baseUrl: baseUrl, regionSlug: regionSlug),
      ),
      AnalyticsNativeRow(
        slug: 'roles',
        label: 'Roles',
        about: 'Repeaters, rooms, sensors and companions',
        builder: (_) => RolesPanel(baseUrl: baseUrl),
      ),
      AnalyticsNativeRow(
        slug: 'clock-health',
        label: 'Clocks',
        about: 'Nodes whose clocks are wrong, and by how much',
        builder: (_) => ClockHealthPanel(baseUrl: baseUrl, regionSlug: regionSlug),
      ),
    ];

// ------------------------------------------------------------------------------------------------------------- loader

enum _Load { loading, ready, notLive, offline, failed }

/// Loads one insights read and shows it, with the loading, offline and "not here yet" states every page shares.
class InsightsLoader<T> extends StatefulWidget {
  final String baseUrl;

  /// Key prefix for the page ("insights-signal").
  final String id;

  /// What failed to load, in words ("the signal figures").
  final String what;
  final Future<V1Envelope<T>> Function(InsightsPagesApi api) load;
  final List<Widget> Function(BuildContext context, T data) build;

  /// Changes when the page wants a fresh load (the Signal window picker).
  final Object? reloadKey;
  final List<Widget> header;
  final DateTime Function() clock;
  const InsightsLoader({
    super.key,
    required this.baseUrl,
    required this.id,
    required this.what,
    required this.load,
    required this.build,
    this.reloadKey,
    this.header = const [],
    this.clock = DateTime.now,
  });

  @override
  State<InsightsLoader<T>> createState() => _InsightsLoaderState<T>();
}

class _InsightsLoaderState<T> extends State<InsightsLoader<T>> {
  _Load _state = _Load.loading;
  T? _data;
  String? _partial, _why;
  DateTime? _loadedAt;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(InsightsLoader<T> old) {
    super.didUpdateWidget(old);
    if (old.reloadKey != widget.reloadKey || old.baseUrl != widget.baseUrl) {
      setState(() => _state = _Load.loading);
      unawaited(_load());
    }
  }

  /// "Try again" on an error: shows that it is loading.
  Future<void> _retry() {
    setState(() => _state = _Load.loading);
    return _load();
  }

  Future<void> _load() async {
    final g = ++_gen;
    final api = insightsPagesApiFactory(widget.baseUrl);
    try {
      final env = await widget.load(api);
      if (!mounted || g != _gen) return;
      final st = env.meta.status;
      setState(() {
        _data = env.data;
        _partial = st.state == RegionDataState.partial ? st.reason : null;
        _loadedAt = widget.clock().toUtc();
        _state = _Load.ready;
      });
    } on V1NotLive {
      if (mounted && g == _gen) setState(() => _state = _Load.notLive);
    } catch (e) {
      if (!mounted || g != _gen) return;
      // A failed refresh leaves the figures that are there and says so.
      if (_state == _Load.ready) return showAppToast(context, refreshFailedText(e));
      setState(() {
        _why = e is V1Error && (e.rateLimited || e.status == 429 || (e.status ?? 0) >= 500) ? e.message : null;
        _state = e is V1Error && e.offline ? _Load.offline : _Load.failed;
      });
    } finally {
      api.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final List<Widget> body;
    switch (_state) {
      case _Load.loading:
        body = [Padding(padding: const EdgeInsets.all(Gap.xl), child: Center(child: CircularProgressIndicator(key: Key('${widget.id}-loading'))))];
      case _Load.offline:
        body = [RegionOfflineEmpty(what: widget.what, onRetry: _retry)];
      case _Load.notLive:
      case _Load.failed:
        body = [
          Padding(
            padding: const EdgeInsets.all(Gap.xl),
            child: Column(children: [
              Text(_state == _Load.notLive ? 'These figures are not available for this region yet.' : ['Could not load ${widget.what}.', ?_why].join(' '),
                  key: Key('${widget.id}-error'), textAlign: TextAlign.center),
              const SizedBox(height: Gap.m),
              FilledButton(key: Key('${widget.id}-retry'), onPressed: _retry, child: const Text('Try again')),
            ]),
          ),
        ];
      case _Load.ready:
        body = [
          UpdatedLine(at: _loadedAt, clock: widget.clock, padding: EdgeInsets.zero),
          if (_partial != null) Padding(padding: const EdgeInsets.only(top: Gap.xs), child: Text(_partial!, key: Key('${widget.id}-partial'), style: muted)),
          const SizedBox(height: Gap.m),
          ...widget.build(context, _data as T),
        ];
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: Key(widget.id),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.xl),
        children: [...widget.header, ...body],
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------------------------ pieces

/// A small figure tile: the number over its label. Tiles wrap, so a small phone shows two a row.
class InsightFigure extends StatelessWidget {
  final String id, label, value;
  const InsightFigure({super.key, required this.id, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Semantics(
      container: true,
      label: '$label: $value',
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minWidth: 96),
        padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.s),
        decoration: BoxDecoration(color: t.colorScheme.surface, borderRadius: BorderRadius.circular(Corners.card), border: Border.all(color: t.colorScheme.outlineVariant)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(value, key: Key('insight-figure-$id'), style: numberStyle(context, size: 22)),
          Text(label, style: t.textTheme.labelMedium),
        ]),
      ),
    );
  }
}

Widget _figures(List<Widget> tiles) => Wrap(spacing: Gap.s, runSpacing: Gap.s, children: tiles);

Widget _heading(BuildContext context, String text) => Padding(
      padding: const EdgeInsets.only(top: Gap.l, bottom: Gap.s),
      child: Semantics(header: true, child: Text(text, style: Theme.of(context).textTheme.titleSmall)),
    );

Widget _note(BuildContext context, String text, {Key? key}) {
  final t = Theme.of(context);
  return Padding(
    padding: const EdgeInsets.only(top: Gap.xs),
    child: Text(text, key: key, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
  );
}

/// One labelled bar: the label and value on a line, the bar under it (fits any width and any text size).
class InsightBar extends StatelessWidget {
  final String label, value;
  /// Null: the row has no bar (a signal figure is not a share of anything).
  final double? fraction;
  final Color? color;
  final VoidCallback? onTap;
  const InsightBar({super.key, required this.label, required this.value, required this.fraction, this.color, this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final f = fraction == null || !fraction!.isFinite ? 0.0 : fraction!.clamp(0.0, 1.0);
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: Gap.xs),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 3, child: Text(label, style: t.textTheme.bodyMedium)),
          const SizedBox(width: Gap.s),
          // At large text a long value wraps under itself instead of pushing the row off a small screen.
          Expanded(
            flex: 2,
            child: Text(value, textAlign: TextAlign.end, style: t.textTheme.bodyMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
          ),
          if (onTap != null) Icon(Icons.chevron_right, size: 18, color: t.colorScheme.onSurfaceVariant),
        ]),
        if (fraction != null) const SizedBox(height: 3),
        if (fraction != null) ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: Stack(children: [
            Container(height: 6, color: t.colorScheme.surfaceContainerHighest),
            FractionallySizedBox(widthFactor: f, child: Container(height: 6, color: color ?? t.colorScheme.primary)),
          ]),
        ),
      ]),
    );
    return Semantics(
      container: true,
      button: onTap != null,
      label: '$label: $value',
      excludeSemantics: true,
      child: onTap == null ? content : InkWell(onTap: onTap, child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: content)),
    );
  }
}

/// A histogram as a row of columns, trimmed to the bins that hold anything, with the end values written under it.
class InsightHistogramView extends StatelessWidget {
  final InsightHistogram histogram;
  final String unit;
  final String semanticLabel;
  const InsightHistogramView({super.key, required this.histogram, required this.unit, required this.semanticLabel});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final h = histogram;
    final r = h.usedRange;
    final bins = h.counts.sublist(r.first, r.last + 1);
    final most = bins.fold<int>(1, (a, b) => b > a ? b : a);
    String edge(int i) => (h.from + i * h.binWidth).round().toString();
    return Semantics(
      label: semanticLabel,
      image: true,
      excludeSemantics: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: 72,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final c in bins)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 0.5),
                  child: FractionallySizedBox(
                    heightFactor: c == 0 ? 0.02 : (c / most).clamp(0.04, 1.0),
                    alignment: Alignment.bottomCenter,
                    child: Container(color: t.colorScheme.primary.withValues(alpha: 0.75)),
                  ),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 2),
        Row(children: [
          Expanded(child: Text('${edge(r.first)} $unit', style: t.textTheme.labelSmall)),
          const SizedBox(width: Gap.s),
          Expanded(child: Text('${edge(r.last + 1)} $unit', textAlign: TextAlign.end, style: t.textTheme.labelSmall)),
        ]),
      ]),
    );
  }
}

String _db(double? v, {int digits = 1}) => v == null ? '–' : '${v.toStringAsFixed(digits)} dB';
String _dbm(double? v) => v == null ? '–' : '${v.round()} dBm';

// ------------------------------------------------------------------------------------------------------------- pages

/// RF / Signal: how strong packets arrive, the traffic per hour and per type, and the noise floor per observer.
class SignalPanel extends StatefulWidget {
  final String baseUrl;
  const SignalPanel({super.key, required this.baseUrl});
  @override
  State<SignalPanel> createState() => _SignalPanelState();
}

class _SignalPanelState extends State<SignalPanel> {
  String _window = '24h';

  @override
  Widget build(BuildContext context) => InsightsLoader<SignalInsights>(
        baseUrl: widget.baseUrl,
        id: 'insights-signal',
        what: 'the signal figures',
        reloadKey: _window,
        load: (api) => api.signal(window: _window),
        header: [
          SegmentedButton<String>(
            key: const Key('insights-signal-window'),
            showSelectedIcon: false,
            segments: const [ButtonSegment(value: '24h', label: FittedBox(fit: BoxFit.scaleDown, child: Text('24 hours'))), ButtonSegment(value: '7d', label: FittedBox(fit: BoxFit.scaleDown, child: Text('7 days')))],
            selected: {_window},
            onSelectionChanged: (s) => setState(() => _window = s.first),
          ),
          const SizedBox(height: Gap.m),
        ],
        build: (context, d) {
          if (d.isEmpty) return [_note(context, 'No packets with signal figures in this window.', key: const Key('insights-signal-empty'))];
          final perHour = [for (final p in d.perHour) p.$2];
          final total = perHour.fold<double>(0, (a, b) => a + b);
          final mostType = d.byType.isEmpty ? 1 : d.byType.first.packets;
          return [
            _figures([
              if (d.snr?.median != null) InsightFigure(id: 'snr', label: 'Median SNR', value: _db(d.snr!.median)),
              if (d.rssi?.median != null) InsightFigure(id: 'rssi', label: 'Median RSSI', value: _dbm(d.rssi!.median)),
              if (perHour.isNotEmpty) InsightFigure(id: 'packets', label: 'Packets', value: groupInt(total.round())),
            ]),
            if (perHour.length >= 2) ...[
              _heading(context, 'Packets per ${_window == '24h' ? 'hour' : 'interval'}'),
              Sparkline(
                key: const Key('insights-signal-per-hour'),
                values: perHour,
                width: double.infinity,
                height: 56,
                semanticLabel: Sparkline.summary('Packets', perHour, decimals: 0).replaceFirst('last 7 days', _window == '24h' ? 'last 24 hours' : 'last 7 days'),
              ),
            ],
            if (d.snrHistogram != null) ...[
              _heading(context, 'SNR of packets heard'),
              InsightHistogramView(
                  key: const Key('insights-signal-snr-histogram'),
                  histogram: d.snrHistogram!,
                  unit: 'dB',
                  semanticLabel: 'SNR spread: ${_db(d.snr?.min, digits: 0)} to ${_db(d.snr?.max, digits: 0)}, median ${_db(d.snr?.median)}.'),
              _note(context, 'Above 0 dB is a clean link; below -10 dB is at the edge.'),
            ],
            if (d.rssiHistogram != null) ...[
              _heading(context, 'RSSI of packets heard'),
              InsightHistogramView(
                  key: const Key('insights-signal-rssi-histogram'),
                  histogram: d.rssiHistogram!,
                  unit: 'dBm',
                  semanticLabel: 'RSSI spread: ${_dbm(d.rssi?.min)} to ${_dbm(d.rssi?.max)}, median ${_dbm(d.rssi?.median)}.'),
            ],
            if (d.byType.isNotEmpty) ...[
              _heading(context, 'By kind of packet'),
              for (final r in d.byType)
                InsightBar(
                  key: Key('insights-signal-type-${r.type}'),
                  label: packetTypeLabel(r.type),
                  value: '${groupInt(r.packets)}${r.snrMean == null ? '' : ' · ${_db(r.snrMean)}'}',
                  fraction: r.packets / mostType,
                ),
              _note(context, 'Packets, and their average SNR.'),
            ],
            if (d.noise.isNotEmpty) ...[
              _heading(context, 'Noise floor at observers'),
              for (final n in d.noise)
                if (n.series.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: Gap.xs),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(child: Text(n.observer, style: Theme.of(context).textTheme.bodyMedium)),
                        const SizedBox(width: Gap.s),
                        Text(_dbm(n.series.last), style: Theme.of(context).textTheme.bodyMedium),
                      ]),
                      const SizedBox(height: 2),
                      Sparkline(values: n.series, width: double.infinity, height: 24, semanticLabel: Sparkline.summary('Noise at ${n.observer}', n.series, unit: 'dBm', decimals: 0)),
                    ]),
                  ),
              _note(context, 'Lower is quieter. Above -100 dBm, weak packets start to get lost.'),
            ],
          ];
        },
      );
}

/// Node counts: by status and by role, then the busiest and best-heard nodes (tap for the node's page).
class NodeCountsPanel extends StatelessWidget {
  final String baseUrl, regionSlug;
  const NodeCountsPanel({super.key, required this.baseUrl, required this.regionSlug});

  static const _lists = [
    ('mostActive', 'Most active', 'packets'),
    ('bestSignal', 'Best heard', 'dB'),
    ('mostObserved', 'Heard by the most observers', 'observers'),
  ];

  @override
  Widget build(BuildContext context) => InsightsLoader<NodeCountInsights>(
        baseUrl: baseUrl,
        id: 'insights-nodes',
        what: 'the node counts',
        load: (api) => api.nodes(),
        build: (context, d) {
          final total = d.total ?? d.byRole.values.fold<int>(0, (a, b) => a + b);
          if (total == 0) return [_note(context, 'No nodes known in this region yet.', key: const Key('insights-nodes-empty'))];
          final roles = d.byRole.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));
          return [
            _figures([
              InsightFigure(id: 'total', label: 'Nodes', value: groupInt(total)),
              for (final s in const ['active', 'degraded', 'silent'])
                if (d.byStatus[s] != null) InsightFigure(id: s, label: nodeStatusLabel(s), value: groupInt(d.byStatus[s]!)),
            ]),
            if (roles.isNotEmpty) ...[
              _heading(context, 'By role'),
              for (final e in roles)
                InsightBar(key: Key('insights-nodes-role-${e.key}'), label: nodeRoleLabel(e.key), value: groupInt(e.value), fraction: e.value / total),
            ],
            for (final (key, title, unit) in _lists)
              if ((d.top[key] ?? const []).isNotEmpty) ...[
                _heading(context, title),
                ..._ranked(context, key, d.top[key]!.take(10).toList(), unit),
              ],
          ];
        },
      );

  List<Widget> _ranked(BuildContext context, String id, List<NodeRanked> rows, String unit) {
    final most = rows.map((r) => (r.value ?? 0).abs()).fold<double>(0, (a, b) => b > a ? b : a);
    String v(double? x) => x == null ? '–' : (unit == 'dB' ? _db(x) : '${groupInt(x.round())} $unit');
    return [
      for (final r in rows)
        InsightBar(
          key: Key('insights-nodes-$id-${r.node.key.substring(0, r.node.key.length < 8 ? r.node.key.length : 8)}'),
          label: readableName(r.node.name),
          value: v(r.value),
          // SNR can be negative: bars only compare counts.
          fraction: unit == 'dB' ? null : most == 0 ? 0 : (r.value ?? 0) / most,
          onTap: () => openNetworkNode(context, baseUrl: baseUrl, regionSlug: regionSlug, nodeKey: r.node.key),
        ),
    ];
  }
}

/// Roles: how many of each kind of node, how many were heard in 24 h, and how many have a wrong clock.
class RolesPanel extends StatelessWidget {
  final String baseUrl;
  const RolesPanel({super.key, required this.baseUrl});

  @override
  Widget build(BuildContext context) => InsightsLoader<RoleInsights>(
        baseUrl: baseUrl,
        id: 'insights-roles',
        what: 'the roles',
        load: (api) => api.roles(),
        build: (context, d) {
          if (d.roles.isEmpty) return [_note(context, 'No nodes known in this region yet.', key: const Key('insights-roles-empty'))];
          final total = d.total ?? d.roles.fold<int>(0, (a, r) => a + r.nodes);
          final t = Theme.of(context);
          return [
            _figures([InsightFigure(id: 'total', label: 'Nodes', value: groupInt(total))]),
            for (final r in d.roles) ...[
              _heading(context, nodeRoleLabel(r.role)),
              InsightBar(
                  key: Key('insights-roles-${r.role}'),
                  label: 'Nodes',
                  value: '${groupInt(r.nodes)}${total == 0 ? '' : ' (${(r.nodes * 100 / total).round()}%)'}',
                  fraction: total == 0 ? 0 : r.nodes / total),
              if (r.active24h != null)
                InsightBar(label: 'Heard in 24 h', value: groupInt(r.active24h!), fraction: r.nodes == 0 ? 0 : r.active24h! / r.nodes),
              if (r.clockBad != null && r.clockBad! > 0)
                InsightBar(label: 'Clock wrong', value: groupInt(r.clockBad!), fraction: r.nodes == 0 ? 0 : r.clockBad! / r.nodes, color: t.colorScheme.error),
            ],
          ];
        },
      );
}

/// RF Health: each observer's noise floor now and over 24 h, its airtime and battery, noisiest first.
class RfHealthPanel extends StatelessWidget {
  final String baseUrl;
  const RfHealthPanel({super.key, required this.baseUrl});

  @override
  Widget build(BuildContext context) => InsightsLoader<RfHealthInsights>(
        baseUrl: baseUrl,
        id: 'insights-rf-health',
        what: 'the noise and airtime figures',
        load: (api) => api.rfHealth(),
        build: (context, d) {
          if (d.observers.isEmpty) return [_note(context, 'No observer in this region reports its noise floor yet.', key: const Key('insights-rf-health-empty'))];
          final t = Theme.of(context);
          final raised = d.observers.where((o) => o.nowDbm != null && d.levelOf(o.nowDbm!) != 'ok').length;
          return [
            _figures([
              InsightFigure(id: 'observers', label: 'Observers', value: groupInt(d.observers.length)),
              InsightFigure(id: 'raised', label: 'Noisy now', value: groupInt(raised)),
            ]),
            _note(context, 'Noisiest first. Above ${d.warningDbm.round()} dBm is raised, above ${d.criticalDbm.round()} dBm is high.'),
            for (final o in d.observers) _observerCard(context, t, d, o),
          ];
        },
      );

  Widget _observerCard(BuildContext context, ThemeData t, RfHealthInsights d, ObserverRf o) {
    final level = o.nowDbm == null ? null : d.levelOf(o.nowDbm!);
    final color = switch (level) { 'high' => t.colorScheme.error, 'raised' => MeshSonarColors.of(context).warning, _ => t.colorScheme.primary };
    final facts = [
      if (o.meanDbm != null) 'average ${_dbm(o.meanDbm)}',
      if (o.maxDbm != null) 'peak ${_dbm(o.maxDbm)}',
      if (o.txPct != null) 'sending ${o.txPct!.toStringAsFixed(1)}% of the time',
      if (o.rxPct != null) 'receiving ${o.rxPct!.toStringAsFixed(1)}%',
      if (o.batteryMv != null) 'battery ${(o.batteryMv! / 1000).toStringAsFixed(2)} V',
    ];
    return Container(
      key: Key('insights-rf-health-${o.observer}'),
      margin: const EdgeInsets.only(top: Gap.m),
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(color: t.colorScheme.surface, borderRadius: BorderRadius.circular(Corners.card), border: Border.all(color: t.colorScheme.outlineVariant)),
      child: Semantics(
        container: true,
        label: '${o.observer}: noise ${_dbm(o.nowDbm)}${level == null || level == 'ok' ? '' : ', $level'}. ${facts.join(', ')}.'
            '${o.dutyCycleWarn ? ' Airtime over ${d.dutyCycleWarnPct.round()}%.' : ''}',
        excludeSemantics: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 3, child: Text(o.observer, style: t.textTheme.titleSmall)),
            const SizedBox(width: Gap.s),
            Expanded(flex: 2, child: Text(_dbm(o.nowDbm), textAlign: TextAlign.end, style: numberStyle(context, size: 18, color: color))),
          ]),
          if (o.spark.length >= 2) ...[
            const SizedBox(height: Gap.xs),
            Sparkline(values: o.spark, width: double.infinity, height: 32, color: color, semanticLabel: ''),
          ],
          if (facts.isNotEmpty) Padding(padding: const EdgeInsets.only(top: Gap.xs), child: Text(facts.join(' · '), style: t.textTheme.bodySmall)),
          if (o.dutyCycleWarn)
            Padding(
              padding: const EdgeInsets.only(top: Gap.xs),
              child: Text('Sending more than ${d.dutyCycleWarnPct.round()}% of the time in the last hour.', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.error)),
            ),
        ]),
      ),
    );
  }
}

/// Clock Health: how many nodes have a wrong clock, and the worst ones (tap for the node's page).
class ClockHealthPanel extends StatelessWidget {
  final String baseUrl, regionSlug;
  const ClockHealthPanel({super.key, required this.baseUrl, required this.regionSlug});

  @override
  Widget build(BuildContext context) => InsightsLoader<ClockInsights>(
        baseUrl: baseUrl,
        id: 'insights-clocks',
        what: 'the clock figures',
        load: (api) => api.clocks(limit: 50),
        build: (context, d) {
          final t = Theme.of(context);
          final c = d.counts;
          final wrong = ClockInsights.severities.fold<int>(0, (a, s) => a + (c[s] ?? 0));
          final rows = d.nodes.where((r) => ClockInsights.severities.contains(r.severity)).toList();
          return [
            _figures([
              if (c['ok'] != null) InsightFigure(id: 'ok', label: 'Clock right', value: groupInt(c['ok']!)),
              InsightFigure(id: 'wrong', label: 'Clock wrong', value: groupInt(wrong)),
              if (c['no_clock'] != null) InsightFigure(id: 'no-clock', label: 'No clock seen', value: groupInt(c['no_clock']!)),
            ]),
            _note(context, 'A wrong clock puts the wrong time on its announces and messages. Its owner can set it.'),
            if (rows.isEmpty)
              Padding(padding: const EdgeInsets.only(top: Gap.l), child: Text('No node has a wrong clock.', key: const Key('insights-clocks-none'), style: t.textTheme.bodyMedium))
            else ...[
              _heading(context, 'Worst first'),
              for (final r in rows)
                Semantics(
                  key: Key('insights-clocks-${r.node.key.substring(0, r.node.key.length < 8 ? r.node.key.length : 8)}'),
                  container: true,
                  button: true,
                  label: '${readableName(r.node.name)}, ${nodeRoleLabel(r.node.role)}: ${clockSeverityLabel(r.severity)}${r.skewS == null ? '' : ', ${clockSkewText(r.skewS!)}'}.',
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: () => openNetworkNode(context, baseUrl: baseUrl, regionSlug: regionSlug, nodeKey: r.node.key),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: Gap.xs),
                        child: Row(children: [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(readableName(r.node.name), style: t.textTheme.bodyMedium),
                              if (r.skewS != null) Text(clockSkewText(r.skewS!), style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                              Text('${nodeRoleLabel(r.node.role)} · ${clockSeverityLabel(r.severity)}', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                            ]),
                          ),
                          Icon(Icons.chevron_right, size: 18, color: t.colorScheme.onSurfaceVariant),
                        ]),
                      ),
                    ),
                  ),
                ),
            ],
          ];
        },
      );
}
