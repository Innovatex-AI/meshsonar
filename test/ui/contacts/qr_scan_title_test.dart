// The scanner is black in both themes: its title must be white in the light one too (it was dark on black).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/contacts/qr_scan_screen.dart';
import 'package:meshsonar/ui/theme.dart';

void main() {
  for (final b in Brightness.values) {
    testWidgets('the scanner title is white, ${b.name} theme', (tester) async {
      await tester.pumpWidget(MaterialApp(theme: meshSonarTheme(b), home: QrScanScreen(scannerBuilder: (_, _) => const SizedBox())));
      final title = tester.renderObject(find.text('Scan a QR code')) as dynamic;
      expect((title.text as TextSpan).style!.color, Colors.white);
    });
  }
}
