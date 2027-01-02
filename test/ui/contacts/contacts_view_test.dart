import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/contact_port.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/ui/contacts/contact_widgets.dart' show ContactAvatar;
import 'package:meshsonar/ui/contacts/contacts_view.dart';
import 'package:meshsonar/ui/contacts/contacts_controller.dart';

import '../../chat/contact_support.dart';
import '../../chat/support.dart';
import 'contacts_ui_support.dart';

/// A radio that sends a few contacts, then waits for [gate]: the list is "in progress" for as long as the test wants.
class SlowPort extends FakeRadioPort {
  final gate = Completer<void>();
  SlowPort() : super(capacity: 400);
  @override
  Future<ContactDownload> download({required int since, required void Function(Contact contact, int received, int total) onContact}) async {
    onContact(radioContact(1), 120, 350);
    await gate.future;
    return const ContactDownload(totalOnRadio: 350, cursor: 0);
  }
}

Future<ContactsRig> pumpView(WidgetTester tester, {int contacts = 0, bool link = true, double w = 390, double h = 844, double scale = 1, Brightness b = Brightness.light, void Function(ContactsRig)? before, void Function()? onConnect}) async {
  setScreen(tester, w: w, h: h, scale: scale);
  final rig = ContactsRig();
  addTearDown(rig.dispose);
  if (contacts > 0 || link) {
    await rig.withContacts(contacts, link: link);
  }
  before?.call(rig);
  await tester.pumpWidget(hostApp(ContactsView(controller: rig.controller, onConnect: (_) => onConnect?.call()), brightness: b));
  await tester.pump();
  return rig;
}

void main() {
  String k(int n) => keyN(n).substring(0, 8);
  Finder tile(int n) => find.byKey(Key('contact-${k(n)}'));

  testWidgetsT('a name that begins with a flag shows the whole flag, not a boxed letter', (tester) async {
    await tester.pumpWidget(hostApp(ContactAvatar(Contact(radioId: radioA, type: ContactType.companion, publicKey: keyN(1), name: '🇺🇸 511'))));
    expect(find.text('🇺🇸'), findsOneWidget);
  });

  group('states', () {
    testWidgetsT('(a) no radio ever: explains, one Connect radio button', (tester) async {
      var connects = 0;
      await pumpView(tester, contacts: 0, link: false, onConnect: () => connects++);
      expect(find.byKey(const Key('contacts-no-radio')), findsOneWidget);
      expect(find.text('Connect a radio to see your contacts'), findsOneWidget);
      await tester.tap(find.text('Connect radio'));
      expect(connects, 1);
    });

    testWidgetsT('(b) connected, nothing yet: says so and offers who was heard, or Add contact', (tester) async {
      await pumpView(tester, contacts: 0);
      expect(find.byKey(const Key('contacts-empty')), findsOneWidget);
      expect(find.text('No contacts yet'), findsOneWidget);
      await tester.tap(find.text('Add contact'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('add-contact')), findsOneWidget);
    });

    testWidgetsT('(c) radio away: the saved list is still there', (tester) async {
      await pumpView(tester, contacts: 6, link: false);
      expect(tile(1), findsOneWidget);
      expect(find.text('6 of 100 on your radio'), findsOneWidget);
    });

    testWidgetsT('(d) sync in progress: one banner with counts, the list stays usable', (tester) async {
      setScreen(tester);
      final rig = ContactsRig();
      addTearDown(rig.dispose);
      final slow = SlowPort();
      rig.chat.contacts.attach(slow);
      unawaited(rig.chat.contacts.syncNow());
      await tester.pumpWidget(hostApp(ContactsView(controller: rig.controller)));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const Key('banner-syncing')), findsOneWidget);
      expect(find.text('Loading contacts: 120 of 350'), findsOneWidget);
      expect(find.byKey(const Key('contacts-search')), findsOneWidget);
      slow.gate.complete();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const Key('banner-syncing')), findsNothing);
    });

    testWidgetsT('(e) sync failed: plain sentence and Try again completes it', (tester) async {
      setScreen(tester);
      final rig = ContactsRig();
      addTearDown(rig.dispose);
      for (var i = 1; i <= 8; i++) {
        rig.port.radioAdd(radioContact(i));
      }
      rig.port.dropAfter = 3;
      rig.chat.contacts.attach(rig.port);
      await rig.chat.contacts.syncNow();
      await tester.pumpWidget(hostApp(ContactsView(controller: rig.controller)));
      await tester.pump();
      expect(find.byKey(const Key('banner-failed')), findsOneWidget);
      expect(find.textContaining('What arrived is saved'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('banner-failed')), findsNothing);
      expect(rig.store.contacts.count(radioA), 8);
    });

    testWidgetsT('(f) radio list full: a card with Clean up; from 90 percent it says nearly full; below that nothing', (tester) async {
      setScreen(tester);
      final rig = ContactsRig();
      addTearDown(rig.dispose);
      rig.port.capacity = 10;
      for (var i = 1; i <= 8; i++) {
        rig.port.radioAdd(radioContact(i));
      }
      rig.chat.contacts.attach(rig.port);
      await rig.chat.contacts.syncNow();
      rig.chat.contacts.answerPolicyPrompt('keep');
      await tester.pumpWidget(hostApp(ContactsView(controller: rig.controller)));
      await tester.pump();
      expect(find.byKey(const Key('banner-full')), findsNothing);
      await rig.chat.contacts.addByKey(keyN(9), name: 'Nine');
      await tester.pump();
      await tester.pump();
      expect(find.text('9 of 10 on your radio'), findsOneWidget);
      expect(find.textContaining('nearly full'), findsOneWidget);
      await rig.chat.contacts.addByKey(keyN(10), name: 'Ten');
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('contact list is full'), findsOneWidget);
      await tester.tap(find.byKey(const Key('banner-free')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cleanup')), findsOneWidget);
    });

    testWidgetsT('(g) the menu: Select, Clean up, Who gets added, Blocked, Export', (tester) async {
      await pumpView(tester, contacts: 5);
      await tester.tap(find.byKey(const Key('contacts-manage')));
      await tester.pumpAndSettle();
      for (final k in ['select', 'cleanup', 'adding', 'blocked', 'export']) {
        expect(find.byKey(Key('manage-$k')), findsOneWidget, reason: k);
      }
      await tester.tap(find.byKey(const Key('manage-select')));
      await tester.pumpAndSettle();
      expect(find.text('0 selected'), findsOneWidget);
    });

    testWidgetsT('(h) ask-first offer: Choose who opens Who gets added; Ask me goes to the radio', (tester) async {
      final rig = await pumpView(tester, contacts: 3);
      await tester.tap(find.byKey(const Key('ask-yes')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ask-first')), findsNothing);
      expect(rig.port.policy.askBeforeAdding, isFalse, reason: 'nothing changes before Save');
      await tester.tap(find.byKey(const Key('add-mode-ask')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('who-save')));
      await tester.pumpAndSettle();
      expect(rig.port.policy.askBeforeAdding, isTrue);
      expect(rig.port.policy.autoAddChat, isFalse);
    });

    testWidgetsT('(h1) Who gets added: chosen kinds, how far, replace the oldest', (tester) async {
      final rig = await pumpView(tester, contacts: 3);
      await tester.tap(find.byKey(const Key('ask-yes')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('add-mode-chosen')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('who-rooms')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('who-rooms')));
      await tester.ensureVisible(find.byKey(const Key('who-overwrite')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('who-overwrite')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('who-hops')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('who-hops')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('who-hops-3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('who-save')));
      await tester.pumpAndSettle();
      final p = rig.port.policy;
      expect((p.askBeforeAdding, p.autoAddChat, p.autoAddRooms, p.autoAddRepeaters, p.overwriteOldest, p.maxHops), (true, true, true, false, true, 3));
    });

    testWidgetsT('(h2) ask-first offer: Keep it leaves the radio alone and does not come back', (tester) async {
      final rig = await pumpView(tester, contacts: 3);
      await tester.tap(find.byKey(const Key('ask-keep')));
      await tester.pump();
      await tester.pump();
      expect(rig.port.policy.askBeforeAdding, isFalse);
      expect(find.byKey(const Key('ask-first')), findsNothing);
    });

    testWidgetsT('dragging the list puts the keyboard away', (tester) async {
      await pumpView(tester, contacts: 30);
      await tester.showKeyboard(find.byKey(const Key('contacts-search')));
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.drag(find.byKey(const Key('contacts-list')), const Offset(0, -200));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgetsT('(i) search with no hits says so and Clear search restores the list', (tester) async {
      await pumpView(tester, contacts: 6);
      await tester.enterText(find.byKey(const Key('contacts-search')), 'zzz');
      await tester.pump();
      await tester.pump();
      expect(find.text('No matches for \u201Czzz\u201D'), findsOneWidget);
      await tester.tap(find.byKey(const Key('contacts-clear-search')));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('contacts-no-match')), findsNothing);
      expect(tile(2), findsOneWidget);
    });
  });

  group('list behaviour', () {
    testWidgetsT('everybody on the radio in one list; the chips narrow it to favorites or one kind', (tester) async {
      await pumpView(tester, contacts: 10, h: 1400, before: (rig) => rig.chat.contacts.setFavourite(keyN(4), true));
      for (var i = 1; i <= 10; i++) {
        expect(tile(i), findsOneWidget, reason: '$i');
      }
      expect(find.byKey(Key('contact-star-${k(4)}')), findsOneWidget);
      Future<void> pick(String f) async {
        await tester.ensureVisible(find.byKey(Key('filter-$f')));
        await tester.tap(find.byKey(Key('filter-$f')));
        await tester.pump();
        await tester.pump();
      }

      await pick('favourites');
      expect(tile(4), findsOneWidget);
      expect(tile(1), findsNothing);
      await pick('repeaters');
      expect(tile(5), findsOneWidget);
      expect(tile(10), findsOneWidget);
      expect(tile(4), findsNothing);
      await pick('rooms');
      expect(tile(7), findsOneWidget);
      await pick('sensors');
      expect(find.text('Nobody here'), findsOneWidget);
      await tester.tap(find.text('Show all'));
      await tester.pump();
      await tester.pump();
      expect(tile(1), findsOneWidget);
    });

    testWidgetsT('a row: the nickname first, the radio\'s own name under it with hops and distance', (tester) async {
      await pumpView(tester, contacts: 2, before: (rig) {
        rig.chat.contacts.rename(keyN(1), 'Mum');
        rig.store.contacts.upsert(rig.store.contacts.get(radioA, keyN(2))!.copyWith(lat: 52.1, lon: 4.0, outPath: Uint8List.fromList([1, 2]), outPathLen: 2));
        rig.controller.here = (lat: 52.0, lon: 4.0);
      });
      expect(find.text('Mum'), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(Key('contact-line-${k(1)}'))).data, 'Node 1 · No path yet'.replaceAll(RegExp('(?<!·) (?!·)'), '\u00a0'));
      expect(tester.widget<Text>(find.byKey(Key('contact-line-${k(2)}'))).data, startsWith('2\u00a0hops'));
    });

    test('sort: last heard, name, distance, hops; unknown last; remembered', () async {
      final rig = ContactsRig();
      addTearDown(rig.dispose);
      await rig.withContacts(4);
      Contact c(int n) => rig.store.contacts.get(radioA, keyN(n))!;
      final now = rig.clock.ms;
      rig.store.contacts.upsert(c(1).copyWith(lastHeardMs: now - 1000, lat: 52.3, lon: 4.0, name: 'Delta'));
      rig.store.contacts.upsert(c(2).copyWith(lastHeardMs: now - 9000, lat: 52.1, lon: 4.0, name: 'alpha', outPath: Uint8List.fromList([1, 2, 3]), outPathLen: 3));
      rig.store.contacts.upsert(c(3).copyWith(lastHeardMs: now - 5000, name: 'Charlie', outPath: Uint8List.fromList([1]), outPathLen: 1));
      rig.store.contacts.upsert(c(4).copyWith(lastHeardMs: now - 7000, lat: 52.0, lon: 4.0, name: 'Bravo'));
      rig.controller.here = (lat: 52.0, lon: 4.0);
      List<String> names() => [for (final r in rig.controller.rows) r.contact.name];
      rig.controller.setSort(ContactSort.name);
      expect(names(), ['alpha', 'Bravo', 'Charlie', 'Delta']);
      rig.controller.setSort(ContactSort.distance);
      expect(names(), ['Bravo', 'alpha', 'Delta', 'Charlie']);
      rig.controller.setSort(ContactSort.hops);
      expect(names(), ['Charlie', 'alpha', 'Bravo', 'Delta']);
      rig.controller.setSort(ContactSort.heard);
      expect(names(), ['Delta', 'Charlie', 'Bravo', 'alpha']);
      rig.controller.setSort(ContactSort.hops);
      final again = ContactsController(chat: rig.chat);
      addTearDown(again.dispose);
      expect(again.sort, ContactSort.hops);
    });

    testWidgetsT('a contact that is not on the radio stands apart, under "Only on this phone"', (tester) async {
      await pumpView(tester, contacts: 3, before: (rig) => rig.store.contacts.upsert(radioContact(9).copyWith(onRadio: false)));
      expect(find.byKey(const Key('phone-only-header')), findsOneWidget);
      expect(tester.getTopLeft(tile(9)).dy, greaterThan(tester.getTopLeft(find.byKey(const Key('phone-only-header'))).dy));
      expect(find.text('3 of 100 on your radio'), findsOneWidget);
    });

    testWidgetsT('search narrows by name', (tester) async {
      await pumpView(tester, contacts: 12);
      await tester.enterText(find.byKey(const Key('contacts-search')), 'Node 11');
      await tester.pump();
      await tester.pump();
      expect(tile(11), findsOneWidget);
      expect(tile(2), findsNothing);
    });

    testWidgetsT('tap = the Contact profile, always, even for a person who has messages', (tester) async {
      final rig = await pumpView(tester, contacts: 3);
      await tester.tap(tile(2));
      await tester.pumpAndSettle();
      expect(rig.opened, isEmpty);
      expect(find.byKey(const Key('contacts-search')), findsNothing);
      expect(find.text('Node 2'), findsWidgets);
    });

    testWidgetsT('swipe right: Message opens the conversation, Favorite toggles', (tester) async {
      final rig = await pumpView(tester, contacts: 3);
      await tester.drag(tile(2), const Offset(300, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('swipe-message-${k(2)}')));
      await tester.pumpAndSettle();
      expect(rig.opened.single.publicKey, keyN(2));
      await tester.drag(tile(2), const Offset(300, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('swipe-favourite-${k(2)}')));
      await tester.pumpAndSettle();
      expect(rig.store.contacts.get(radioA, keyN(2))!.favourite, isTrue);
    });

    testWidgetsT('swipe left: Ping while connected opens its sheet; offline it says to connect (no dead button)', (tester) async {
      await pumpView(tester, contacts: 3);
      await tester.drag(tile(2), const Offset(-300, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('swipe-ping-${k(2)}')));
      await tester.pumpAndSettle();
      // WP7's ping: the result sheet opens straight away (test/ui/tools/ping_result_sheet_test).
      expect(find.byKey(const Key('ping-headline')), findsOneWidget);
    });

    testWidgetsT('swipe left: Ping offline explains', (tester) async {
      await pumpView(tester, contacts: 3, link: false);
      await tester.drag(tile(2), const Offset(-300, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('swipe-ping-${k(2)}')));
      await tester.pumpAndSettle();
      expect(find.text('Connect your radio to use this.'), findsOneWidget);
    });

    testWidgetsT('swipe left: Delete asks; Undo for ten seconds, and only then is it deleted from the radio', (tester) async {
      final rig = await pumpView(tester, contacts: 3);
      Future<void> delete() async {
        await tester.drag(tile(2), const Offset(-300, 0));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('swipe-remove-${k(2)}')));
        await tester.pumpAndSettle();
      }

      await delete();
      await tester.tap(find.byKey(const Key('remove-cancel')));
      await tester.pumpAndSettle();
      expect(tile(2), findsOneWidget);
      await delete();
      await tester.tap(find.byKey(const Key('remove-confirm')));
      await tester.pumpAndSettle();
      expect(tile(2), findsNothing);
      expect(rig.port.removes, isEmpty, reason: 'nothing is sent while Undo stands');
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(tile(2), findsOneWidget);
      await tester.pump(const Duration(seconds: 12));
      expect(rig.port.removes, isEmpty);
      await delete();
      await tester.tap(find.byKey(const Key('remove-confirm')));
      await tester.pump(const Duration(seconds: 11));
      await tester.pump();
      expect(rig.port.table.containsKey(keyN(2)), isFalse);
      expect(rig.store.contacts.get(radioA, keyN(2)), isNull);
      await tester.pumpAndSettle();
    });

    testWidgetsT('pull to refresh does a full read of the radio', (tester) async {
      final rig = await pumpView(tester, contacts: 8);
      final before = rig.port.downloads.length;
      await tester.fling(find.byKey(const Key('contacts-list')), const Offset(0, 400), 1000);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(rig.port.downloads.length, before + 1);
      expect(rig.port.downloads.last, 0);
    });
  });

  group('accessibility and layout matrix', () {
    final sizes = [(w: 393.0, h: 852.0), (w: 375.0, h: 667.0), (w: 744.0, h: 1133.0), ipadSize];
    for (final size in sizes) {
      for (final scale in [1.0, 2.0, 3.1]) {
        for (final dark in [false, true]) {
          testWidgetsT('everything at once: ${size.w.toInt()}x${size.h.toInt()} text x$scale ${dark ? 'dark' : 'light'}', (tester) async {
            final rig = await pumpView(tester, contacts: 14, w: size.w, h: size.h, scale: scale, b: dark ? Brightness.dark : Brightness.light, before: (rig) {
              rig.chat.contacts.rename(keyN(3), 'A nickname');
              rig.chat.contacts.setBlocked(keyN(4), true);
              rig.chat.contacts.radioFull();
              rig.chat.contacts.setFavourite(keyN(2), true);
            });
            expect(tester.takeException(), isNull);
            await tester.drag(find.byKey(const Key('contacts-list')), const Offset(0, -600));
            await tester.pump();
            expect(tester.takeException(), isNull);
            await tester.drag(find.byKey(const Key('contacts-list')), const Offset(0, 600));
            await tester.pump();
            final sem = tester.ensureSemantics();
            await tester.pump();
            sem.dispose();
            await expectAccessibleIos(tester);
            expect(rig.chat.contacts.state.tableFull, isTrue);
            await tester.pumpAndSettle();
          });
        }
      }
    }

    testWidgetsT('VoiceOver: a tile reads name, type, route, heard; rows expose Message/Favourite/Ping/Remove actions', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpView(tester, contacts: 4);
      expect(find.bySemanticsLabel(RegExp(r'^Node 1, No path yet, heard ')), findsOneWidget);
      final data = tester.getSemantics(find.bySemanticsLabel(RegExp(r'^Node 1, No path yet')));
      expect(data.getSemanticsData().customSemanticsActionIds, isNotEmpty);
      handle.dispose();
    });
  });
}
