// The admin launcher (the Repeaters screen is retired; Chat > Radio lists them), and the node actions' "Administer" (ui/nodes/node_actions.dart), through the real app state with a real
// companion link over the fake radio (and, for the negative cases, the plain fake link that cannot administer).
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart' hide Radio;
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/chat_wiring.dart';
import 'package:meshsonar/app/services.dart';
import 'package:meshsonar/chat/models.dart' show Contact, ContactType;
import 'package:meshsonar/radio/admin_password_vault.dart';
import 'package:meshsonar/radio/companion_link.dart';
import 'package:meshsonar/radio/protocol.dart' show Cmd;
import 'package:meshsonar/radio/radio_api.dart';
import 'package:meshsonar/ui/claims/claim_repeater_screen.dart';
import 'package:meshsonar/ui/claims/remembered_password.dart';
import 'package:meshsonar/ui/radios/rooms/room_bar.dart' show radioIdOf;
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/nodes/node_actions.dart';
import 'package:meshsonar/ui/nodes/node_ref.dart';
import 'package:meshsonar/ui/radios/admin_launcher.dart';

import '../../support/repeater_admin_fake.dart';
import '../chat/chat_kit.dart';
import '../fakes.dart';
import 'admin_rig.dart' show pumpUntilFound, repKey;

class _Scanner implements RadioScanner {
  final AdminFakeTransport t;
  _Scanner(this.t);
  bool _used = false;
  @override
  Stream<List<RadioDevice>> scan({Duration timeout = const Duration(seconds: 8)}) => Stream.value(const [RadioDevice(id: 'sim', name: 'MeshCore-Fake')]);
  @override
  Future<ByteTransport> connect(RadioDevice device) async {
    // A link that comes back is a new one.
    final again = _used;
    _used = true;
    return again ? AdminFakeTransport(t.repeaters) : t;
  }
}

class AdminHarness extends Harness {
  late final FakeAdminRepeater rep = FakeAdminRepeater(key: repKey(), name: 'Hilltop');
  late final FakeAdminRepeater room = FakeAdminRepeater(key: Uint8List.fromList(List<int>.generate(32, (i) => 100 + i)), name: 'Valley Room', role: 'room');
  late final AdminFakeTransport transport = AdminFakeTransport({rep.keyHex: rep, room.keyHex: room});

  @override
  AppServices buildServices() {
    final s = super.buildServices();
    return AppServices(
      store: s.store,
      settingsStore: s.settingsStore,
      cmatClientFactory: s.cmatClientFactory,
      syncServiceFactory: s.syncServiceFactory,
      bluetoothScanner: s.bluetoothScanner,
      simulatorScanner: _Scanner(transport),
      linkFactory: (t) => MeshCoreCompanionLink(t, timeout: const Duration(seconds: 2), claimReplyTimeout: const Duration(milliseconds: 250)),
      location: s.location,
      simulatedLocation: s.simulatedLocation,
      engineFactory: s.engineFactory,
      repeaterCache: s.repeaterCache,
      exportDir: s.exportDir,
      shareFile: s.shareFile,
      newId: s.newId,
      clock: s.clock,
      openUrl: s.openUrl,
      uiPrefsFile: s.uiPrefsFile,
      regionIndexCache: s.regionIndexCache,
      regionCatalogFetch: s.regionCatalogFetch,
    );
  }
}

void main() {
  setUp(() => setAdminVaultForTest(AdminPasswordVault()));
  tearDown(() => setAdminVaultForTest(null));

  testWidgets('"Administer" is dimmed with the reason without a radio and opens the admin login with one', (tester) async {
    useTallScreen(tester);
    final h = AdminHarness();
    await tester.runAsync(() => h.state.init());
    Widget host() => MeshSonarApp(state: h.state);
    await tester.pumpWidget(host());
    await tester.pump();
    final key = h.rep.keyHex;
    Future<void> showButton() async {
      await tester.pumpWidget(AppScope(state: h.state, child: MaterialApp(home: Scaffold(body: NodeActionBar(node: NodeRef(key: key, name: 'Hilltop', kind: NodeKind.repeater, source: NodeSource.network))))));
      await tester.pump();
    }

    await showButton();
    expect(find.byKey(const Key('node-action-admin')), findsOneWidget);
    expect(find.byKey(const Key('node-actions-reason')), findsOneWidget);
    expect(find.text(kNeedRadioReason), findsOneWidget, reason: 'Ping says it needs the radio first');
    await tester.tap(find.byKey(const Key('node-action-admin')));
    await tester.pump();
    expect(find.byKey(const Key('repeater-login')), findsNothing, reason: 'dimmed: says why, opens nothing');
    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(() => h.state.connectSimulator());
    await showButton();
    expect(find.byKey(const Key('node-action-admin')), findsOneWidget);
    expect(find.byKey(const Key('node-actions-reason')), findsNothing);
    expect(tester.getSize(find.byKey(const Key('node-action-admin'))).height, greaterThanOrEqualTo(44));
    await tester.tap(find.byKey(const Key('node-action-admin')));
    await pumpUntilFound(tester, find.byKey(const Key('repeater-login')));
    expect(find.byKey(const Key('repeater-login')), findsOneWidget);
    expect(find.text('Hilltop'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => h.state.radioSession?.close() ?? Future<void>.value());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('claiming a repeater whose admin password this phone remembers: filled in, and emptied for another repeater', (tester) async {
    useTallScreen(tester);
    final h = AdminHarness()..approveKey();
    await tester.runAsync(() => h.state.init());
    await tester.runAsync(() => h.state.connectSimulator());
    final vault = AdminPasswordVault()..radioId = radioIdOf(h.state.radioSession!.selfPublicKey);
    await vault.keep(h.rep.keyHex, 'hill-admin');
    setAdminVaultForTest(vault);
    TextField field() => tester.widget<TextField>(find.byKey(const Key('claim-password')));
    Future<void> show(String key) async {
      await tester.pumpWidget(AppScope(state: h.state, child: MaterialApp(home: ClaimRepeaterScreen(key: ValueKey(key), initialKey: key, initialName: 'Hilltop'))));
      await tester.pump();
      await tester.pump();
    }

    await show(h.rep.keyHex);
    // The secure store answers in its own time: under a full test run two frames were not enough.
    for (var i = 0; i < 50 && field().controller!.text.isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(field().controller!.text, 'hill-admin');
    expect(field().obscureText, isTrue);
    expect(find.textContaining('Remembered on this phone'), findsOneWidget);
    await show(h.room.keyHex);
    expect(field().controller!.text, isEmpty, reason: 'nothing remembered for this one');
    expect(find.textContaining('Not saved'), findsOneWidget);

    final typed = TextEditingController(), r = RememberedPassword(typed);
    await r.follow(h.state, h.rep.keyHex, () {});
    expect(typed.text, 'hill-admin');
    await r.follow(h.state, h.room.keyHex, () {});
    expect(typed.text, isEmpty, reason: 'never carried to another repeater');
    typed.text = 'mine';
    await r.follow(h.state, h.rep.keyHex, () {});
    expect(typed.text, 'mine', reason: 'what was typed stays');
    await tester.pumpWidget(const SizedBox());
    typed.dispose();
    await tester.runAsync(() => h.state.radioSession?.close() ?? Future<void>.value());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a radio that drops and comes back works on the page that was open', (tester) async {
    useTallScreen(tester);
    final h = AdminHarness();
    await tester.runAsync(() => h.state.init());
    await tester.runAsync(() => h.state.connectSimulator());
    await tester.pumpWidget(AppScope(state: h.state, child: MaterialApp(home: Scaffold(body: NodeActionBar(node: NodeRef(key: h.rep.keyHex, name: 'Hilltop', kind: NodeKind.repeater, source: NodeSource.network))))));
    await tester.pump();
    await tester.tap(find.byKey(const Key('node-action-admin')));
    await pumpUntilFound(tester, find.byKey(const Key('repeater-login')));
    final first = h.state.radioSession;
    await tester.runAsync(() => first!.close());
    await tester.runAsync(() => h.state.connectSimulator());
    expect(h.state.radioSession, isNot(same(first)));
    await tester.enterText(find.byKey(const Key('login-password')), h.rep.adminPassword);
    await tester.tap(find.byKey(const Key('login-go')));
    await pumpUntilFound(tester, find.byKey(const Key('tab-status')));
    expect(find.byKey(const Key('tab-status')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => h.state.radioSession?.close() ?? Future<void>.value());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('opens on the contacts this phone keeps, without asking the radio for its whole list', (tester) async {
    useTallScreen(tester);
    final kit = ChatKit();
    addTearDown(kit.dispose);
    final h = AdminHarness();
    await tester.runAsync(() => h.state.init());
    await tester.runAsync(() => h.state.connectSimulator());
    kit.store.contacts.upsert(Contact(radioId: radioA, publicKey: h.rep.keyHex, type: ContactType.repeater, name: 'Hilltop', onRadio: true));
    ChatWiring.controller.value = kit.controller;
    addTearDown(() => ChatWiring.controller.value = null);
    await tester.pumpWidget(AppScope(state: h.state, child: MaterialApp(home: Scaffold(body: NodeActionBar(node: NodeRef(key: h.rep.keyHex, name: 'Hilltop', kind: NodeKind.repeater, source: NodeSource.network))))));
    await tester.pump();
    h.transport.sentFrames.clear();
    await tester.tap(find.byKey(const Key('node-action-admin')));
    await pumpUntilFound(tester, find.byKey(const Key('repeater-login')));
    expect(find.byKey(const Key('repeater-login')), findsOneWidget);
    expect([for (final f in h.transport.sentFrames) if (f.first == Cmd.getContacts) f], isEmpty, reason: 'over Bluetooth the whole list takes seconds');
    expect([for (final f in h.transport.sentFrames) if (f.first == Cmd.getContactByKey) f], isNotEmpty, reason: 'the route comes from the radio');
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => h.state.radioSession?.close() ?? Future<void>.value());
    await tester.pump(const Duration(seconds: 10));
  });
}
