// Opens the composer's + menu (lib/ui/chat/composer.dart): the photo, position, quick messages and share items live in it.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> openPlus(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('composer-plus')));
  await tester.pumpAndSettle();
}

/// Opens the + menu and taps [item] in it.
Future<void> plusItem(WidgetTester tester, String item) async {
  await openPlus(tester);
  await tester.tap(find.byKey(Key(item)));
  await tester.pump();
}
