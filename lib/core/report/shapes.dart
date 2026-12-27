// The drive report's charts and maps are written once as plain shapes. The screens and the picture paint them on a
// canvas (lib/ui/report/shape_painter.dart) and the PDF writes them as vector lines and text (report_pdf_writer.dart),
// so all three look the same. Colors are names; each output looks them up in its theme. The website has the same in
// src/components/me/drive-report/draw.ts (meshcore-insights). Pure Dart.

/// s0 = no reply, s1 to s5 the signal bands from Edge to Excellent, s6 = relayed only.
enum Ink { ink, slate, hair, muted, surface, paper, a, b, s0, s1, s2, s3, s4, s5, s6 }

Ink bandInk(int band) => Ink.values[Ink.s0.index + band];

enum Anchor { start, middle, end }

typedef Pt = (double, double);
typedef Box = ({double x, double y, double w, double h});

sealed class Shape {
  /// Opacity.
  final double o;

  /// Drawn only inside this box: a map's marks end at its edge.
  final Box? clip;
  const Shape({this.o = 1, this.clip});

  /// The same shape [dx], [dy] further, inside [within] when given (in the new coordinates).
  Shape shift(double dx, double dy, {Box? within});

  Box? _clip(double dx, double dy, Box? within) => within ?? (clip == null ? null : (x: clip!.x + dx, y: clip!.y + dy, w: clip!.w, h: clip!.h));
}

class RectShape extends Shape {
  final double x, y, w, h, r, lw;
  final Ink? fill, stroke;
  const RectShape(this.x, this.y, this.w, this.h, {this.r = 0, this.fill, this.stroke, this.lw = 1, super.o, super.clip});
  @override
  RectShape shift(double dx, double dy, {Box? within}) => RectShape(x + dx, y + dy, w, h, r: r, fill: fill, stroke: stroke, lw: lw, o: o, clip: _clip(dx, dy, within));
}

class PathShape extends Shape {
  final List<Pt> pts;
  final bool close;
  final Ink? fill, stroke;
  final double lw;
  final List<double>? dash;
  const PathShape(this.pts, {this.close = false, this.fill, this.stroke, this.lw = 1, this.dash, super.o, super.clip});
  @override
  PathShape shift(double dx, double dy, {Box? within}) =>
      PathShape([for (final (x, y) in pts) (x + dx, y + dy)], close: close, fill: fill, stroke: stroke, lw: lw, dash: dash, o: o, clip: _clip(dx, dy, within));
}

class DotShape extends Shape {
  final double x, y, r, lw;
  final Ink? fill, stroke;
  const DotShape(this.x, this.y, this.r, {this.fill, this.stroke, this.lw = 1, super.o, super.clip});
  @override
  DotShape shift(double dx, double dy, {Box? within}) => DotShape(x + dx, y + dy, r, fill: fill, stroke: stroke, lw: lw, o: o, clip: _clip(dx, dy, within));
}

class TextShape extends Shape {
  /// [y] is the baseline.
  final double x, y, size;
  final String s;
  final bool bold, mono;
  final Anchor anchor;
  final Ink fill;

  /// An outline in this color, for text on a map.
  final Ink? halo;
  const TextShape(this.x, this.y, this.s, {this.size = 11, this.fill = Ink.slate, this.anchor = Anchor.start, this.bold = false, this.mono = false, this.halo, super.o, super.clip});
  @override
  TextShape shift(double dx, double dy, {Box? within}) =>
      TextShape(x + dx, y + dy, s, size: size, fill: fill, anchor: anchor, bold: bold, mono: mono, halo: halo, o: o, clip: _clip(dx, dy, within));
}

/// A map backdrop. [image] is whatever the output can draw: the screens' and the PDF's own picture type.
class ImageShape extends Shape {
  final double x, y, w, h;
  final Object image;
  const ImageShape(this.x, this.y, this.w, this.h, this.image, {super.o, super.clip});
  @override
  ImageShape shift(double dx, double dy, {Box? within}) => ImageShape(x + dx, y + dy, w, h, image, o: o, clip: _clip(dx, dy, within));
}

class Drawing {
  final double w, h;
  final List<Shape> shapes;
  const Drawing(this.w, this.h, this.shapes);
  static const Drawing none = Drawing(0, 0, []);
}

PathShape lineShape(double x1, double y1, double x2, double y2, [Ink stroke = Ink.hair, double lw = 1]) => PathShape([(x1, y1), (x2, y2)], stroke: stroke, lw: lw);

final _narrow = RegExp(r"[ilj.,:;'|!/ ]"), _wide = RegExp('[MW@\u{1F3B8}-\u{1F9FF}]', unicode: true), _caps = RegExp('[A-Z0-9]');

/// About how wide a text is, for cutting names to fit and keeping map names apart. A little wide on purpose.
double textWidth(String s, double size, {bool mono = false}) {
  var w = 0.0;
  for (final r in s.runes) {
    final c = String.fromCharCode(r);
    w += mono ? 0.6 : (_narrow.hasMatch(c) ? 0.31 : (_wide.hasMatch(c) ? 0.9 : (_caps.hasMatch(c) ? 0.64 : 0.55)));
  }
  return w * size;
}

/// [s], cut with "…" when it is wider than [width].
String cutText(String s, double size, double width, [double Function(String s, double size)? measure]) {
  final m = measure ?? textWidth;
  if (m(s, size) <= width) return s;
  var out = s.runes.toList();
  while (out.length > 1 && m('${String.fromCharCodes(out)}…', size) > width) {
    out = out.sublist(0, out.length - 1);
  }
  return '${String.fromCharCodes(out).trimRight()}…';
}
