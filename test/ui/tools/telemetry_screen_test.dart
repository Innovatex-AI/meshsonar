import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/inbound.dart';
import 'package:meshsonar/radio/protocol.dart';
import 'package:meshsonar/radio/session.dart' show LinkState;
import 'package:meshsonar/radio/tools/radio_tools.dart';
import 'package:meshsonar/ui/tools/contact_ref.dart';
import 'package:meshsonar/ui/tools/telemetry_screen.dart';

import '../../support/tools_rig.dart';
import '../../support/tools_ui_rig.dart';

Future<void> leave(WidgetTester tester) async => tester.pumpWidget(const SizedBox());

/// Real radio work and fake-clock widget work take turns: pump, let real time pass, pump again.
/// Stops as soon as [until] is there; a busy machine needs more rounds than a quiet one, so give [until] where you can.
Future<void> alternate(WidgetTester tester, {int rounds = 100, Finder? until}) async {
  for (var i = 0; i < rounds; i++) {
    if (until != null && until.evaluate().isNotEmpty) break;
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
  }
  await tester.pump(const Duration(milliseconds: 300));
}

void tall(WidgetTester tester) => tester.view.physicalSize = const Size(390 * 3, 2600 * 3);

RadioContact contact(String key, String name, int type) =>
    RadioContact(publicKeyHex: key * 32, type: type, outPath: Uint8List(0), name: name);

void main() {
  test('temperature follows the unit', () {
    expect(formatTemperature(45.0, imperial: false), '45.0 °C');
    expect(formatTemperature(45.0, imperial: true), '113.0 °F');
    expect(formatTemperature(-10, imperial: true), '14.0 °F');
  });

  test('contacts that can answer come first, then chat contacts, by name', () {
    final out = telemetryContactOrder([contact('aa', 'Zed', AdvType.chat), contact('bb', 'Beta', AdvType.repeater), contact('cc', 'alpha', AdvType.room)]);
    expect(out.map((c) => c.name), ['alpha', 'Beta', 'Zed']);
  });

  testWidgets('no radio: the gate', (tester) async {
    final host = FakeToolsHost()..linkState = LinkState.disconnected;
    await pumpTool(tester, const TelemetryScreen(), host);
    expect(find.byKey(const Key('tool-unavailable')), findsOneWidget);
  });

  testWidgets('this radio: voltage and temperature, listed under Latest answers, and still there after leaving and coming back', (tester) async {
    final (rig, host) = await connectedRig(tester);
    await pumpTool(tester, const TelemetryScreen(), host);
    tall(tester);
    expect(find.text('Read this radio'), findsOneWidget);
    await tester.tap(find.byKey(const Key('telemetry-read-self')));
    await alternate(tester, until: find.byKey(const Key('telemetry-result')));
    expect(find.byKey(const Key('telemetry-result')), findsOneWidget);
    expect(find.text('Battery voltage'), findsOneWidget);
    expect(find.text('Temperature inside the radio'), findsOneWidget);
    expect(find.textContaining('°C'), findsWidgets);
    expect(find.byKey(const Key('telemetry-latest')), findsOneWidget);
    expect(rig.tools.telemetry.latest, contains('self'));
    // Build 87: answers are kept; the history card shows from the second one.
    expect(rig.tools.telemetry.saved.pointsFor('self'), hasLength(1));
    expect(find.byKey(const Key('telemetry-history')), findsNothing);
    await tester.tap(find.byKey(const Key('telemetry-read-self')));
    await alternate(tester, until: find.byKey(const Key('telemetry-history-volts')));
    expect(rig.tools.telemetry.saved.pointsFor('self'), hasLength(2));
    expect(find.byKey(const Key('telemetry-history')), findsOneWidget);
    expect(find.byKey(const Key('telemetry-history-volts')), findsOneWidget);
    await leave(tester);
    await pumpTool(tester, const TelemetryScreen(), host);
    tall(tester);
    expect(find.byKey(const Key('telemetry-latest')), findsOneWidget);
    expect(find.text('This radio'), findsWidgets);
    // Build 76: a row under Latest answers opens the whole answer again (nothing is asked over the air).
    expect(find.byKey(const Key('telemetry-result')), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('telemetry-latest-self')));
    await tester.tap(find.byKey(const Key('telemetry-latest-self')));
    await tester.pump();
    expect(find.byKey(const Key('telemetry-result')), findsOneWidget);
    expect(find.text('Battery voltage'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a contact: the nearest simulated repeater answers with battery, temperature and position; cooldown shows after', (tester) async {
    final (rig, host) = await connectedRig(tester);
    await pumpTool(tester, const TelemetryScreen(), host);
    tall(tester);
    await tester.tap(find.text('A contact'));
    final r = rig.nearest;
    final tile = find.byKey(Key('telemetry-contact-${r.keyHex.substring(0, 8)}'));
    await alternate(tester, until: tile);
    expect(tile, findsOneWidget);
    expect(find.textContaining('Pick a contact first'), findsOneWidget);
    expect(find.byKey(const Key('airtime-note')), findsOneWidget);
    await tester.tap(tile);
    await tester.pump();
    await tester.tap(find.byKey(const Key('telemetry-ask')));
    await alternate(tester, until: find.text('Answer from ${r.name}'));
    expect(find.text('Answer from ${r.name}'), findsOneWidget);
    expect(find.text('Battery voltage'), findsOneWidget);
    expect(find.byKey(const Key('telemetry-position')), findsOneWidget);
    expect(find.textContaining('from you'), findsOneWidget);
    expect(find.byKey(const Key('tool-map')), findsOneWidget);
    expect(find.textContaining('Wait '), findsWidgets, reason: 'the cooldown is visible in the button');
    await leave(tester);
  });

  testWidgets('a contact the radio does not have: says add it first and points to Discover nearby', (tester) async {
    final fake = FakeToolsRadio()
      ..contactList = [contact('ab', 'Ghost', AdvType.repeater)]
      ..onSend = ((f) => const ErrFrame(ErrCode.notFound));
    final host = FakeToolsHost()..toolsValue = RadioTools(fake, testArbiter());
    await pumpTool(tester, const TelemetryScreen(), host);
    tall(tester);
    await tester.tap(find.text('A contact'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Ghost'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('telemetry-ask')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Not a contact yet'), findsOneWidget);
    expect(find.textContaining('Add it first'), findsOneWidget);
    expect(find.textContaining('Discover nearby'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a long list folds to the picked contact, so Ask is on screen; Pick another opens it again', (tester) async {
    final fake = FakeToolsRadio()..contactList = [for (var i = 0; i < 12; i++) contact((i + 16).toRadixString(16), 'Node $i', AdvType.repeater)];
    final host = FakeToolsHost()..toolsValue = RadioTools(fake, testArbiter());
    await pumpTool(tester, const TelemetryScreen(), host);
    tall(tester);
    await tester.tap(find.text('A contact'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Node 0'));
    await tester.pump();
    expect((find.text('Node 0').evaluate().length, find.text('Node 1').evaluate().length), (1, 0));
    expect(find.text('Ask Node 0'), findsOneWidget);
    await tester.tap(find.byKey(const Key('telemetry-pick-another')));
    await tester.pump();
    expect(find.text('Node 1'), findsOneWidget);
    expect(find.text('Pick a contact first.'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('opened for a node the radio does not have: says so, adds it on a tap, then asks it', (tester) async {
    final (rig, host) = await connectedRig(tester);
    final before = await tester.runAsync(() => rig.tools.radio.contacts());
    final ref = ContactRef(keyHex: 'd4' * 32, name: 'OH.FRA.KnollsRepeater', type: AdvType.repeater, lat: 40.035, lon: -83.036);
    await pumpTool(tester, TelemetryScreen(contact: ref), host);
    await alternate(tester, until: find.textContaining('is not a contact on your radio yet'));
    expect(find.textContaining('No contact matches'), findsNothing);
    expect(find.textContaining('OH.FRA.KnollsRepeater is not a contact on your radio yet'), findsOneWidget);
    expect(find.byKey(const Key('telemetry-ask')), findsNothing, reason: 'nothing to ask until it is added');
    await tester.tap(find.byKey(const Key('telemetry-add-contact')));
    await alternate(tester, until: find.text('Ask OH.FRA.KnollsRepeater'));
    expect(find.text('Ask OH.FRA.KnollsRepeater'), findsOneWidget);
    final after = await tester.runAsync(() => rig.tools.radio.contacts());
    expect(after!.length, before!.length + 1);
    final c = after.firstWhere((c) => c.publicKeyHex == 'd4' * 32);
    expect((c.name, c.type, c.outPathLen, c.lastAdvert), ('OH.FRA.KnollsRepeater', AdvType.repeater, 0xFF, 0));
    await leave(tester);
  });

  testWidgets('phone size, long list: a tap on each contact picks it', (tester) async {
    final fake = FakeToolsRadio()..contactList = [for (var i = 0; i < 17; i++) contact((i + 16).toRadixString(16), 'Node $i', AdvType.repeater)];
    final host = FakeToolsHost()..toolsValue = RadioTools(fake, testArbiter());
    await pumpTool(tester, const TelemetryScreen(), host);
    await tester.tap(find.text('A contact'));
    await tester.pump();
    await tester.pump();
    for (final i in [0, 3, 12]) {
      final row = find.byKey(Key('telemetry-contact-${(i + 16).toRadixString(16) * 4}'));
      await tester.ensureVisible(row);
      await tester.pump();
      await tester.tapAt(tester.getCenter(row));
      await tester.pumpAndSettle();
      expect(find.text('Ask Node $i'), findsOneWidget);
      expect(find.byKey(const Key('telemetry-ask')).hitTestable(), findsOneWidget, reason: 'in view after the list folds');
      await tester.tap(find.byKey(const Key('telemetry-pick-another')));
      await tester.pumpAndSettle();
    }
    await leave(tester);
  });

  testWidgets('a contact that stays silent: a calm note, not an error', (tester) async {
    final fake = FakeToolsRadio()
      ..contactList = [contact('ab', 'Sleepy', AdvType.repeater)]
      ..onSend = ((f) => const SentFrame(flood: false, tag: 1, estTimeoutMs: 100));
    var now = DateTime.utc(2026, 12, 25, 15); // moves with the pumps, so the second ask can wait out the tool's spacing
    final tools = RadioTools(fake, testArbiter(), clock: () => now);
    final host = FakeToolsHost()..toolsValue = tools;
    await pumpTool(tester, const TelemetryScreen(), host);
    tall(tester);
    await tester.tap(find.text('A contact'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Sleepy'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('telemetry-ask')));
    await tester.pump();
    expect(find.byKey(const Key('telemetry-busy')), findsOneWidget);
    await tester.pump(const Duration(seconds: 6)); // the wait is on the fake clock; the scripted radio is instant
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('No answer'), findsNothing, reason: 'one lost packet is not the end: it asks once more');
    for (var i = 0; i < 40; i++) {
      now = now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(fake.sent.where((f) => f.frame[0] == 39), hasLength(2));
    expect(find.text('No answer'), findsOneWidget);
    expect(find.textContaining('out of range or asleep'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('no contacts on the radio: the empty state', (tester) async {
    final host = FakeToolsHost()..toolsValue = RadioTools(FakeToolsRadio(), testArbiter());
    await pumpTool(tester, const TelemetryScreen(), host);
    await tester.tap(find.text('A contact'));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('telemetry-no-contacts')), findsOneWidget);
    await leave(tester);
  });

  testWidgets('every look: no overflow at 2.5x text, small phone, tablet, dark; targets >= 48; contact list semantics', (tester) async {
    final sem = tester.ensureSemantics();
    final (rig, host) = await connectedRig(tester);
    await tester.runAsync(() => rig.tools.telemetry.requestSelf());
    await tester.runAsync(() => rig.tools.telemetry.requestSelf()); // two answers: the history card is in every look too
    await forEachLook(tester, () => const TelemetryScreen(), () => host, (t) async {
      await t.drag(find.byKey(const Key('telemetry-list')), const Offset(0, 6000)); // state carries over between looks: back to the top
      await t.pump();
      if (find.text('Read this radio').evaluate().isNotEmpty) {
        await t.scrollUntilVisible(find.byKey(const Key('telemetry-history-clear')), 200, scrollable: find.descendant(of: find.byKey(const Key('telemetry-list')), matching: find.byType(Scrollable)).first);
        expectTapTargets(t);
        await t.drag(find.byKey(const Key('telemetry-list')), const Offset(0, 6000));
        await t.pump();
      }
      await t.tap(find.text('A contact'));
      await alternate(t, rounds: 4);
      await t.scrollUntilVisible(find.byKey(const Key('telemetry-contacts')), 200, scrollable: find.descendant(of: find.byKey(const Key('telemetry-list')), matching: find.byType(Scrollable)).first);
      expect(find.byKey(const Key('telemetry-contacts')), findsOneWidget);
      expectTapTargets(t);
      expect(find.bySemanticsLabel(RegExp('Repeater')), findsWidgets, reason: 'each contact row reads its name and type');
    });
    await leave(tester);
    sem.dispose();
  });
}
