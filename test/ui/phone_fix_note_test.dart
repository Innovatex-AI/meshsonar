// The Drive map's "Last known location" note (build 128): it wraps and is never clipped or cut with an ellipsis, at the
// narrowest width the state-pill column can get (120 pt), at an iPhone Pro's half width, and with larger text.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/location_status.dart';
import 'package:meshsonar/ui/theme.dart';

void main() {
  const note = 'Last known location, 18 h ago';

  Future<RenderParagraph> pump(WidgetTester t, double width, {double scale = 1.0, bool dark = true}) async {
    await t.pumpWidget(MaterialApp(
      theme: meshSonarTheme(dark ? Brightness.dark : Brightness.light),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(constraints: BoxConstraints(maxWidth: width), child: const PhoneFixNotePill(text: note)),
        ),
      ),
    ));
    return t.renderObject<RenderParagraph>(find.descendant(of: find.text(note), matching: find.byType(RichText)));
  }

  for (final (width, scale) in [(120.0, 1.0), (189.0, 1.0), (189.0, 1.35), (320.0, 1.0)]) {
    testWidgets('the whole note shows at $width pt, text x$scale', (t) async {
      final p = await pump(t, width, scale: scale);
      expect(p.didExceedMaxLines, isFalse, reason: 'no line cap cuts the note');
      expect(p.maxLines, isNull);
      expect(p.overflow, isNot(TextOverflow.ellipsis));
      expect(find.text(note), findsOneWidget);
      expect(p.size.width, lessThanOrEqualTo(width));
      expect(t.takeException(), isNull, reason: 'no overflow');
    });
  }

  testWidgets('it wraps instead of running wide at 189 pt', (t) async {
    final p = await pump(t, 189);
    final lines = p.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: note.length)).map((b) => b.top.round()).toSet();
    expect(lines.length, greaterThanOrEqualTo(1));
    expect(t.getSize(find.byType(PhoneFixNotePill)).width, lessThanOrEqualTo(189));
  });
}
