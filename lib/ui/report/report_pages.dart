// The pages behind the drive report: one repeater, the ping types, the routes, and one flood.
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Ink;

import '../../core/report/report_charts.dart';
import '../../core/report/report_model.dart';
import '../../core/report/report_scenes.dart';
import '../../core/report/report_words.dart';
import '../map/coverage_map.dart' show CoverageMap;
import '../theme.dart';
import 'drive_share.dart' show shareRepeaterReport;
import 'report_draw.dart';
import 'report_maps.dart';
import 'report_parts.dart';
import 'report_view.dart';

Future<void> openReportPage(BuildContext context, Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

double reportMapHeight(BuildContext context) => math.min(420, math.max(280, MediaQuery.sizeOf(context).width * 0.86));

/// The repeaters with a page, in the report's order.
List<ReportRepeater> repeatersWithPage(ReportModel m) => [for (final r in m.repeaters) if (r.known && (r.readings.isNotEmpty || r.named)) r];

/// "4 of 23" with a step back and forth.
class _Steps extends StatelessWidget {
  final int i, n;
  final String what;
  final ValueChanged<int> onGo;
  const _Steps({required this.i, required this.n, required this.what, required this.onGo});
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(key: const Key('report-previous'), tooltip: 'Previous $what', onPressed: i > 0 ? () => onGo(i - 1) : null, icon: const Icon(Icons.chevron_left), visualDensity: VisualDensity.compact),
        Text('${i + 1} of $n', style: reportLead(context)),
        IconButton(key: const Key('report-next'), tooltip: 'Next $what', onPressed: i < n - 1 ? () => onGo(i + 1) : null, icon: const Icon(Icons.chevron_right), visualDensity: VisualDensity.compact),
      ]);
}

// ---------------------------------------------------------------- one repeater

class RepeaterReportPage extends StatefulWidget {
  final ReportView v;
  final String id;
  const RepeaterReportPage({super.key, required this.v, required this.id});
  @override
  State<RepeaterReportPage> createState() => _RepeaterReportPageState();
}

class _RepeaterReportPageState extends State<RepeaterReportPage> {
  late final List<ReportRepeater> _list = repeatersWithPage(widget.v.m);
  late int _i = math.max(0, _list.indexWhere((r) => r.id == widget.id));
  Heard _heard = Heard.all;

  @override
  Widget build(BuildContext context) {
    final v = widget.v, m = v.m, f = v.f, r = _list[_i];
    final both = r.readings.any((x) => x.kind == ReadingKind.overheard) && r.readings.any((x) => x.kind != ReadingKind.overheard);
    final scene = repeaterScene(m, r, big: true, hexes: _heard == Heard.all ? null : hexesOf(_heard.of(r), CoverageMap.hexEngine, m.sf));
    final signal = r.readings.any((x) => x.snr != null || x.itHeardYou != null);
    return ReportPage(
      key: const Key('report-repeater'),
      title: 'Repeater',
      trailing: [
        if (_list.length > 1)
          _Steps(
            i: _i,
            n: _list.length,
            what: 'repeater',
            onGo: (i) => setState(() {
              _i = i;
              _heard = Heard.all;
            }),
          ),
        TextButton(key: const Key('report-repeater-share'), onPressed: () => shareRepeaterReport(context, v, r), child: const Text('Share')),
      ],
      children: [
        Text(r.label, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
        Text('On your drive of ${f.date(m.start)}', style: reportLead(context)),
        ReportTiles(repeaterTiles(r, f)),
        ReportCards(children: [
          if (r.hexes.isNotEmpty)
            ReportCard(
              wide: true,
              title: 'Where you heard it',
              lead: mapText(r),
              aside: both ? ReportSegments(label: 'What to show', value: _heard, options: [for (final h in Heard.values) (h, h.label)], onChanged: (h) => setState(() => _heard = h)) : null,
              children: [
                SceneMap(scene: scene, height: reportMapHeight(context), label: 'Map of the ${plural(r.hexes.length, 'hexagon')} where you heard ${r.label}'),
                ReportKey(signalKey()),
                if (r.hiddenReadings > 0) ReportNote(hiddenText(r)),
              ],
            ),
          if (r.hexes.isNotEmpty) ReportCard(title: 'Hexagons by signal', children: [Chart(label: 'Hexagons in each signal group', draw: (w) => bars(w, hexesBySignal(r)))]),
          if (r.stats.bothWays.isNotEmpty)
            ReportCard(title: 'Both ways', lead: bothWaysText, children: [
              Chart(label: 'You heard it at ${snrText(r.stats.youHeardIt)} dB, it heard you at ${snrText(r.stats.itHeardYou)} dB', draw: (w) => bars(w, bothWaysBars(r), max: 30)),
            ]),
          if (signal)
            ReportCard(title: 'Signal along the drive', lead: 'SNR in dB.', children: [
              ReportKey(readingKey(r)),
              Chart(label: 'SNR of each reading over the drive', draw: (w) => repeaterOverTime(w, 170, r, m, f)),
            ]),
          if (r.position != null && r.readings.any((x) => x.snr != null))
            ReportCard(title: 'Signal by distance', lead: 'SNR in dB.', children: [Chart(label: 'SNR of each reading by distance from the repeater', draw: (w) => repeaterByDistance(w, 200, r, f))]),
          if (r.readings.isNotEmpty)
            ReportCard(wide: true, title: 'Every time you heard it direct', children: [
              LongTable(
                key: ValueKey(r.id),
                heads: const ['Time', 'What', 'SNR', 'Heard you', 'Distance'],
                words: 2,
                first: 6,
                length: r.readings.length,
                row: (i) {
                  final x = r.readings[i];
                  return ([ReportCell(f.time(x.t)), ReportCell(whatOf(x, short: true)), ReportCell(snrText(x.snr), dot: x.snr == null ? null : snrInk(x.snr, m.sf)), ReportCell(snrText(x.itHeardYou)), ReportCell(f.dist(x.distM))], null);
                },
              ),
            ]),
          if (r.readings.isEmpty) const ReportNote('Every reply came through another repeater, so there is no direct signal to show.'),
        ]),
      ],
    );
  }
}

// ---------------------------------------------------------------- ping types

/// The ping types side by side. [short]: the figures of the main report's card.
class TypesTable extends StatelessWidget {
  final ReportModel m;
  final ReportFmt f;
  final bool short;
  const TypesTable(this.m, this.f, {super.key, this.short = false});
  @override
  Widget build(BuildContext context) {
    final types = [for (final t in m.types) if (t.used) t];
    return ReportTable(
      quiet: true,
      heads: ['', for (final t in types) typeHead(t)],
      rows: [
        for (final r in typeRows(types, f))
          if (r.short || !short) ([ReportCell(r.label), for (final c in r.cells) ReportCell(c.text, dim: c.dim)], null),
      ],
    );
  }
}

class TypesReportPage extends StatelessWidget {
  final ReportView v;
  const TypesReportPage(this.v, {super.key});
  @override
  Widget build(BuildContext context) {
    final m = v.m, heard = m.types.any((t) => t.readings > 0);
    return ReportPage(key: const Key('report-types'), title: 'Ping types', children: [
      ReportCards(children: [
        ReportCard(title: 'Side by side', lead: typesText, children: [TypesTable(m, v.f)]),
        if (heard)
          ReportCard(title: 'Signal of each', lead: 'Share of readings in each band.', children: [
            Chart(label: 'Share of readings in each signal group, by ping type', draw: (w) => signalOfTypesTall(w, [for (final t in m.types) if (t.readings > 0) t])),
            ReportKey(signalKey()),
          ]),
        if (heard && m.hexagonsDriven > 0)
          ReportCard(title: 'Hexagons with signal', lead: 'You drove through ${plural(m.hexagonsDriven, 'hexagon')}.', children: [
            Chart(label: 'Hexagons with signal, by ping type', draw: (w) => bars(w, hexagonRows(m), max: m.hexagonsDriven.toDouble())),
          ]),
      ]),
      if (m.types.any((t) => t.kind == ReadingKind.overheard && t.readings > 0)) const ReportNote(overheardText),
      if (m.checksIncomplete) const ReportNote(incompleteText),
    ]);
  }
}

// ---------------------------------------------------------------- routes

class RoutesReportPage extends StatelessWidget {
  final ReportView v;
  const RoutesReportPage(this.v, {super.key});
  @override
  Widget build(BuildContext context) {
    final m = v.m, f = v.f, r = m.routes!;
    void open(String id) => openReportPage(context, FloodReportPage(v: v, id: id));
    Widget tally(String title, String lead, String label, Tally t) => ReportCard(title: title, lead: lead, children: [Chart(label: label, draw: (w) => bars(w, tallyRows(t, 6), label: w * 0.56))]);
    // the flood with the most to see
    final best = r.floods.reduce((a, b) => b.routes.length > a.routes.length ? b : a);
    return ReportPage(key: const Key('report-routes'), title: 'Routes', children: [
      ReportCards(children: [
        ReportCard(wide: true, title: 'Where your floods went', lead: '${routesText(r)} Tap one to see its routes.', children: [
          SceneMap(scene: reachScene(m, r), height: reportMapHeight(context), label: 'Map of ${plural(r.floods.length, 'flood')} by how far they got', onTap: (id) => id == null ? null : open(id)),
          const ReportKey(reachKey),
          Chart(label: 'Floods by how far they got', draw: (w) => bars(w, reachRows(r))),
          ReportFacts(routeFacts(r, f)),
          ReportLink('Every flood and its routes', key: const Key('report-floods'), onTap: () => open(best.id)),
        ]),
        if (r.first.isNotEmpty) tally('First repeater to pass it on', 'Floods, by the first repeater on a route.', 'Floods by first repeater', r.first),
        if (r.carried.isNotEmpty) tally('Passed on the most', 'Floods each repeater was part of.', 'Floods each repeater was part of', r.carried),
        if (r.received.isNotEmpty) tally('Received by', 'Fixed observers, floods.', 'Floods each observer received', r.received),
        if (r.lengths.isNotEmpty) ReportCard(title: 'Route length', lead: 'Routes, by repeaters in a row.', children: [Chart(label: 'Routes by number of repeaters', draw: (w) => bars(w, lengthRows(r)))]),
        if (r.links.isNotEmpty)
          ReportCard(title: 'Most used links', lead: 'One repeater passing to the next.', children: [
            ReportTable(heads: const ['From and to', 'Floods'], rows: [for (final l in r.links.take(6)) ([ReportCell('${l.from} › ${l.to}'), ReportCell(intText(l.n))], null)]),
          ]),
      ]),
    ]);
  }
}

class FloodReportPage extends StatefulWidget {
  final ReportView v;
  final String id;
  const FloodReportPage({super.key, required this.v, required this.id});
  @override
  State<FloodReportPage> createState() => _FloodReportPageState();
}

class _FloodReportPageState extends State<FloodReportPage> {
  RouteFigures get _r => widget.v.m.routes!;
  late int _i = math.max(0, _r.floods.indexWhere((x) => x.id == widget.id));
  late int _pick = bestRoute(_r.floods[_i]), _first = _pick;
  bool _all = false;

  void _go(int i) => setState(() {
        _i = i;
        _first = _pick = bestRoute(_r.floods[i]);
        _all = false;
      });

  @override
  Widget build(BuildContext context) {
    final f = widget.v.f, x = _r.floods[_i], c = Theme.of(context).colorScheme, scene = floodScene(x, _pick);
    final order = [if (x.routes.isNotEmpty) _first, for (var j = x.routes.length - 1; j >= 0; j--) if (j != _first) j];
    final shown = _all ? order : order.take(5);
    return ReportPage(
      key: const Key('report-flood'),
      title: 'Flood at ${f.time(x.t)}',
      trailing: [if (_r.floods.length > 1) _Steps(i: _i, n: _r.floods.length, what: 'flood', onGo: _go)],
      children: [
        ReportTiles([
          (label: 'Your phone', value: x.answered ? 'Reply' : 'No reply', unit: '', lines: [x.answered ? 'It came back to you' : 'Nothing came back']),
          (label: 'Observers', value: intText(x.observers.length), unit: _r.observers.isEmpty ? '' : 'of ${_r.observers.length}', lines: [x.observers.isEmpty ? 'None received it' : 'received it']),
          (label: 'Routes', value: intText(x.routes.length), unit: '', lines: [if (x.maxHops > 0) 'Up to ${plural(x.maxHops, 'repeater')} in a row']),
          (label: 'Farthest', value: f.far(x.farthest?.m), unit: x.farthest == null ? '' : f.unit, lines: [if (x.farthest != null) ...[x.farthest!.name, 'passed it on']]),
        ]),
        if (x.routes.isEmpty)
          ReportNote(floodText(x))
        else
          ReportCards(children: [
            ReportCard(
              title: 'Route ${_pick + 1}',
              lead: x.routes.length > 1 ? 'Gray lines are its other routes. Tap one below to see it alone.' : null,
              children: [
                if (scene.bounds != null)
                  SceneMap(scene: scene, height: reportMapHeight(context), label: 'Map of route ${_pick + 1} of this flood')
                else
                  const ReportNote('None of its repeaters has a known position.'),
              ],
            ),
            ReportCard(title: 'Its routes', children: [
              for (final j in shown)
                Semantics(
                  button: true,
                  selected: j == _pick,
                  child: InkWell(
                    key: ValueKey('report-route-$j'),
                    onTap: () => setState(() => _pick = j),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: Gap.s),
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.outlineVariant))),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Container(
                          constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(shape: BoxShape.circle, color: j == _pick ? c.primary : null, border: Border.all(color: j == _pick ? c.primary : c.onSurfaceVariant)),
                          child: Text('${j + 1}', textScaler: TextScaler.noScaling, style: TextStyle(fontSize: 12, color: j == _pick ? c.onPrimary : c.onSurface)),
                        ),
                        const SizedBox(width: Gap.s),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(x.routes[j].hops.map((h) => h.label).join(' › '), style: reportLead(context).copyWith(color: c.onSurface)),
                            Text('${plural(x.routes[j].ids.length, 'repeater')}${x.routes[j].by.isEmpty ? '' : ', received by ${_and(x.routes[j].by)}'}', style: reportLead(context)),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                ),
              if (order.length > shown.length) ReportLink('Show all ${order.length}', onTap: () => setState(() => _all = true)),
            ]),
          ]),
      ],
    );
  }
}

String _and(List<String> v) => v.length < 2 ? v.join() : '${v.take(v.length - 1).join(', ')} and ${v.last}';
