import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/contacts/profile_widgets.dart';
import 'package:meshsonar/ui/plan/plan_modes.dart';

/// Larger text must not break a word into single letters (seen on the Edit spot sheet and the contact profile).
void main() {
  Widget host(double scale, Widget child) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(body: SizedBox(width: 343, child: child)),
        ),
      );

  testWidgets('PlanChoice: a bar at normal text, chips at larger text, both change the value', (tester) async {
    var v = 'a';
    Widget choice() => PlanChoice<String>(choices: const [('a', 'Planned'), ('b', 'Installed')], selected: v, onChanged: (x) => v = x);
    await tester.pumpWidget(host(1, choice()));
    expect(find.byType(SegmentedButton<String>), findsOneWidget);
    await tester.tap(find.text('Installed'));
    expect(v, 'b');
    await tester.pumpWidget(host(1.35, choice()));
    await tester.pumpAndSettle();
    expect(find.byType(ChoiceChip), findsNWidgets(2));
    await tester.tap(find.text('Planned'));
    expect(v, 'a');
    expect(tester.takeException(), isNull);
  });

  testWidgets('ProfileRow: the value goes under the label at the largest text', (tester) async {
    const row = ProfileRow(label: 'Radio', value: 'On your radio');
    await tester.pumpWidget(host(1, row));
    expect(tester.getTopLeft(find.text('On your radio')).dx, greaterThan(tester.getTopRight(find.text('Radio')).dx));
    await tester.pumpWidget(host(3.1, row));
    expect(tester.getTopLeft(find.text('On your radio')).dy, greaterThanOrEqualTo(tester.getBottomLeft(find.text('Radio')).dy));
  });
}
