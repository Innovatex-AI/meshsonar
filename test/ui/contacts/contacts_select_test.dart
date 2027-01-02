// Build 84 multi-select in Contacts (press and hold a contact): the select bar, Favourite / Remove / Done, and that it fits
// a small phone at the largest text sizes (build 89 polish: phones first).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/contacts/contact_export.dart';
import 'package:meshsonar/ui/contacts/contacts_view.dart';

import '../../chat/contact_support.dart';
import '../../chat/support.dart';
import 'contacts_ui_support.dart';

Future<ContactsRig> pumpSelect(WidgetTester tester, {double w = 390, double h = 844, double scale = 1, Brightness b = Brightness.light}) async {
  setScreen(tester, w: w, h: h, scale: scale);
  final rig = ContactsRig();
  addTearDown(rig.dispose);
  await rig.withContacts(6);
  await tester.pumpWidget(hostApp(ContactsView(controller: rig.controller), brightness: b));
  await tester.pump();
  return rig;
}

void main() {
  String k(int n) => keyN(n).substring(0, 8);
  Finder tile(int n) => find.byKey(Key('contact-${k(n)}'));

  testWidgetsT('press and hold starts selecting; tap adds and removes; Favourite marks them; Done ends it', (tester) async {
    final rig = await pumpSelect(tester);
    expect(find.byKey(const Key('contacts-select-bar')), findsNothing);
    await tester.longPress(tile(1));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('contacts-select-bar')), findsOneWidget);
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(tile(2));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    await tester.tap(tile(2));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.byKey(const Key('contacts-select-favourite')));
    await tester.pumpAndSettle();
    expect(rig.store.contacts.get(radioA, keyN(1))?.favourite, isTrue);
    if (find.byKey(const Key('contacts-select-done')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('contacts-select-done')));
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const Key('contacts-select-bar')), findsNothing);
  });

  testWidgetsT('Delete several: gone from the list at once, from the radio after ten seconds; Undo brings all back', (tester) async {
    final rig = await pumpSelect(tester);
    Future<void> pickTwo() async {
      await tester.longPress(tile(1));
      await tester.pumpAndSettle();
      await tester.tap(tile(2));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('contacts-select-remove')));
      await tester.pumpAndSettle();
    }

    await pickTwo();
    expect(tile(1), findsNothing);
    expect(rig.port.table.length, 6);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(tile(1), findsOneWidget);
    await pickTwo();
    expect(find.text('2 contacts deleted.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(rig.port.table.length, 4);
  });

  testWidgetsT('All picks everybody in the list; Export hands over one link each', (tester) async {
    String? file;
    final was = contactsExportShare;
    contactsExportShare = (name, text) async => file = text;
    addTearDown(() => contactsExportShare = was);
    await pumpSelect(tester);
    await tester.longPress(tile(1));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('contacts-select-all')));
    await tester.pumpAndSettle();
    expect(find.text('6 selected'), findsOneWidget);
    await tester.tap(find.byKey(const Key('contacts-select-export')));
    await tester.pumpAndSettle();
    expect(RegExp('meshcore://contact/add').allMatches(file!).length, 6);
    expect(file, contains('Node 3'));
  });

  for (final size in [(w: 375.0, h: 667.0), (w: 393.0, h: 852.0)]) {
    for (final scale in [1.0, 2.0, 3.1]) {
      for (final b in Brightness.values) {
        testWidgetsT('select bar fits ${size.w.toInt()} wide at text x$scale ${b.name}; its buttons are 44 pt', (tester) async {
          await pumpSelect(tester, w: size.w, h: size.h, scale: scale, b: b);
          // At large text the header is tall: scroll to the first contact.
          final list = find.descendant(of: find.byKey(const Key('contacts-list')), matching: find.byType(Scrollable)).first;
          await tester.scrollUntilVisible(tile(3), 200, scrollable: list);
          // Bring the row to the middle of the screen, clear of the sticky letter header (tall at large text).
          await Scrollable.ensureVisible(tester.element(tile(3)), alignment: 0.5);
          await tester.pumpAndSettle();
          await tester.longPress(tile(3));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('contacts-select-bar')), findsOneWidget);
          for (final id in ['favourite', 'remove', 'done']) {
            final f = find.byKey(Key('contacts-select-$id'));
            expect(f, findsOneWidget, reason: id);
            final s = tester.getSize(f);
            expect(s.height, greaterThanOrEqualTo(44), reason: id);
            expect(tester.getTopRight(f).dx, lessThanOrEqualTo(size.w), reason: '$id stays on screen');
          }
        });
      }
    }
  }
}
