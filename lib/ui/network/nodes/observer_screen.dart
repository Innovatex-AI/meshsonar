// An observer's page in the Network tab (AZ-3.4). Website twin: `/observers/:id`.
//
// Order (build 77, Round 2 N-U4): name and status, its map, a Stats block with links, the last 24 hours as charts,
// hardware, "Hears directly", "Heard most". Each line shows only when the server sent its number.
//   Stats: packets last hour and in 24 h, nodes heard in 24 h, noise now, battery, last report, airtime, clock,
//   uptime, restarts. Links: Packets it heard (Packets filtered to this observer), Nodes it hears (jumps to "Heard
//   most"), Compare with another observer, Noise and airtime at every observer (Analytics), Show on the
//   live map.
//   Charts over 24 h: noise floor, airtime TX/RX, packets, battery; reboot marks; a missing sample is a gap, never a
//   zero, and a 0 dBm noise sample is "no reading", so it is a gap too (N-V4).
// Star and Share in the app bar (the bell was removed in build 77: it saved a watch that never alerted).
// `/v1` not live: today's region-observer (row, top nodes and the hourly charts as the metrics). Offline: the stored copy.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import '../../../core/network_request.dart';
import '../../../core/time_format.dart';
import '../../../core/v1/nodes_api.dart';
import '../../charts/chart_frame.dart';
import '../../charts/time_line_chart.dart';
import '../../map/map_preview.dart' show MapPreview;
import '../../map/still/place_map.dart';
import '../../map/still/still_nodes.dart' show stillRepeatersOf;
import '../../region/region_common.dart' show RegionOfflineAsOf, RegionOfflineEmpty, groupInt;
import '../../shell/shell_controller.dart' show ShellController;
import '../../theme.dart';
import '../network_context.dart';
import '../analytics/site_page_view.dart';
import '../network_share.dart';
import '../keep_loaded.dart';
import '../packets/packet_ui.dart' show snrText;
import 'node_routes.dart';
import '../tools/tools_section.dart' show sitePathOfTool;
import 'node_ui.dart';
import '../../design/adaptive_tiles.dart';
import '../../design/app_surfaces.dart' show PageColumn;
import '../../../radio/path_tools.dart' show unnamedLabel;

class NetworkObserverScreen extends StatefulWidget {
  final String baseUrl, regionSlug, observerId;
  const NetworkObserverScreen({super.key, required this.baseUrl, required this.regionSlug, required this.observerId});
  @override
  State<NetworkObserverScreen> createState() => _NetworkObserverScreenState();
}

class _NetworkObserverScreenState extends State<NetworkObserverScreen> with KeepLoaded<NetworkObserverScreen, ObserverPage> {

  @override
  Future<ObserverPage> fetchPage() async {
    final api = nodesApiFactory(widget.baseUrl);
    try {
      return await api.observer(widget.observerId);
    } finally {
      api.close();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<ObserverPage>(
        future: page,
        builder: (context, snap) {
          final p = snap.data;
          final id = widget.observerId;
          final name = p != null ? readableName(p.detail.row.name) : unnamedLabel(id, 'Observer');
          return Scaffold(
            key: const Key('network-observer-screen'),
            appBar: AppBar(
              title: Text(p == null ? name : 'Observer', key: const Key('observer-title'), maxLines: 1, overflow: TextOverflow.ellipsis),
              actions: [
                FavouriteStar(kind: FavouriteKind.observer, id: id, name: p?.detail.row.name, region: widget.regionSlug),
                NetworkShareButton(request: NetworkRequest.observer(id, region: widget.regionSlug), subject: '$name on MeshSonar'),
              ],
            ),
            body: switch (snap.connectionState) {
              ConnectionState.done when snap.hasError => _error(context, snap.error),
              ConnectionState.done => PageColumn(child: RefreshIndicator(onRefresh: reload, child: ObserverPageBody(page: p!, baseUrl: widget.baseUrl, regionSlug: widget.regionSlug, updated: UpdatedLine(at: loadedAt, onReturn: () => unawaited(reload(quiet: true)), onRefresh: reload, padding: EdgeInsets.zero)))),
              _ => Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: Gap.m),
                    Text('Loading this observer…', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  ]),
                ),
            },
          );
        },
      );

  Widget _error(BuildContext context, Object? e) {
    if (e is V1Error && e.offline) return SingleChildScrollView(child: RegionOfflineEmpty(what: 'this observer', onRetry: reload));
    final notFound = e is V1Error && e.notFound;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Gap.xl),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(notFound ? 'This observer is not in this region. It may report to another region.' : (e is V1Error ? e.message : 'The observer did not load.'),
              key: const Key('observer-error'), textAlign: TextAlign.center),
          const SizedBox(height: Gap.m),
          if (!notFound) FilledButton(key: const Key('observer-retry'), onPressed: reload, child: const Text('Try again')),
          if (notFound) FilledButton(key: const Key('observer-error-back'), onPressed: () => Navigator.of(context).maybePop(), child: const Text('Go back')),
        ]),
      ),
    );
  }
}

String _uptime(int s) => s >= 86400 ? '${(s / 86400).toStringAsFixed(1)} days' : (s >= 3600 ? '${(s / 3600).round()} h' : '${(s / 60).round()} min');

/// "2 s off": how far an observer's clock is from the server's (the server sends the size of the gap, not its side).
String clockOffText(double s) => s.abs() < 1 ? 'Right' : '${clockText(s.abs()).replaceFirst(RegExp(r' fast$'), '')} off';

class ObserverPageBody extends StatefulWidget {
  final ObserverPage page;
  final String baseUrl, regionSlug;

  /// The page's refresh line.
  final Widget? updated;
  const ObserverPageBody({super.key, required this.page, required this.baseUrl, required this.regionSlug, this.updated});

  @override
  State<ObserverPageBody> createState() => _ObserverPageBodyState();
}

class _ObserverPageBodyState extends State<ObserverPageBody> {
  ObserverPage get page => widget.page;
  String get baseUrl => widget.baseUrl;
  String get regionSlug => widget.regionSlug;

  final ExpansibleController _topOpen = ExpansibleController();
  final GlobalKey _topKey = GlobalKey();

  @override
  void dispose() {
    _topOpen.dispose();
    super.dispose();
  }

  /// Leaves the pages above the tab and opens a Network section at [r].
  void _openSection(NetworkRequest r) {
    final shell = ShellController.of(context);
    if (shell == null) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    shell.openNetwork(r);
  }

  void _pushSite(String path, String title) =>
      Navigator.of(context).push(MaterialPageRoute<void>(settings: RouteSettings(name: path), builder: (_) => SitePageView(baseUrl: baseUrl, path: path, title: title)));

  /// "Nodes it hears": opens "Heard most" and brings it into view.
  /// Opens "Heard most" and moves to it once the fold is open: before that the page may be too short to bring it up.
  Future<void> _showHeardMost() async {
    if (!_topOpen.isExpanded) {
      _topOpen.expand();
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    final c = _topKey.currentContext;
    if (c != null && c.mounted) await Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 250), alignment: 0.05);
  }

  @override
  Widget build(BuildContext context) {
    final d = page.detail;
    final r = d.row;
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    // Each line only when the server sent its number (an older server, a phone or an outside feed sends fewer).
    final stats = <Widget>[
      if (r.packets1h != null) KvRow('Packets last hour', groupInt(r.packets1h!), valueKey: const Key('observer-stat-packets1h')),
      if (r.packets24h != null) KvRow('Packets in 24 h', groupInt(r.packets24h!), valueKey: const Key('observer-stat-packets24h')),
      if (r.nodesHeard24h != null) KvRow('Nodes heard in 24 h', groupInt(r.nodesHeard24h!), valueKey: const Key('observer-stat-nodes24h')),
      if (r.noiseReading != null) KvRow('Noise now', '${r.noiseReading!.round()} dBm', valueKey: const Key('observer-stat-noise')),
      if (r.batteryMv != null) KvRow('Battery', voltsText(r.batteryMv!)),
      KvRow('Last report', r.lastSeen == null ? 'None yet' : relativeTime(r.lastSeen), valueKey: const Key('observer-stat-last')),
      if (r.airtimeTxPct1h != null) KvRow('Airtime sending', '${r.airtimeTxPct1h!.toStringAsFixed(1)}%'),
      if (r.airtimeRxPct1h != null) KvRow('Airtime receiving', '${r.airtimeRxPct1h!.toStringAsFixed(1)}%'),
      if (r.clockOffsetS != null) KvRow('Clock', clockOffText(r.clockOffsetS!)),
      if (d.uptimeS != null) KvRow('Up for', _uptime(d.uptimeS!), valueKey: const Key('observer-stat-uptime')),
      if (d.reboots7d != null) KvRow('Restarts in 7 days', '${d.reboots7d}${d.lastReboot == null ? '' : ', last ${relativeTime(d.lastReboot)}'}'),
    ];
    final links = <Widget>[
      PageLink(
          id: 'observer-packets',
          label: 'Packets it heard',
          onTap: () => _openSection(NetworkRequest(section: NetworkSection.packets, observerId: r.id, region: regionSlug))),
      if (d.topNodes.isNotEmpty) PageLink(id: 'observer-nodes', label: 'Nodes it hears', icon: Icons.arrow_downward, onTap: _showHeardMost),
      PageLink(
          id: 'observer-compare',
          label: 'Compare with another observer',
          detail: 'What both hear, and what only one does',
          onTap: () => _pushSite(sitePathOfTool('compare', 'a=${Uri.encodeQueryComponent(r.id)}'), 'Compare observers')),
      PageLink(
          id: 'observer-rf-health', label: 'Noise and airtime at every observer', onTap: () => _openSection(NetworkRequest.analytics('rf-health', region: regionSlug))),
      PageLink(
          id: 'observer-live',
          label: 'Show on the live map',
          onTap: () => _openSection(NetworkRequest(section: NetworkSection.live, observerId: r.id, region: regionSlug))),
    ];
    final hardware = <Widget>[
      if (d.model != null) KvRow('Model', d.model!),
      if (r.firmware != null) KvRow('Firmware', r.firmware!),
      if (d.radio != null) KvRow('Radio', radioText(d.radio!), valueKey: const Key('observer-radio')),
      if (d.qualityFlags.isNotEmpty) KvRow('Data quality', d.qualityFlags.join(', ')),
      if (d.trusted == false) const KvRow('Data quality', 'Not trusted for hop naming'),
    ];
    return ListView(
      key: const Key('observer-page'),
      // "Nodes it hears" moves down to a section, so all of them are there from the start (a dozen at most).
      scrollCacheExtent: const ScrollCacheExtent.pixels(20000),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.xl),
      children: [
        if (page.offlineAsOf != null) RegionOfflineAsOf(asOf: page.offlineAsOf!) else ?widget.updated,
        const SizedBox(height: Gap.xs),
        // The whole name (the app bar cuts a long one short), what it is and whether it is reporting.
        Semantics(header: true, child: Text(nameToWrap(context, readableName(r.name)), key: const Key('observer-name'), maxLines: 3, overflow: TextOverflow.ellipsis, style: t.textTheme.headlineSmall)),
        const SizedBox(height: Gap.xs),
        Row(children: [
          StatusDot(r.status, size: 12),
          const SizedBox(width: Gap.s),
          Expanded(
              child: Text('${observerKindWords(r)} · ${observerStatusLabel(r.status, label: r.statusLabel)}', key: const Key('observer-kind'), style: t.textTheme.titleMedium)),
        ]),
        Text(r.lastSeen == null ? 'No report yet' : 'Last report ${relativeTime(r.lastSeen)}${r.iata == null ? '' : ' · area ${r.iata}'}',
            key: const Key('observer-seen'), style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
        if (r.dutyCycleWarn)
          Padding(
            padding: const EdgeInsets.only(top: Gap.xs),
            child: Text('Sending more than the duty-cycle limit', key: const Key('observer-duty-warn'), style: t.textTheme.bodyMedium?.copyWith(color: MeshSonarColors.of(context).warning)),
          ),
        if (r.kind == 'phone') Text('Phone observers never show a position.', style: muted),
        // MAP slice 5: the observer's small map (page `observer`), when the definition presets one and it has a public position.
        if (r.kind != 'phone' && r.position != null && MapPreview.presetOf('observer') != null)
          Padding(
            key: const Key('observer-map'),
            padding: const EdgeInsets.only(top: Gap.s),
            child: StillPlaceMap(page: 'observer', role: 'observer', name: r.name, lat: r.position!.lat, lon: r.position!.lon, freshness: switch (r.status) { 'online' => 'fresh', 'stale' => 'recent', _ => 'stale' }, repeaters: stillRepeatersOf(context, regionSlug: regionSlug)),
          ),
        NodeSection(id: 'observer-stats', title: 'Stats', children: [...stats, const SizedBox(height: Gap.xs), ...links]),
        if (page.metrics != null) ..._metrics(context, page.metrics!),
        if (hardware.isNotEmpty)
          NodeSection(
              id: 'observer-hardware',
              title: 'Hardware',
              collapsible: true,
              summary: [?d.model, ?r.firmware, if (d.model == null && r.firmware == null) 'Radio settings and data quality'].join(' · '),
              children: hardware),
        if (d.neighbours.isNotEmpty)
          NodeSection(id: 'observer-neighbours', title: 'Hears directly (${d.neighbours.length})', collapsible: true, summary: 'Nodes in radio range of this observer${d.neighbourReportAt == null ? '' : ' · reported ${relativeTime(d.neighbourReportAt)}'}', children: [
            NodeMoreList(id: 'observer-neighbours', children: [
            for (final n in d.neighbours)
              AppListTile(
                contentPadding: EdgeInsets.zero,
                trailing: const Icon(Icons.chevron_right),
                title: Text(readableName(n.node.label), maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text([if (n.snr != null) snrText(n.snr), if (n.heardAgoS != null) 'heard ${relativeDuration(Duration(seconds: n.heardAgoS!))}'].join(' · ')),
                onTap: () => openNetworkNode(context, baseUrl: baseUrl, regionSlug: regionSlug, nodeKey: n.node.key),
              ),
            ]),
          ]),
        if (d.topNodes.isNotEmpty)
          NodeSection(key: _topKey, controller: _topOpen, id: 'observer-top', title: 'Heard most', collapsible: true, summary: 'Top: ${readableName(d.topNodes.first.$1.label)} · ${d.topNodes.first.$2} ${d.topNodes.first.$2 == 1 ? 'packet' : 'packets'}', children: [
            NodeMoreList(id: 'observer-top', children: [
            for (final (n, c) in d.topNodes)
              AppListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(readableName(n.label), maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text('$c ${c == 1 ? 'packet' : 'packets'}'),
                trailing: n.key.length == 64 ? const Icon(Icons.chevron_right) : null,
                onTap: n.key.length == 64 ? () => openNetworkNode(context, baseUrl: baseUrl, regionSlug: regionSlug, nodeKey: n.key) : null,
              ),
            ]),
          ]),
        const SizedBox(height: Gap.m),
        if (page.source == NetworkReadSource.legacy)
          Text('Some parts (airtime per hour, restarts, the nodes it hears directly) are not available for this region yet.', key: const Key('observer-legacy-note'), style: muted),
      ],
    );
  }

  /// A chart point's time, in the zone the app is showing ("Nov 10, 6:14 PM").
  String _time(DateTime t) => shortDateTime(t);

  List<Widget> _metrics(BuildContext context, ObserverMetrics m) {
    final pal = chartPalette(context);
    // A missing reading breaks the line: anything wider than one and a half steps is a gap.
    final gap = m.fiveMinute ? const Duration(minutes: 8) : const Duration(minutes: 95);
    final reboots = [for (final s in m.samples) if (s.rebooted) (s.at, Theme.of(context).colorScheme.error)];
    Widget chart(String id, String title, String unit, List<ChartSeries> series, List<String> Function(ObserverSample) cells, {double? ref, String? refLabel}) {
      final pts = series.expand((s) => s.points).toList();
      final last = series.first.points.isEmpty ? null : series.first.points.reduce((a, b) => b.$1.isAfter(a.$1) ? b : a);
      return ChartFrame(
        id: id,
        title: title,
        summary: last == null ? 'No readings.' : 'Latest ${last.$2.toStringAsFixed(1)} $unit at ${_time(last.$1)}; ${pts.length} readings.',
        table: ChartTable(
            head: ['Time', if (series.length > 1) for (final s in series) '${s.name}, $unit' else '$title, $unit'],
            rows: [for (final s in m.samples.reversed.take(96)) [_time(s.at), ...cells(s)]]),
        // The dashed line is named in the caption under the chart, never on top of the data line.
        caption: '${ref == null || refLabel == null ? '' : 'Dashed line: $refLabel (${trimNumber(ref, 1)} $unit). '}'
            'One reading every ${m.fiveMinute ? '5 minutes' : 'hour'}, times in ${zoneLabel()}. Gaps are missing readings; red ticks are restarts.',
        chart: TimeLineChart(series: series, yLabel: unit, xFormat: _time, breakGap: gap, floorMarks: reboots, refLine: ref, legend: series.length > 1),
      );
    }

    // 0 dBm is "no reading": left out, so it is a gap and the axis fits the real values.
    final nf = [for (final s in m.samples) if (s.noiseReading != null) (s.at, s.noiseReading!)];
    final tx = [for (final s in m.samples) if (s.airtimeTxPct != null) (s.at, s.airtimeTxPct!)];
    final rx = [for (final s in m.samples) if (s.airtimeRxPct != null) (s.at, s.airtimeRxPct!)];
    final pk = [for (final s in m.samples) if (s.packetsRx != null) (s.at, s.packetsRx!.toDouble())];
    final bt = [for (final s in m.samples) if (s.batteryMv != null) (s.at, s.batteryMv! / 1000)];
    String v(double? x, [int dp = 1]) => x == null ? '—' : x.toStringAsFixed(dp);
    if (nf.isEmpty && tx.isEmpty && rx.isEmpty && pk.isEmpty && bt.isEmpty) return const [];
    return [
      NodeSection(id: 'observer-metrics', title: 'Last 24 hours', children: [
        if (nf.isNotEmpty)
          chart('obs-noise', 'Noise floor', 'dBm', [ChartSeries(name: 'Noise floor', points: nf, color: pal[0])], (s) => [v(s.noiseReading, 0)],
              ref: -100, refLabel: 'interference above this'),
        if (tx.isNotEmpty || rx.isNotEmpty)
          chart(
              'obs-airtime',
              'Airtime',
              '%',
              [
                if (tx.isNotEmpty) ChartSeries(name: 'Sending', points: tx, color: pal[1]),
                if (rx.isNotEmpty) ChartSeries(name: 'Receiving', points: rx, color: pal[0]),
              ],
              (s) => [if (tx.isNotEmpty) v(s.airtimeTxPct), if (rx.isNotEmpty) v(s.airtimeRxPct)],
              ref: m.dutyCycleWarnPct,
              refLabel: 'duty limit'),
        if (pk.isNotEmpty) chart('obs-packets', 'Packets received', 'packets', [ChartSeries(name: 'Packets', points: pk, color: pal[2])], (s) => [v(s.packetsRx?.toDouble(), 0)]),
        if (bt.isNotEmpty) chart('obs-battery', 'Battery', 'V', [ChartSeries(name: 'Battery', points: bt, color: pal[3])], (s) => [v(s.batteryMv == null ? null : s.batteryMv! / 1000, 2)]),
      ]),
    ];
  }
}
