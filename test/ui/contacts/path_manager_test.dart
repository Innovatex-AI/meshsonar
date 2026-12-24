// Chat WP7: the Route screen (copy / copy reverse / reset, Advanced). No route modes and no Undo of a
// reset; Set route is the official app's Set path, by name (route_edit_test.dart).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/db/misc_repositories.dart' show PathHistoryEntry;
import 'package:meshsonar/chat/models.dart' hide fromHex;
import 'package:meshsonar/radio/path_tools.dart';
import 'package:meshsonar/radio/tools/radio_tools.dart';
import 'package:meshsonar/ui/contacts/path_manager_screen.dart';
import 'package:meshsonar/ui/design/hop_chain.dart';
import 'package:meshsonar/ui/theme.dart';
import 'package:meshsonar/ui/tools/ping_result_sheet.dart' show showPingOptions;

import '../../chat/contact_support.dart';
import '../../chat/support.dart';
import '../../support/tools_rig.dart';
import 'contacts_ui_support.dart' hide testWidgetsT;
import 'contacts_ui_support.dart' as support show testWidgetsT;
import '../../support/semantics_audit.dart';

String hashKey(String first) => first + 'ee' * (32 - first.length ~/ 2);

Contact repeater(String first, String name, {double? lat, double? lon}) => Contact(
    radioId: radioA, publicKey: hashKey(first), type: ContactType.repeater, name: name, lat: lat, lon: lon, onRadio: true, lastHeardMs: 1759999000000);

void testWidgetsBase(String name, Future<void> Function(WidgetTester) body) => support.testWidgetsT(name, body);

void main() {
  late ContactsRig rig;
  late FakeToolsRadio fake;
  late RadioTools tools;

  // The rig and the scripted radio own streams, so they are built INSIDE the test body (the fake-async zone), not in setUp:
  // events of a stream made outside it would only be delivered after the test.
  void testWidgetsT(String name, Future<void> Function(WidgetTester) body) => testWidgetsBase(name, (tester) async {
        rig = ContactsRig();
        fake = FakeToolsRadio();
        tools = RadioTools(fake, testArbiter());
        addTearDown(rig.dispose);
        await body(tester);
      });

  Contact c(String k) => rig.store.contacts.get(radioA, k)!;

  Future<void> pumpRoute(WidgetTester tester, String key, {Brightness b = Brightness.light}) async {
    setScreen(tester);
    await tester.pumpWidget(MaterialApp(
      theme: meshSonarTheme(b),
      home: PathManagerScreen(manager: rig.chat.contacts, publicKey: key, changes: rig.controller, tools: tools),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> withRoute() async {
    rig.port.radioAdd(radioContact(1, name: 'Maya', path: true));
    rig.chat.contacts.attach(rig.port);
    await rig.chat.contacts.syncNow();
  }

  group('the screen', () {
    testWidgetsT('Set route on the Route screen, Find route only for repeaters; Advanced shows the hash size, never a route editor', (tester) async {
      await withRoute();
      await pumpRoute(tester, keyN(1));
      expect(find.byKey(const Key('route-set')), findsOneWidget);
      expect(find.byKey(const Key('route-find')), findsNothing);
      await tester.tap(find.byKey(const Key('route-advanced')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('adv-choose')), findsNothing);
      expect(find.byKey(const Key('adv-hash')), findsOneWidget);
    });

    testWidgetsT('route card and the one sentence; no route modes (build 77)', (tester) async {
      await withRoute();
      await pumpRoute(tester, keyN(1));
      expect(find.text('Route to Maya'), findsOneWidget);
      expect(find.byKey(const Key('route-chain')), findsOneWidget);
      expect(find.byKey(const Key('route-caption')), findsOneWidget);
      for (final gone in ['Automatic', 'Keep this route', 'Always search']) {
        expect(find.text(gone), findsNothing, reason: gone);
      }
      for (final k in ['mode-auto', 'mode-fixed', 'mode-flood']) {
        expect(find.byKey(Key(k)), findsNothing, reason: k);
      }
      expect(find.textContaining('Your radio learns the route from replies'), findsOneWidget);
    });

    testWidgetsT('Reset route: the route is gone at once and the toast says what happens next; there is no Undo', (tester) async {
      await withRoute();
      await pumpRoute(tester, keyN(1));
      await tester.tap(find.byKey(const Key('route-reset')));
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      expect(c(keyN(1)).hasPath, isFalse);
      expect(rig.port.resets, [keyN(1)]);
      expect(find.text('Route cleared. The next message goes to everyone nearby and your radio learns a new route.'), findsOneWidget);
      expect(find.text('No route yet'), findsOneWidget);
      expect(find.text('Undo'), findsNothing, reason: 'the app never writes a route back to the radio');
    });

    testWidgetsT('Reset route is inert with no route', (tester) async {
      rig.port.radioAdd(radioContact(1, name: 'Maya'));
      rig.chat.contacts.attach(rig.port);
      await rig.chat.contacts.syncNow();
      await pumpRoute(tester, keyN(1));
      expect(find.text('No route saved'), findsOneWidget);
      await tester.tap(find.byKey(const Key('route-reset')));
      await tester.pumpAndSettle();
      expect(rig.port.resets, isEmpty);
    });

    testWidgetsT('no Find a route or Test this route (Andy 2026-12-07: no find-a-path logic, as the official app)', (tester) async {
      await withRoute();
      await pumpRoute(tester, keyN(1));
      for (final k in ['route-find', 'route-test', 'found-card']) {
        expect(find.byKey(Key(k)), findsNothing, reason: k);
      }
      expect(find.text('Find a route now'), findsNothing);
      expect(find.text('Test this route'), findsNothing);
      await tester.tap(find.byKey(const Key('route-advanced')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('adv-discover')), findsNothing);
      expect(fake.sent, isEmpty, reason: 'opening the screen sends nothing on air');
    });

    testWidgetsT('Copy route and Copy reverse route (official v1.52) put the hop IDs on the clipboard', (tester) async {
      String? clip;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') clip = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      rig.port.radioAdd(radioContact(1, name: 'Maya', path: true));
      rig.chat.contacts.attach(rig.port);
      await rig.chat.contacts.syncNow();
      // Two repeaters (a1 then b2) so the reverse differs from the route out.
      rig.store.contacts.upsert(c(keyN(1)).copyWith(outPath: Uint8List.fromList([0xa1, 0xb2]), outPathLen: 2));
      final route = decodePath(c(keyN(1)).outPathLen, c(keyN(1)).outPath ?? const [])!;
      await pumpRoute(tester, keyN(1));
      await tester.tap(find.byKey(const Key('route-copy')));
      await tester.pumpAndSettle();
      expect(route.hexHops, ['a1', 'b2']);
      expect(clip, 'a1,b2');
      expect(find.text('Route copied'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('route-copy-reverse')));
      await tester.pumpAndSettle();
      expect(clip, 'b2,a1');
    });

    testWidgetsT('Advanced lists recent deliveries and route history', (tester) async {
      await withRoute();
      rig.chat.contacts.recordPing(keyN(1), kind: 'discovery', ok: true);
      rig.store.pathHistory.add(PathHistoryEntry(contactKey: keyN(1), tsMs: 1759999000000, kind: 'learned', hops: const ['01']));
      await pumpRoute(tester, keyN(1));
      await tester.tap(find.byKey(const Key('route-advanced')));
      await tester.pumpAndSettle();
      expect(find.text('Nothing delivered yet'), findsOneWidget);
      expect(find.textContaining('Learned'), findsOneWidget);
      expect(find.text('1 byte'), findsOneWidget);
    });

    // WP14: AX2 and AX5 at 393 / 375 / 744 / 1024 wide: no overflow, iOS tap targets, labelled targets.
    for (final (w, h) in [(393.0, 852.0), (375.0, 667.0), (744.0, 1133.0), (1024.0, 768.0)]) {
      for (final scale in [2.0, 3.1]) {
        testWidgetsT('Route screen at ${w.toInt()} wide, text ${scale}x', (tester) async {
          await withRoute();
          final sem = tester.ensureSemantics();
          setScreen(tester, w: w, h: h, scale: scale);
          await tester.pumpWidget(MaterialApp(
            theme: meshSonarTheme(Brightness.light).copyWith(platform: TargetPlatform.iOS),
            home: PathManagerScreen(manager: rig.chat.contacts, publicKey: keyN(1), changes: rig.controller, tools: tools),
          ));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expectHeader(tester);
          sem.dispose();
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        });
      }
    }

    testWidgetsT('dark and AX text lay out without overflow', (tester) async {
      await withRoute();
      setScreen(tester, scale: 2.0);
      await tester.pumpWidget(MaterialApp(
        theme: meshSonarTheme(Brightness.dark),
        home: PathManagerScreen(manager: rig.chat.contacts, publicKey: keyN(1), changes: rig.controller, tools: tools),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(HopChain), findsOneWidget);
    });
  });

  group('Ping options (long press on the Ping tile)', () {
    testWidgetsT('the sheet offers Ping, Direct only and the 2 and 3 byte ID sizes; a choice runs the ping sheet', (tester) async {
      rig.store.contacts.upsert(repeater('a1', 'Ridge'));
      setScreen(tester);
      final ridge = c(hashKey('a1'));
      await tester.pumpWidget(MaterialApp(
        theme: meshSonarTheme(Brightness.light),
        home: Builder(builder: (ctx) => Scaffold(body: TextButton(key: const Key('open'), onPressed: () => showPingOptions(ctx, contact: ridge, manager: rig.chat.contacts, tools: tools), child: const Text('x')))),
      ));
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ping-options')), findsOneWidget);
      expect(find.text('Direct only'), findsOneWidget);
      expect(find.text('Direct only, 2-byte IDs'), findsOneWidget);
      // A ping is a trace, which carries 1 or 2 byte IDs (the official app's rule): no 3-byte choice, never 4.
      expect(find.text('Direct only, 3-byte IDs'), findsNothing);
      expect(find.textContaining('4-byte'), findsNothing);
      await tester.tap(find.byKey(const Key('ping-opt-direct-2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('Ping Ridge'), findsWidgets);
    });
  });

}
