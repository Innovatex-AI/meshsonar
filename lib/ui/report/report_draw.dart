// Paints the drive report's shapes (lib/core/report/shapes.dart) on a canvas, for the screens and for the picture that is
// shared. The PDF writes the same shapes itself (lib/core/report/report_pdf_writer.dart).
import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide Ink;

import '../../core/colour_palette.dart';
import '../../core/report/shapes.dart';
import '../map/coverage_bands.dart';
import '../theme.dart';

/// The family of every number in the report.
const String kReportMono = 'IBMPlexMono';

/// The report's colors by name: the theme's own, and the signal colors of the person's palette.
class ReportInks {
  final Map<Ink, Color> _of;
  final bool dark;
  const ReportInks._(this._of, {required this.dark});

  factory ReportInks.of(BuildContext context) {
    final t = Theme.of(context), c = t.colorScheme;
    return ReportInks._make(
      dark: t.brightness == Brightness.dark,
      palette: MeshSonarColors.of(context).palette,
      ink: c.onSurface,
      slate: c.onSurfaceVariant,
      hair: c.outlineVariant,
      surface: c.surface,
      paper: t.scaffoldBackgroundColor,
      accent: c.primary,
    );
  }

  /// The dark theme's, for the picture that is shared: it looks the same whatever the phone is set to.
  factory ReportInks.picture(ColourPalette palette) => ReportInks._make(
        dark: true,
        palette: palette,
        ink: const Color(0xFFE3E8EE),
        slate: const Color(0xFF8D98A6),
        hair: const Color(0xFF222A35),
        surface: const Color(0xFF11161D),
        paper: const Color(0xFF0A0E13),
        accent: const Color(0xFFFF7A00),
      );

  factory ReportInks._make({
    required bool dark,
    required ColourPalette palette,
    required Color ink,
    required Color slate,
    required Color hair,
    required Color surface,
    required Color paper,
    required Color accent,
  }) {
    final bands = CoverageBandColors.of(palette, dark ? Brightness.dark : Brightness.light);
    return ReportInks._({
      Ink.ink: ink,
      Ink.slate: slate,
      Ink.hair: hair,
      Ink.muted: Color.alphaBlend(ink.withValues(alpha: 0.06), surface),
      Ink.surface: surface,
      Ink.paper: paper,
      Ink.a: accent,
      Ink.b: dark ? const Color(0xFF5AB0EE) : const Color(0xFF0B6FB8),
      Ink.s0: bands.noReplyPoint,
      for (var b = 1; b <= 6; b++) bandInk(b): bands[b],
    }, dark: dark);
  }

  Color operator [](Ink i) => _of[i]!;

  @override
  bool operator ==(Object other) => other is ReportInks && Ink.values.every((i) => other[i] == this[i]);
  @override
  int get hashCode => Object.hashAll([for (final i in Ink.values) _of[i]]);
}

/// The signal colors s0 to s6 on white paper, for the PDF.
List<int> paperSignal(ColourPalette palette) {
  final bands = CoverageBandColors.of(palette, Brightness.light);
  return [bands.noReplyPoint.toARGB32(), for (var b = 1; b <= 6; b++) bands[b].toARGB32()];
}

TextPainter _text(TextShape s, Color color, {Color? halo}) => TextPainter(
      text: TextSpan(
        text: s.s,
        style: TextStyle(
          fontFamily: s.mono ? kReportMono : null,
          fontSize: s.size,
          height: 1,
          fontWeight: s.bold ? FontWeight.w600 : (s.mono ? FontWeight.w500 : FontWeight.w400),
          color: halo == null ? color : null,
          foreground: halo == null
              ? null
              : (Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 3
                ..strokeJoin = StrokeJoin.round
                ..color = halo),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

void paintShapes(Canvas canvas, Iterable<Shape> shapes, ReportInks inks) {
  for (final s in shapes) {
    final clip = s.clip;
    if (clip != null) {
      canvas
        ..save()
        ..clipRect(Rect.fromLTWH(clip.x, clip.y, clip.w, clip.h));
    }
    Paint fill(Ink i) => Paint()..color = inks[i].withValues(alpha: s.o);
    Paint line(Ink i, double w) => Paint()
      ..color = inks[i].withValues(alpha: s.o)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeJoin = StrokeJoin.round;
    switch (s) {
      case RectShape():
        final r = RRect.fromRectAndRadius(Rect.fromLTWH(s.x, s.y, s.w < 0 ? 0 : s.w, s.h < 0 ? 0 : s.h), Radius.circular(s.r));
        if (s.fill != null) canvas.drawRRect(r, fill(s.fill!));
        if (s.stroke != null) canvas.drawRRect(r, line(s.stroke!, s.lw));
      case DotShape():
        final c = Offset(s.x, s.y);
        if (s.fill != null) canvas.drawCircle(c, s.r, fill(s.fill!));
        if (s.stroke != null) canvas.drawCircle(c, s.r, line(s.stroke!, s.lw));
      case PathShape():
        if (s.pts.length < 2) break;
        final p = Path()..moveTo(s.pts.first.$1, s.pts.first.$2);
        for (final (x, y) in s.pts.skip(1)) {
          p.lineTo(x, y);
        }
        if (s.close) p.close();
        if (s.fill != null) canvas.drawPath(p, fill(s.fill!));
        if (s.stroke != null) canvas.drawPath(s.dash == null ? p : _dashed(p, s.dash!), line(s.stroke!, s.lw));
      case TextShape():
        void draw(TextPainter t) {
          final x = switch (s.anchor) { Anchor.start => s.x, Anchor.middle => s.x - t.width / 2, Anchor.end => s.x - t.width };
          t
            ..paint(canvas, Offset(x, s.y - t.computeDistanceToActualBaseline(TextBaseline.alphabetic)))
            ..dispose();
        }
        if (s.halo != null) draw(_text(s, inks[s.fill], halo: inks[s.halo!]));
        draw(_text(s, inks[s.fill]));
      case ImageShape():
        final i = s.image as ui.Image;
        canvas.drawImageRect(i, Rect.fromLTWH(0, 0, i.width.toDouble(), i.height.toDouble()), Rect.fromLTWH(s.x, s.y, s.w, s.h), Paint()..filterQuality = FilterQuality.medium);
    }
    if (clip != null) canvas.restore();
  }
}

Path _dashed(Path p, List<double> dash) {
  final out = Path();
  for (final m in p.computeMetrics()) {
    for (var d = 0.0, i = 0; d < m.length; d += dash[i % dash.length], i++) {
      if (i.isEven) out.addPath(m.extractPath(d, d + dash[i % dash.length]), Offset.zero);
    }
  }
  return out;
}

/// The drawing as an image file, [scale] pixels to a unit.
Future<ui.Image> drawingImage(Drawing d, ReportInks inks, {double scale = 2}) async {
  final rec = ui.PictureRecorder();
  paintShapes(Canvas(rec)..scale(scale), d.shapes, inks);
  final pic = rec.endRecording();
  try {
    return await pic.toImage((d.w * scale).round(), (d.h * scale).round());
  } finally {
    pic.dispose();
  }
}

class ShapePainter extends CustomPainter {
  final Drawing d;
  final ReportInks inks;
  const ShapePainter(this.d, this.inks);
  @override
  void paint(Canvas canvas, Size size) => paintShapes(canvas, d.shapes, inks);
  @override
  bool shouldRepaint(ShapePainter old) => old.d != d || old.inks != inks;
}

/// A chart as wide as its place. [draw] gets the width; [label] says what it shows for a screen reader.
class Chart extends StatelessWidget {
  final String label;
  final Drawing Function(double w) draw;
  const Chart({super.key, required this.label, required this.draw});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final d = draw(box.maxWidth);
        return Semantics(
          label: label,
          image: true,
          child: CustomPaint(size: Size(box.maxWidth, d.h), painter: ShapePainter(d, ReportInks.of(context))),
        );
      });
}
