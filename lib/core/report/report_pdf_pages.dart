// The pages of the PDF, laid out from the same model, words and charts as the screens. Everything here is given a model
// made with `hidden`, so places near the start and end and in privacy zones are already gone. The website lays out the
// same pages in src/components/me/drive-report/pdf-pages.ts (meshcore-insights). Pure Dart; report_pdf_writer.dart makes
// the file.
import 'dart:math' as math;

import 'report_charts.dart';
import 'report_choices.dart';
import 'report_model.dart';
import 'report_picture.dart' show StillOf;
import 'report_scenes.dart';
import 'report_words.dart';
import 'shapes.dart';

/// A letter page. One unit is 0.75 points.
const double pageW = 816, pageH = 1056;

enum PdfFace { sans, bold, mono }

/// The PDF fonts' measurements.
abstract class PdfText {
  /// Only what the fonts can draw: emoji in a name and other scripts are left out.
  String printable(String s);
  double width(String s, double size, [PdfFace face = PdfFace.sans]);
}

class PdfInput {
  final ReportData d;
  final ReportModel m;
  final ReportFmt f;
  final ReportChoices choices;
  final String title;
  final StillOf still;
  final PdfText text;
  const PdfInput({required this.d, required this.m, required this.f, required this.choices, required this.title, required this.still, required this.text});
}

const double _x = 48, _w = pageW - 2 * _x, _top = 44, _end = pageH - 58, _gap = 36, _col = (_w - _gap) / 2;

class _Cell {
  final String text;
  final String? dim;
  final Ink? dot;
  final List<(double, Ink)>? bars;
  const _Cell(this.text, {this.dim, this.dot, this.bars});
}

typedef _Column = ({String label, double w, bool right});
_Column _c(String label, double w, {bool right = false}) => (label: label, w: w, right: right);

class _Pages {
  final PdfInput i;
  final List<List<Shape>> pages = [[]];
  double y = _top;
  _Pages(this.i);

  PdfText get t => i.text;
  void add(Shape s) => pages.last.add(s);
  void put(Drawing d, [double x = _x, double? at]) => pages.last.addAll([for (final s in d.shapes) s.shift(x, at ?? y)]);
  void next() {
    pages.add([]);
    y = _top;
  }

  /// Room for [h] more, or a new page.
  void need(double h) {
    if (y + h > _end) next();
  }

  String cut(String s, double size, double width, [PdfFace face = PdfFace.sans]) => cutText(t.printable(s), size, width, (s, z) => t.width(s, z, face));

  /// Words into lines that fit.
  List<String> wrap(String s, double size, double width) {
    final out = <String>[];
    for (final word in t.printable(s).split(' ')) {
      if (out.isNotEmpty && t.width('${out.last} $word', size) <= width) {
        out.last = '${out.last} $word';
      } else {
        out.add(word);
      }
    }
    return out;
  }

  double title(String s, [double x = _x, double? at]) {
    add(TextShape(x, (at ?? y) + 14, s, size: 14, bold: true, fill: Ink.ink));
    return 22;
  }

  double lead(String s, [double x = _x, double? at, double w = _w]) {
    final l = s.isEmpty ? const <String>[] : wrap(s, 11.5, w);
    for (final (i, line) in l.indexed) {
      add(TextShape(x, (at ?? y) + 11 + i * 16, line, size: 11.5));
    }
    return l.isEmpty ? 4 : l.length * 16 + 6;
  }

  void heading(String t, String text) {
    y += title(t);
    y += lead(text);
  }

  void table(List<_Column> cols, List<List<_Cell>> rows, {double row = 20, double size = 11}) {
    final total = cols.fold(0.0, (a, c) => a + c.w);
    void head() {
      var x = _x;
      for (final c in cols) {
        if (c.label.isNotEmpty) add(TextShape(c.right ? x + c.w - 4 : x, y + 12, c.label, size: 10.5, anchor: c.right ? Anchor.end : Anchor.start));
        x += c.w;
      }
      add(lineShape(_x, y + 18, _x + total, y + 18));
      y += 19;
    }

    need(19 + row * 2);
    head();
    for (final r in rows) {
      if (y + row > _end) {
        next();
        head();
      }
      var x = _x;
      final base = y + row / 2 + size * 0.35;
      for (final (i, c) in r.indexed) {
        final col = cols[i], right = x + col.w - 4;
        if (c.bars != null) {
          final bw = col.w - 14;
          var bx = x;
          add(RectShape(x, y + row / 2 - 4, bw, 8, fill: Ink.muted));
          for (final (v, ink) in c.bars!) {
            if (v > 0) add(RectShape(bx, y + row / 2 - 4, math.max(1, v * bw - 0.7), 8, fill: ink));
            bx += v * bw;
          }
        } else if (col.right) {
          final dim = c.dim == null ? 0.0 : t.width(c.dim!, size - 1, PdfFace.mono) + 5, w = t.width(c.text, size, PdfFace.mono) + dim;
          add(TextShape(right - dim, base, c.text, size: size, mono: true, fill: Ink.ink, anchor: Anchor.end));
          if (c.dim != null) add(TextShape(right, base, c.dim!, size: size - 1, mono: true, anchor: Anchor.end));
          if (c.dot != null) add(DotShape(right - w - 8, y + row / 2, 3.4, fill: c.dot));
        } else {
          add(TextShape(x, base, cut(c.text, size, col.w - 6), size: size, fill: Ink.ink));
        }
        x += col.w;
      }
      y += row;
      add(lineShape(_x, y, _x + total, y, Ink.hair, 0.7));
    }
    y += 8;
  }

  void tiles(List<Tile> list) {
    final w = _w / list.length;
    add(lineShape(_x, y, _x + _w, y, Ink.a, 2));
    for (final (i, q) in list.indexed) {
      final x = _x + i * w;
      add(TextShape(x, y + 22, q.label, size: 11.5, bold: true, fill: Ink.ink));
      add(TextShape(x, y + 48, q.value, size: 20, mono: true, fill: Ink.ink));
      if (q.unit.isNotEmpty) add(TextShape(x + t.width(q.value, 20, PdfFace.mono) + 5, y + 48, q.unit, size: 11));
      for (final (j, l) in q.lines.take(2).indexed) {
        add(TextShape(x, y + 65 + j * 14, cut(l, 10.5, w - 8), size: 10.5));
      }
    }
    add(lineShape(_x, y + 90, _x + _w, y + 90));
    y += 104;
  }

  double facts(List<Fact> list, double x, double at, double w, int cols) {
    final cw = (w - (cols - 1) * 28) / cols;
    for (final (i, (a, b)) in list.indexed) {
      final fx = x + (i % cols) * (cw + 28), fy = at + (i ~/ cols) * 25;
      add(TextShape(fx, fy + 16, a, size: 11.5));
      add(TextShape(fx + cw, fy + 16, cut(b, 11.5, cw - t.width(a, 11.5) - 10), size: 11.5, fill: Ink.ink, anchor: Anchor.end));
      add(lineShape(fx, fy + 24, fx + cw, fy + 24, Ink.hair, 0.7));
    }
    return (list.length / cols).ceil() * 25;
  }

  void legend(List<KeyItem> items) {
    var lx = _x, ly = y;
    for (final i in items) {
      final w = t.width(i.label, 11) + 28;
      if (lx + w > _x + _w + 14) {
        lx = _x;
        ly += 17;
      }
      add(i.ring ? DotShape(lx + 4, ly + 7, 3.6, stroke: i.ink, lw: 1.4) : DotShape(lx + 4, ly + 7, 4.2, fill: i.ink));
      add(TextShape(lx + 13, ly + 11, i.label, size: 11));
      lx += w;
    }
    y = ly + 20;
  }

  void header(String title, String sub) {
    add(TextShape(_x, y + 22, cut(title, 23, _w - 130, PdfFace.bold), size: 23, bold: true, fill: Ink.ink));
    add(TextShape(_x, y + 42, sub, size: 12));
    add(TextShape(_x + _w, y + 22, 'Sonar', size: 16, bold: true, fill: Ink.a, anchor: Anchor.end));
    add(TextShape(_x + _w - t.width('Sonar', 16, PdfFace.bold), y + 22, 'Mesh', size: 16, bold: true, fill: Ink.ink, anchor: Anchor.end));
    y += 56;
  }

  /// Cards in two columns, each put where there is more room.
  void columns(List<({String title, String lead, Drawing body})> cards) {
    var col = [y, y];
    for (final c in cards) {
      if (c.body.h == 0) continue;
      final text = c.lead.isEmpty ? 4.0 : wrap(c.lead, 11.5, _col).length * 16 + 6, h = 22 + text + c.body.h;
      if (math.min(col[0], col[1]) + h > _end) {
        next();
        col = [y, y];
      }
      final i = col[0] <= col[1] ? 0 : 1, x = _x + i * (_col + _gap), at = col[i];
      title(c.title, x, at);
      lead(c.lead, x, at + 22, _col);
      put(c.body, x, at + 22 + text);
      col[i] = at + h + 26;
    }
    y = math.max(col[0], col[1]);
  }

  List<Drawing> finish() => [
        for (final (n, shapes) in pages.indexed)
          Drawing(pageW, pageH, [
            ...shapes,
            lineShape(_x, pageH - 44, _x + _w, pageH - 44),
            TextShape(_x, pageH - 28, 'MeshSonar drive report, ${i.f.dateYear(i.m.start)}', size: 10.5),
            TextShape(_x + _w, pageH - 28, '${n + 1} of ${pages.length}', size: 10.5, anchor: Anchor.end),
          ]),
      ];
}

String _seconds(int? ms) => ms == null || ms == 0 ? none : '${(ms / 1000).toStringAsFixed(1)} s';

/// One repeater on one page: its last table has as many rows as there is room for.
Future<void> _repeaterPage(_Pages p, ReportRepeater r) async {
  final m = p.i.m, f = p.i.f;
  p.header(r.label, 'On the drive of ${f.dateYear(m.start)}, ${f.when(m)}');
  p.tiles(repeaterTiles(r, f));
  if (r.hexes.isNotEmpty) {
    p.y += p.lead([mapText(r), if (r.hiddenReadings > 0) hiddenText(r)].join(' '));
    p.put(await p.i.still(repeaterScene(m, r, big: true), _w, 250, pad: 34));
    p.y += 258;
    p.legend(signalKey());
  }
  if (r.readings.isEmpty) return;
  p.columns([
    (title: 'Signal along the drive', lead: 'SNR in dB.', body: repeaterOverTime(_col, 140, r, m, f)),
    (title: 'Signal by distance', lead: 'SNR in dB.', body: repeaterByDistance(_col, 140, r, f)),
  ]);
  p.y -= 14;
  p.legend(readingKey(r));
  p.y += 6;
  p.y += p.title('Every time it was heard direct');
  final n = math.min(math.max(3, ((_end - p.y - 19 - 22) / 20).floor()), r.readings.length);
  p.table([_c('Time', 84), _c('What', 120), _c('SNR', 90, right: true), _c('RSSI', 90, right: true), _c('It heard you', 112, right: true), _c('Reply time', 112, right: true), _c('Distance', 112, right: true)], [
    for (final x in r.readings.take(n))
      [_Cell(f.time(x.t)), _Cell(whatOf(x)), _Cell(snrText(x.snr), dot: snrInk(x.snr, m.sf)), _Cell(dbmText(x.rssi)), _Cell(snrText(x.itHeardYou)), _Cell(_seconds(x.delayMs)), _Cell(f.dist(x.distM))],
  ]);
  if (r.readings.length > n) p.y += p.lead('First $n of ${r.readings.length}. The spreadsheet has them all.');
}

Future<List<Drawing>> oneRepeaterPdf(ReportRepeater r, PdfInput i) async {
  final p = _Pages(i);
  await _repeaterPage(p, r);
  return p.finish();
}

Future<List<Drawing>> reportPdf(PdfInput i) async {
  final m = i.m, f = i.f, d = i.d, choices = i.choices, a = m.analysis, p = _Pages(i);
  bool on(ReportSection s) => choices.shows(s);
  p.header(i.title, '${f.day(m.start)}, ${f.dateYear(m.start).split(', ').last}, ${f.when(m)}');
  p.tiles(reportTiles(m, d, f, choices.compare));
  if (m.checksIncomplete) p.y += p.lead(incompleteText) + 4;
  final scene = driveScene(m, MapMode.signal, f).scene;
  if (on(ReportSection.map) && scene.bounds != null) {
    p.put(await i.still(scene, _w, 330, pad: 24, nameSize: 10, marks: 0.75));
    p.y += 338;
    p.legend(signalKey(all: true));
    p.y += 8;
  }
  if (on(ReportSection.along) && m.sent.where((s) => !s.hidden).length > 1) {
    final c = alongTheDrive(_w, m, f, k: 0.72).d;
    p.need(c.h + 60);
    p.y += p.title('Along the drive');
    p.put(c, _x, p.y - 6);
    p.y += c.h + 2;
    p.y += p.lead(alongText(m, f));
  }
  Drawing b(List<BarRow> rows, {double? max}) => bars(_col, rows, size: 11.5, row: 23, max: max);
  final cards = a.all.sent == 0
      ? const <({String title, String lead, Drawing body})>[]
      : [
          if (on(ReportSection.signal)) ...[
            (title: 'Every ping by signal', lead: '', body: b(pingsBySignal(m))),
            (title: 'All replies by SNR', lead: 'Every repeater reply received, dB.', body: repliesBySnr(_col, 160, m)),
          ],
          if (on(ReportSection.both)) (title: 'Both ways', lead: '$bothWaysText Orange: you heard it. Blue: it heard you.', body: bothWays(_col, m, 14, size: 11, row: 21)),
          if (on(ReportSection.distance)) ...[
            (title: 'Signal by distance', lead: 'Each dot is one reply. Lines are medians.', body: signalByDistance(_col, 280, m, f)),
            (title: 'Replies by speed', lead: '', body: b(repliesBySpeed(m, f), max: 100)),
            (title: 'Time to reply', lead: replyTimeText(m), body: a.medianReplyMs == null ? Drawing.none : b(timeToReply(m))),
          ],
          if (on(ReportSection.types) && m.anyFlood && m.anyCheck && !m.checksIncomplete) (title: 'Replies by ping type', lead: '', body: b(repliesByType(m), max: 100)),
        ];
  if (cards.isNotEmpty) {
    p.next();
    p.columns(cards);
  }
  if (on(ReportSection.list) && m.named.isNotEmpty) {
    p.next();
    p.heading('Repeaters', repeatersText(m));
    final top = m.named.fold(1, (n, r) => math.max(n, r.replies + r.overheard));
    p.table([
      _c('Repeater', 176), _c('', 78), _c('Replies', 50, right: true), _c('Reply SNR', 66, right: true), _c('Best', 52, right: true), _c('RSSI', 48, right: true), //
      _c('Overheard', 62, right: true), _c('Its SNR', 54, right: true), _c('Nearest', 66, right: true), _c('Farthest', 68, right: true),
    ], [
      for (final r in m.named)
        [
          _Cell(r.label),
          _Cell('', bars: [(r.replies / top, Ink.a), (r.overheard / top, Ink.b)]),
          _Cell(intText(r.replies)),
          _Cell(snrText(r.stats.medianReplySnr), dot: r.stats.medianReplySnr == null ? null : snrInk(r.stats.medianReplySnr, m.sf)),
          _Cell(snrText(r.stats.bestReplySnr)),
          _Cell(dbmText(r.stats.medianReplyRssi)),
          _Cell(intText(r.overheard)),
          _Cell(snrText(r.stats.medianOverheardSnr)),
          _Cell(f.dist(r.stats.nearestM)),
          _Cell(f.dist(r.stats.farthestM)),
        ],
    ], row: 19, size: 10.5);
  }
  final radio = driveFacts(d, m, f);
  if (on(ReportSection.facts) && radio.isNotEmpty) {
    p.need((radio.length / 2).ceil() * 25 + 42);
    p.y += 10;
    p.y += p.title('Radio, phone and weather');
    p.y += p.facts(radio, _x, p.y, _w, 2) + 12;
    if (weatherCredit(radio) case final credit?) {
      p.add(TextShape(_x, p.y + 2, credit, size: 9));
      p.y += 12;
    }
  }
  final types = [for (final t in m.types) if (t.used) t], r = m.routes;
  final showTypes = on(ReportSection.types) && types.isNotEmpty, showRoutes = on(ReportSection.routes) && r != null;
  if (showRoutes) {
    p.next();
  } else if (showTypes) {
    p.need(320);
    p.y += 10;
  }
  if (showTypes) {
    p.heading('Ping types', typesText);
    final y = p.y, cw = (_col - 118) / types.length;
    p.table([_c('', 118), for (final t in types) _c(typeHead(t), cw, right: true)], [
      for (final q in typeRows(types, f)) [_Cell(q.label), for (final c in q.cells) _Cell(c.text, dim: c.dim)],
    ], row: 21, size: 10.5);
    final left = p.y, read = [for (final t in types) if (t.readings > 0) t];
    const rx = _x + _col + _gap;
    if (read.isNotEmpty) {
      p.title('Signal of each', rx, y);
      p.put(bars(_col, signalOfTypes(read), size: 11.5, row: 26, max: 100), rx, y + 26);
    }
    if (read.any((t) => t.kind == ReadingKind.overheard)) p.lead(overheardText, rx, y + 26 + read.length * 26 + 10, _col);
    p.y = left + 14;
  }
  if (showRoutes) {
    p.need(420);
    p.heading('Routes', routesText(r));
    final y = p.y;
    const rx = _x + _col + _gap;
    p.put(await i.still(reachScene(m, r), _col, 262, pad: 18, marks: 0.75), _x, y);
    p.put(b(reachRows(r)), rx, y);
    p.facts(routeFacts(r, f), rx, y + 82, _col, 1);
    p.y = y + 278;
    p.columns([
      (title: 'First repeater to pass it on', lead: 'Floods.', body: b(tallyRows(r.first, 6))),
      if (r.links.isNotEmpty) (title: 'Most used links', lead: 'One repeater passing to the next.', body: _links(p, r.links.take(6).toList())),
    ]);
  }
  if (choices.repeaters == RepeaterPages.maps && on(ReportSection.maps) && m.mapped.isNotEmpty) {
    p.next();
    p.heading('Repeater maps', mapsText);
    p.legend(signalKey());
    const cw = (_w - 20) / 3, mh = 138.0, ch = mh + 48;
    for (final (k, q) in m.mapped.indexed) {
      final col = k % 3;
      if (col == 0) {
        if (k > 0) p.y += ch + 10;
        if (p.y + ch > _end) p.next();
      }
      final x = _x + col * (cw + 10), y = p.y, c = repeaterCard(q, f);
      p.put(await i.still(repeaterScene(m, q), cw, mh, pad: 16, marks: 0.85), x, y);
      p
        ..add(RectShape(x, y, cw, ch, stroke: Ink.hair))
        ..add(TextShape(x + 9, y + mh + 18, p.cut(q.label, 11.5, cw - 18, PdfFace.bold), size: 11.5, bold: true, fill: Ink.ink))
        ..add(DotShape(x + 13, y + mh + 32, 3.6, fill: snrInk(q.mapSnr, m.sf)))
        ..add(TextShape(x + 21, y + mh + 36, '${c.snr}, ${c.hexagons}, ${c.far}', size: 10.5));
    }
    p.y += ch + 14;
    if (m.mapless > 0) {
      p.need(24);
      p.lead('${plural(m.mapless, 'more repeater')} ${m.mapless == 1 ? 'was' : 'were'} heard only at the hidden start or end of the drive.');
    }
  }
  if (choices.repeaters == RepeaterPages.pages) {
    for (final q in m.mapped) {
      p.next();
      await _repeaterPage(p, q);
    }
  }
  if (on(ReportSection.pings) && m.sent.any((s) => !s.hidden)) {
    p.next();
    p.y += p.title('Every ping') + 4;
    p.table([_c('Time', 80), _c('Ping', 110), _c('Answer', 206), _c('SNR', 80, right: true), _c('Noise floor', 80, right: true), _c('Speed', 80, right: true), _c('Elevation', 84, right: true)], [
      for (final s in m.sent)
        if (!s.hidden)
          [
            _Cell(f.time(s.ping.ts)),
            _Cell(pingWord(s)),
            _Cell(answerWord(s)),
            _Cell(snrText(s.snr), dot: s.snr == null ? null : snrInk(s.snr, m.sf)),
            _Cell(dbmText(s.ping.noiseFloorDbm)),
            _Cell(f.speedText(s.ping.speedMps)),
            _Cell(f.heightText(m.altOf(s.ping))),
          ],
    ], row: 17, size: 10);
  }
  return p.finish();
}

Drawing _links(_Pages p, List<({String from, String to, int n})> l) => Drawing(_col, 16 + l.length * 21, [
      const TextShape(0, 10, 'From', size: 10.5),
      const TextShape(158, 10, 'To', size: 10.5),
      const TextShape(_col, 10, 'Floods', size: 10.5, anchor: Anchor.end),
      lineShape(0, 16, _col, 16),
      for (final (i, x) in l.indexed) ...[
        TextShape(0, 16 + i * 21 + 15, p.cut(x.from, 10.5, 150), size: 10.5, fill: Ink.ink),
        TextShape(158, 16 + i * 21 + 15, p.cut(x.to, 10.5, 140), size: 10.5, fill: Ink.ink),
        TextShape(_col, 16 + i * 21 + 15, intText(x.n), size: 10.5, fill: Ink.ink, anchor: Anchor.end, mono: true),
        lineShape(0, 16 + i * 21 + 21, _col, 16 + i * 21 + 21, Ink.hair, 0.7),
      ],
    ]);
