// Build 78 (builder A), brief C.4: Log and backlog (GET /log, refreshed every 5 s while open and in front): waiting to
// upload, sent from backlog, oldest waiting, dropped, logged, log size, a 24-hour bar chart from `hourly`, the files and
// their sizes.
//   - "Save log to phone": downloads `log/file` old + current into the app's documents and opens the share sheet.
//   - "Show on map" ([MsLogMapScreen]): GPS points from paged `log/records` on the small map. Signal probe records that
//     firmware 0.2 logged (probes were removed in firmware 0.3) read as unknown records and are not shown.
// These records stay on the phone and the radio: the app never uploads them (the radio sends what it shared itself) and
// never treats them as the app's own pings.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/msradio/msradio.dart';
import '../../platform/share.dart' show shareRadioLogFiles;
import '../charts/bar_chart.dart';
import '../charts/chart_frame.dart';
import '../design/app_surfaces.dart' show showAppToast, AppToastKind;
import '../design/tokens.dart';
import '../radio/inset_list.dart';
import '../theme.dart' show MeshSonarColors;
import '../tools/tool_kit.dart' show ToolMap, MapLine;
import 'ms_common.dart';

class MsLogScreen extends StatelessWidget {
  final MsRadioController c;
  const MsLogScreen(this.c, {super.key});

  /// Tests: where "Save log to phone" writes (default: the app's documents) and what it does with the files (default: the
  /// share sheet).
  static Future<Directory> Function()? debugDocs;
  static Future<void> Function(List<File> files)? debugShare;

  @override
  Widget build(BuildContext context) => Scaffold(
        key: const Key('ms-log-screen'),
        appBar: AppBar(title: const Text('Log and backlog')),
        body: MsLive<MsLog>(
          c: c,
          every: const Duration(seconds: 5),
          load: (api) => api.log(),
          builder: (context, live) => _LogBody(c: c, live: live),
        ),
      );
}

String _two(int n) => n.toString().padLeft(2, '0');

class _LogBody extends StatefulWidget {
  final MsRadioController c;
  final MsLiveData<MsLog> live;
  const _LogBody({required this.c, required this.live});

  @override
  State<_LogBody> createState() => _LogBodyState();
}

class _LogBodyState extends State<_LogBody> {
  String? _saving;

  List<MsLogWhich> get _which {
    final files = widget.live.data.files;
    if (files.isEmpty) return const [MsLogWhich.current];
    return [for (final w in const [MsLogWhich.old, MsLogWhich.current]) if (files.any((f) => f.which == w)) w];
  }

  Future<void> _save() async {
    final api = widget.c.api;
    if (api == null) return;
    final out = <File>[];
    try {
      final base = await (MsLogScreen.debugDocs ?? getApplicationDocumentsDirectory)();
      final dir = Directory('${base.path}${Platform.pathSeparator}MeshSonar radio logs');
      await dir.create(recursive: true);
      final now = DateTime.now();
      final stamp = '${now.year}${_two(now.month)}${_two(now.day)}-${_two(now.hour)}${_two(now.minute)}${_two(now.second)}';
      final pk = widget.c.radioKey.substring(0, 8);
      for (final w in _which) {
        final label = w == MsLogWhich.old ? 'older' : 'current';
        if (mounted) setState(() => _saving = 'Saving the $label log…');
        final bytes = await api.logFile(w, onProgress: (got, total) {
          if (!mounted || total == null || total <= 0) return;
          setState(() => _saving = 'Saving the $label log… ${(got * 100 / total).clamp(0, 100).round()} %');
        });
        final f = File('${dir.path}${Platform.pathSeparator}meshsonar-$pk-$stamp-${w == MsLogWhich.old ? 'old' : 'current'}.mslog');
        await f.writeAsBytes(bytes, flush: true);
        out.add(f);
      }
      if (!mounted) return;
      setState(() => _saving = null);
      await (MsLogScreen.debugShare ?? shareRadioLogFiles)(out);
    } on MsRadioError catch (e) {
      if (mounted) msShowError(context, e);
    } on FileSystemException {
      if (mounted) showAppToast(context, 'The log could not be saved on this phone.', kind: AppToastKind.error);
    } finally {
      if (mounted) setState(() => _saving = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.live.data;
    final l = d.log;
    final m = MeshSonarColors.of(context);
    final hourly = d.hourly;
    final n = hourly.length;
    String hourLabel(int i) => i == n - 1 ? 'now' : '-${n - 1 - i}h';
    final total = hourly.fold<int>(0, (a, b) => a + b);
    return MsBody(listKey: const Key('ms-log-list'), children: [
      if (widget.live.refreshError != null) MsBanner('Not updated: ${widget.live.refreshError}'),
      InsetGroup(header: 'Backlog', rows: [
        MsValueRow('Waiting to upload', msCount(l?.pending)),
        MsValueRow('Sent from backlog', msCount(l?.backlogSent)),
        MsValueRow('Oldest waiting', l?.backlogMaxS == null || (l?.pending ?? 0) == 0 ? '—' : msDuration(l!.backlogMaxS)),
        MsValueRow('Dropped', msCount(l?.dropped)),
      ]),
      InsetGroup(header: 'Log', rows: [
        MsValueRow('Logged', msCount(l?.logged)),
        MsValueRow('GPS points', msCount(l?.gpsPoints)),
        MsValueRow('Log size', msBytes(l?.logBytes)),
        if (d.spiffsUsed != null && d.spiffsTotal != null)
          MsValueRow('Radio storage', '${msBytes(d.spiffsUsed)} of ${msBytes(d.spiffsTotal)} used'),
      ]),
      if (n > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Layout.sectionGap - 8),
          child: ChartFrame(
            id: 'ms-log-hourly',
            title: 'Packets heard per hour, last $n hours',
            summary: '${msCount(total)} packets in the last $n hours; the busiest hour had ${msCount(hourly.reduce((a, b) => a > b ? a : b))}.',
            table: ChartTable(head: const ['Hour', 'Packets'], rows: [
              for (var i = 0; i < n; i++) [hourLabel(i), msCount(hourly[i])],
            ]),
            chart: BarChart(
              labels: [for (var i = 0; i < n; i++) hourLabel(i)],
              series: [BarSeries(name: 'Packets', values: [for (final h in hourly) h.toDouble()], color: m.snrStrong)],
              labelEvery: 6,
              yLabel: 'Packets',
            ),
          ),
        ),
      InsetGroup(header: 'Files', rows: [
        for (final f in d.files)
          MsValueRow(f.which == MsLogWhich.old ? 'Older log' : 'Current log', msBytes(f.size),
              key: Key('ms-log-file-${f.which.name}'), subtitle: f.path.isEmpty ? null : f.path),
      ]),
      if (_saving != null) MsNote(_saving!),
      MsButton('Save log to phone',
          key: const Key('ms-log-save'), icon: Icons.download_rounded, primary: true, busy: _saving != null, onPressed: _save),
      MsButton('Show on map',
          key: const Key('ms-log-map'),
          icon: Icons.map_outlined,
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MsLogMapScreen(widget.c, which: _which)))),
      const MsNote('The log stays on the radio and on this phone. This app never uploads it: what the radio shared, it sent '
          'to MeshSonar itself.'),
    ]);
  }
}

// ------------------------------------------------------------------------------------------------ map of the log
/// GPS points (a line) from the radio's log, read page by page from `log/records`.
class MsLogMapScreen extends StatefulWidget {
  final MsRadioController c;
  final List<MsLogWhich> which;

  /// Pages read per file before "Load more" (100 records a page).
  final int pagesPerStep;
  const MsLogMapScreen(this.c, {super.key, this.which = const [MsLogWhich.old, MsLogWhich.current], this.pagesPerStep = 40});

  @override
  State<MsLogMapScreen> createState() => _MsLogMapScreenState();
}

class _MsLogMapScreenState extends State<MsLogMapScreen> {
  final List<MsLogRecord> _gps = [];

  /// Where each file's pass stopped; null = done.
  final Map<MsLogWhich, int?> _next = {};
  bool _loading = false;
  MsRadioError? _error;

  @override
  void initState() {
    super.initState();
    for (final w in widget.which) {
      _next[w] = 0;
    }
    unawaited(_more());
  }

  bool get _hasMore => _next.values.any((v) => v != null);

  Future<void> _more() async {
    final api = widget.c.api;
    if (api == null || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      for (final k in _next.keys.toList()) {
        var pages = 0;
        while (_next[k] != null && pages < widget.pagesPerStep) {
          final p = await api.logRecords(which: k, kind: MsRecordKind.gps, off: _next[k]!, limit: 100);
          pages++;
          for (final r in p.records) {
            if (r.kind == MsRecordKind.gps && r.hasPosition) _gps.add(r);
          }
          _next[k] = p.hasMore ? p.next : null;
          if (!mounted) return;
          setState(() {});
        }
      }
    } on MsRadioError catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final gps = [for (final r in _gps) LatLng(r.lat!, r.lon!)];
    return Scaffold(
      key: const Key('ms-log-map-screen'),
      appBar: AppBar(title: const Text('Log on the map')),
      body: MsBody(listKey: const Key('ms-log-map-list'), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.m),
          child: ToolMap(
            key: const Key('ms-log-map'),
            height: 280,
            semanticLabel: gps.isEmpty
                ? (_loading ? 'Reading the radio\'s log…' : 'No GPS points in the log.')
                : 'Map of ${gps.length} GPS points from the radio\'s log.',
            lines: [if (gps.length > 1) MapLine(gps, t.colorScheme.primary, width: 3)],
            pins: const [],
          ),
        ),
        if (_error != null) MsBanner(msErrorText(_error!)),
        MsNote('${msCount(gps.length)} GPS points'
            '${_loading ? ', still reading the log…' : (_hasMore ? ' so far.' : '.')}'),
        if (_hasMore && !_loading)
          MsButton('Load more', key: const Key('ms-log-map-more'), icon: Icons.expand_more_rounded, onPressed: _more),
        const MsNote('These records come from the radio\'s own log and stay on this phone. They are not uploaded.'),
      ]),
    );
  }
}
