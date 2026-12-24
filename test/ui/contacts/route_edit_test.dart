// Set route and Find route: repeaters by name, the ones the last one hears first, and only a tap writes to the radio.
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/repeater_checks.dart' show CheckOutcome;
import 'package:meshsonar/chat/models.dart' hide fromHex;
import 'package:meshsonar/core/v1/nodes_api.dart' show PacketNode;
import 'package:meshsonar/ui/contacts/route_edit_screen.dart';
import 'package:meshsonar/ui/contacts/route_find_sheet.dart';
import 'package:meshsonar/ui/theme.dart';

import '../../chat/contact_support.dart';
import '../../chat/support.dart';
import 'contacts_ui_support.dart' hide testWidgetsT;
import 'contacts_ui_support.dart' as support show testWidgetsT;

const park = RouteStop(key: 'a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1', name: 'OH.fra.park', lat: 40.0, lon: -83.0);
const scooter = RouteStop(key: 'd4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4', name: 'scooter', lat: 40.3, lon: -83.0);
const rot = RouteStop(key: 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff', name: 'oh.del.rot 1', lat: 40.1, lon: -83.0);
const twin = RouteStop(key: 'a1b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2', name: 'Barn', lat: 45, lon: -90);

void main() {
  late ContactsRig rig;
  void tw(String name, Future<void> Function(WidgetTester) body) => support.testWidgetsT(name, (t) async {
        rig = ContactsRig();
        addTearDown(rig.dispose);
        rig.port.radioAdd(radioContact(1, name: 'Maya'));
        rig.chat.contacts.attach(rig.port);
        await rig.chat.contacts.syncNow();
        await body(t);
      });
  Contact maya() => rig.store.contacts.get(radioA, keyN(1))!;

  Future<void> pumpEdit(WidgetTester t, {int hashSize = 1}) async {
    setScreen(t, h: 1600);
    await t.pumpWidget(MaterialApp(
        theme: meshSonarTheme(Brightness.dark),
        home: RouteEditScreen(
            manager: rig.chat.contacts,
            contact: maya(),
            stops: const [rot, scooter, park, twin],
            here: const RouteStop(key: '', name: 'You', lat: 40.01, lon: -83),
            hashSize: hashSize,
            neighbours: (k) async => k == park.key ? [scooter.key] : const [])));
    await t.pumpAndSettle();
  }

  test('order: the ones the last hop hears, then the nearest; search by any part of the name', () {
    List<String> names({List<String> linked = const [], String q = '', Set<String> taken = const {}}) =>
        [for (final s in orderStops(const [twin, scooter, rot, park], last: park, linked: linked, search: q, taken: taken)) s.name];
    expect(names(taken: {park.key}), ['oh.del.rot 1', 'scooter', 'Barn']);
    expect(names(linked: [scooter.key], taken: {park.key}), ['scooter', 'oh.del.rot 1', 'Barn']);
    expect(names(q: 'ROT'), ['oh.del.rot 1']);
  });

  tw('pick by name, no ids on screen, Save writes the route with the radio\'s hash size', (t) async {
    await pumpEdit(t, hashSize: 2);
    for (final s in [park, scooter, rot]) {
      await t.tap(find.byKey(Key('route-stop-${s.key}')));
      await t.pumpAndSettle();
      if (s == park) expect(find.text('Hears OH.fra.park'), findsOneWidget);
    }
    expect(find.textContaining(RegExp(r'\b(a1|d4|ff)\b', caseSensitive: false)), findsNothing);
    expect(rig.port.written, isEmpty, reason: 'nothing is written before Save');
    await t.tap(find.byKey(const Key('route-edit-save')));
    await t.pumpAndSettle();
    expect(rig.port.written.single.routeIds, ['a1a1', 'd4d4', 'ffff']);
    expect(maya().routeIds, ['a1a1', 'd4d4', 'ffff']);
    await t.pump(const Duration(seconds: 6));
  });

  tw('two repeaters the radio cannot tell apart: said by name; the last one can be removed', (t) async {
    await pumpEdit(t);
    await t.tap(find.byKey(Key('route-stop-${park.key}')));
    await t.pumpAndSettle();
    expect(find.textContaining('OH.fra.park and Barn look the same to your radio'), findsOneWidget);
    await t.tap(find.byKey(const Key('route-edit-remove-last')));
    await t.pumpAndSettle();
    expect(find.textContaining('look the same'), findsNothing);
  });

  Future<void> pumpFind(WidgetTester t, RouteFinder f) async {
    setScreen(t);
    await t.pumpWidget(MaterialApp(
        theme: meshSonarTheme(Brightness.dark),
        home: Builder(builder: (c) => Center(child: CupertinoButton(onPressed: () => showRouteFindSheet(c, manager: rig.chat.contacts, contact: maya(), finder: f), child: const Text('go'))))));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
  }

  tw('Find route: the way by name, Use this route writes it', (t) async {
    await pumpFind(t, RouteFinder(nearby: () async => [park.key], suggest: (k, from) async => [for (final s in [park, scooter]) PacketNode(key: s.key, name: s.name)]));
    expect(find.text('scooter'), findsOneWidget);
    expect(rig.port.written, isEmpty);
    await t.tap(find.byKey(const Key('route-find-use')));
    await t.pumpAndSettle();
    expect(rig.port.written.single.routeIds, ['a1', 'd4']);
    await t.pump(const Duration(seconds: 6));
  });

  tw('Find route: no known way asks everyone nearby once, only after a tap', (t) async {
    final asked = <String>[];
    await pumpFind(
        t,
        RouteFinder(
            nearby: () async => [park.key],
            suggest: (k, from) async => null,
            ask: (k) async {
              asked.add(k);
              return CheckOutcome.answered;
            }));
    expect(find.text('One repeater is in range, but no known route leads on to Maya.'), findsOneWidget);
    expect(asked, isEmpty);
    await t.tap(find.byKey(const Key('route-find-ask')));
    await t.pumpAndSettle();
    expect(asked, [keyN(1)]);
    expect(find.text('Maya answered, and your radio learned the route.'), findsOneWidget);
    expect(rig.port.written, isEmpty);
  });

  tw('Find route offline: says so and can search again', (t) async {
    await pumpFind(t, RouteFinder(nearby: () async => throw StateError('radio away'), suggest: (k, from) async => null));
    expect(find.text('No repeater in range answered.'), findsOneWidget);
    expect(find.byKey(const Key('route-find-again')), findsOneWidget);
  });
}
