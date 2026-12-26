// The scanner is black in both themes: its title must be white in the light one too (it was dark on black).
import 'package:flutter/cupertino.dart';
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

  // Seen in the emulator with the camera on a white page: white words on a see-through white button.
  testWidgets('the paste button can be read over a white camera picture', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: meshSonarTheme(Brightness.dark), home: QrScanScreen(scannerBuilder: (_, _) => const ColoredBox(color: Colors.white))));
    final button = tester.widget<CupertinoButton>(find.byKey(const Key('scan-paste')));
    final seen = Color.alphaBlend(button.color!, Colors.white);
    expect(1.05 / (seen.computeLuminance() + 0.05), greaterThan(4.5));
  });
}
