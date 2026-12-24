// How much there is on a page: controls and words, read from top to bottom as the page opens (nothing folded is opened).
// For the "is it simple" count: call it before and after a change to a crowded page.
import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<({int controls, int words})> countPage(WidgetTester t) async {
  final said = <String>{}, taps = <String>{};
  void look(double at) {
    for (final e in find.byType(Text).hitTestable().evaluate()) {
      final w = e.widget as Text;
      final s = (w.data ?? w.textSpan?.toPlainText() ?? '').trim();
      if (s.isNotEmpty) said.add(s);
    }
    final seen = <Offset>[];
    for (final e in find
        .byWidgetPredicate((w) =>
            (w is InkResponse && w.onTap != null) || (w is GestureDetector && w.onTap != null) || (w is Switch && w.onChanged != null) || (w is Slider && w.onChanged != null) || (w is CupertinoButton && w.onPressed != null))
        .hitTestable()
        .evaluate()) {
      final b = e.renderObject! as RenderBox;
      final c = b.localToGlobal(b.size.center(Offset.zero));
      if (seen.any((o) => (o - c).distance < 6)) continue;
      seen.add(c);
      taps.add('${c.dx.round() ~/ 8},${(c.dy + at).round() ~/ 8}');
    }
  }

  look(0);
  final list = t.stateList<ScrollableState>(find.byType(Scrollable)).where((s) => s.axisDirection == AxisDirection.down && s.position.hasContentDimensions && s.position.maxScrollExtent > 0).lastOrNull;
  if (list != null) {
    final p = list.position;
    for (var n = 0; n < 60 && p.pixels < p.maxScrollExtent - 1; n++) {
      p.jumpTo((p.pixels + p.viewportDimension * 0.6).clamp(0, p.maxScrollExtent));
      await t.pump(const Duration(milliseconds: 100));
      look(p.pixels);
    }
    p.jumpTo(0);
    await t.pump(const Duration(milliseconds: 100));
  }
  return (controls: taps.length, words: said.isEmpty ? 0 : said.join(' ').split(RegExp(r'\s+')).length);
}
