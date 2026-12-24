// The connect page closes itself, not the antenna question that came up over it (build 137 walk: the question vanished or the
// page stayed open, depending on which was first).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/connect_screen.dart' show closeOwnPage;

void main() {
  Future<BuildContext> open(WidgetTester t) async {
    late BuildContext page;
    await t.pumpWidget(const MaterialApp(home: Text('home')));
    Navigator.of(t.element(find.text('home'))).push(MaterialPageRoute<void>(builder: (c) {
      page = c;
      return const Text('page');
    }));
    await t.pumpAndSettle();
    return page;
  }

  testWidgets('nothing over it: the page closes', (t) async {
    closeOwnPage(await open(t));
    await t.pumpAndSettle();
    expect(find.text('page'), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('a sheet over it: the page goes, the sheet stays', (t) async {
    final page = await open(t);
    showModalBottomSheet<void>(context: page, builder: (_) => const Text('sheet'));
    await t.pumpAndSettle();
    closeOwnPage(page);
    await t.pumpAndSettle();
    expect(find.text('sheet'), findsOneWidget);
    expect(find.text('page', skipOffstage: false), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });
}
