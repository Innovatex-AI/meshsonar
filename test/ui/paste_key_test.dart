import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/ui/settings/account_section.dart' show keyScannerForTests;

import 'fakes.dart';

final settingsScroll =
    find.descendant(of: find.byKey(const Key('settings-list')), matching: find.byType(Scrollable)).first;

/// A driver key created on the website (/me/devices) can be pasted into the app.
void main() {
  Future<Harness> openSettings(WidgetTester tester) async {
    useTallScreen(tester);
    final h = Harness();
    await h.pumpApp(tester);
    await openSettingsTab(tester);
    await tester.pumpAndSettle();
    await scrollSettingsUntil(tester, find.byKey(const Key('key-have')), step: 100);
    await tester.ensureVisible(find.byKey(const Key('key-have')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('key-have')));
    await tester.pumpAndSettle();
    // The privacy-zones link added below "Get a key on the website" (0.8.0) pushes the paste field and its button
    // past the fold on some screens; scroll it clear of the bottom navigation bar so every test below can tap it
    // straight away (scrollUntilVisible alone only guarantees the target's *top* is on screen).
    await scrollSettingsUntil(tester, find.byKey(const Key('key-use')), step: 100);
    await tester.ensureVisible(find.byKey(const Key('key-use')));
    await tester.pumpAndSettle();
    return h;
  }

  testWidgets('pasting a website key checks it with the server, then saves it', (tester) async {
    final h = await openSettings(tester);
    expect(find.byKey(const Key('key-paste')), findsOneWidget);
    expect(find.byKey(const Key('key-create')), findsOneWidget, reason: 'creating a new key still works');

    h.client.statusResult = (status: DriverKeyStatus.approved, display: 'KE4BFI');
    await tester.enterText(find.byKey(const Key('key-paste')), '  ms_websiteKey0123456789abcdefghijklmnopqrstuv9876  ');
    await tester.tap(find.byKey(const Key('key-use')));
    await tester.pumpAndSettle();

    expect(h.client.lastStatusKey, 'ms_websiteKey0123456789abcdefghijklmnopqrstuv9876', reason: 'key is trimmed');
    expect(h.settings.saved.driverKey, 'ms_websiteKey0123456789abcdefghijklmnopqrstuv9876');
    expect(h.settings.saved.keyStatus, DriverKeyStatus.approved);
    // The saved status view is shorter than the paste form just scrolled past, so `key-badge` sits above the
    // current viewport and (being a lazily-built sliver list) isn't built at all right now.
    await scrollSettingsUntil(tester, find.byKey(const Key('key-badge')), step: -100);
    await tester.pumpAndSettle();
    expect(find.text('Ready to upload'), findsOneWidget);
    expect(find.text('Key: ••••9876'), findsOneWidget);
    expect(find.textContaining('websiteKey'), findsNothing, reason: 'the full key is never shown');
    expect(h.client.requestCalls, 0);
  });

  testWidgets('scanning the website QR code uses the key; a code that is not a key is refused (Discord, Dec 2026)', (tester) async {
    void Function(String)? camera;
    keyScannerForTests = (context, onCode) {
      camera = onCode;
      return const ColoredBox(color: Colors.black, key: Key('fake-camera'));
    };
    addTearDown(() => keyScannerForTests = null);
    final h = await openSettings(tester);
    h.client.statusResult = (status: DriverKeyStatus.approved, display: 'KE4BFI');
    await tester.ensureVisible(find.byKey(const Key('key-scan')));
    await tester.tap(find.byKey(const Key('key-scan')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fake-camera')), findsOneWidget);
    expect(find.text('Point the camera at the QR code beside your key on the website'), findsOneWidget);

    camera!('meshcore://contact/add?name=x');
    await tester.pump();
    expect(find.text('Not a MeshSonar key. Scan the code beside the key on the website.'), findsOneWidget);
    expect(h.client.statusCalls, 0);

    camera!('ms_scannedKey0123456789abcdefghijklmnopqrs9876');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fake-camera')), findsNothing, reason: 'the scanner closes on a key');
    expect(h.client.lastStatusKey, 'ms_scannedKey0123456789abcdefghijklmnopqrs9876');
    expect(h.settings.saved.driverKey, 'ms_scannedKey0123456789abcdefghijklmnopqrs9876');
    expect(find.textContaining('scannedKey'), findsNothing, reason: 'the full key is never shown');
  });

  testWidgets('a pending website key is saved and shows pending', (tester) async {
    final h = await openSettings(tester);
    h.client.statusResult = (status: DriverKeyStatus.pending, display: 'KE4BFI');
    await tester.enterText(find.byKey(const Key('key-paste')), 'ms_pendingkey000000000000000000000000000000001');
    await tester.tap(find.byKey(const Key('key-use')));
    await tester.pumpAndSettle();
    expect(h.settings.saved.keyStatus, DriverKeyStatus.pending);
    expect(find.text('Not confirmed yet'), findsOneWidget);
  });

  testWidgets('an empty paste asks for the key and calls nothing', (tester) async {
    final h = await openSettings(tester);
    await tester.tap(find.byKey(const Key('key-use')));
    await tester.pumpAndSettle();
    expect(find.text('Paste your key (from the website or another phone).'), findsOneWidget);
    expect(h.client.statusCalls, 0);
    expect(h.settings.saved.driverKey, isNull);
  });

  testWidgets('a key the server does not know is not saved', (tester) async {
    final h = await openSettings(tester);
    h.client.statusError = const CmatException('', status: 401);
    await tester.enterText(find.byKey(const Key('key-paste')), 'ms_typo');
    await tester.tap(find.byKey(const Key('key-use')));
    await tester.pumpAndSettle();
    expect(find.textContaining("doesn't recognize that key"), findsOneWidget);
    expect(h.settings.saved.driverKey, isNull);
    expect(find.byKey(const Key('key-paste')), findsOneWidget, reason: 'still on the entry form');
    expect(h.state.keySetupError, isNull, reason: '"Set up this phone now" is not about a pasted key');
  });

  testWidgets('a server error while checking shows a plain error and saves nothing', (tester) async {
    final h = await openSettings(tester);
    h.client.statusError = const CmatException('', status: 503);
    await tester.enterText(find.byKey(const Key('key-paste')), 'ms_somekey');
    await tester.tap(find.byKey(const Key('key-use')));
    await tester.pumpAndSettle();
    expect(find.textContaining('The server had a problem (503)'), findsOneWidget);
    expect(h.settings.saved.driverKey, isNull);
  });

  testWidgets('the error shows next to the paste field, not above the request form', (tester) async {
    final h = await openSettings(tester);
    h.client.statusError = const CmatException('', status: 401);
    await tester.enterText(find.byKey(const Key('key-paste')), 'ms_typo');
    await tester.tap(find.byKey(const Key('key-use')));
    await tester.pumpAndSettle();
    final err = find.byKey(const Key('key-paste-error'));
    expect(err, findsOneWidget);
    expect(tester.getTopLeft(err).dy, greaterThan(tester.getTopLeft(find.byKey(const Key('key-paste'))).dy));
  });

  for (final dead in [DriverKeyStatus.rejected, DriverKeyStatus.revoked]) {
    testWidgets('a ${dead.name} key from the website is not saved', (tester) async {
      final h = await openSettings(tester);
      h.client.statusResult = (status: dead, display: 'KE4BFI');
      await tester.enterText(find.byKey(const Key('key-paste')), 'ms_deadkey');
      await tester.tap(find.byKey(const Key('key-use')));
      await tester.pumpAndSettle();
      expect(h.settings.saved.driverKey, isNull);
      expect(find.textContaining('That key was ${dead.name}'), findsOneWidget);
    });
  }

  testWidgets('a key with a line break in the middle is cleaned before it is checked and saved', (tester) async {
    final h = await openSettings(tester);
    await tester.enterText(find.byKey(const Key('key-paste')), 'ms_abcdefghij\nklmnop qrst\tuvwx');
    await tester.tap(find.byKey(const Key('key-use')));
    await tester.pumpAndSettle();
    expect(h.client.lastStatusKey, 'ms_abcdefghijklmnopqrstuvwx');
    expect(h.settings.saved.driverKey, 'ms_abcdefghijklmnopqrstuvwx');
  });

  testWidgets('after saving, removing the key brings back an empty, folded form (the key never reappears)', (tester) async {
    final h = await openSettings(tester);
    await tester.enterText(find.byKey(const Key('key-paste')), 'ms_secretfragmentXYZ1234');
    await tester.tap(find.byKey(const Key('key-use')));
    await tester.pumpAndSettle();
    expect(h.settings.saved.driverKey, 'ms_secretfragmentXYZ1234');
    // The saved form (shorter than the paste form just scrolled past) means `forget-key` sits above the current
    // viewport and, being a lazily-built sliver list, isn't built at all right now; scroll back up to reach it.
    await scrollSettingsUntil(tester, find.byKey(const Key('forget-key')), step: -100);
    await tester.ensureVisible(find.byKey(const Key('forget-key')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('forget-key')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(h.settings.saved.driverKey, isNull);
    expect(find.byKey(const Key('key-paste')), findsNothing, reason: 'paste field is folded away again');
    expect(find.textContaining('secretfragment'), findsNothing);
  });

  testWidgets('if the server changes while the key is being checked, nothing is saved', (tester) async {
    final h = await openSettings(tester);
    final first = h.client;
    first.statusGate = Completer<void>();
    await tester.enterText(find.byKey(const Key('key-paste')), 'ms_racekey');
    await tester.tap(find.byKey(const Key('key-use')));
    await tester.pump();
    await h.state.updateSettings(h.state.settings.copyWith(serverUrl: 'https://other.example.org'));
    first.statusGate!.complete();
    await tester.pumpAndSettle();
    expect(h.settings.saved.driverKey, isNull);
    expect(find.textContaining('The server changed while the key was being checked'), findsOneWidget);
  });

  // Build 76: one tap fills the field from the clipboard (no long-press Paste menu on a small field).
  group('paste from the clipboard button', () {
    void clipboard(WidgetTester tester, String? text) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') return text == null ? null : <String, dynamic>{'text': text};
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    }

    testWidgets('fills the field with the trimmed clipboard text; Use this key then checks and saves it', (tester) async {
      final h = await openSettings(tester);
      clipboard(tester, '  ms_clipboardKey0123456789abcdefghijklmnopqrstu4321\n');
      final button = find.byKey(const Key('key-paste-clipboard'));
      expect(find.descendant(of: find.byKey(const Key('key-paste')), matching: button), findsOneWidget, reason: 'inside the paste field');
      expect(tester.widget<IconButton>(button).tooltip, 'Paste from the clipboard');
      expect(tester.getSize(button).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const Key('key-paste'))).controller!.text, 'ms_clipboardKey0123456789abcdefghijklmnopqrstu4321');
      expect(h.client.statusCalls, 0, reason: 'pasting checks nothing yet');
      expect(h.settings.saved.driverKey, isNull);

      h.client.statusResult = (status: DriverKeyStatus.approved, display: 'KE4BFI');
      await tester.ensureVisible(find.byKey(const Key('key-use')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('key-use')));
      await tester.pumpAndSettle();
      expect(h.client.lastStatusKey, 'ms_clipboardKey0123456789abcdefghijklmnopqrstu4321');
      expect(h.settings.saved.driverKey, 'ms_clipboardKey0123456789abcdefghijklmnopqrstu4321');
      expect(find.textContaining('clipboardKey'), findsNothing, reason: 'the full key is never shown');
    });

    for (final (what, text) in [('empty', null), ('only spaces', '   \n ')]) {
      testWidgets('an $what clipboard says so and leaves the field as it was', (tester) async {
        final h = await openSettings(tester);
        clipboard(tester, text);
        await tester.enterText(find.byKey(const Key('key-paste')), 'ms_typed');
        await tester.ensureVisible(find.byKey(const Key('key-paste-clipboard')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('key-paste-clipboard')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('The clipboard is empty. Copy your key first.'), findsOneWidget);
        expect(tester.widget<TextField>(find.byKey(const Key('key-paste'))).controller!.text, 'ms_typed');
        expect(h.client.statusCalls, 0);
        await tester.pump(const Duration(seconds: 6)); // the toast goes
        await tester.pumpAndSettle();
      });
    }
  });
}
