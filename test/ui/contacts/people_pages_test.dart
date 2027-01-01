// Clean up, Heard, Blocked and finding somebody by name: the pages around the Contacts list.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/sender_resolver.dart';
import 'package:meshsonar/ui/contacts/block_list_screen.dart';
import 'package:meshsonar/ui/contacts/cleanup_screen.dart';
import 'package:meshsonar/ui/contacts/contacts_controller.dart';
import 'package:meshsonar/ui/contacts/find_person_screen.dart';
import 'package:meshsonar/ui/contacts/found_person.dart';
import 'package:meshsonar/ui/contacts/heard_view.dart';

import '../../chat/contact_support.dart';
import '../../chat/support.dart';
import 'contacts_ui_support.dart';

const day = 24 * 3600 * 1000;

void main() {
  String k(int n) => keyN(n).substring(0, 8);
  late ContactsRig rig;
  // Made inside the test: its streams belong to the test's own clock.
  void tw(String d, Future<void> Function(WidgetTester) body) => testWidgetsT(d, (tester) async {
        rig = ContactsRig();
        addTearDown(() {
          debugSiteSearch = null;
          rig.dispose();
        });
        await body(tester);
      });

  /// The page is opened from another one, so it can close itself.
  Future<void> push(WidgetTester tester, void Function(BuildContext c, ContactsController x) open, {double scale = 1}) async {
    setScreen(tester, scale: scale);
    await tester.pumpWidget(hostApp(Builder(builder: (c) => Center(child: GestureDetector(key: const Key('go'), onTap: () => open(c, rig.controller), child: const Text('go'))))));
    await tester.tap(find.byKey(const Key('go')));
    await tester.pumpAndSettle();
  }

  void heard(int n, {String? name, ContactType type = ContactType.companion, int ago = 60000}) {
    final at = rig.clock.ms - ago;
    rig.store.adverts.noteHeard(AdvertSeen(radioId: radioA, publicKey: keyN(n), type: type, name: name ?? 'Heard $n', firstTsMs: at, lastTsMs: at));
  }

  group('Clean up', () {
    Future<void> old() async {
      for (var i = 1; i <= 4; i++) {
        final t = (rig.clock.ms - [0, 5, 40, 70, 40][i] * day) ~/ 1000;
        rig.port.radioAdd(radioContact(i, name: 'Node $i').copyWith(lastAdvertTs: t));
      }
      rig.chat.contacts.attach(rig.port);
      await rig.chat.contacts.syncNow();
      rig.chat.contacts.setFavourite(keyN(4), true);
    }

    tw('shows who it would delete, never a favorite; deletes after ten seconds; Undo keeps them', (tester) async {
      await old();
      await push(tester, CleanupScreen.open);
      expect(find.byKey(Key('cleanup-row-${k(1)}')), findsNothing, reason: 'heard 5 days ago');
      expect(find.byKey(Key('cleanup-row-${k(2)}')), findsOneWidget);
      expect(find.byKey(Key('cleanup-row-${k(3)}')), findsOneWidget);
      expect(find.byKey(Key('cleanup-row-${k(4)}')), findsNothing, reason: 'a favorite');
      await tester.tap(find.byKey(const Key('cleanup-60')));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('cleanup-row-${k(2)}')), findsNothing);
      expect(find.text('Delete 1 contact'), findsOneWidget);
      await tester.tap(find.byKey(const Key('cleanup-delete')));
      await tester.pumpAndSettle();
      expect(rig.port.table.containsKey(keyN(3)), isTrue);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 11));
      expect(rig.port.table.length, 4);
    });

    tw('a row that is unticked stays', (tester) async {
      await old();
      await push(tester, CleanupScreen.open);
      await tester.tap(find.byKey(Key('cleanup-row-${k(2)}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('cleanup-delete')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(rig.port.table.keys, unorderedEquals([keyN(1), keyN(2), keyN(4)]));
    });

    tw('nobody to delete says so', (tester) async {
      await rig.withContacts(0);
      await push(tester, CleanupScreen.open);
      expect(find.byKey(const Key('cleanup-none')), findsOneWidget);
      expect(find.byKey(const Key('cleanup-delete')), findsNothing);
    });
  });

  group('Heard', () {
    Future<void> pump(WidgetTester tester, {double scale = 1}) async {
      setScreen(tester, scale: scale);
      await tester.pumpWidget(hostApp(HeardView(controller: rig.controller)));
      await tester.pumpAndSettle();
    }

    tw('Add puts them on the radio and takes them off this list', (tester) async {
      await rig.withContacts(1);
      heard(40);
      heard(41, type: ContactType.repeater);
      await pump(tester);
      expect(find.text('2 not in your contacts'), findsOneWidget);
      await tester.tap(find.byKey(Key('heard-add-${k(40)}')));
      await tester.pumpAndSettle();
      expect(rig.port.table.containsKey(keyN(40)), isTrue);
      expect(find.byKey(Key('heard-${k(40)}')), findsNothing);
      expect(rig.chat.contacts.needsIntro(keyN(40)), isTrue);
    });

    tw('new since the last look are counted, and seen once the list was left', (tester) async {
      await rig.withContacts(1);
      heard(40);
      expect(rig.chat.contacts.newHeard, 1);
      await pump(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(rig.chat.contacts.newHeard, 0);
      rig.clock.advance(5000);
      heard(41, ago: 0);
      expect(rig.chat.contacts.newHeard, 1);
    });

    tw('Ignore, and Show again from the menu', (tester) async {
      await rig.withContacts(1);
      heard(40);
      await pump(tester);
      await tester.tap(find.byKey(Key('heard-${k(40)}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('heard-sheet-ignore')));
      await tester.pumpAndSettle();
      expect(rig.chat.contacts.nearby(), isEmpty);
      await tester.pump(const Duration(seconds: 11));
      await tester.tap(find.byKey(const Key('heard-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('heard-ignored')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('restore-${k(40)}')));
      await tester.pumpAndSettle();
      expect(rig.chat.contacts.nearby(), hasLength(1));
    });

    tw('fits at the largest text and keeps the accessibility rules', (tester) async {
      await rig.withContacts(1);
      heard(40, name: 'A person with a rather long name');
      await pump(tester, scale: 3.1);
      expect(tester.takeException(), isNull);
      await pump(tester);
      await expectAccessibleIos(tester);
    });
  });

  tw('Blocked: everybody blocked by key or by name; Unblock takes them off; a name can be added', (tester) async {
    await rig.withContacts(2);
    rig.chat.contacts.setBlocked(keyN(1), true);
    rig.chat.blockedSenders.setBlocked('Loud Bot', true);
    await push(tester, BlockListScreen.open);
    expect(find.text('Node 1'), findsOneWidget);
    expect(find.text('Loud Bot'), findsOneWidget);
    await tester.tap(find.byKey(Key('unblock-${k(1)}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('unblock-name-Loud Bot')));
    await tester.pumpAndSettle();
    expect(rig.chat.contacts.people.isBlocked(keyN(1)), isFalse);
    expect(rig.chat.blockedSenders.isBlocked('Loud Bot'), isFalse);
    expect(find.byKey(const Key('blocked-none')), findsOneWidget);
    await tester.tap(find.byKey(const Key('block-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('block-name-field')), 'Spam');
    await tester.tap(find.byKey(const Key('block-name-save')));
    await tester.pumpAndSettle();
    expect(rig.chat.blockedSenders.isBlocked('Spam'), isTrue);
  });

  tw('Find by name asks the website and adds; a failure says so', (tester) async {
    await rig.withContacts(1);
    debugSiteSearch = (q) async => throw StateError('offline');
    await push(tester, (c, x) => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => FindPersonScreen(controller: x))));
    await tester.enterText(find.byKey(const Key('find-field')), 'Jo');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('find-failed')), findsOneWidget);
    debugSiteSearch = (q) async => [SenderMatch(publicKey: keyN(50), name: 'Joanna', source: SenderSource.site)];
    await tester.enterText(find.byKey(const Key('find-field')), 'Joa');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('found-add-${k(50)}')));
    await tester.pumpAndSettle();
    expect(rig.port.table.containsKey(keyN(50)), isTrue);
  });
}
