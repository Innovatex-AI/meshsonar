// Rows at the largest text size: a value goes under its title, so neither is cut or broken inside a word.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/design/adaptive_tiles.dart';
import 'package:meshsonar/ui/radio/inset_list.dart';

void main() {
  Future<void> pump(WidgetTester t, double scale) => t.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: const Size(390, 844), textScaler: TextScaler.linear(scale)),
          child: Scaffold(body: InsetGroup(rows: [InsetRow(title: 'Battery type', value: 'Li-ion / LiPo', onTap: () {})])),
        ),
      ));

  testWidgets('beside the title at the usual size, under it at the largest', (t) async {
    await pump(t, 1);
    expect(t.getTopLeft(find.text('Li-ion / LiPo')).dy, lessThan(t.getBottomLeft(find.text('Battery type')).dy));
    await pump(t, 2);
    expect(t.getTopLeft(find.text('Li-ion / LiPo')).dy, greaterThanOrEqualTo(t.getBottomLeft(find.text('Battery type')).dy));
    expect(t.getTopLeft(find.text('Li-ion / LiPo')).dx, t.getTopLeft(find.text('Battery type')).dx);
  });

  testWidgets('a repeater name may break after its dots, only at the largest text', (t) async {
    Future<String> at(double scale) async {
      late String got;
      await t.pumpWidget(MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: Builder(builder: (c) {
          got = nameToWrap(c, 'OH.FRA.Knolls-2');
          return const SizedBox.shrink();
        }),
      ));
      return got;
    }

    expect(await at(1), 'OH.FRA.Knolls-2');
    expect(await at(2), 'OH.\u200BFRA.\u200BKnolls-\u200B2');
  });
}
