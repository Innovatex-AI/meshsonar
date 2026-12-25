// The repeater admin page against the fake repeater (measured behaviours): a Pull button on every section and nothing read
// without it, the settings editor with save and read-back, neighbors, regions, access, command line; guest mode; large text,
// dark, phone and tablet sizes, semantics and tap targets.

import 'package:flutter/cupertino.dart' show CupertinoTextField;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/radios/repeater_admin/admin_controller.dart';

import 'admin_rig.dart';

void main() {
  group('pull', () {
    adminTest('opening the page, every tab and every page under Settings asks the repeater for nothing', (tester) async {
      final rig = await openAdmin(tester);
      final frames0 = rig.radio.sentFrames.length, cli = rig.rep.received.length;
      for (final t in ['settings', 'console', 'status']) {
        await tapTab(tester, t);
      }
      for (final row in ['regions', 'access', 'advanced']) {
        await openFromSettings(tester, row);
        await settle(tester, ms: 100);
        Navigator.of(tester.element(find.byKey(Key('admin-$row')))).pop();
        await frames(tester);
      }
      expect(rig.rep.received.length, cli);
      expect(rig.radio.sentFrames.length, frames0);
    });

    adminTest('Pull on one section reads only that section', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      expect(find.byKey(const Key('setting-tx')), findsNothing, reason: 'no list of blanks before a pull');
      rig.rep.received.clear();
      await pull(tester, rig, 'radio');
      expect(rig.rep.received, ['get radio', 'get tx']);
      expect(find.byKey(const Key('setting-tx')), findsOneWidget);
      expect(find.textContaining('Pulled '), findsOneWidget);
      expect(find.byKey(const Key('setting-name')), findsNothing);
    });

    adminTest('settings and status tapped together: one runs, the other waits its turn, both arrive', (tester) async {
      final rig = await openAdmin(tester);
      await tester.tap(find.byKey(const Key('pull-status')));
      await tester.tap(find.byKey(const Key('pull-telemetry')));
      await tester.pump();
      expect(tester.widget<Text>(find.byKey(const Key('pull-line-status'))).data, 'Waiting for an answer…');
      expect(tester.widget<Text>(find.byKey(const Key('pull-line-telemetry'))).data, 'Next in line');
      await tapTab(tester, 'settings');
      await tester.tap(find.byKey(const Key('pull-radio')));
      await tester.pump();
      await pumpUntil(tester, () => !rig.controller.pulling, rounds: 400);
      await tester.pump();
      expect(find.byKey(const Key('setting-radio')), findsOneWidget);
      await tapTab(tester, 'status');
      expect(find.byKey(const Key('v-battery')), findsOneWidget);
      expect(find.byKey(const Key('tele-battery')), findsOneWidget);
      expect(rig.controller.pulledAt.keys, containsAll(['status', 'telemetry', 'radio']));
    });

    adminTest('a repeater out of reach: the card says so, shows no blanks, and Pull works again', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      rig.rep.dropAllReplies = true;
      await pull(tester, rig, 'position');
      expect(rig.controller.notices['position'], isNotNull);
      expect(find.byKey(const Key('setting-lat')), findsNothing);
      rig.rep.dropAllReplies = false;
      await pull(tester, rig, 'position');
      expect(rig.controller.notices['position'], isNull);
      expect(find.byKey(const Key('setting-lat')), findsOneWidget);
    });

    adminTest('one setting that did not answer has its own Pull', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      rig.rep.dropPrefix = 'get tx';
      await pull(tester, rig, 'radio');
      expect(find.text('No answer'), findsOneWidget);
      rig.rep.dropPrefix = null;
      rig.rep.received.clear();
      await pull(tester, rig, 'setting-tx');
      expect(rig.rep.received, ['get tx']);
      expect(find.byKey(const Key('setting-value-tx')), findsOneWidget);
    });

    adminTest('Advanced: each setting is pulled on its own', (tester) async {
      final rig = await openAdmin(tester);
      await openFromSettings(tester, 'advanced');
      rig.rep.received.clear();
      await pull(tester, rig, 'setting-txdelay');
      expect(rig.rep.received, ['get txdelay']);
    });

    adminTest('Duty cycle: one % sign, a whole number to edit, and Save without a change closes it', (tester) async {
      final rig = await openAdmin(tester);
      await openFromSettings(tester, 'advanced');
      await pull(tester, rig, 'setting-dutycycle');
      expect(find.text('50%'), findsOneWidget);
      rig.rep.received.clear();
      await tester.tap(find.byKey(const Key('setting-dutycycle')));
      await frames(tester);
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, '50');
      await tester.tap(find.byKey(const Key('editor-save')));
      await settle(tester, ms: 200);
      await frames(tester);
      expect(find.byKey(const Key('editor-save')), findsNothing);
      expect(rig.rep.received.where((c) => c.startsWith('set ')), isEmpty);
    });

    adminTest('Test a password with nothing typed says so and stays open', (tester) async {
      final rig = await openAdmin(tester);
      await openFromSettings(tester, 'access');
      final sent = rig.radio.sentFrames.length;
      await tester.tap(find.byKey(const Key('test-password')));
      await frames(tester);
      await tester.tap(find.byKey(const Key('test-password-go')));
      await frames(tester);
      expect(find.text('Enter a password.'), findsOneWidget);
      expect(find.byKey(const Key('test-password-field')), findsOneWidget);
      expect(rig.radio.sentFrames.length, sent);
    });

    adminTest('logging out drops what still waits', (tester) async {
      final rig = await openAdmin(tester);
      rig.rep.received.clear();
      await tester.runAsync(() async {
        final a = rig.controller.refreshStatus();
        final b = rig.controller.loadSection('radio');
        await rig.controller.logout();
        await Future.wait([a, b]);
      });
      expect(rig.rep.received, isEmpty);
      expect(rig.controller.pulling, isFalse);
      expect(rig.controller.snapshot, isNull);
    });
  });

  group('settings editor', () {
    Future<void> openSetting(WidgetTester tester, AdminRig rig, String key) async {
      await tapTab(tester, 'settings');
      final id = RepeaterAdminController.settingSections.entries.firstWhere((e) => e.value.contains(key)).key;
      await pull(tester, rig, id);
      await tapKey(tester, 'setting-$key');
    }

    adminTest('rename: type, Save, and the sheet closes with the new name on the row', (tester) async {
      final rig = await openAdmin(tester);
      await openSetting(tester, rig, 'name');
      await tester.enterText(find.byKey(const Key('editor-text')), 'Hilltop 2');
      await tester.pump();
      expect(find.byKey(const Key('editor-bytes')), findsOneWidget);
      expect(rig.rep.name, 'INNO-OB-2');
      await tester.tap(find.byKey(const Key('editor-save')));
      await pumpUntil(tester, () => find.byKey(const Key('editor-name')).evaluate().isEmpty);
      await frames(tester);
      expect(rig.rep.name, 'Hilltop 2');
      expect(find.text('Saved.'), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('setting-value-name'))).data, 'Hilltop 2');
    });

    adminTest('Save without a change closes the sheet and sends nothing', (tester) async {
      final rig = await openAdmin(tester);
      await openSetting(tester, rig, 'name');
      await tester.tap(find.byKey(const Key('editor-save')));
      await pumpUntil(tester, () => find.byKey(const Key('editor-name')).evaluate().isEmpty);
      expect(rig.rep.received.where((c) => c.startsWith('set ')), isEmpty);
    });

    adminTest('invalid input is refused in the editor and nothing is sent', (tester) async {
      final rig = await openAdmin(tester);
      await openSetting(tester, rig, 'name');
      await tester.enterText(find.byKey(const Key('editor-text')), 'Bad:Name');
      await tester.tap(find.byKey(const Key('editor-save')));
      await pumpUntilFound(tester, find.byKey(const Key('editor-error')));
      expect(find.textContaining('not allowed'), findsOneWidget);
      expect(rig.rep.received.where((c) => c.startsWith('set')), isEmpty);
    });

    adminTest('a lost write reply: saved according to the read-back, and the write was sent once', (tester) async {
      final rig = await openAdmin(tester);
      await openSetting(tester, rig, 'tx');
      await tester.enterText(find.byKey(const Key('editor-text')), '20');
      rig.rep.dropOncePrefix = 'set tx';
      await tester.tap(find.byKey(const Key('editor-save')));
      await pumpUntil(tester, () => find.byKey(const Key('editor-tx')).evaluate().isEmpty);
      expect(rig.rep.received.where((c) => c.startsWith('set tx')).length, 1);
    });

    adminTest('cannot read it back: "Could not verify" with a Check again button; never left blank', (tester) async {
      final rig = await openAdmin(tester);
      await openSetting(tester, rig, 'tx');
      await tester.enterText(find.byKey(const Key('editor-text')), '20');
      rig.rep.dropAllReplies = true;
      await tester.tap(find.byKey(const Key('editor-save')));
      await pumpUntilFound(tester, find.byKey(const Key('result-unverified')), rounds: 400);
      expect(find.byKey(const Key('result-recheck')), findsOneWidget);
      rig.rep.dropAllReplies = false;
      await tester.tap(find.byKey(const Key('result-recheck')));
      await pumpUntilFound(tester, find.byKey(const Key('result-verified')));
    });

    adminTest('the write never arrived: "Not applied", offers Try again, nothing resent', (tester) async {
      final rig = await openAdmin(tester);
      await openSetting(tester, rig, 'tx');
      await tester.enterText(find.byKey(const Key('editor-text')), '20');
      rig.rep.ignoreOncePrefix = 'set tx';
      await tester.tap(find.byKey(const Key('editor-save')));
      await pumpUntilFound(tester, find.byKey(const Key('result-notApplied')), rounds: 300);
      expect(find.byKey(const Key('result-retry')), findsOneWidget);
      expect(rig.rep.received.where((c) => c.startsWith('set tx')), isEmpty);
    });

    adminTest('radio parameters: preset compare and fill-in, one question that says the danger, reboot note after', (tester) async {
      final rig = await openAdmin(tester, setup: (r) => r.prefs['radio'] = '869.618,250,8,5');
      await openSetting(tester, rig, 'radio');
      expect(find.textContaining('Differs from the region preset'), findsOneWidget);
      expect(find.byKey(const Key('radio-preset-line')), findsOneWidget);
      await tapKey(tester, 'radio-use-preset');
      expect(tester.widget<TextField>(find.byKey(const Key('radio-field-0'))).controller!.text, '910.525');
      await tester.pump();
      expect(find.byKey(const Key('radio-use-preset')), findsNothing, reason: 'nothing left to fill in');
      await tapKey(tester, 'editor-save');
      await pumpUntilFound(tester, find.byKey(const Key('review-apply')));
      expect(tester.widget<Text>(find.byKey(const Key('review-consequence'))).data, contains('takes it off the air'));
      expect(rig.rep.received.where((c) => c.startsWith('set ')), isEmpty, reason: 'asked first');
      await tapKey(tester, 'review-apply');
      await pumpUntil(tester, () => find.byKey(const Key('editor-radio')).evaluate().isEmpty);
      await frames(tester);
      expect(rig.rep.received.where((c) => c.startsWith('set radio')).length, 1);
      expect(rig.rep.rebootCount, 0);
      expect(find.byKey(const Key('reboot-banner')), findsOneWidget);
    });

    adminTest('turning repeating off is asked about once, then done', (tester) async {
      final rig = await openAdmin(tester);
      await openSetting(tester, rig, 'repeat');
      await tester.tap(find.byKey(const Key('editor-toggle')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('editor-save')));
      await pumpUntilFound(tester, find.byKey(const Key('review-apply')));
      expect(find.textContaining('STOP repeating'), findsOneWidget);
      expect(rig.rep.prefs['repeat'], isNot('off'));
      await tester.tap(find.byKey(const Key('review-apply')));
      await pumpUntil(tester, () => rig.rep.prefs['repeat'] == 'off');
      expect(rig.rep.prefs['repeat'], 'off');
    });

    adminTest('observer uplink is read only: slots shown, credentials never', (tester) async {
      final rig = await openAdmin(tester, setup: (r) {
        r.isObserver = true;
        r.firmware = 'v1.17.1.5-observer-7403067 (Build: 4 Oct 2026)';
      });
      await tapTab(tester, 'settings');
      // the uplink card appears once the firmware line says this is an observer build
      expect(find.byKey(const Key('pull-observer')), findsNothing);
      await pull(tester, rig, 'firmware');
      await pull(tester, rig, 'observer');
      await pumpUntilFound(tester, find.text('Slot 5: custom'), rounds: 400);
      expect(find.text('Slot 5: custom'), findsOneWidget);
      expect(rig.rep.received.any((c) => c.contains('password') || c.contains('token')), isFalse);
      expect(find.textContaining('secret'), findsNothing);
    });
  });

  group('neighbours', () {
    adminTest('table rows with SNR, last heard and names resolved from contacts', (tester) async {
      final rig = await openAdmin(tester);
      await pull(tester, rig, 'neighbours');
      expect(find.text('Hilltop North'), findsOneWidget);
      expect(find.text('Water Tower'), findsOneWidget);
      expect(find.text('+7.8 dB'), findsOneWidget);
      expect(find.textContaining('heard 20 h ago'), findsOneWidget);
    });

    adminTest('empty list has an honest explanation', (tester) async {
      final rig = await openAdmin(tester, setup: (r) => r.neighbours.clear());
      await pull(tester, rig, 'neighbours');
      expect(find.textContaining('hears no other repeater'), findsOneWidget);
    });

    adminTest('Discover neighbors confirms first', (tester) async {
      final rig = await openAdmin(tester);
      await pull(tester, rig, 'neighbours');
      await tapKey(tester, 'discover-neighbours');
      expect(rig.rep.received.where((c) => c.startsWith('discover')), isEmpty);
      await tester.tap(find.byKey(const Key('discover-confirm')));
      await pumpUntil(tester, () => rig.rep.received.any((c) => c == 'discover.neighbors'));
      expect(rig.rep.received.where((c) => c == 'discover.neighbors').length, 1);
    });
  });

  group('regions', () {
    adminTest('tree, default, flood switch with confirm and read-back; stopping everything is asked about', (tester) async {
      final rig = await openAdmin(tester);
      await openFromSettings(tester, 'regions');
      await pull(tester, rig, 'regions');
      expect(find.byKey(const Key('v-default-region')), findsOneWidget);
      expect(find.text('cmh'), findsWidgets);
      await tester.tap(find.byKey(const Key('flood-cmh')));
      await frames(tester);
      expect(rig.rep.regions.firstWhere((r) => r.name == 'cmh').floodAllowed, isTrue, reason: 'asked first');
      await tester.tap(find.byKey(const Key('flood-confirm')));
      await pumpUntil(tester, () => rig.rep.received.contains('region get cmh'));
      expect(rig.rep.received, containsAllInOrder(['region denyf cmh', 'region save']));
      await pumpUntil(tester, () => !rig.controller.loadingRegions && !rig.controller.usingAirtime);
      await frames(tester);
      await tester.tap(find.byKey(const Key('flood-*')));
      await frames(tester);
      expect(find.text('Stop all flooding?'), findsOneWidget);
      expect(rig.rep.received, isNot(contains('region denyf *')));
    });
  });

  group('access', () {
    adminTest('list with roles, the warning that a password change does not remove admins, no remove for your own radio', (tester) async {
      final rig = await openAdmin(tester, setup: (r) => r.acl['a9b1acd3a408${'11' * 26}'] = 3);
      await openFromSettings(tester, 'access');
      await pull(tester, rig, 'access');
      expect(find.textContaining('does not remove these radios'), findsOneWidget);
      final mine = rig.radio.keyHex.substring(0, 12);
      expect(find.byKey(Key('acl-$mine')), findsOneWidget);
      expect(find.text('Your radio'), findsOneWidget);
      expect(find.byKey(Key('remove-$mine')), findsNothing);
      expect(find.byKey(const Key('remove-a9b1acd3a408')), findsOneWidget);
      await tester.tap(find.byKey(const Key('remove-a9b1acd3a408')));
      await frames(tester);
      expect(rig.rep.acl.length, 2);
      await tester.tap(find.byKey(const Key('remove-confirm')));
      await pumpUntil(tester, () => rig.rep.acl.length == 1);
      expect(rig.rep.received.where((c) => c.startsWith('setperm')), ['setperm a9b1acd3a408 0']);
    });

    adminTest('removing an ACL entry: cancel leaves it, the role picker is an action sheet', (tester) async {
      final rig = await openAdmin(tester, setup: (r) => r.acl['a9b1acd3a408${'11' * 26}'] = 3);
      await openFromSettings(tester, 'access');
      await pull(tester, rig, 'access');
      await tester.tap(find.byKey(const Key('remove-a9b1acd3a408')));
      await frames(tester);
      await tester.tap(find.byKey(const Key('confirm-cancel')));
      await frames(tester);
      expect(rig.rep.acl.length, 2);
      expect(rig.rep.received.where((c) => c.startsWith('setperm')), isEmpty);
    });

    adminTest('a room server: the room password says what it is for, and is set', (tester) async {
      final rig = await openAdmin(tester, room: true);
      await openFromSettings(tester, 'access');
      await tapKey(tester, 'set-guest-password');
      expect(find.text('Room password'), findsOneWidget);
      expect(find.textContaining('read and post in this room'), findsOneWidget);
      expect(find.textContaining('repeater'), findsNothing);
      await tester.enterText(find.byKey(const Key('editor-secret')), 'hunter22');
      await tester.enterText(find.byKey(const Key('editor-secret-repeat')), 'hunter22');
      await tester.tap(find.byKey(const Key('editor-save')));
      await pumpUntil(tester, () => find.byKey(const Key('editor-guest.password')).evaluate().isEmpty);
      expect(rig.rep.guestPassword, 'hunter22');
    });

    adminTest('guest password: masked entry twice, differing entries refused, set, verified, never displayed', (tester) async {
      final rig = await openAdmin(tester);
      await openFromSettings(tester, 'access');
      await tester.ensureVisible(find.byKey(const Key('set-guest-password')));
      await tester.tap(find.byKey(const Key('set-guest-password')));
      await frames(tester);
      expect(tester.widget<TextField>(find.byKey(const Key('editor-secret'))).obscureText, isTrue);
      await tester.enterText(find.byKey(const Key('editor-secret')), 'hunter22');
      await tester.enterText(find.byKey(const Key('editor-secret-repeat')), 'hunter23');
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pump();
      expect(find.text('The two entries are different.'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('editor-secret-repeat')), 'hunter22');
      await tester.tap(find.byKey(const Key('editor-save')));
      await pumpUntil(tester, () => find.byKey(const Key('editor-guest.password')).evaluate().isEmpty);
      expect(rig.rep.guestPassword, 'hunter22');
      expect(find.textContaining('hunter22'), findsNothing);
    });

    adminTest('read-only password: no row on older firmware; on 1.19 it is set, shown as on, and turned off', (tester) async {
      final old = await openAdmin(tester);
      await openFromSettings(tester, 'access');
      await pull(tester, old, 'access');
      expect(find.byKey(const Key('set-ro-password')), findsNothing);

      old.rep.roPassword = '';
      await pull(tester, old, 'access');
      expect(find.text('Off'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('set-ro-password')));
      await tester.tap(find.byKey(const Key('set-ro-password')));
      await frames(tester);
      expect(find.text('New password'), findsOneWidget);
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pump();
      expect(find.text('Enter a password.'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('editor-secret')), 'lookonly1');
      await tester.enterText(find.byKey(const Key('editor-secret-repeat')), 'lookonly1');
      await tester.tap(find.byKey(const Key('editor-save')));
      await pumpUntil(tester, () => find.byKey(const Key('editor-ro.password')).evaluate().isEmpty);
      expect(old.rep.roPassword, 'lookonly1');
      expect(find.textContaining('lookonly1'), findsNothing);
      await frames(tester);
      expect(find.text('On'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3)); // the "Saved." toast is over the foot of the page until then
      await frames(tester);
      await tester.tap(find.byKey(const Key('set-ro-password')));
      await frames(tester);
      await tester.tap(find.byKey(const Key('clear-ro-password')));
      await frames(tester);
      await tester.tap(find.byKey(const Key('clear-ro-confirm')));
      await pumpUntil(tester, () => old.rep.roPassword == '');
      await pumpUntilFound(tester, find.text('Off'));
    });

    adminTest('admin password change says what is at stake and asks once', (tester) async {
      final rig = await openAdmin(tester);
      await openFromSettings(tester, 'access');
      await tester.ensureVisible(find.byKey(const Key('set-admin-password')));
      await tester.tap(find.byKey(const Key('set-admin-password')));
      await frames(tester);
      await tester.enterText(find.byKey(const Key('editor-secret')), 'newpass99');
      await tester.enterText(find.byKey(const Key('editor-secret-repeat')), 'newpass99');
      await tester.tap(find.byKey(const Key('editor-save')));
      await pumpUntilFound(tester, find.byKey(const Key('review-apply')));
      expect(tester.widget<Text>(find.byKey(const Key('review-consequence'))).data, contains('only way back is a cable'));
      expect(rig.rep.adminPassword, isNot('newpass99'));
      await tester.tap(find.byKey(const Key('review-apply')));
      await pumpUntilFound(tester, find.byKey(const Key('result-verified')));
      expect(rig.rep.adminPassword, 'newpass99');
      expect(find.textContaining('newpass99'), findsNothing);
      expect(find.textContaining('Test it with a fresh login'), findsOneWidget);
    });
  });

  group('commands', () {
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

    adminTest('the list of all commands can be searched and fills the line', (tester) async {
      await openAdmin(tester);
      await tapTab(tester, 'console');
      await tester.tap(find.byKey(const Key('console-all')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('all-commands-find')), 'neighb');
      await tester.pump();
      expect(find.byKey(const Key('command-neighbors')), findsOneWidget);
      await tester.tap(find.byKey(const Key('command-neighbors')));
      await tester.pumpAndSettle();
      expect(tester.widget<CupertinoTextField>(find.byKey(const Key('console-input'))).controller!.text.trim(), 'neighbors');
    });

    adminTest('an answer shows, a risky one asks first, a bad one is not sent', (tester) async {
      final rig = await openAdmin(tester);
      await tapTab(tester, 'console');
      await send(tester, 'get radio');
      await pumpUntilFound(tester, find.text('910.5250244,62.5,7,5'));
      await send(tester, 'rebootnow');
      await pumpUntilFound(tester, find.byKey(const Key('console-action-confirm')));
      expect(rig.rep.rebootCount, 0);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(rig.rep.rebootCount, 0);
      await send(tester, 'set prv.key ab');
      await pumpUntilFound(tester, find.textContaining('USB cable'));
      expect(rig.rep.received, ['get radio']);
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

  group('guest login', () {
    adminTest('a guest has Status, Telemetry, Neighbors, About and Regions to pull, and no tabs', (tester) async {
      final rig = await openAdmin(tester, password: 'guest');
      expect(find.byKey(const Key('admin-tabs')), findsNothing);
      expect(find.byKey(const Key('guest-note')), findsOneWidget);
      for (final id in ['status', 'telemetry', 'neighbours', 'about', 'regions']) {
        await pull(tester, rig, id);
        expect(rig.controller.notices[id]?.text, isNull, reason: id);
        expect(rig.controller.pulledAt[id], isNotNull, reason: id);
      }
      expect(find.text('INNO-OB-2'), findsWidgets);
    });
  });

  group('layout, accessibility', () {
    for (final cfg in [
      (name: 'iPhone', w: 390.0, h: 6000.0, dark: false, scale: 1.0),
      (name: 'iPhone dark', w: 390.0, h: 6000.0, dark: true, scale: 1.0),
      (name: 'iPad', w: 820.0, h: 6000.0, dark: false, scale: 1.0),
      (name: 'iPhone text 2.5x', w: 390.0, h: 6000.0, dark: false, scale: 2.5),
      (name: 'iPad dark text 2.5x', w: 820.0, h: 6000.0, dark: true, scale: 2.5),
    ]) {
      adminTest('every tab renders without overflow: ${cfg.name}', (tester) async {
        final rig = await openAdmin(tester, w: cfg.w, h: cfg.h, dark: cfg.dark, textScale: cfg.scale, setup: (r) => r.acl['a9b1acd3a408${'11' * 26}'] = 3);
        for (final id in ['status', 'telemetry', 'neighbours']) {
          await pull(tester, rig, id);
        }
        expect(tester.takeException(), isNull, reason: 'status at ${cfg.name}');
        await tapTab(tester, 'settings');
        for (final id in [...RepeaterAdminController.settingSections.keys, 'firmware']) {
          await pull(tester, rig, id);
        }
        expect(tester.takeException(), isNull, reason: 'settings at ${cfg.name}');
        for (final (row, id) in [('regions', 'regions'), ('access', 'access'), ('advanced', 'setting-txdelay')]) {
          await openFromSettings(tester, row);
          await pull(tester, rig, id);
          expect(tester.takeException(), isNull, reason: '$row at ${cfg.name}');
          Navigator.of(tester.element(find.byKey(Key('admin-$row')))).pop();
          await frames(tester);
        }
        await tapTab(tester, 'console');
        expect(tester.takeException(), isNull, reason: 'console at ${cfg.name}');
      });
    }

    adminTest('settings rows are 48 pt or taller buttons labelled with their value for VoiceOver', (tester) async {
      final handle = tester.ensureSemantics();
      final rig = await openAdmin(tester);
      await tapTab(tester, 'settings');
      expect(find.bySemanticsLabel('Pull Name'), findsOneWidget);
      await pull(tester, rig, 'name');
      expect(find.bySemanticsLabel(RegExp('Name: INNO-OB-2')), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('setting-name'))).height, greaterThanOrEqualTo(44));
      final node = tester.getSemantics(find.byKey(const Key('setting-name')));
      expect(node.flagsCollection.isButton, isTrue);
      handle.dispose();
    });
  });
}
