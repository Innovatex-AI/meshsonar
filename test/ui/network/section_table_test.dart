// A long table inside a section that folds: the walk of build 137 tapped Table on a repeater's page and the page broke, because
// the table read the fold's saved state as its own scroll position.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/charts/chart_frame.dart';
import 'package:meshsonar/ui/network/nodes/node_ui.dart';

void main() {
  testWidgets('opening a fold and showing its chart as a long table works', (t) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(children: [
          NodeSection(id: 'signal', title: 'Signal trend', collapsible: true, children: [
            ChartFrame(
              id: 'signal',
              title: 'Signal',
              summary: 'Best 5 dB.',
              chart: const SizedBox(height: 10),
              table: ChartTable(head: const ['Time', 'dB'], rows: [for (var i = 0; i < 60; i++) ['$i', '5']]),
            ),
          ]),
        ]),
      ),
    ));
    await t.tap(find.text('Signal trend'));
    await t.pumpAndSettle();
    await t.tap(find.text('Table'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('60 rows'), findsOneWidget);
  });
}
