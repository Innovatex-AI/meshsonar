// Writes the report's pages as a PDF: sharp lines, real text that can be searched and copied, and the map stills as
// JPEGs. The pages come from report_pdf_pages.dart. No Flutter imports.
import 'dart:typed_data';

import 'package:pdf/pdf.dart';

import 'report_pdf_pages.dart';
import 'shapes.dart';

/// A map still ready for the file.
class PdfPicture {
  final Uint8List jpeg;
  const PdfPicture(this.jpeg);
}

const double _pt = 0.75;

/// The colors on white paper, the light theme's. [signal]: s0 to s6, 0xAARRGGBB.
Map<Ink, int> paperInks(List<int> signal) => {
      Ink.ink: 0xFF0E141B,
      Ink.slate: 0xFF5B636D,
      Ink.hair: 0xFFD9DEE5,
      Ink.muted: 0xFFEAEEF3,
      Ink.surface: 0xFFFFFFFF,
      Ink.paper: 0xFFFFFFFF,
      Ink.a: 0xFFE06A00,
      Ink.b: 0xFF0B6FB8,
      for (var i = 0; i <= 6; i++) bandInk(i): signal[i],
    };

class ReportPdfWriter implements PdfText {
  final PdfDocument _doc = PdfDocument();
  late final Map<PdfFace, PdfTtfFont> _fonts;
  ReportPdfWriter({required ByteData sans, required ByteData bold, required ByteData mono}) {
    _fonts = {PdfFace.sans: PdfTtfFont(_doc, sans), PdfFace.bold: PdfTtfFont(_doc, bold), PdfFace.mono: PdfTtfFont(_doc, mono)};
  }

  @override
  String printable(String s) {
    final glyphs = _fonts[PdfFace.sans]!.font.charToGlyphIndexMap;
    final out = String.fromCharCodes([for (final r in s.runes) if (glyphs.containsKey(r)) r]).replaceAll(RegExp(r'\s+'), ' ').trim();
    return out.isNotEmpty || s.trim().isEmpty ? out : '?';
  }

  @override
  double width(String s, double size, [PdfFace face = PdfFace.sans]) => _printableWidth(printable(s), size, face);
  double _printableWidth(String s, double size, PdfFace face) => s.isEmpty ? 0 : _fonts[face]!.stringMetrics(s).advanceWidth * size;

  Future<Uint8List> write(List<Drawing> pages, {required Map<Ink, int> inks, required String title}) async {
    PdfInfo(_doc, title: printable(title), creator: 'MeshSonar', producer: 'MeshSonar');
    final images = <PdfPicture, PdfImage>{};
    for (final p in pages) {
      final page = PdfPage(_doc, pageFormat: PdfPageFormat(p.w * _pt, p.h * _pt)), g = page.getGraphics();
      for (final s in p.shapes) {
        g.saveContext();
        _draw(g, s, p.h, inks, images);
        g.restoreContext();
      }
    }
    return _doc.save();
  }

  void _draw(PdfGraphics g, Shape s, double pageH, Map<Ink, int> inks, Map<PdfPicture, PdfImage> images) {
    double y(double v) => (pageH - v) * _pt;
    final clip = s.clip;
    if (clip != null) {
      g
        ..drawRect(clip.x * _pt, y(clip.y + clip.h), clip.w * _pt, clip.h * _pt)
        ..clipPath();
    }
    if (s.o < 1) g.setGraphicState(PdfGraphicState(opacity: s.o));
    void paint(Ink? fill, Ink? stroke, double lw, {bool close = false}) {
      if (fill != null) g.setFillColor(PdfColor.fromInt(inks[fill]!));
      if (stroke != null) {
        g
          ..setStrokeColor(PdfColor.fromInt(inks[stroke]!))
          ..setLineWidth(lw * _pt);
      }
      if (fill != null && stroke != null) {
        g.fillAndStrokePath(close: close);
      } else if (fill != null) {
        g.fillPath();
      } else {
        g.strokePath(close: close);
      }
    }

    switch (s) {
      case RectShape():
        if (s.w <= 0 || s.h <= 0) return;
        g.drawRect(s.x * _pt, y(s.y + s.h), s.w * _pt, s.h * _pt);
        paint(s.fill, s.stroke, s.lw);
      case DotShape():
        g.drawEllipse(s.x * _pt, y(s.y), s.r * _pt, s.r * _pt);
        paint(s.fill, s.stroke, s.lw);
      case PathShape():
        if (s.pts.length < 2) return;
        g.setLineJoin(PdfLineJoin.round);
        if (s.dash != null) g.setLineDashPattern([for (final d in s.dash!) d * _pt]);
        g.moveTo(s.pts.first.$1 * _pt, y(s.pts.first.$2));
        for (final (px, py) in s.pts.skip(1)) {
          g.lineTo(px * _pt, y(py));
        }
        if (s.close) g.closePath();
        paint(s.fill, s.stroke, s.lw);
      case TextShape():
        final face = s.mono ? PdfFace.mono : (s.bold ? PdfFace.bold : PdfFace.sans), text = printable(s.s);
        if (text.isEmpty) return;
        final w = _printableWidth(text, s.size, face);
        final x = switch (s.anchor) { Anchor.start => s.x, Anchor.middle => s.x - w / 2, Anchor.end => s.x - w };
        if (s.halo != null) {
          g
            ..saveContext()
            ..setStrokeColor(PdfColor.fromInt(inks[s.halo]!))
            ..setLineWidth(3 * _pt)
            ..setLineJoin(PdfLineJoin.round)
            ..drawString(_fonts[face]!, s.size * _pt, text, x * _pt, y(s.y), mode: PdfTextRenderingMode.stroke)
            ..restoreContext(); // the text mode would stay for everything after it
        }
        g
          ..setFillColor(PdfColor.fromInt(inks[s.fill]!))
          ..drawString(_fonts[face]!, s.size * _pt, text, x * _pt, y(s.y));
      case ImageShape():
        final p = s.image as PdfPicture;
        g.drawImage(images[p] ??= PdfImage.jpeg(_doc, image: p.jpeg), s.x * _pt, y(s.y + s.h), s.w * _pt, s.h * _pt);
    }
  }
}
