// PDF reports (stream 5 WP5): the bytes are a PDF, Barlow is embedded (and subset), the text a reader extracts is the
// report's (decoded from the uncompressed file through the fonts' ToUnicode maps), units are respected, characters
// Barlow lacks become "?" with a footer note, every table row is printed (pages grow), and region sections that are not
// ready say so. No network: the pdf package is pure Dart and nothing here fetches anything.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/region_report_export.dart';
import 'package:meshsonar/core/region_report_pdf.dart';
import 'package:meshsonar/core/report_pdf.dart';
import 'package:meshsonar/core/units.dart';

import 'pdf_text.dart';

ByteData _font(String n) => ByteData.sublistView(File('assets/fonts/$n').readAsBytesSync());
final fonts = ReportFonts(regular: _font('Barlow-Regular.ttf'), bold: _font('Barlow-SemiBold.ttf'));

Map<String, dynamic> regionBody() =>
    jsonDecode(File('test/fixtures/region_report_cmh.json').readAsStringSync()) as Map<String, dynamic>;

void main() {
  group('region report PDF', () {
    test('overview, repeaters, observers, RF, paths and coverage from the recorded body', () async {
      final e = RegionReportExport(regionBody());
      final bytes = await renderReportPdf(regionReportPdf(e, units: Units.metric), fonts: fonts, compress: false);
      expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
      final text = pdfText(bytes);
      for (final s in [
        'MeshSonar region report: Columbus, US (CMH)',
        'Times are UTC',
        'Overview, last 24 h',
        'INNO-ALBANY-WEST',
        'MeshThor R2',
        '62 active, 152 quiet, 123 new, 1 stale.',
        'Noise floor by hour of day (average dBm, UTC)',
        'SNR of received packets',
        'Hops per packet',
        'Top carriers',
        'Coverage by MeshSonar drives',
        'Every column is in the CSV export',
      ]) {
        expect(text, contains(s), reason: s);
      }
    });

    test('every repeater row is printed: 350 rows run over several pages', () async {
      final b = regionBody();
      final rows = (b['repeaters'] as Map)['rows'] as List;
      final first = Map<String, dynamic>.from(rows.first as Map);
      (b['repeaters'] as Map)['rows'] = [for (var i = 0; i < 350; i++) {...first, 'name': 'Rep $i'}];
      final bytes = await renderReportPdf(regionReportPdf(RegionReportExport(b), units: Units.metric), fonts: fonts, compress: false);
      final text = pdfText(bytes);
      expect(text, contains('Rep 0'));
      expect(text, contains('Rep 349'));
      expect(pdfPageCount(bytes), greaterThan(5));
    });

    test('a section the server marks partial quotes the reason; null km is a dash; imperial distance', () {
      final b = regionBody();
      (b['observers'] as Map)['status'] = {'state': 'partial', 'reason': 'One observer is offline.'};
      (b['coverage'] as Map)['km'] = 120.5;
      final doc = regionReportPdf(RegionReportExport(b), units: Units.imperial);
      expect(doc.texts, contains('Server status for this section: partial. One observer is offline.'));
      expect(doc.texts.join('\n'), contains('75 mi'));
      (b['coverage'] as Map)['km'] = null;
      final facts = regionReportPdf(RegionReportExport(b), units: Units.metric).blocks.whereType<PdfFacts>().last;
      expect(facts.rows, contains(('Distance', '—')));
    });

    test('an empty body still renders a valid PDF (every section empty, nothing invented)', () async {
      final bytes = await renderReportPdf(regionReportPdf(const RegionReportExport({}), units: Units.metric), fonts: fonts);
      expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
      final doc = regionReportPdf(const RegionReportExport({}), units: Units.metric);
      expect(doc.texts, contains('No noise floor readings.'));
      expect(doc.blocks.whereType<PdfBars>(), isEmpty);
    });
  });

  test('without fonts (Helvetica, Latin-1) non-Latin-1 text is replaced, not a crash', () async {
    final bytes = await renderReportPdf(const ReportDoc(title: 'Ünïcode → 📡', blocks: [PdfText('ok')], footer: 'f'), compress: false);
    final raw = latin1.decode(bytes);
    expect(raw, startsWith('%PDF-'));
    expect(raw, contains('(?)')); // the arrow and the emoji
  });
}
