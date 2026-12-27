// The region export sheet's PDF: real PDF bytes under the website's file name.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/ui/region/region_report_export_sheet.dart';
import 'package:meshsonar/ui/theme.dart';

import '../support/real_io.dart';

/// Real IO (font assets, file writes, the PDF itself) runs outside the fake clock; then its callbacks land.
Future<void> settleIo(WidgetTester tester, bool Function() done) => waitForRealIo(tester, done);

void main() {
  testWidgets('region export sheet: PDF bytes with the region file name', (tester) async {
    final body = File('test/fixtures/region_report_cmh.json').readAsStringSync();
    final shared = <(String, Uint8List)>[];
    await tester.pumpWidget(MaterialApp(
      theme: meshSonarTheme(Brightness.light),
      home: Scaffold(
        body: RegionReportExportSheet(
          baseUrl: 'https://cmh.meshsonar.com',
          regionSlug: 'cmh',
          client: MockClient((_) async => http.Response(body, 200)),
          now: () => DateTime.utc(2026, 10, 24, 3),
          share: (n, c) async {},
          shareBytes: (n, b) async => shared.add((n, b)),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('export-pdf')));
    await tester.pump();
    await settleIo(tester, () => shared.isNotEmpty);
    expect(shared.single.$1, 'cmh-region-report.pdf');
    expect(latin1.decode(shared.single.$2.sublist(0, 5)), '%PDF-');
  });
}
