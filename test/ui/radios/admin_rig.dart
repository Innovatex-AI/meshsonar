// Shared by the repeater admin widget tests: a real companion link over the fake radio and repeater, a real admin session,
// and the controller the screens use.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/repeater_readings.dart';
import 'package:meshsonar/chat/db/stats_history_repository.dart';
import 'package:meshsonar/core/api.dart' show RadioPreset;
import 'package:meshsonar/radio/companion_link.dart';
import 'package:meshsonar/radio/repeater_admin.dart';
import 'package:meshsonar/ui/radios/repeater_admin/admin_controller.dart';
import 'package:meshsonar/ui/radios/repeater_admin/repeater_dashboard_screen.dart';
import 'package:meshsonar/ui/theme.dart';

import '../../support/repeater_admin_fake.dart';

const preset = RadioPreset(name: 'USA/Canada (Recommended)', freqMhz: 910.525, bwKhz: 62.5, sf: 7, cr: 5);

Uint8List repKey() => Uint8List.fromList(List<int>.generate(32, (i) => (i * 3 + 7) & 0xff)..[0] = 0xdf);

class AdminRig {
  final FakeAdminRepeater rep;
  final AdminFakeTransport radio;
  final MeshCoreCompanionLink link;
  final RepeaterAdminController controller;

  /// The same radio connected again after a drop: a new link, as in the app.
  final Future<void> Function() reconnect;
  AdminRig(this.rep, this.radio, this.link, this.controller, this.reconnect);
}

Future<AdminRig> makeRig(
    {bool room = false,
    void Function(FakeAdminRepeater)? setup,
    RadioPreset? regionPreset = preset,
    RemoteStatsHistoryRepository? history,
    RepeaterReadings? readings,
    bool gateByFirmware = false,
    DateTime Function()? clock,
    KnownPlace Function(String)? placeForPrefix,
    Duration reply = const Duration(milliseconds: 250),
    Future<void> Function(String, String)? addContact,
    Listenable? radioChanges,
    void Function(BuildContext)? connectRadio}) async {
  final rep = FakeAdminRepeater(key: repKey(), role: room ? 'room' : 'repeater', name: room ? 'Valley Room' : 'INNO-OB-2');
  setup?.call(rep);
  final radio = AdminFakeTransport({rep.keyHex: rep});
  final link = MeshCoreCompanionLink(radio, timeout: const Duration(seconds: 2), claimReplyTimeout: reply);
  await link.start();
  var live = link;
  final session = RepeaterAdminSession(
      radio: link, liveRadio: () => live, keyHex: rep.keyHex, nodeType: room ? 3 : 2, delay: (d) async {}, limits: const AdminLimits(writeGap: Duration.zero, cliMax: 1000));
  final names = {'1bcee248': 'Hilltop North', '1fd4038f': 'Water Tower'};
  final controller = RepeaterAdminController(
    session: session,
    title: rep.name,
    isRoom: room,
    regionPreset: regionPreset,
    nameForPrefix: (p) => names[p] ?? (radio.keyHex.startsWith(p) ? 'My Companion' : null),
    fullKeyForPrefix: (p) => p == 'a9b1acd3a408' ? 'a9b1acd3a408${'11' * 26}' : null,
    lastAdvertEpoch: DateTime.now().millisecondsSinceEpoch ~/ 1000 - 600,
    historyRepo: history,
    readings: readings,
    gateByFirmware: gateByFirmware,
    clock: clock,
    placeForPrefix: placeForPrefix,
    people: [(key: 'a9b1acd3a408${'11' * 26}', name: 'Andy'), (key: 'c0ffee00${'22' * 28}', name: 'Greg')],
    addContact: addContact,
    radioChanges: radioChanges,
    connectRadio: connectRadio,
  );
  return AdminRig(rep, radio, link, controller, () async {
    final again = MeshCoreCompanionLink(AdminFakeTransport({rep.keyHex: rep})..contacts.addAll(radio.contacts), timeout: const Duration(seconds: 2), claimReplyTimeout: reply);
    await again.start();
    addTearDown(again.close);
    live = again;
  });
}

/// Lets real timers and microtasks run (the link and the fake repeater use them), then pumps a frame.
Future<void> settle(WidgetTester tester, {int ms = 40}) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  await tester.pump(const Duration(milliseconds: 50));
}

/// A few frames, enough for dialogs and sheets to open or close; never waits for spinners to stop (pumpAndSettle would).
Future<void> frames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Lets an answer arrive in real time while the screen's clock, and with it the wait for the answer, stands still.
Future<void> replyArrives(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 8)));
    await tester.pump();
  }
}

Future<void> pumpUntil(WidgetTester tester, bool Function() done, {int rounds = 150}) async {
  for (var i = 0; i < rounds && !done(); i++) {
    await settle(tester, ms: 10);
  }
}

Future<void> pumpUntilFound(WidgetTester tester, Finder f, {int rounds = 150}) => pumpUntil(tester, () => f.evaluate().isNotEmpty, rounds: rounds);

void sizeScreen(WidgetTester tester, {double w = 390, double h = 844}) {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget app(Widget home, {bool dark = false, double textScale = 1.0}) => MaterialApp(
      theme: meshSonarTheme(Brightness.light),
      darkTheme: meshSonarTheme(Brightness.dark),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)), child: child!),
      home: home,
    );

AdminRig? _lastRig;

/// A widget test that always ends cleanly: waits for work still in flight on the real timers, tears the tree down and lets
/// snack bar timers run out.
void adminTest(String description, Future<void> Function(WidgetTester tester) body) {
  testWidgets(description, (tester) async {
    _lastRig = null;
    await body(tester);
    final rig = _lastRig;
    if (rig != null) {
      await pumpUntil(tester, () => !rig.controller.usingAirtime && !rig.controller.pulling, rounds: 400);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}

Future<AdminRig> openAdmin(WidgetTester tester,
    {bool login = true,
    String password = 'secret',
    bool room = false,
    double w = 390,
    double h = 3000,
    bool dark = false,
    bool gateByFirmware = false,
    DateTime Function()? clock,
    double textScale = 1.0,
    KnownPlace Function(String)? places,
    void Function(FakeAdminRepeater)? setup}) async {
  sizeScreen(tester, w: w, h: h);
  final rig = (await tester.runAsync(() => makeRig(room: room, setup: setup, placeForPrefix: places, gateByFirmware: gateByFirmware, clock: clock, reply: const Duration(milliseconds: 1500))))!;
  _lastRig = rig;
  addTearDown(() async {
    await tester.runAsync(() => rig.link.close());
  });
  if (login) await tester.runAsync(() => rig.controller.login(password));
  await tester.pumpWidget(app(RepeaterDashboardScreen(controller: rig.controller, keyHex: rig.rep.keyHex, ownsController: false, routeLine: 'Via 3'), dark: dark, textScale: textScale));
  await tester.pump();
  await frames(tester);
  return rig;
}

/// Shows a tab of the page: 'status', 'settings' or 'console'.
Future<void> tapTab(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(Key('tab-$name')));
  await frames(tester);
}

/// Taps a control, scrolling it into view first.
Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pump();
  await tester.tap(find.byKey(Key(key)));
  await replyArrives(tester);
  await frames(tester);
}

/// Taps the refresh icon of a section ('status', 'setting:name', 'neighbours') and waits for the answer.
Future<void> refresh(WidgetTester tester, AdminRig rig, String id) async {
  await tester.ensureVisible(find.byKey(Key('refresh-$id')));
  await tester.pump();
  await tester.tap(find.byKey(Key('refresh-$id')));
  await tester.pump();
  await answered(tester, rig);
}

/// Taps the check mark of a section, or of the page ('page'), and waits until it is saved.
Future<void> save(WidgetTester tester, AdminRig rig, String id) async {
  final key = Key(id == 'page' ? 'page-save' : 'save-$id');
  await tester.ensureVisible(find.byKey(key));
  await tester.pump();
  await tester.tap(find.byKey(key));
  await tester.pump();
  await settle(tester);
  await answered(tester, rig);
}

/// Until the repeater has nothing left to answer.
Future<void> answered(WidgetTester tester, AdminRig rig) async {
  await replyArrives(tester);
  await settle(tester);
  await pumpUntil(tester, () => !rig.controller.pulling && !rig.controller.usingAirtime, rounds: 400);
  await settle(tester);
  await frames(tester);
}

/// Opens a tool from the Settings tab: 'regions', 'access', 'owner'.
Future<void> openTool(WidgetTester tester, AdminRig rig, String tool) async {
  await tapTab(tester, 'settings');
  await tapKey(tester, 'tool-$tool');
  await answered(tester, rig);
}

/// The text in a field.
String fieldText(WidgetTester tester, String key) =>
    tester.widget<EditableText>(find.descendant(of: find.byKey(Key(key)), matching: find.byType(EditableText), matchRoot: true)).controller.text;
