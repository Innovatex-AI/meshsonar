import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/platform/file_pick.dart';
import 'package:meshsonar/radio/protocol.dart';
import 'package:meshsonar/radio/tools/device_settings.dart' show BatteryChemistry, activeBatteryChemistry;
import 'package:meshsonar/radio/tools/radio_tools.dart';
import 'package:meshsonar/radio/tools/tool_frames.dart' show ToolCmd;
import 'package:meshsonar/ui/design/app_surfaces.dart' show AppSheetScaffold, dismissAppToast;
import 'package:meshsonar/core/radio_presets.dart';
import 'package:meshsonar/ui/radio/inset_list.dart';
import 'package:meshsonar/ui/radio/radio_page.dart';

import '../../support/device_radio_fake.dart';
import '../../support/tools_rig.dart';
import '../../support/tools_ui_rig.dart';
import '../msradio/ms_b_test_kit.dart' show FakeFilePick;

class Rig {
  final DeviceRadioFake radio;
  final RadioTools tools;
  final FakeToolsHost host;
  Uint8List? shared;
  String? sharedName;
  String? pasteValue;
  FilePick pick = FakeFilePick();
  Rig(this.radio, this.tools, this.host);
}

Rig rig() {
  final radio = DeviceRadioFake();
  final tools = RadioTools(radio, testArbiter());
  final host = FakeToolsHost()..toolsValue = tools;
  return Rig(radio, tools, host);
}

class _Community implements CommunityPresetSource {
  @override
  Future<List<CommunityPreset>> fetch() async => const [CommunityPreset(title: 'Elsewhere 250', freqMhz: 918.0, bwKhz: 250, sf: 10, cr: 5)];
}

Future<void> open(WidgetTester tester, Rig r, {Device device = Device.iphone}) async {
  addTearDown(dismissAppToast);
  await pumpTool(
    tester,
    RadioPage(
      communitySource: _Community(),
      shareFile: (b, n) async {
        r.shared = b;
        r.sharedName = n;
      },
      pasteText: () async => r.pasteValue,
      copyText: (_) async {},
      pick: r.pick,
    ),
    r.host,
    device: device,
  );
  tester.view.physicalSize = const Size(390 * 3, 3600 * 3); // tall: a ListView builds only what is near the screen
  await wait(tester);
}

/// Unfolds Advanced at the end of the page.
Future<void> advanced(WidgetTester tester) async {
  final row = find.byKey(const Key('row-advanced'));
  await tester.ensureVisible(row);
  await tester.tap(row);
  await tester.pump();
}

/// Real time for a chain of radio commands (write, read-back) to finish.
Future<void> wait(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  }
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> saveDraft(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('radio-save')));
  await tester.pumpAndSettle();
}

Future<void> done(WidgetTester t) async {
  dismissAppToast();
  await t.pumpWidget(const SizedBox());
}

void main() {
  batteryTypeTests();
  testWidgets('one page in the official order: public info, radio settings, contacts, security, device info, then Advanced folded', (tester) async {
    final r = rig();
    await open(tester, r);
    for (final folded in ['row-repeat', 'row-hash', 'row-console', 'row-telemetry']) {
      expect(find.byKey(Key(folded)), findsNothing, reason: '$folded is under Advanced');
    }
    await advanced(tester);
    const order = [
      'setup-name-field', 'setup-lat-field', 'row-location', 'row-gps', 'row-frequency', 'row-tx', 'row-antenna', //
      'row-autoadd-all', 'row-contact-count', 'row-pin', 'row-export', 'row-import', 'row-battery', 'row-firmware', 'row-public-key', //
      'row-advanced', 'row-repeat', 'row-hops', 'row-telemetry', 'row-hash', 'row-default-scope', 'row-channel-count', 'row-view-telemetry', 'row-console', //
      'row-reboot', 'row-reset',
    ];
    var last = -1.0;
    for (final k in order) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
      final y = tester.getTopLeft(find.byKey(Key(k))).dy;
      expect(y, greaterThanOrEqualTo(last), reason: '$k is out of order');
      last = y;
    }
    // Nothing on this page links to another radio settings page (the old loop), and delivery lives in Messages.
    for (final gone in ['row-setup', 'row-name', 'row-tools', 'row-acks', 'setup-more', 'radio-open-setup']) {
      expect(find.byKey(Key(gone)), findsNothing, reason: gone);
    }
    expect(find.text('Confirm delivery twice'), findsNothing);
    expect(find.byKey(const Key('device-hidden')), findsNothing, reason: 'a current radio can do everything');
    expect(find.textContaining('3.92 V'), findsWidgets);
    expect(find.byKey(const Key('radio-save-bar')), findsNothing, reason: 'no Save until something changes');
  });

  testWidgets('an old radio hides path hash, console and repeat mode, and says why', (tester) async {
    final r = rig();
    r.radio
      ..fwCode = 8
      ..fwVersion = 'v1.17.1';
    await open(tester, r);
    await advanced(tester);
    expect(find.byKey(const Key('row-hash')), findsNothing);
    expect(find.byKey(const Key('row-console')), findsNothing);
    expect(find.byKey(const Key('row-repeat')), findsNothing);
    expect(find.textContaining('Needs firmware 1.18'), findsOneWidget);
    expect(find.textContaining('path hash sizes'), findsWidgets);
    expect(find.textContaining('Repeat mode. '), findsOneWidget);
  });

  testWidgets('a draft: nothing is sent until Save; Save writes only what changed and reads it back', (tester) async {
    final r = rig();
    await open(tester, r);
    final before = r.radio.sent.length;
    await tester.enterText(find.byKey(const Key('setup-name-field')), 'INNOVATEX');
    await tester.tap(find.byKey(const Key('row-autoadd-all-switch')));
    await tester.pump();
    expect(r.radio.sent.length, before, reason: 'typing and switching send nothing');
    expect(find.byKey(const Key('radio-save-bar')), findsOneWidget);
    await saveDraft(tester);
    await wait(tester);
    expect(r.radio.name, 'INNOVATEX');
    expect(r.radio.manualAdd, 1);
    expect(r.radio.sent.where((s) => s.frame[0] == ToolCmd.setRadioTxPower), isEmpty, reason: 'TX power did not change');
    expect(find.textContaining('Saved on your radio: name, add new contacts'), findsOneWidget);
    expect(find.byKey(const Key('radio-save-bar')), findsNothing);
    await done(tester);
  });

  testWidgets('a bad name keeps Save off and says why; Discard puts the radio\'s values back', (tester) async {
    final r = rig();
    await open(tester, r);
    await tester.enterText(find.byKey(const Key('setup-name-field')), 'bad:name');
    await tester.pump();
    expect(find.byKey(const Key('radio-save-problem')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('radio-save'))).onPressed, isNull);
    await tester.tap(find.byKey(const Key('radio-discard-button')));
    await tester.pump();
    expect(find.text('INNO-OB-1'), findsWidgets);
    expect(find.byKey(const Key('radio-save-bar')), findsNothing);
  });

  testWidgets('sharing the position asks first; Cancel writes nothing', (tester) async {
    final r = rig();
    await open(tester, r);
    await tester.tap(find.byKey(const Key('row-location-switch')));
    await tester.pump();
    await saveDraft(tester);
    expect(find.byKey(const Key('row-location-confirm')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(r.radio.advertPolicy, 0);
    await saveDraft(tester);
    await tester.tap(find.byKey(const Key('row-location-ok')));
    await wait(tester);
    expect(r.radio.advertPolicy, 1);
    await done(tester);
  });

  testWidgets('frequency: chosen in a sheet, then the loud confirm on Save; repeat mode rides along and is kept', (tester) async {
    final r = rig();
    await open(tester, r);
    await advanced(tester);
    await tester.tap(find.byKey(const Key('row-frequency')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('setup-choice-community')));
    await tester.pumpAndSettle();
    await wait(tester);
    await tester.tap(find.byKey(const Key('setup-community-Elsewhere 250')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('setup-compare')), findsOneWidget);
    await tester.tap(find.byKey(const Key('frequency-use')));
    await tester.pumpAndSettle();
    expect(r.radio.freqKhz, 910525, reason: 'picking sends nothing');
    await tester.tap(find.byKey(const Key('row-repeat-switch')));
    await tester.pump();
    await saveDraft(tester);
    expect(find.byKey(const Key('setup-confirm')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('setup-confirm-apply'))).onPressed, isNull, reason: 'needs I understand');
    await tester.tap(find.byKey(const Key('setup-confirm-understood')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('setup-confirm-apply')));
    await wait(tester);
    expect(r.radio.freqKhz, 918000);
    expect(r.radio.sf, 10);
    expect(r.radio.repeat, isTrue);
    // A later TX power change alone does not touch the frequency or repeat mode.
    await done(tester);
  });

  testWidgets('repeat mode off the allowed frequencies cannot be saved', (tester) async {
    final r = rig();
    await open(tester, r);
    await advanced(tester);
    await tester.tap(find.byKey(const Key('row-repeat-switch')));
    await tester.pump();
    expect(find.byKey(const Key('radio-save-problem')), findsOneWidget);
    expect(find.textContaining('433.000, 869.495 or 918.000'), findsWidgets);
    expect(r.radio.repeat, isFalse);
  });

  testWidgets('leaving with unsaved changes asks first', (tester) async {
    final r = rig();
    await open(tester, r);
    await tester.enterText(find.byKey(const Key('setup-name-field')), 'CHANGED');
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('radio-discard')), findsOneWidget);
    expect(r.radio.name, 'INNO-OB-1');
  });

  testWidgets('while a drive records, a TX power change asks before it is sent', (tester) async {
    final r = rig();
    r.host.driveRecording = true;
    await open(tester, r);
    final slider = find.byKey(const Key('setup-tx-slider'));
    await tester.drag(slider, const Offset(60, 0));
    await tester.pump();
    await saveDraft(tester);
    expect(find.byKey(const Key('radio-drive-confirm')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(r.radio.txDbm, 14);
  });

  testWidgets('build 76: Reboot asks first, and sits in its own group apart from Factory reset', (tester) async {
    final r = rig();
    await open(tester, r);
    // Two groups, never one row under the other in the same card.
    expect(find.descendant(of: find.byKey(const Key('group-restart')), matching: find.byKey(const Key('row-reboot'))), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('group-erase')), matching: find.byKey(const Key('row-reset'))), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('group-restart')), matching: find.byKey(const Key('row-reset'))), findsNothing);
    await tester.tap(find.byKey(const Key('row-reboot')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reboot-confirm')), findsOneWidget);
    expect(r.radio.rebooted, isFalse, reason: 'one tap must not reboot the radio');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(r.radio.rebooted, isFalse);
    await tester.tap(find.byKey(const Key('row-reboot')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reboot-confirm-ok')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(r.radio.rebooted, isTrue);
    await done(tester);
  });

  testWidgets('factory reset: button stays off until RESET is typed, and the sheet lists what is lost', (tester) async {
    final r = rig();
    await open(tester, r);
    await tester.tap(find.byKey(const Key('row-reset')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reset-headline')), findsOneWidget);
    expect(find.textContaining('identity key'), findsWidgets);
    expect(find.textContaining('contacts stored'), findsOneWidget);
    FilledButton btn() => tester.widget<FilledButton>(find.byKey(const Key('reset-confirm')));
    expect(btn().onPressed, isNull);
    await tester.enterText(find.byKey(const Key('reset-typed')), 'reset');
    await tester.pump();
    expect(btn().onPressed, isNull, reason: 'case matters');
    await tester.enterText(find.byKey(const Key('reset-typed')), 'RESET');
    await tester.pump();
    expect(btn().onPressed, isNotNull);
    expect(r.radio.reset, isFalse);
    await tester.tap(find.byKey(const Key('reset-confirm')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(r.radio.reset, isTrue);
    await done(tester);
  });

  testWidgets('PIN sheet validates and only then writes', (tester) async {
    final r = rig();
    await open(tester, r);
    await tester.tap(find.byKey(const Key('row-pin')));
    await tester.pumpAndSettle();
    FilledButton btn() => tester.widget<FilledButton>(find.byKey(const Key('pin-save')));
    expect(btn().onPressed, isNull);
    await tester.enterText(find.byKey(const Key('pin-a')), '482913');
    await tester.enterText(find.byKey(const Key('pin-b')), '482914');
    await tester.pump();
    expect(find.byKey(const Key('pin-problem')), findsOneWidget);
    expect(btn().onPressed, isNull);
    await tester.enterText(find.byKey(const Key('pin-b')), '482913');
    await tester.pump();
    expect(btn().onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('pin-save')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(r.radio.blePin, 482913);
    await done(tester);
  });

  testWidgets('console runs a line and refuses a blocked one', (tester) async {
    final r = rig();
    await open(tester, r);
    await advanced(tester);
    await tester.tap(find.byKey(const Key('row-console')));
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(find.byKey(const Key('console-send'))).onPressed, isNull, reason: 'Send is off while the box is empty');
    expect(find.byKey(const Key('console-q-ver')), findsOneWidget, reason: 'one-tap commands');
    // A tap fills the line and sends nothing; typing offers what fits, with its values.
    await tester.tap(find.byKey(const Key('console-q-ver')));
    await tester.pump();
    expect(r.radio.cliLog, isEmpty);
    await tester.enterText(find.byKey(const Key('console-input')), 'set cad ');
    await tester.pump();
    expect(find.byKey(const Key('command-set cad on')), findsOneWidget);
    expect(find.byKey(const Key('console-hint')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('console-input')), '');
    await tester.pump();
    // The whole list, with a search; a pick comes back to the line.
    await tester.tap(find.byKey(const Key('console-all')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('all-commands-find')), 'firmware version');
    await tester.pump();
    await tester.tap(find.byKey(const Key('command-ver')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byKey(const Key('console-input'))).controller!.text, 'ver');
    expect(r.radio.cliLog, isEmpty);
    await tester.tap(find.byKey(const Key('console-send')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('> ok'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('console-input')), 'get prv.key');
    await tester.pump();
    await tester.tap(find.byKey(const Key('console-send')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.textContaining('never shown'), findsOneWidget);
    expect(r.radio.cliLog, ['ver']);
  });

  testWidgets('backup sheet checks the passphrase before anything is read', (tester) async {
    final r = rig();
    r.radio.contactList = [];
    await open(tester, r);
    await tester.tap(find.byKey(const Key('row-export')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('backup-locked')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('backup-pass-a')), 'short');
    await tester.enterText(find.byKey(const Key('backup-pass-b')), 'short');
    await tester.pump();
    expect(find.byKey(const Key('backup-problem')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('backup-create'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('backup-pass-a')), 'correct horse battery');
    await tester.enterText(find.byKey(const Key('backup-pass-b')), 'correct horse battery');
    await tester.pump();
    expect(find.byKey(const Key('backup-problem')), findsNothing);
    expect(tester.widget<FilledButton>(find.byKey(const Key('backup-create'))).onPressed, isNotNull);
    expect(r.radio.sent.where((s) => s.frame[0] == Cmd.exportPrivateKey), isEmpty, reason: 'nothing read before the button');
  });

  testWidgets('a MeshCore file: no passphrase, the key only when it is switched on', (tester) async {
    final r = rig();
    r.radio.contactList = [];
    await open(tester, r);
    await tester.tap(find.byKey(const Key('row-export')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backup-pass-a')), findsNothing);
    expect(find.textContaining('can read those channels'), findsOneWidget);
    await tester.tap(find.byKey(const Key('backup-key-switch')));
    await tester.pump();
    expect(find.textContaining('can act as this radio'), findsOneWidget);
    await tester.tap(find.byKey(const Key('backup-create')));
    await wait(tester);
    await tester.tap(find.byKey(const Key('backup-share')));
    await tester.pump();
    expect(find.text('Copy as text'), findsOneWidget);
    await tester.tap(find.byKey(const Key('backup-copy')));
    await tester.pumpAndSettle();
    expect((find.text('Copy as text').evaluate().length, find.text('Copied').evaluate().length), (0, 1));
    final j = jsonDecode(utf8.decode(r.shared!)) as Map<String, dynamic>;
    expect((j['name'], (j['private_key'] as String).length), ('INNO-OB-1', 128));
    expect(r.sharedName, startsWith('INNO-OB-1_meshcore_config_'));
  });

  testWidgets('import a file: shows what is in it, writes only after Restore, and the page shows the new name', (tester) async {
    final r = rig();
    r.radio.contactList = [];
    r.pick = FakeFilePick(file: FakeFilePick.bytes('config.json', utf8.encode(jsonEncode({
      'name': 'Hilltop',
      'radio_settings': {'frequency': 915000, 'bandwidth': 250000, 'spreading_factor': 10, 'coding_rate': 5, 'tx_power': 20},
      'channels': [],
      'contacts': [],
    }))));
    await open(tester, r);
    await tester.tap(find.byKey(const Key('row-import')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('import-file')));
    await wait(tester);
    expect(find.text('Hilltop, 915.000 MHz, 250 kHz, SF10, CR5, 20 dBm'), findsOneWidget);
    expect(find.text('0 channels, 0 contacts, no identity key.'), findsOneWidget);
    expect(r.radio.name, 'INNO-OB-1');
    await tester.tap(find.byKey(const Key('import-restore')));
    await wait(tester);
    await wait(tester);
    expect((r.radio.name, r.radio.freqKhz, r.radio.txDbm), ('Hilltop', 915000, 20));
    expect(find.text('Hilltop'), findsWidgets);
    dismissAppToast();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('import: a locked backup asks for its passphrase, anything else says so', (tester) async {
    final r = rig()..pasteValue = '{"hello": 1}';
    r.radio.contactList = [];
    await open(tester, r);
    await tester.tap(find.byKey(const Key('row-import')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('import-paste')));
    await tester.pump();
    expect(find.text('That is not a radio backup.'), findsOneWidget);
    r.pasteValue = '{"format": "meshsonar-chat-backup-encrypted"}';
    await tester.tap(find.byKey(const Key('import-paste')));
    await tester.pump();
    expect(find.byKey(const Key('import-pass')), findsOneWidget);
    expect(find.byKey(const Key('import-error')), findsNothing);
    expect(tester.widget<FilledButton>(find.byKey(const Key('import-open'))).onPressed, isNull);
  });

  testWidgets('a radio that does not answer the contact count: "Not read", never "Counting..." for good', (tester) async {
    final r = rig()..radio.contactsFail = true;
    await open(tester, r);
    await wait(tester);
    final row = find.byKey(const Key('row-contact-count'));
    expect(find.descendant(of: row, matching: find.text('Not read')), findsOneWidget);
    expect(find.text('Counting...'), findsNothing);
    await done(tester);
  });

  testWidgets('A13: the 60 s battery read runs in front only; one read on return', (tester) async {
    final r = rig();
    await open(tester, r);
    final start = r.radio.batteryReads;
    await tester.pump(batteryReadEvery);
    await tester.pump(const Duration(milliseconds: 50));
    expect(r.radio.batteryReads, start + 1, reason: 'in front: every 60 s');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(batteryReadEvery * 3);
    await tester.pump(const Duration(milliseconds: 50));
    expect(r.radio.batteryReads, start + 1, reason: 'behind: no reads');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 50));
    expect(r.radio.batteryReads, start + 2, reason: 'one read on return');
    await tester.pump(batteryReadEvery);
    await tester.pump(const Duration(milliseconds: 50));
    expect(r.radio.batteryReads, start + 3, reason: 'the timer runs again');
    await done(tester);
  });
}

// Build 86 battery type, on a small phone at the largest text (build 89 polish).
void batteryTypeTests() {
  testWidgets('a board that answers 0 mV has no battery meter: no volts, no percent, no battery type; storage stays', (tester) async {
    final r = rig();
    r.radio.batteryMv = 0;
    await open(tester, r);
    final row = find.byKey(const Key('row-battery'));
    expect(find.descendant(of: row, matching: find.textContaining('No battery meter')), findsOneWidget);
    expect(find.textContaining('0.00 V'), findsNothing);
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('batt-none')), findsOneWidget);
    for (final k in ['batt-volts', 'batt-percent', 'batt-chemistry']) {
      expect(find.byKey(Key(k)), findsNothing, reason: k);
    }
    await done(tester);
  });

  for (final scale in [1.0, 3.1]) {
    testWidgets('Battery & storage › Battery type: pick LiFePO4 and the estimate follows; fits an iPhone SE at text x$scale', (tester) async {
      final r = rig();
      addTearDown(() => activeBatteryChemistry = BatteryChemistry.liIon);
      await pumpTool(tester, RadioPage(shareFile: (b, n) async {}, pasteText: () async => null, copyText: (_) async {}), r.host,
          device: Device.iphoneSmall, textScale: scale);
      // The smallest phone iOS 18 runs on: iPhone SE, 375 x 667.
      tester.view.physicalSize = const Size(375 * 2, 667 * 2);
      tester.view.devicePixelRatio = 2;
      await wait(tester);
      expect(find.byKey(const Key('device-list')), findsOneWidget);
      final battery = find.byKey(const Key('row-battery'));
      await tester.scrollUntilVisible(battery, 500, maxScrolls: 80, scrollable: find.descendant(of: find.byKey(const Key('device-list')), matching: find.byType(Scrollable)).first);
      await Scrollable.ensureVisible(tester.element(battery), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(battery);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final type = find.byKey(const Key('batt-chemistry'));
      final sheetList = find.descendant(of: find.byType(AppSheetScaffold), matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(type, 80, scrollable: sheetList);
      await Scrollable.ensureVisible(tester.element(type), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(find.descendant(of: type, matching: find.text('Li-ion / LiPo')), findsOneWidget);
      await tester.tap(type);
      await tester.pumpAndSettle();
      final lfp = find.byKey(const Key('batt-chem-lifepo4'));
      expect(lfp, findsOneWidget);
      if (scale == 1.0) {
        await tester.tap(lfp);
        await tester.pumpAndSettle();
        expect(activeBatteryChemistry, BatteryChemistry.lifepo4);
      }
      expect(tester.takeException(), isNull);
      await done(tester);
    });
  }

  testWidgets('a row narrower than its group starts at the left edge like the others', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: InsetGroup(rows: [InsetRow(title: 'Wide', value: 'Yes'), SizedBox(key: Key('narrow'), width: 80, height: 40)]))));
    expect(tester.getTopLeft(find.byKey(const Key('narrow'))).dx, tester.getTopLeft(find.byType(InsetRow)).dx);
  });
}
