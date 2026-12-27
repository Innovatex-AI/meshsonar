// The picture for a text message: the map, the headline numbers and the signal bars. The website draws the same one
// (src/components/me/drive-report/picture.ts, meshcore-insights). Pure Dart.
import 'report_charts.dart';
import 'report_model.dart';
import 'report_scenes.dart';
import 'report_words.dart';
import 'shapes.dart';

/// Draws a scene over a still of the base map, [w] by [h].
typedef StillOf = Future<Drawing> Function(Scene scene, double w, double h, {double pad, double nameSize, double marks});

const double pictureWidth = 540;

Future<Drawing> reportPicture(ReportModel m, ReportData d, ReportFmt f, String title, StillOf still) async {
  const w = pictureWidth, p = 20.0, iw = w - 2 * p;
  final out = <Shape>[
    TextShape(p, 36, cutText(title, 20, iw - 110), size: 20, bold: true, fill: Ink.ink),
    TextShape(p, 56, '${f.dateYear(m.start)}, ${f.when(m)}', size: 12.5),
    const TextShape(w - p, 36, 'Sonar', size: 15, bold: true, fill: Ink.a, anchor: Anchor.end),
    const TextShape(w - p - 43, 36, 'Mesh', size: 15, bold: true, fill: Ink.ink, anchor: Anchor.end),
  ];
  var y = 72.0;
  final scene = driveScene(m, MapMode.signal, f).scene;
  if (scene.bounds != null) {
    out.addAll([for (final s in (await still(scene, iw, 340, pad: 26, nameSize: 10.5, marks: 0.9)).shapes) s.shift(p, y)]);
    y += 352;
  }
  final tiles = reportTiles(m, d, f, Compare.none, withNewCells: false);
  const tw = iw / 3;
  for (final (i, t) in tiles.indexed) {
    final x = p + (i % 3) * tw, ty = y + (i ~/ 3) * 78;
    out
      ..add(TextShape(x, ty + 14, t.label, size: 12, bold: true, fill: Ink.ink))
      ..add(TextShape(x, ty + 42, t.value, size: 24, mono: true, fill: Ink.ink))
      ..add(TextShape(x + t.value.length * 14.5 + 6, ty + 42, t.unit, size: 12))
      ..add(TextShape(x, ty + 59, cutText(t.lines.firstOrNull ?? '', 11.5, tw - 12), size: 11.5));
  }
  y += (tiles.length / 3).ceil() * 78 + 8;
  if (m.analysis.all.sent > 0) {
    final b = bars(iw, [for (final r in pingsBySignal(m)) if (r.value > 0) r], row: 25);
    out.addAll([for (final s in b.shapes) s.shift(p, y)]);
    y += b.h + 6;
  }
  return Drawing(w, y + 14, [RectShape(0, 0, w, y + 14, fill: Ink.paper), ...out]);
}
