// Help > What's wrong?: four questions, at most three steps each, and every linked step opens its tool.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/connect_screen.dart';
import 'package:meshsonar/ui/info/whats_wrong_screen.dart';
import 'package:meshsonar/ui/my_repeaters/my_repeaters_screen.dart';

import 'fakes.dart';

void main() {
  test('four questions, one to three short steps each, plain words', () {
    final q = WhatsWrongScreen(onOpen: (_) {}).questions;
    expect([for (final x in q) x.$3], ['My message didn\'t get through', 'Does anyone hear me?', 'My radio won\'t connect', 'My repeater went quiet']);
    for (final x in q) {
      expect(x.$4.length, inInclusiveRange(1, 3), reason: x.$3);
      expect(x.$4.where((s) => s.open != null), isNotEmpty, reason: '${x.$3} leads somewhere');
      for (final s in x.$4) {
        expect(s.text.length, lessThanOrEqualTo(100), reason: s.text);
      }
    }
  });

  testWidgets('Help > What\'s wrong?: every linked step opens its tool', (tester) async {
    useTallScreen(tester);
    await Harness().pumpApp(tester);
    final shell = ShellController.active!;

    Future<void> openQuestion(String id) async {
      shell.openMore(MoreItem.help);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('more-whats-wrong')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('whats-wrong-$id')));
      await tester.pumpAndSettle();
    }

    for (final (id, step, tab) in [
      ('message', 1, AppTab.chat),
      ('message', 2, AppTab.tools),
      ('message', 3, AppTab.tools),
      ('heard', 1, AppTab.tools),
      ('heard', 2, AppTab.more),
      ('heard', 3, AppTab.tools),
      ('repeater', 2, AppTab.tools),
    ]) {
      await openQuestion(id);
      await tester.tap(find.byKey(Key('whats-wrong-$id-$step')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(shell.tab, tab, reason: '$id $step');
      expect(find.byType(WhatsWrongScreen).hitTestable(), findsNothing, reason: '$id $step opened nothing');
      shell.select(AppTab.more);
      await tester.pump(const Duration(milliseconds: 600));
    }
    for (final (id, step, type) in [('connect', 2, ConnectScreen), ('repeater', 1, MyRepeatersScreen)]) {
      await openQuestion(id);
      await tester.tap(find.byKey(Key('whats-wrong-$id-$step')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(type), findsOneWidget, reason: '$id $step');
      Navigator.of(tester.element(find.byType(type))).pop();
      await tester.pump(const Duration(milliseconds: 600));
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 15));
  });
}
