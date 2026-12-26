import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/ui/contacts/contact_map_names.dart';
import 'package:meshsonar/ui/map/look_marker.dart' show LookLabel;
import 'package:meshsonar/ui/contacts/contacts_map_screen.dart';

import '../../chat/contact_support.dart';
import '../../chat/support.dart';
import 'contacts_ui_support.dart';

Contact _c(int n, {double? lat, double? lon, ContactType type = ContactType.companion, bool blocked = false}) => Contact(
      radioId: radioA, publicKey: keyN(n), type: type, name: 'N$n', lat: lat, lon: lon, blocked: blocked);

void main() {
  group('contactsForMap', () {
    test('drops contacts with no position, 0,0, out of range and blocked; filters by kind', () {
      final all = [
        _c(1, lat: 39.9, lon: -83.0),
        _c(2),
        _c(3, lat: 0, lon: 0),
        _c(4, lat: 95, lon: 10),
        _c(5, lat: 40.0, lon: -83.1, blocked: true),
        _c(6, lat: 40.1, lon: -83.2, type: ContactType.repeater),
        _c(7, lat: 40.2, lon: -83.3, type: ContactType.room),
      ];
      expect(contactsForMap(all, ContactsMapFilter.all).map((c) => c.name), ['N1', 'N6', 'N7']);
      expect(contactsForMap(all, ContactsMapFilter.people).map((c) => c.name), ['N1']);
      expect(contactsForMap(all, ContactsMapFilter.repeaters).map((c) => c.name), ['N6']);
      expect(contactsForMap(all, ContactsMapFilter.rooms).map((c) => c.name), ['N7']);
    });
  });

  Future<ContactsRig> pump(WidgetTester tester,
      {int contacts = 10, double w = 390, double h = 844, double scale = 1, List<Contact>? messaged, List<LatLng>? setAt}) async {
    setScreen(tester, w: w, h: h, scale: scale);
    final rig = ContactsRig();
    addTearDown(rig.dispose);
    await rig.withContacts(contacts);
    await tester.pumpWidget(hostApp(ContactsMapScreen(
      controller: rig.controller,
      tiles: false,
      onMessage: (_, c) => messaged?.add(c),
      onProfile: (_, c) {},
      setRadioPosition: (_, at) async {
        setAt?.add(at);
        return (ok: true, message: 'Position set.');
      },
    )));
    await tester.pump();
    return rig;
  }

  Finder pins() => find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('contacts-map-pin-'));

  testWidgetsT('names sit beside the pins and never over each other', (tester) async {
    await pump(tester);
    final names = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('map-name-'));
    expect(names, findsWidgets);
    final boxes = [for (final e in names.evaluate()) tester.getRect(find.byWidget(e.widget))];
    for (var i = 0; i < boxes.length; i++) {
      for (var j = i + 1; j < boxes.length; j++) {
        expect(boxes[i].overlaps(boxes[j]), isFalse);
      }
    }
  });

  testWidgetsT('a name stands beside the pin it belongs to, not at the foot of the next one', (tester) async {
    setScreen(tester, w: 390, h: 844);
    await tester.pumpWidget(hostApp(FlutterMap(
      options: const MapOptions(initialCenter: LatLng(39.9, -83.0), initialZoom: 12),
      children: [ContactMapNames(contacts: [_c(1, lat: 39.9, lon: -83.0)])],
    )));
    await tester.pump();
    final at = tester.getRect(find.text('N1').first), middle = tester.getRect(find.byType(FlutterMap)).center;
    expect(at.left, greaterThan(middle.dx));
    expect(at.center.dy, lessThan(middle.dy - 8), reason: 'beside the head of the pin, which stands above its point');
  });

  testWidgetsT('two contacts with one name in one place show that name once', (tester) async {
    setScreen(tester, w: 390, h: 844);
    await tester.pumpWidget(hostApp(FlutterMap(
      options: const MapOptions(initialCenter: LatLng(39.9, -83.0), initialZoom: 12),
      children: [ContactMapNames(contacts: [_c(1, lat: 39.9, lon: -83.0), Contact(radioId: radioA, publicKey: keyN(2), type: ContactType.repeater, name: 'N1', lat: 39.9, lon: -83.0)])],
    )));
    await tester.pump();
    expect(find.byWidgetPredicate((w) => w is LookLabel && w.text == 'N1'), findsOneWidget);
  });

  testWidgetsT('draws every placed contact and filters by kind', (tester) async {
    await pump(tester);
    // withContacts(10): 5 and 10 are repeaters, 7 is a room, the rest people.
    expect(pins(), findsNWidgets(10));
    await tester.tap(find.text('Repeaters'));
    await tester.pump();
    expect(pins(), findsNWidgets(2));
    await tester.tap(find.text('Rooms'));
    await tester.pump();
    expect(pins(), findsNWidgets(1));
    await tester.tap(find.text('People'));
    await tester.pump();
    expect(pins(), findsNWidgets(7));
    expect(find.byKey(const Key('contacts-map-count')), findsOneWidget);
  });

  testWidgetsT('a tapped pin offers Message, which opens the conversation', (tester) async {
    final messaged = <Contact>[];
    await pump(tester, messaged: messaged);
    await tester.tap(find.text('People'));
    await tester.pump();
    await tester.tap(pins().first, warnIfMissed: false);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('contacts-map-message')));
    await tester.pumpAndSettle();
    expect(messaged, hasLength(1));
    expect(messaged.single.type, ContactType.companion);
  });

  testWidgetsT('holding the map offers to set the radio position there', (tester) async {
    final setAt = <LatLng>[];
    await pump(tester, setAt: setAt);
    final map = find.byKey(const ValueKey('contacts-map-all'));
    await tester.longPressAt(tester.getTopLeft(map) + const Offset(30, 30));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('contacts-map-set-position')));
    await tester.pumpAndSettle();
    expect(setAt, hasLength(1));
    expect(find.text('Position set.'), findsOneWidget);
  });

  testWidgetsT('no contacts: an empty state, not a blank map', (tester) async {
    await pump(tester, contacts: 0);
    expect(find.byKey(const Key('contacts-map-empty')), findsOneWidget);
    expect(pins(), findsNothing);
  });

  for (final scale in [1.0, 3.1]) {
    testWidgetsT('fits an iPhone SE at ${scale}x text', (tester) async {
      await pump(tester, w: 375, h: 667, scale: scale);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('contacts-map-filter')), findsOneWidget);
    });
  }
}
