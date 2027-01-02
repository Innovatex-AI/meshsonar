// The drive report: everything one drive recorded. Its figures and words come from lib/core/report/, the same as in the
// picture, the PDF and on the website. It opens with what this phone holds; names, weather and new map cells follow from
// the server, then the routes of the floods (lib/app/drive_report_loader.dart).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Ink;

import '../../app/app_state.dart';
import '../../app/drive_report_loader.dart';
import '../../app/messages.dart';
import '../../core/report/report_charts.dart';
import '../../core/report/report_choices.dart';
import '../../core/report/report_model.dart';
import '../../core/report/report_scenes.dart';
import '../../core/report/report_words.dart';
import '../../core/units.dart';
import '../app.dart';
import '../map/coverage_map.dart' show CoverageMap;
import '../onboarding/ui_prefs.dart' show driveLabel, uiPrefsFor;
import 'drive_share.dart' show showReportShare;
import 'report_customize.dart';
import 'report_draw.dart';
import 'report_maps.dart';
import 'report_pages.dart';
import 'report_parts.dart';
import 'report_view.dart';

/// The one way to open a drive report (the finished drive, the list of drives, a drive's page, progress, the account).
Future<void> openDriveReport(BuildContext context, String sessionId) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DriveReportScreen(sessionId: sessionId)));

/// Tests hide places on the open report too, so a picture of a real drive can be shown to others.
@visibleForTesting
List<bool> Function(ReportData d)? debugHiddenPlaces;

ReportView reportViewOf(AppState s, String id, DriveReportSource source, {required Units units, ReportChoices? choices, DrivePart? part}) {
  final d = source.data(s)!, f = ReportFmt(units), label = driveLabel(s, id, source.label);
  return ReportView(
    app: s,
    sessionId: id,
    title: label == null || label.trim().isEmpty ? 'Drive, ${f.date(d.startedAt)}' : label.trim(),
    d: d,
    m: ReportModel.build(d, h3: CoverageMap.hexEngine, units: units, hidden: debugHiddenPlaces?.call(d), from: part?.from, to: part?.to),
    f: f,
    choices: choices ?? ReportChoices.decode(uiPrefsFor(s).driveReport),
    onPhone: source.local != null,
    from: part?.from,
    to: part?.to,
  );
}

/// The whole report at once, for sharing without opening it. What the server adds is waited for, but not for long.
Future<ReportView> loadReportView(AppState s, String id) async {
  DriveReportSource? last;
  await loadDriveReport(s, id, (x) => last = x).timeout(const Duration(seconds: 20), onTimeout: () {});
  if (last == null) throw StateError('This drive could not be read.');
  return reportViewOf(s, id, last!, units: s.units);
}

class DriveReportScreen extends StatefulWidget {
  final String sessionId;
  const DriveReportScreen({super.key, required this.sessionId});
  @override
  State<DriveReportScreen> createState() => _DriveReportScreenState();
}

class _DriveReportScreenState extends State<DriveReportScreen> {
  DriveReportSource? _source;
  Object? _error;
  ReportChoices? _choices;
  DrivePart? _part;
  bool _started = false;

  /// The report as it was last worked out, and from what: it takes a moment on a long drive.
  ReportView? _view;
  Object? _key;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_load());
  }

  Future<void> _load() async {
    final s = AppScope.read(context);
    setState(() => _error = null);
    try {
      await loadDriveReport(s, widget.sessionId, (x) {
        if (mounted) setState(() => _source = x);
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _choose(ReportChoices c) {
    setState(() => _choices = c);
    unawaited(uiPrefsFor(AppScope.read(context)).setDriveReport(c.encode()));
  }

  ReportView? _viewNow(AppState s, Units units) {
    final x = _source;
    if (x == null) return null;
    final c = _choices ??= ReportChoices.decode(uiPrefsFor(s).driveReport);
    final key = (x, units, c, _part, s.lookup, driveLabel(s, widget.sessionId, x.label));
    if (key == _key) return _view;
    _key = key;
    return _view = reportViewOf(s, widget.sessionId, x, units: units, choices: c, part: _part);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context), v = _viewNow(s, AppScope.unitsOf(context));
    if (v == null) {
      return Scaffold(
        key: const Key('drive-report'),
        appBar: AppBar(title: const Text('Drive report'), centerTitle: false),
        body: Center(
          child: _error == null
              ? const CircularProgressIndicator()
              : Padding(
                  padding: const EdgeInsets.all(Gap.xl),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(_error is DriveGone ? 'This drive is not on this phone or on the server.' : friendlyError(_error!, action: 'Loading the report'), textAlign: TextAlign.center),
                    if (_error is! DriveGone) ReportLink('Try again', key: const Key('report-retry'), onTap: () => unawaited(_load())),
                  ]),
                ),
        ),
      );
    }
    final m = v.m, f = v.f, have = _sections(v);
    final whole = _part == null ? m : ReportModel.build(v.d, h3: null, units: f.units);
    return KeyedSubtree(
      key: const Key('drive-report'),
      child: ReportPage(
        title: 'Drive report',
        trailing: [
          TextButton(
            key: const Key('report-customize'),
            onPressed: whole.points.isEmpty
                ? null
                : () => showReportCustomize(
                      context,
                      choices: v.choices,
                      onChoices: _choose,
                      have: have,
                      comparable: comparable(whole, v.d).length,
                      start: whole.start,
                      end: whole.end,
                      part: _part,
                      onPart: (p) => setState(() => _part = p),
                      f: f,
                    ),
            child: const Text('Customize'),
          ),
          TextButton(key: const Key('report-export'), onPressed: () => showReportShare(context, v, onChoices: _choose), child: const Text('Share')),
        ],
        children: [
          Text(driveLabel(s, v.sessionId, _source!.label) == null ? f.day(m.start) : '${v.title}, ${f.day(m.start)}', style: reportLead(context)),
          if (m.points.isNotEmpty) Text(f.when(m), key: const Key('report-when'), style: reportLead(context)),
          if (_part != null)
            Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: Gap.s, children: [
              Text('Only ${f.time(_part!.from)} to ${f.time(_part!.to)}.', style: reportLead(context)),
              ReportLink('Show the whole drive', onTap: () => setState(() => _part = null)),
            ]),
          if (m.checksIncomplete) const ReportNote(incompleteText),
          if (m.points.isEmpty)
            Padding(padding: const EdgeInsets.symmetric(vertical: Gap.xl), child: Text('Nothing was recorded on this ${_part == null ? 'drive' : 'part of the drive'}.', key: const Key('report-empty'), style: reportLead(context)))
          else ...[
            ReportTiles(reportTiles(m, v.d, f, v.choices.compare), key: const Key('report-tiles')),
            _Overview(v: v, routes: _source!.routesState, onRoutes: () => unawaited(_load())),
          ],
        ],
      ),
    );
  }

  Set<ReportSection> _sections(ReportView v) => {
        ReportSection.map,
        ReportSection.along,
        ReportSection.signal,
        if (v.m.analysis.measuredBothWays.isNotEmpty) ReportSection.both,
        ReportSection.distance,
        ReportSection.types,
        if (v.m.anyFlood) ReportSection.routes,
        ReportSection.maps,
        ReportSection.list,
        if (driveFacts(v.d, v.m, v.f).isNotEmpty) ReportSection.facts,
        ReportSection.pings,
      };
}

class _Overview extends StatefulWidget {
  final ReportView v;
  final RoutesState routes;
  final VoidCallback onRoutes;
  const _Overview({required this.v, required this.routes, required this.onRoutes});
  @override
  State<_Overview> createState() => _OverviewState();
}

class _OverviewState extends State<_Overview> {
  MapMode _mode = MapMode.signal;

  /// The ping tapped on the map.
  String? _ping;
  bool _allMaps = false;

  @override
  Widget build(BuildContext context) {
    final v = widget.v, m = v.m, f = v.f, a = m.analysis, on = v.choices.shows, sent = a.all.sent > 0, r = m.routes;
    final facts = driveFacts(v.d, m, f), speed = repliesBySpeed(m, f), modes = [for (final x in MapMode.values) if (x.has(m)) x];
    final mode = modes.contains(_mode) ? _mode : MapMode.signal, map = driveScene(m, mode, f, selected: _ping);
    final wide = MediaQuery.sizeOf(context).width >= 780;
    final cards = _allMaps ? m.mapped : m.mapped.take(wide ? 6 : 3).toList();
    void openRepeater(String id) {
      if (repeatersWithPage(m).any((x) => x.id == id)) openReportPage(context, RepeaterReportPage(v: v, id: id));
    }

    final picked = _ping == null ? null : m.points.where((x) => x.p.id == _ping).firstOrNull;
    return ReportCards(children: [
      if (on(ReportSection.map) && map.scene.bounds != null)
        ReportCard(key: const Key('report-map'), wide: true, title: 'Map', children: [
          ReportSegments<MapMode>(label: 'Color the map by', value: mode, options: [for (final x in modes) (x, x.label)], onChanged: (x) => setState(() => _mode = x)),
          const SizedBox(height: Gap.s),
          SceneMap(
            scene: map.scene,
            height: reportMapHeight(context),
            label: 'Map of the drive: ${plural(m.sent.length, 'ping')}, colored by ${mode.label.toLowerCase()}',
            onTap: (id) => id != null && id.startsWith('r:') ? openRepeater(id.substring(2)) : setState(() => _ping = id),
          ),
          if (picked != null) Padding(padding: const EdgeInsets.only(top: Gap.s), child: _Readout(readout(m, picked, f))),
          ReportKey(mode == MapMode.signal ? signalKey(all: true) : map.key),
        ]),
      if (on(ReportSection.along) && alongTheDrive(300, m, f).at.length > 1) _Along(v: v),
      if (on(ReportSection.signal) && sent) ReportCard(title: 'Every ping by signal', children: [Chart(label: 'Pings in each signal group', draw: (w) => bars(w, pingsBySignal(m)))]),
      if (on(ReportSection.types) && m.types.any((t) => t.used))
        ReportCard(title: 'Ping types', lead: typesText, children: [
          TypesTable(m, f, short: true),
          ReportLink('All figures', key: const Key('report-open-types'), onTap: () => openReportPage(context, TypesReportPage(v))),
        ]),
      if (on(ReportSection.signal) && a.snrBins.isNotEmpty) ReportCard(title: 'All replies by SNR', lead: 'Every repeater reply received, dB.', children: [Chart(label: 'Replies in each step of SNR', draw: (w) => repliesBySnr(w, 170, m))]),
      if (on(ReportSection.both) && a.measuredBothWays.isNotEmpty)
        ReportCard(title: 'Both ways', lead: bothWaysText, children: [const ReportKey(bothWaysKey), Chart(label: 'How strong you heard each repeater and it heard you', draw: (w) => bothWays(w, m, wide ? 12 : 8))]),
      if (on(ReportSection.distance) && a.snrByDistance.isNotEmpty)
        ReportCard(title: 'Signal by distance', lead: 'Each dot is one reply. Lines are medians.', children: [Chart(label: 'SNR of each reply by distance to the repeater', draw: (w) => signalByDistance(w, 220, m, f))]),
      if (on(ReportSection.distance) && speed.isNotEmpty) ReportCard(title: 'Replies by speed', children: [Chart(label: 'Share of pings answered at each speed', draw: (w) => bars(w, speed, max: 100))]),
      if (on(ReportSection.distance) && a.medianReplyMs != null) ReportCard(title: 'Time to reply', lead: replyTimeText(m), children: [Chart(label: 'Replies by the time they took', draw: (w) => bars(w, timeToReply(m)))]),
      if (on(ReportSection.routes) && m.anyFlood && (r != null || widget.routes != RoutesState.unavailable))
        ReportCard(key: const Key('report-routes-card'), title: 'Routes', lead: r == null ? null : routesText(r), children: [
          if (r != null) ...[
            Chart(label: 'Floods by how far they got', draw: (w) => bars(w, reachRows(r))),
            ReportFacts(routeFacts(r, f).take(4).toList()),
            ReportLink('Map and every route', key: const Key('report-open-routes'), onTap: () => openReportPage(context, RoutesReportPage(v))),
          ] else if (widget.routes == RoutesState.loading)
            Text('Looking up what the observers received.', style: reportLead(context))
          else if (widget.routes == RoutesState.failed) ...[
            Text('The routes could not be loaded.', style: reportLead(context)),
            ReportLink('Try again', onTap: widget.onRoutes),
          ] else
            Text('No observer received these floods, or their packets are no longer kept.', style: reportLead(context)),
        ]),
      if (on(ReportSection.maps) && m.mapped.isNotEmpty)
        ReportCard(key: const Key('report-maps'), wide: true, title: 'Repeater maps', lead: '$cardsText Tap one for its own page.', children: [
          LayoutBuilder(builder: (context, box) {
            final n = math.max(1, (box.maxWidth / 300).floor()), w = (box.maxWidth - (n - 1) * Gap.s) / n;
            return Wrap(spacing: Gap.s, runSpacing: Gap.s, children: [for (final x in cards) SizedBox(width: w, child: _RepeaterCard(v, x, () => openRepeater(x.id)))]);
          }),
          if (cards.length < m.mapped.length) ReportLink('Show all ${m.mapped.length}', key: const Key('report-all-maps'), onTap: () => setState(() => _allMaps = true)),
        ]),
      if (on(ReportSection.list) && m.named.isNotEmpty)
        ReportCard(key: const Key('report-repeaters'), wide: true, title: 'Repeaters', lead: repeatersText(m, phone: true), children: [
          LongTable(
            heads: const ['Repeater', 'Replies', 'SNR', 'Farthest'],
            first: wide ? 12 : 8,
            length: m.named.length,
            row: (i) {
              final x = m.named[i], snr = x.stats.medianReplySnr;
              return ([ReportCell(x.label), ReportCell(intText(x.replies)), ReportCell(snrText(snr), dot: snr == null ? null : snrInk(snr, m.sf)), ReportCell(f.dist(x.stats.farthestM))], () => openRepeater(x.id));
            },
          ),
        ]),
      if (on(ReportSection.facts) && facts.isNotEmpty) ReportCard(key: const Key('report-facts'), wide: true, title: 'Radio, phone and weather', children: [
          ReportFacts(facts),
          if (weatherCredit(facts) case final credit?) ReportLink(credit, key: const Key('weather-credit'), quiet: true, onTap: () => unawaited(v.app.services.openUrl(Uri.parse('https://open-meteo.com')))),
        ]),
      if (on(ReportSection.pings) && sent)
        ReportCard(key: const Key('report-pings'), wide: true, title: 'Every ping', children: [
          LongTable(
            heads: const ['Time', 'Ping', 'Answer', 'SNR'],
            words: 3,
            first: 20,
            length: m.sent.length,
            row: (i) {
              final x = m.sent[i];
              return ([ReportCell(f.time(x.ping.ts)), ReportCell(x.isCheck ? 'Check' : 'Flood'), ReportCell(answerWord(x)), ReportCell(snrText(x.snr), dot: x.snr == null ? null : snrInk(x.snr, m.sf))], null);
            },
          ),
        ]),
    ]);
  }
}

class _RepeaterCard extends StatelessWidget {
  final ReportView v;
  final ReportRepeater r;
  final VoidCallback onOpen;
  const _RepeaterCard(this.v, this.r, this.onOpen);
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme, x = repeaterCard(r, v.f);
    return Semantics(
      button: true,
      label: '${r.label}: ${x.snr}, ${x.hexagons}, ${x.far}',
      onTap: onOpen,
      child: ExcludeSemantics(
        child: InkWell(
          key: ValueKey('report-map-${r.id}'),
          onTap: onOpen,
          child: Container(
            decoration: BoxDecoration(border: Border.all(color: c.outlineVariant), borderRadius: BorderRadius.circular(Corners.small)),
            clipBehavior: Clip.antiAlias,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SceneStill(scene: repeaterScene(v.m, r), height: 160),
              Padding(
                padding: const EdgeInsets.all(Gap.s),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(r.label, style: reportTitle(context).copyWith(fontSize: 13)),
                  const SizedBox(height: 2),
                  Wrap(spacing: Gap.m, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Row(mainAxisSize: MainAxisSize.min, children: [InkDot(snrInk(signalOf(r), v.m.sf)), const SizedBox(width: 5), Text(x.snr, style: reportLead(context).copyWith(fontSize: 12))]),
                    Text(x.hexagons, style: reportLead(context).copyWith(fontSize: 12)),
                    Text(x.far, style: reportLead(context).copyWith(fontSize: 12)),
                  ]),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// What one ping measured, in a quiet box.
class _Readout extends StatelessWidget {
  final List<String> words;
  const _Readout(this.words);
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: Gap.s),
        decoration: BoxDecoration(color: Theme.of(context).scaffoldBackgroundColor, borderRadius: BorderRadius.circular(Corners.small)),
        child: Wrap(spacing: Gap.m, runSpacing: 2, children: [
          for (final (i, x) in words.indexed)
            Text(x, style: reportLead(context).copyWith(color: i == 0 ? Theme.of(context).colorScheme.onSurface : null, fontWeight: i == 0 ? FontWeight.w600 : null)),
        ]),
      );
}

class _Along extends ReportCard {
  final ReportView v;
  const _Along({required this.v}) : super(wide: true, title: 'Along the drive', children: const []);
  @override
  Widget build(BuildContext context) => _AlongCard(v);
}

class _AlongCard extends StatefulWidget {
  final ReportView v;
  const _AlongCard(this.v);
  @override
  State<_AlongCard> createState() => _AlongCardState();
}

class _AlongCardState extends State<_AlongCard> {
  AlongAxis _axis = AlongAxis.time;
  int? _at;

  @override
  void didUpdateWidget(_AlongCard old) {
    super.didUpdateWidget(old);
    if (old.v.m.points.length != widget.v.m.points.length) _at = null;
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.v.m, f = widget.v.f;
    return ReportCard(
      key: const Key('report-along'),
      title: 'Along the drive',
      aside: ReportSegments<AlongAxis>(label: 'Along', value: _axis, options: [for (final x in AlongAxis.values) (x, x.label)], onChanged: (x) => setState(() => _axis = x)),
      children: [
        LayoutBuilder(builder: (context, box) {
          final d = alongTheDrive(box.maxWidth, m, f, axis: _axis);
          if (d.at.isEmpty) return const SizedBox.shrink();
          // before it is touched it stands on the ping with the most replies
          int best() {
            var b = 0;
            int n(int i) => m.sentById[d.at[i].p.p.id]?.repeaters ?? 0;
            for (var i = 1; i < d.at.length; i++) {
              if (n(i) > n(b)) b = i;
            }
            return b;
          }

          final k = math.min(_at ?? best(), d.at.length - 1), c = d.at[k], words = readout(m, c.p, f);
          void go(int i) => setState(() => _at = i.clamp(0, d.at.length - 1));
          void move(double x) {
            var near = 0;
            for (var i = 1; i < d.at.length; i++) {
              if ((d.at[i].x - x).abs() < (d.at[near].x - x).abs()) near = i;
            }
            go(near);
          }

          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _Readout(words),
            Semantics(
              label: 'Signal, noise floor, speed and elevation over the drive',
              value: words.join(', '),
              slider: true,
              increasedValue: readout(m, d.at[math.min(k + 1, d.at.length - 1)].p, f).join(', '),
              decreasedValue: readout(m, d.at[math.max(k - 1, 0)].p, f).join(', '),
              onIncrease: () => go(k + 1),
              onDecrease: () => go(k - 1),
              child: GestureDetector(
                key: const Key('report-along-chart'),
                behavior: HitTestBehavior.opaque,
                onTapDown: (e) => move(e.localPosition.dx),
                onHorizontalDragStart: (e) => move(e.localPosition.dx),
                onHorizontalDragUpdate: (e) => move(e.localPosition.dx),
                child: CustomPaint(
                  size: Size(box.maxWidth, d.d.h),
                  painter: ShapePainter(d.d, ReportInks.of(context)),
                  foregroundPainter: _Cursor(c.x, d.top, d.bottom, c.y, Theme.of(context).colorScheme.onSurface),
                ),
              ),
            ),
          ]);
        }),
        ReportNote(alongText(m, f)),
      ],
    );
  }
}

class _Cursor extends CustomPainter {
  final double x, top, bottom;
  final double? y;
  final Color color;
  const _Cursor(this.x, this.top, this.bottom, this.y, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    canvas.drawLine(Offset(x, top), Offset(x, bottom), p);
    if (y != null) canvas.drawCircle(Offset(x, y!), 6, p..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_Cursor old) => old.x != x || old.y != y || old.top != top || old.bottom != bottom || old.color != color;
}
