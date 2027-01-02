import 'dart:async';

// Every page and button of the repeater section against the fake repeater: status, command line, settings with a refresh and a check mark for
// each, the extra tools, the guest pages; large text, dark, phone and tablet sizes. The order and the behaviour are the official MeshCore app's.

import 'package:flutter/cupertino.dart' show CupertinoTextField;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/radio_presets.dart';
import 'package:meshsonar/ui/radios/repeater_admin/admin_identity_page.dart' show NewIdentity;
import 'package:meshsonar/ui/radios/repeater_admin/admin_settings_view.dart' show presetSource;
import 'package:meshsonar/ui/radios/repeater_admin/admin_tool_pages.dart' show defaultPathsMap, pathsMapBuilder;
import 'package:meshsonar/ui/repeaters/neighbour_map.dart' show NeighbourMap;

import '../../support/repeater_admin_fake.dart' show FakeAdminRepeater;
import 'admin_rig.dart';

const _andy = 'a9b1acd3a408';

class _Presets implements CommunityPresetSource {
  @override
  Future<List<CommunityPreset>> fetch() async => const [CommunityPreset(title: 'EU/UK (Narrow)', freqMhz: 869.618, bwKhz: 62.5, sf: 8, cr: 8)];
}

void main() {
  setUp(() => pathsMapBuilder = (_, {neighbours = false}) => neighbours ? const SizedBox(key: Key('both-maps'), height: 200) : const SizedBox(key: Key('paths-map'), height: 200));
  tearDown(() {
    pathsMapBuilder = defaultPathsMap;
    presetSource = HttpCommunityPresetSource.new;
  });

  List<String> sets(AdminRig rig) => [for (final c in rig.rep.received) if (c.startsWith('set ')) c];

  group('login', () {
    adminTest('no password logs in as a guest where the owner allows it, a password as the admin', (tester) async {
      final rig = await openAdmin(tester, login: false, setup: (r) => r.guestPassword = '');
      expect(find.text('Authentication required'), findsOneWidget);
      expect(find.byKey(const Key('tab-status')), findsNothing);
      await tapKey(tester, 'login-go');
      await pumpUntilFound(tester, find.byKey(const Key('role-guest')));
      expect(rig.controller.isAdmin, isFalse);
    });

    adminTest('the admin password opens Status, Command line and Settings', (tester) async {
      final rig = await openAdmin(tester, login: false);
      await tester.enterText(find.byKey(const Key('login-password')), 'secret');
      await tapKey(tester, 'login-go');
      await pumpUntilFound(tester, find.byKey(const Key('role-admin')));
      expect(rig.controller.isAdmin, isTrue);
      for (final t in ['status', 'console', 'settings']) {
        expect(find.byKey(Key('tab-$t')), findsOneWidget);
      }
    });

    adminTest('a wrong password says so and stays; the eye shows what was typed', (tester) async {
      await openAdmin(tester, login: false);
      await tester.enterText(find.byKey(const Key('login-password')), 'nope');
      expect(tester.widget<CupertinoTextField>(find.byKey(const Key('login-password'))).obscureText, isTrue);
      await tapKey(tester, 'login-eye');
      expect(tester.widget<CupertinoTextField>(find.byKey(const Key('login-password'))).obscureText, isFalse);
      await tapKey(tester, 'login-go');
      await pumpUntilFound(tester, find.textContaining('Failed to log in'), rounds: 400);
      expect(find.byKey(const Key('repeater-login')), findsOneWidget);
      await tester.pump(const Duration(seconds: 30));
      expect(find.textContaining('Failed to log in'), findsOneWidget, reason: 'it stays until the next try');
      await tester.enterText(find.byKey(const Key('login-password')), 'secret');
      await tapKey(tester, 'login-go');
      expect(find.textContaining('Failed to log in'), findsNothing);
      await pumpUntilFound(tester, find.byKey(const Key('tab-status')));
    });

    adminTest('both maps open from the login page without a login', (tester) async {
      final rig = await openAdmin(tester, login: false, h: 844);
      expect(find.text('Neighbors and paths maps').hitTestable(), findsOneWidget, reason: 'seen without scrolling');
      final sent = rig.radio.sentFrames.length;
      await tapKey(tester, 'login-maps');
      expect(find.byKey(const Key('both-maps')), findsOneWidget);
      expect(rig.radio.sentFrames.length, sent);
    });
  });

  group('refresh', () {
    adminTest('opening the tabs asks the repeater for nothing', (tester) async {
      final rig = await openAdmin(tester);
      final sent = rig.radio.sentFrames.length;
      for (final t in ['settings', 'console', 'status']) {
        await tapTab(tester, t);
      }
      expect(rig.rep.received, isEmpty);
      expect(rig.radio.sentFrames.length, sent);
    });

    adminTest('the refresh icon of a setting reads only that setting, into its field', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      expect(fieldText(tester, 'field-name'), 'INNO-OB-2', reason: 'the name the app knows it by');
      expect(rig.rep.received, isEmpty);
      await refresh(tester, rig, 'setting:name');
      expect(rig.rep.received, ['get name']);
      expect(fieldText(tester, 'field-name'), 'INNO-OB-2');
      await refresh(tester, rig, 'setting:radio');
      expect(rig.rep.received, ['get name', 'get radio']);
      expect(fieldText(tester, 'radio-freq'), '910.525');
      expect(find.text('62.5 kHz'), findsOneWidget);
    });

    adminTest('a wrong value: the reason stays under the field until the next try', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      await tester.enterText(find.byKey(const Key('radio-freq')), '910.525');
      await tester.tap(find.byKey(const Key('save-setting:radio')));
      await tester.pump(const Duration(seconds: 10));
      expect(find.text('Refresh first, or fill in all four.'), findsOneWidget);
      expect(rig.rep.received, isEmpty);
      await refresh(tester, rig, 'setting:radio');
      expect(find.byKey(const Key('field-problem')), findsNothing);
    });

    adminTest('no answer: the section says so, and the next refresh works', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      rig.rep.dropAllReplies = true;
      await refresh(tester, rig, 'setting:name');
      expect(find.byKey(const Key('problem-setting:name')), findsOneWidget);
      rig.rep.dropAllReplies = false;
      await refresh(tester, rig, 'setting:name');
      expect(find.byKey(const Key('problem-setting:name')), findsNothing);
      expect(fieldText(tester, 'field-name'), 'INNO-OB-2');
    });

    adminTest('two refreshes tapped together: both arrive', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      await tester.tap(find.byKey(const Key('refresh-setting:name')));
      await tester.tap(find.byKey(const Key('refresh-setting:radio')));
      await answered(tester, rig);
      expect(rig.rep.received, ['get name', 'get radio']);
      expect(fieldText(tester, 'field-name'), 'INNO-OB-2');
      expect(fieldText(tester, 'radio-freq'), '910.525');
    });
  });

  group('settings', () {
    adminTest('the tools are the official ones in the official order, then ours', (tester) async {
      await openAdmin(tester);
      await tapTab(tester, 'settings');
      const tools = [
        'owner', 'advert', 'intervals', 'position', 'clock', 'access', 'admin-password', 'guest-password', 'identity', 'regions', 'neighbours', 'paths', //
        'network', 'repeat', 'telemetry', 'more', 'reboot', 'version',
      ];
      final y = [for (final t in tools) tester.getTopLeft(find.byKey(Key('tool-$t'))).dy];
      expect(y, [...y]..sort());
    });

    adminTest('rename: the check mark saves at once and the title follows', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      await tester.enterText(find.byKey(const Key('field-name')), 'Hilltop 2');
      await save(tester, rig, 'setting:name');
      expect(rig.rep.name, 'Hilltop 2');
      expect(find.text('Hilltop 2'), findsWidgets);
    });

    adminTest('a name MeshCore refuses is not sent', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      await tester.enterText(find.byKey(const Key('field-name')), 'Bad:Name');
      await save(tester, rig, 'setting:name');
      expect(find.textContaining('not allowed'), findsOneWidget);
      expect(sets(rig), isEmpty);
    });

    adminTest('the public key can be copied', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      await tapKey(tester, 'copy-key');
      expect(copied, rig.rep.keyHex);
    });

    adminTest('radio: a preset fills the four fields, the check mark sends them once, then it wants a reboot', (tester) async {
      presetSource = _Presets.new;
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      await tapKey(tester, 'radio-preset');
      expect(find.textContaining('This region'), findsOneWidget);
      await tester.tap(find.text('EU/UK (Narrow)'));
      await frames(tester);
      expect(fieldText(tester, 'radio-freq'), '869.618');
      await save(tester, rig, 'setting:radio');
      expect(sets(rig), ['set radio 869.618,62.5,8,8']);
      expect(rig.rep.rebootCount, 0);
      await tapKey(tester, 'reboot-banner-go');
      await tester.tap(find.byKey(const Key('dash-reboot-confirm')));
      await pumpUntil(tester, () => rig.rep.rebootCount == 1);
      expect(rig.rep.rebootCount, 1);
    });

    adminTest('radio: nothing is sent while a field is empty', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      await save(tester, rig, 'setting:radio');
      expect(sets(rig), isEmpty);
    });

    adminTest('Advert sends one flood advert; Version shows the firmware', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      await tapKey(tester, 'tool-advert');
      await answered(tester, rig);
      expect(rig.rep.adverts, ['flood']);
      await pumpUntilFound(tester, find.text('Advert sent.'));
      expect(find.text('Advert sent.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tapKey(tester, 'tool-version');
      await answered(tester, rig);
      expect(find.textContaining('Firmware version: v'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('tool-version')), matching: find.textContaining(RegExp(r'^v\d'))), findsOneWidget,
          reason: 'the message is gone after five seconds, the version stays on its row');
    });

    adminTest('Reboot asks first', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      await tapKey(tester, 'tool-reboot');
      expect(rig.rep.rebootCount, 0);
      await tester.tap(find.byKey(const Key('dash-reboot-confirm')));
      await pumpUntil(tester, () => rig.rep.rebootCount == 1);
      expect(rig.rep.rebootCount, 1);
    });
  });

  group('tools', () {
    adminTest('owner info: read, change, save', (tester) async {
      final rig = await openAdmin(tester, setup: (r) => r.prefs['owner.info'] = 'Andy|Columbus');
      await openTool(tester, rig, 'owner');
      await refresh(tester, rig, 'setting:owner.info');
      expect(fieldText(tester, 'field-owner.info'), contains('Columbus'));
      await tester.enterText(find.byKey(const Key('field-owner.info')), 'ask on Discord');
      await save(tester, rig, 'setting:owner.info');
      expect(rig.rep.prefs['owner.info'], 'ask on Discord');
    });

    adminTest('advert intervals: each has its own refresh and check mark', (tester) async {
      final rig = await openAdmin(tester);
      await openTool(tester, rig, 'intervals');
      await refresh(tester, rig, 'setting:advert.interval');
      expect(rig.rep.received, ['get advert.interval']);
      await tester.enterText(find.byKey(const Key('field-flood.advert.interval')), '24');
      await save(tester, rig, 'setting:flood.advert.interval');
      expect(rig.rep.prefs['flood.advert.interval'], '24');
      expect(sets(rig), ['set flood.advert.interval 24']);
    });

    adminTest('position: get from repeater fills both, the check mark saves both and closes', (tester) async {
      final rig = await openAdmin(tester);
      await openTool(tester, rig, 'position');
      await save(tester, rig, 'page');
      expect(sets(rig), isEmpty, reason: 'nothing entered');
      await tapKey(tester, 'position-load');
      await answered(tester, rig);
      expect(double.parse(fieldText(tester, 'position-lat')), closeTo(double.parse(rig.rep.prefs['lat']!), 0.001));
      expect(find.byKey(const Key('position-map')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('position-lat')), '40.12345');
      await tester.enterText(find.byKey(const Key('position-lon')), '-82.54321');
      await save(tester, rig, 'page');
      await pumpUntil(tester, () => find.byKey(const Key('position-lat')).evaluate().isEmpty);
      expect((rig.rep.prefs['lat'], rig.rep.prefs['lon']), ('40.12345', '-82.54321'));
    });

    for (final (tool, what) in [('admin-password', 'admin'), ('guest-password', 'guest')]) {
      adminTest('$what password: masked, saved, closed, never shown', (tester) async {
        final rig = await openAdmin(tester);
        await openTool(tester, rig, tool);
        expect(tester.widget<EditableText>(find.byType(EditableText)).obscureText, isTrue);
        await tester.enterText(find.byKey(const Key('new-password')), 'hunter22');
        await save(tester, rig, 'page');
        await pumpUntil(tester, () => find.byKey(const Key('new-password')).evaluate().isEmpty);
        expect(what == 'admin' ? rig.rep.adminPassword : rig.rep.guestPassword, 'hunter22');
        expect(find.textContaining('hunter22'), findsNothing);
      });
    }

    adminTest('an empty guest password lets anyone in as a guest; an empty admin password is refused', (tester) async {
      final rig = await openAdmin(tester);
      await openTool(tester, rig, 'guest-password');
      await save(tester, rig, 'page');
      await pumpUntil(tester, () => rig.rep.guestPassword.isEmpty);
      expect(rig.rep.guestPassword, '');
      await pumpUntil(tester, () => find.byKey(const Key('new-password')).evaluate().isEmpty);
      await tester.pump(const Duration(seconds: 5));
      await openTool(tester, rig, 'admin-password');
      await save(tester, rig, 'page');
      expect(rig.rep.adminPassword, 'secret');
      expect(find.byKey(const Key('new-password')), findsOneWidget);
    });

    adminTest('a wait of more than five seconds shows under the title, not only as a spinner', (tester) async {
      final start = DateTime.now();
      var later = Duration.zero;
      final rig = await openAdmin(tester, clock: () => start.add(later));
      await tapTab(tester, 'settings');
      await openTool(tester, rig, 'repeat');
      String under() => tester.widget<Text>(find.byKey(const Key('admin-name')).last).data!;
      rig.rep.dropAllReplies = true;
      await tester.tap(find.byKey(const Key('refresh-setting:repeat')));
      await replyArrives(tester);
      expect(under(), 'INNO-OB-2');
      later = const Duration(seconds: 9);
      await tester.pump(const Duration(seconds: 1));
      expect(under(), matches(r'^(Waiting for an answer|Try 2 of 3.*)… \d+ s$'));
      rig.rep.dropAllReplies = false;
    });

    adminTest('a password whose answer is lost says what to do: it cannot be read', (tester) async {
      final rig = await openAdmin(tester, setup: (r) => r.dropOncePrefix = 'password ');
      await tapTab(tester, 'settings');
      await openTool(tester, rig, 'admin-password');
      await tester.enterText(find.byType(EditableText).first, 'fixture-two');
      await tapKey(tester, 'page-save');
      await pumpUntilFound(tester, find.textContaining('Save again to be sure.'), rounds: 400);
      expect(find.text('No answer. It has the old password or the new one. Save again to be sure.'), findsWidgets);
      await tapKey(tester, 'page-save');
      await answered(tester, rig);
      await pumpUntilFound(tester, find.text('Password saved.'));
      expect(rig.rep.received.where((c) => c == 'password fixture-two').length, 2);
      expect(rig.controller.session.toString(), contains('admin: true'));
    });

    adminTest('network settings: path hash size and default region', (tester) async {
      final rig = await openAdmin(tester);
      await openTool(tester, rig, 'network');
      await refresh(tester, rig, 'setting:path.hash.mode');
      await tapKey(tester, 'field-path.hash.mode');
      await tester.tap(find.textContaining('3').last);
      await frames(tester);
      await save(tester, rig, 'setting:path.hash.mode');
      expect(rig.rep.prefs['path.hash.mode'], '2');
      await refresh(tester, rig, 'default-region');
      expect(fieldText(tester, 'field-default-region'), 'cmh');
      await tester.enterText(find.byKey(const Key('field-default-region')), '');
      await save(tester, rig, 'default-region');
      expect(rig.rep.defaultRegion, isNull);
    });

    adminTest('repeat settings: Disable and Enable work at once', (tester) async {
      final rig = await openAdmin(tester);
      await openTool(tester, rig, 'repeat');
      expect(find.text('Repeat mode: Unknown'), findsOneWidget);
      await refresh(tester, rig, 'setting:repeat');
      expect(find.text('Repeat mode: On'), findsOneWidget);
      await tapKey(tester, 'repeat-off');
      await answered(tester, rig);
      expect(rig.rep.prefs['repeat'], 'off');
      expect(find.text('Repeat mode: Off'), findsOneWidget);
      await tapKey(tester, 'repeat-on');
      await answered(tester, rig);
      expect(rig.rep.prefs['repeat'], 'on');
    });

    adminTest('telemetry loads when it opens', (tester) async {
      final rig = await openAdmin(tester);
      await openTool(tester, rig, 'telemetry');
      expect(find.textContaining('Updated: '), findsOneWidget);
      expect(find.text('Channel 1'), findsOneWidget);
      expect(find.textContaining('3.86 V'), findsOneWidget);
      await refresh(tester, rig, 'telemetry');
      expect(find.text('Channel 1'), findsOneWidget);
    });

    adminTest('paths opens the map and asks the repeater for nothing', (tester) async {
      final rig = await openAdmin(tester);
      await openTool(tester, rig, 'paths');
      expect(find.byKey(const Key('paths-map')), findsOneWidget);
      expect(rig.rep.received, isEmpty);
    });

    adminTest('more settings: each reads and saves on its own', (tester) async {
      final rig = await openAdmin(tester, h: 9000);
      await openTool(tester, rig, 'more');
      expect(rig.rep.received, isEmpty);
      await refresh(tester, rig, 'setting:tx');
      expect(rig.rep.received, ['get tx']);
      await tester.enterText(find.byKey(const Key('field-tx')), '20');
      await save(tester, rig, 'setting:tx');
      expect(rig.rep.prefs['tx'], '20');
      await refresh(tester, rig, 'setting:dutycycle');
      expect(fieldText(tester, 'field-dutycycle'), '50');
    });

    adminTest('a room server is never called a repeater', (tester) async {
      void none(String where) => expect(find.textContaining(RegExp('repeater', caseSensitive: false)), findsNothing, reason: where);
      final rig = await openAdmin(tester, room: true, login: false, h: 9000);
      none('login');
      await tester.enterText(find.byKey(const Key('login-password')), 'secret');
      await tapKey(tester, 'login-go');
      await pumpUntilFound(tester, find.byKey(const Key('role-admin')));
      none('status');
      await tapKey(tester, 'tab-console');
      none('command line');
      await tapKey(tester, 'tab-settings');
      none('settings');
      await openTool(tester, rig, 'more');
      none('more settings');
      await tapKey(tester, 'field-allow.read.only');
      await frames(tester);
      expect(find.text('Guests may read'), findsNWidgets(2), reason: 'the heading and the list to pick from');
      await tester.tap(find.byKey(const Key('pick-On')));
      await frames(tester);
      rig.rep.errorOncePrefix = 'set tx';
      await tester.enterText(find.byKey(const Key('field-tx')), '20');
      await save(tester, rig, 'setting:tx');
      expect(find.textContaining('The room refused it'), findsWidgets);
      none('a refused save');
    });

    adminTest('more settings on old firmware: nothing vanishes, and every value stays with its own setting', (tester) async {
      final rig = await openAdmin(tester, h: 9000, gateByFirmware: true, setup: (r) => r.unknownSettings.addAll(['dutycycle', 'advert.loc']));
      await openTool(tester, rig, 'more');
      await refresh(tester, rig, 'setting:txdelay');
      final delay = fieldText(tester, 'field-txdelay');
      expect(delay, isNotEmpty);
      await tester.enterText(find.byKey(const Key('field-direct.txdelay')), '0.3');
      expect(find.byKey(const Key('field-af')), findsNothing);
      for (final k in ['dutycycle', 'advert.loc']) {
        final at = tester.getTopLeft(find.byKey(Key('refresh-setting:$k')));
        await refresh(tester, rig, 'setting:$k');
        expect(tester.widget<Text>(find.byKey(Key('problem-setting:$k'))).data, 'Its firmware does not have this.');
        expect(tester.getTopLeft(find.byKey(Key('refresh-setting:$k'))), at, reason: 'it stays under the finger');
      }
      expect(fieldText(tester, 'field-dutycycle'), '');
      expect(fieldText(tester, 'field-af'), '', reason: 'what old firmware has instead, right under it');
      expect(fieldText(tester, 'field-txdelay'), delay);
      expect(fieldText(tester, 'field-direct.txdelay'), '0.3');
    });

    adminTest('a save that failed says why under the setting until it is read again', (tester) async {
      final rig = await openAdmin(tester, h: 9000, setup: (r) => r.errorOncePrefix = 'set tx');
      await openTool(tester, rig, 'more');
      await tester.enterText(find.byKey(const Key('field-tx')), '20');
      await save(tester, rig, 'setting:tx');
      await tester.pump(const Duration(seconds: 30));
      final why = find.byKey(const Key('problem-setting:tx'));
      expect(tester.widget<Text>(why).data, startsWith('The repeater refused it'));
      await refresh(tester, rig, 'setting:tx');
      expect(why, findsNothing);
      expect(fieldText(tester, 'field-tx'), rig.rep.prefs['tx']);
      rig.radio.drop();
      await tester.enterText(find.byKey(const Key('field-tx')), '21');
      await save(tester, rig, 'setting:tx');
      await tester.pump(const Duration(seconds: 30));
      expect(tester.widget<Text>(why).data, 'Your radio disconnected before the repeater answered. Refresh to see what it has.');
    });

    adminTest('position, password and default region: a drop before the answer stays on the page', (tester) async {
      Future<void> lost(String tool, Future<void> Function(AdminRig rig) edit, String says) async {
        final rig = await openAdmin(tester, h: 2000);
        await openTool(tester, rig, tool);
        rig.radio.drop();
        await edit(rig);
        await tester.pump(const Duration(seconds: 30));
        expect(find.text('Your radio disconnected before the repeater answered. $says'), findsOneWidget, reason: tool);
        await tester.pumpWidget(const SizedBox());
      }

      await lost('position', (rig) async {
        await tester.enterText(find.byKey(const Key('position-lat')), '40.1');
        await tester.enterText(find.byKey(const Key('position-lon')), '-83.1');
        await save(tester, rig, 'page');
      }, 'Get the position from the repeater to see what it has.');
      await lost('guest-password', (rig) async {
        await tester.enterText(find.byKey(const Key('new-password')), 'test1');
        await save(tester, rig, 'page');
      }, 'It has the old password or the new one.');
      await lost('network', (rig) async {
        await tester.enterText(find.byKey(const Key('field-default-region')), 'cmh');
        await save(tester, rig, 'default-region');
      }, 'Refresh to see what it has.');
    });

    adminTest('observer uplink is read only: connections shown, credentials never', (tester) async {
      final rig = await openAdmin(tester, h: 9000, setup: (r) {
        r.isObserver = true;
        r.firmware = 'v1.17.1.5-observer-7403067 (Build: 4 Oct 2026)';
      });
      await tester.runAsync(() => rig.controller.loadFirmware());
      await openTool(tester, rig, 'more');
      await refresh(tester, rig, 'observer');
      expect(find.textContaining('5. custom'), findsOneWidget);
      expect(rig.rep.received.any((c) => c.contains('password') || c.contains('token')), isFalse);
      expect(find.textContaining('secret'), findsNothing);
    });
  });

  group('identity key', () {
    adminTest('a new key whose answer is lost: the page keeps the keys and says to save again', (tester) async {
      final rig = await openAdmin(tester, setup: (r) => r.dropOncePrefix = 'set prv.key');
      await tapTab(tester, 'settings');
      await openTool(tester, rig, 'identity');
      await tapKey(tester, 'identity-random');
      await pumpUntil(tester, () => fieldText(tester, 'identity-public').isNotEmpty);
      final pub = fieldText(tester, 'identity-public');
      await tapKey(tester, 'page-save');
      await frames(tester);
      await tester.tap(find.byKey(const Key('identity-confirm')));
      await pumpUntil(tester, () => rig.controller.notices['identity'] != null, rounds: 400);
      await tester.pump(const Duration(seconds: 10));
      expect(find.text('No answer. It may have the new key now. Keep the keys and save again to be sure.'), findsOneWidget);
      expect(fieldText(tester, 'identity-public'), pub);
    });

    test('a seed gives the key pair of RFC 8032, the private key expanded as MeshCore keeps it', () async {
      // RFC 8032, 7.1, test 1.
      final id = await NewIdentity.fromSeed([
        for (var i = 0; i < 64; i += 2) int.parse('9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60'.substring(i, i + 2), radix: 16),
      ]);
      expect(id.publicKey, 'd75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a');
      expect(id.privateKey, startsWith('307c83864f2833cb427a2ef1c00a013cfdff2768d980c0a3a520f006904de94f'));
      expect(id.privateKey.length, 128);
    });

    adminTest('random, then the check mark: asks, sends it once, offers the reboot, adds the new contact', (tester) async {
      final rig = await openAdmin(tester);
      await openTool(tester, rig, 'identity');
      await tapKey(tester, 'page-save');
      expect(rig.rep.newPrivateKey, isNull, reason: 'no key yet');
      await tester.pump(const Duration(seconds: 5));
      await tapKey(tester, 'identity-random');
      await pumpUntil(tester, () => fieldText(tester, 'identity-public').isNotEmpty);
      final prv = fieldText(tester, 'identity-private');
      await tapKey(tester, 'page-save');
      expect(rig.rep.newPrivateKey, isNull, reason: 'asked first');
      await tester.tap(find.byKey(const Key('identity-confirm')));
      await pumpUntilFound(tester, find.byKey(const Key('dash-reboot-confirm')));
      expect(rig.rep.newPrivateKey, prv);
      await tester.tap(find.byKey(const Key('dash-reboot-confirm')));
      await pumpUntilFound(tester, find.byKey(const Key('repeater-login')));
      expect(rig.rep.rebootCount, 1);
      expect(find.text('It has a new key now. Log in from its new contact.'), findsOneWidget);
    });

    adminTest('a seed that is too short is refused; a prefix finds a key that starts with it', (tester) async {
      final rig = await openAdmin(tester);
      await openTool(tester, rig, 'identity');
      await tapKey(tester, 'identity-from-seed');
      await tester.enterText(find.byKey(const Key('sheet-text')), 'abcd');
      await tester.tap(find.byKey(const Key('sheet-done')));
      await replyArrives(tester);
      await frames(tester);
      expect(find.textContaining('A seed is 64 characters'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('sheet-text')), '9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60');
      await tester.tap(find.byKey(const Key('sheet-done')));
      await replyArrives(tester);
      await frames(tester);
      await pumpUntil(tester, () => fieldText(tester, 'identity-public').isNotEmpty);
      expect(fieldText(tester, 'identity-public'), startsWith('d75a98'));
      await tapKey(tester, 'identity-prefix');
      await tester.enterText(find.byKey(const Key('sheet-text')), 'a');
      await tester.tap(find.byKey(const Key('sheet-done')));
      await replyArrives(tester);
      await frames(tester);
      await pumpUntil(tester, () => fieldText(tester, 'identity-public').startsWith('a'), rounds: 1500);
      expect(fieldText(tester, 'identity-public'), startsWith('a'));
    });
  });

  group('neighbors', () {
    const north = '1bcee248';
    KnownPlaces places() => (p) => p.startsWith(north) || north.startsWith(p) ? (key: '$north${'0' * 56}', lat: 40.08, lon: -83.03) : (key: null, lat: p.startsWith('df') ? 40.05 : null, lon: p.startsWith('df') ? -82.91 : null);

    adminTest('loads when it opens: the map first, then the list', (tester) async {
      final rig = await openAdmin(tester, h: 844, places: places());
      await openTool(tester, rig, 'neighbours');
      expect(find.byType(NeighbourMap), findsOneWidget);
      expect(find.text('Hilltop North'), findsWidgets);
      await tapTab(tester, 'list');
      expect(find.text('Hilltop North'), findsOneWidget);
      expect(find.text('Water Tower'), findsOneWidget);
      expect(find.text('7.75 dB'), findsOneWidget);
    });

    adminTest('order, refresh, discover', (tester) async {
      final rig = await openAdmin(tester);
      await openTool(tester, rig, 'neighbours');
      await tapTab(tester, 'list');
      await tapKey(tester, 'neighbour-order');
      await tester.tap(find.byKey(const Key('order-weakest')));
      await frames(tester);
      final list = rig.controller.sortedNeighbours!;
      expect([for (final n in list) n.snrDb], [for (final n in list) n.snrDb]..sort());
      await refresh(tester, rig, 'neighbours');
      await tapKey(tester, 'admin-menu');
      await tester.tap(find.byKey(const Key('neighbours-discover')));
      await answered(tester, rig);
      expect(rig.rep.received, ['discover.neighbors']);
    });

    adminTest('remove one, then all after a question', (tester) async {
      final rig = await openAdmin(tester);
      await openTool(tester, rig, 'neighbours');
      await tapTab(tester, 'list');
      final before = rig.rep.neighbours.length;
      await tapKey(tester, 'neighbour-menu-$north');
      await tester.tap(find.byKey(const Key('neighbour-remove-$north')));
      await answered(tester, rig);
      expect(rig.rep.neighbours.length, before - 1);
      expect(find.byKey(const Key('neighbour-$north')), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tapKey(tester, 'admin-menu');
      await tester.tap(find.byKey(const Key('neighbours-remove-all')));
      await frames(tester);
      expect(rig.rep.neighbours, isNotEmpty, reason: 'asked first');
      await tester.tap(find.byKey(const Key('remove-all-confirm')));
      await answered(tester, rig);
      expect(rig.rep.neighbours, isEmpty);
    });

    adminTest('a remove whose answer is lost still shows, and remove all goes on after one', (tester) async {
      final rig = await openAdmin(tester);
      await openTool(tester, rig, 'neighbours');
      await tapTab(tester, 'list');
      expect(rig.rep.neighbours.length, greaterThan(2));
      rig.rep.dropOncePrefix = 'neighbor.remove';
      await tapKey(tester, 'neighbour-menu-$north');
      await tester.tap(find.byKey(const Key('neighbour-remove-$north')));
      await pumpUntil(tester, () => !rig.controller.neighbours!.any((n) => n.prefixHex == north), rounds: 600);
      await frames(tester);
      expect(find.byKey(const Key('neighbour-$north')), findsNothing);
      expect(rig.rep.received, ['neighbor.remove $north']);

      final left = rig.rep.neighbours.length;
      rig.rep.dropOncePrefix = 'neighbor.remove';
      await tester.pump(const Duration(seconds: 5));
      await tapKey(tester, 'admin-menu');
      await tester.tap(find.byKey(const Key('neighbours-remove-all')));
      await frames(tester);
      await tester.tap(find.byKey(const Key('remove-all-confirm')));
      await pumpUntil(tester, () => rig.controller.neighbours!.isEmpty, rounds: 900);
      expect(rig.rep.neighbours, isEmpty);
      expect(rig.rep.received.length, 1 + left);
    });

    adminTest('none: says why', (tester) async {
      final rig = await openAdmin(tester, setup: (r) => r.neighbours.clear());
      await openTool(tester, rig, 'neighbours');
      expect(find.text('No neighbors yet'), findsOneWidget);
    });

    adminTest('no answer: Retry loads it', (tester) async {
      final rig = await openAdmin(tester);
      rig.rep.inRange = false;
      await openTool(tester, rig, 'neighbours');
      await pumpUntilFound(tester, find.byKey(const Key('neighbours-retry')), rounds: 600);
      rig.rep.inRange = true;
      await tapKey(tester, 'neighbours-retry');
      await answered(tester, rig);
      expect(find.byKey(const Key('neighbours-count')), findsOneWidget);
    });
  });

  group('stats push', () {
    void has(FakeAdminRepeater r) => r.push = {'on': 'on', 'interval': '360m', 'neighbors': '24', 'alerts': 'on', 'path': 'zero', 'fields': 'basic'};

    adminTest('it loads, and the check mark sends only what changed', (tester) async {
      final rig = await openAdmin(tester, setup: has);
      await openTool(tester, rig, 'push');
      await pumpUntilFound(tester, find.byKey(const Key('push-on')));
      expect(find.text('6 hours'), findsOneWidget);
      await tapKey(tester, 'push-field-link');
      await tapKey(tester, 'push-alerts');
      await save(tester, rig, 'page');
      expect(rig.rep.received.where((c) => c.contains('push')), ['get push', 'set push.fields basic,link', 'set push.alerts off']);
      expect(rig.controller.push!.fields, {'basic', 'link'});
      await tester.pump(const Duration(seconds: 5));
      await tapKey(tester, 'push-now');
      await answered(tester, rig);
      expect(rig.rep.received.last, 'push now');
    });

    adminTest('firmware without it says so and offers nothing to change', (tester) async {
      final rig = await openAdmin(tester);
      await openTool(tester, rig, 'push');
      await pumpUntilFound(tester, find.text('This firmware does not have it'));
      expect(find.byKey(const Key('push-on')), findsNothing);
      expect(rig.rep.received.where((c) => c.contains('push')), ['get push']);
    });
  });

  group('regions', () {
    adminTest('the regions stay when the default region does not answer, and the page says so', (tester) async {
      final rig = await openAdmin(tester, setup: (r) => r.dropPrefix = 'region default');
      await tapTab(tester, 'settings');
      await openTool(tester, rig, 'regions');
      await pumpUntilFound(tester, find.byKey(const Key('regions-problem')), rounds: 600);
      expect(find.byKey(const Key('region-cmh')), findsOneWidget);
      expect(find.textContaining('No answer after 3 tries'), findsOneWidget);
    });

    adminTest('a change whose answer is lost still shows: the list is read again, the command is not', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      await openTool(tester, rig, 'regions');
      await pumpUntilFound(tester, find.byKey(const Key('region-menu-cmh')));
      await pumpUntil(tester, () => !rig.controller.loadingRegions);
      rig.rep.dropOncePrefix = 'region denyf';
      await tapKey(tester, 'region-menu-cmh');
      await tester.tap(find.byKey(const Key('flood-cmh')));
      await pumpUntilFound(tester, find.textContaining('Flood denied • Default'), rounds: 600);
      expect(find.textContaining('Flood denied • Default'), findsOneWidget);
      expect(find.byKey(const Key('regions-unsaved')), findsOneWidget);
      expect(rig.rep.received.where((c) => c == 'region denyf cmh').length, 1);
    });

    adminTest('deny, add, delete, default, and the check mark that keeps it all', (tester) async {
      final rig = await openAdmin(tester);
      bool? flood(String n) => rig.rep.regions.where((r) => r.name == n).firstOrNull?.floodAllowed;
      await openTool(tester, rig, 'regions');
      expect(find.text('Packets without a region'), findsOneWidget);
      expect(find.byKey(const Key('regions-unsaved')), findsNothing);
      await tapKey(tester, 'region-menu-cmh');
      await tester.tap(find.byKey(const Key('flood-cmh')));
      await answered(tester, rig);
      expect(flood('cmh'), isFalse);
      expect(find.byKey(const Key('regions-unsaved')), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));

      await tapKey(tester, 'admin-menu');
      await tester.tap(find.byKey(const Key('region-add')));
      await frames(tester);
      await tester.enterText(find.byKey(const Key('sheet-text')), 'us-oh');
      await tester.tap(find.byKey(const Key('sheet-done')));
      await replyArrives(tester);
      await frames(tester);
      await answered(tester, rig);
      expect(flood('us-oh'), isNotNull);
      await pumpUntilFound(tester, find.byKey(const Key('region-us-oh')));
      await tester.pump(const Duration(seconds: 5));

      await save(tester, rig, 'page');
      expect(rig.rep.regionSaves, 1);
      expect(find.byKey(const Key('regions-unsaved')), findsNothing);
      await tester.pump(const Duration(seconds: 5));

      await tapKey(tester, 'region-menu-us-oh');
      await tester.tap(find.byKey(const Key('delete-us-oh')));
      await answered(tester, rig);
      expect(flood('us-oh'), isNull);
      await tester.pump(const Duration(seconds: 5));

      await tapKey(tester, 'admin-menu');
      await tester.tap(find.byKey(const Key('region-default')));
      await frames(tester);
      expect(fieldText(tester, 'sheet-text'), 'cmh');
      await tester.enterText(find.byKey(const Key('sheet-text')), '');
      await tester.tap(find.byKey(const Key('sheet-done')));
      await replyArrives(tester);
      await frames(tester);
      await answered(tester, rig);
      expect(rig.rep.defaultRegion, isNull);
    });
  });

  group('access', () {
    adminTest('the list loads, your own radio has no menu, a role is changed, access is revoked', (tester) async {
      final rig = await openAdmin(tester, setup: (r) {
          r.acl['$_andy${'11' * 26}'] = 3;
          r.push = {'on': 'on', 'interval': '360m', 'neighbors': '24', 'alerts': 'on', 'path': 'path', 'fields': 'basic,link'};
        });
      await openTool(tester, rig, 'access');
      final mine = rig.radio.keyHex.substring(0, 12);
      expect(find.text('Your radio'), findsOneWidget);
      expect(find.byKey(Key('acl-menu-$mine')), findsNothing);
      await tapKey(tester, 'acl-menu-$_andy');
      await tester.tap(find.byKey(const Key('acl-edit-$_andy')));
      await frames(tester);
      await tapKey(tester, 'role-readOnly');
      await save(tester, rig, 'page');
      await pumpUntil(tester, () => find.byKey(const Key('role-readOnly')).evaluate().isEmpty);
      expect(rig.rep.acl['$_andy${'11' * 26}'], 1);
      expect(find.text('Access: Read only'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tapKey(tester, 'acl-menu-$_andy');
      await tester.tap(find.byKey(const Key('acl-revoke-$_andy')));
      await answered(tester, rig);
      expect(rig.rep.acl.length, 1);
      expect(find.byKey(const Key('acl-$_andy')), findsNothing);
    });

    adminTest('add a user from the contacts', (tester) async {
      final rig = await openAdmin(tester);
      await openTool(tester, rig, 'access');
      await tapKey(tester, 'access-add');
      await tester.enterText(find.byKey(const Key('contact-search')), 'an');
      await tester.pump();
      expect(find.text('Greg'), findsNothing);
      await tester.tap(find.byKey(const Key('contact-a9b1acd3')));
      await frames(tester);
      await tapKey(tester, 'role-admin');
      await save(tester, rig, 'page');
      await pumpUntil(tester, () => rig.rep.acl.length == 2);
      expect(rig.rep.acl['$_andy${'11' * 26}'], 3);
    });
  });

  group('command line', () {
    Future<void> type(WidgetTester tester, String line) async {
      await tester.enterText(find.byKey(const Key('console-input')), line);
      await tester.pump();
    }

    Future<void> send(WidgetTester tester, String line) async {
      await type(tester, line);
      await tester.tap(find.byKey(const Key('console-send')));
      await tester.pump();
    }

    adminTest('typing offers the commands that fit, a tap fills the line, and the value is named', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'console');
      await type(tester, 'get ra');
      expect(find.byKey(const Key('command-get radio')), findsOneWidget);
      await type(tester, 'set tx');
      await tester.tap(find.byKey(const Key('command-set tx')));
      await tester.pump();
      expect(tester.widget<CupertinoTextField>(find.byKey(const Key('console-input'))).controller!.text, 'set tx ');
      expect(find.byKey(const Key('console-hint')), findsOneWidget);
      expect(rig.rep.received, isEmpty, reason: 'nothing is sent before Send');
    });

    adminTest('Command help lists every command and fills the line', (tester) async {
      await openAdmin(tester);
      await tapTab(tester, 'console');
      await tapKey(tester, 'admin-menu');
      await tester.tap(find.byKey(const Key('menu-help')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('all-commands-find')), 'neighb');
      await tester.pump();
      await tester.tap(find.byKey(const Key('command-neighbors')));
      await tester.pumpAndSettle();
      expect(tester.widget<CupertinoTextField>(find.byKey(const Key('console-input'))).controller!.text.trim(), 'neighbors');
    });

    adminTest('the keyboard stays open after a command is sent with its Send key', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'console');
      await tester.tap(find.byKey(const Key('console-input')));
      await type(tester, 'get radio');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await pumpUntilFound(tester, find.text('910.5250244,62.5,7,5'));
      expect(rig.rep.received, isNotEmpty);
      expect(tester.widget<CupertinoTextField>(find.byKey(const Key('console-input'))).focusNode!.hasFocus, isTrue);
      // Seen on a phone: with only a few lines nothing closed the keyboard, and it hid the tabs.
      bool open() => tester.widget<CupertinoTextField>(find.byKey(const Key('console-input'))).focusNode!.hasFocus;
      final log = tester.getRect(find.byKey(const Key('console-away')));
      await tester.tapAt(log.bottomCenter - const Offset(0, 20));
      await tester.pump();
      expect(open(), isFalse, reason: 'a tap beside the text closes it');
      await tester.tap(find.byKey(const Key('console-input')));
      await tester.pump();
      expect(open(), isTrue);
      await tester.dragFrom(log.bottomCenter - const Offset(0, 60), const Offset(0, 40));
      await tester.pump();
      expect(open(), isFalse, reason: 'so does a pull');
    });

    adminTest('a pull closes the keyboard before the first command too', (tester) async {
      final rig = await openAdmin(tester);
      rig.controller.clearCommandLog(); // it is kept between tests
      await tapTab(tester, 'console');
      await tester.tap(find.byKey(const Key('console-input')));
      await tester.pump();
      bool open() => tester.widget<CupertinoTextField>(find.byKey(const Key('console-input'))).focusNode!.hasFocus;
      expect(open(), isTrue);
      await tester.dragFrom(tester.getRect(find.byKey(const Key('console-away'))).topCenter + const Offset(0, 40), const Offset(0, 60));
      await tester.pump();
      expect(open(), isFalse);
    });

    adminTest('the line empties when the command goes out; what is typed meanwhile stays', (tester) async {
      final rig = await openAdmin(tester);
      rig.controller.clearCommandLog(); // it is kept between tests
      await tapTab(tester, 'console');
      String line() => tester.widget<CupertinoTextField>(find.byKey(const Key('console-input'))).controller!.text;
      await send(tester, 'get radio');
      expect(rig.controller.commandRunning, isTrue);
      expect(line(), isEmpty);
      expect(find.text('> get radio'), findsOneWidget, reason: 'it shows before the answer');
      final field = tester.element(find.byKey(const Key('console-input')));
      await type(tester, 'get tx');
      expect(tester.element(find.byKey(const Key('console-input'))), same(field), reason: 'suggestions above it must not cost it the keyboard');
      await pumpUntilFound(tester, find.text('910.5250244,62.5,7,5'));
      await pumpUntil(tester, () => !rig.controller.commandRunning);
      expect(line(), 'get tx');
    });

    adminTest('a command that cannot go out comes back in the line', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'console');
      String line() => tester.widget<CupertinoTextField>(find.byKey(const Key('console-input'))).controller!.text;
      await send(tester, 'set tx 999');
      await tester.pumpAndSettle();
      expect(line(), 'set tx 999');
      expect(rig.rep.received, isEmpty);
    });

    adminTest('leaving before the answer says so; only Cancel says Canceled', (tester) async {
      final rig = await openAdmin(tester);
      final c = rig.controller;
      unawaited(c.runCommand('get radio'));
      await tester.pump();
      unawaited(c.logout());
      await pumpUntil(tester, () => !c.commandRunning);
      expect(c.commandLog.map((l) => l.text), contains('No answer yet when you left the page.'));
      expect(c.commandLog.map((l) => l.text), isNot(contains('Canceled.')));
    });

    adminTest('an answer shows, a risky one asks first; the history can be deleted', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'console');
      await send(tester, 'get radio');
      await pumpUntilFound(tester, find.text('910.5250244,62.5,7,5'));
      await send(tester, 'rebootnow');
      await pumpUntilFound(tester, find.byKey(const Key('console-action-confirm')));
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(rig.rep.rebootCount, 0);
      await tapKey(tester, 'admin-menu');
      await tester.tap(find.byKey(const Key('menu-clear')));
      await frames(tester);
      await tester.tap(find.byKey(const Key('clear-confirm')));
      await frames(tester);
      expect(find.text('910.5250244,62.5,7,5'), findsNothing);
    });

    adminTest('a capital from the keyboard does no harm, and "?" opens the list', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'console');
      await send(tester, 'Get radio');
      await pumpUntil(tester, () => !rig.controller.commandRunning);
      await tester.pump();
      expect(rig.rep.received, ['get radio']);
      await send(tester, '?');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('all-commands')), findsOneWidget);
    });

    adminTest('typed passwords are masked in the history', (tester) async {
      await openAdmin(tester);
      await tapTab(tester, 'console');
      await send(tester, 'password hunter22');
      await pumpUntilFound(tester, find.byKey(const Key('console-action-confirm')));
      await tester.tap(find.byKey(const Key('console-action-confirm')));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();
      expect(find.textContaining('hunter22'), findsNothing);
      expect(find.textContaining('password ••••'), findsOneWidget);
    });
  });

  group('guest', () {
    adminTest('Status and Guest tools: owner info, neighbors, paths, telemetry, and nothing that changes it', (tester) async {
      final rig = await openAdmin(tester, password: 'guest');
      expect(find.byKey(const Key('tab-console')), findsNothing);
      expect(find.byKey(const Key('tab-settings')), findsNothing);
      await tapKey(tester, 'request-status');
      await answered(tester, rig);
      expect(find.byKey(const Key('v-battery')), findsOneWidget);
      await tapTab(tester, 'guest');
      for (final (tool, found) in [('owner', 'about-name'), ('neighbours', 'neighbours-count'), ('paths', 'paths-map'), ('telemetry', 'tele-1-0')]) {
        await tapKey(tester, 'tool-$tool');
        await answered(tester, rig);
        expect(find.byKey(Key(found)), findsOneWidget, reason: tool);
        expect(find.byKey(const Key('admin-menu')), findsNothing, reason: tool);
        await tester.pageBack();
        await frames(tester);
      }
      expect(rig.rep.received, isEmpty);
    });
  });

  group('layout', () {
    for (final cfg in [
      (name: 'iPhone', w: 390.0, h: 844.0, dark: false, scale: 1.0),
      (name: 'small iPhone, dark', w: 375.0, h: 667.0, dark: true, scale: 1.0),
      (name: 'iPad', w: 820.0, h: 1180.0, dark: false, scale: 1.0),
      (name: 'iPhone, text 2.5x', w: 390.0, h: 844.0, dark: false, scale: 2.5),
    ]) {
      adminTest('every page renders without overflow: ${cfg.name}', (tester) async {
        final rig = await openAdmin(tester, w: cfg.w, h: cfg.h, dark: cfg.dark, textScale: cfg.scale, setup: (r) => r.acl['$_andy${'11' * 26}'] = 3);
        await tapKey(tester, 'request-status');
        await answered(tester, rig);
        expect(tester.takeException(), isNull, reason: 'status');
        await tapTab(tester, 'console');
        expect(tester.takeException(), isNull, reason: 'command line');
        await tapTab(tester, 'settings');
        expect(tester.takeException(), isNull, reason: 'settings');
        for (final t in ['owner', 'intervals', 'position', 'access', 'admin-password', 'guest-password', 'identity', 'regions', 'neighbours', 'paths', 'network', 'repeat', 'telemetry', 'push', 'more']) {
          await openTool(tester, rig, t);
          expect(tester.takeException(), isNull, reason: t);
          if (t == 'neighbours') {
            await tapTab(tester, 'list');
            expect(tester.takeException(), isNull, reason: 'neighbors list');
          }
          Navigator.of(tester.element(find.byType(AppBar).last)).pop();
          await frames(tester);
        }
      });
    }

    adminTest('buttons are big enough and named', (tester) async {
      final handle = tester.ensureSemantics();
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await openTool(tester, rig, 'regions');
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  });
}

typedef KnownPlaces = ({String? key, double? lat, double? lon}) Function(String prefix);
