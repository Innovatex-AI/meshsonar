// Screens for the 0.3.0 fixes: rejected pings counted apart (no Sync for them), rename uploads, server change asks
// first and drops the key, the account link hint and "Get a key on the website".
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/model.dart';

import 'fakes.dart';
import 'settings_test_kit.dart';

DriveSession ended(String id, {String? label}) => DriveSession(
  id: id,
  startedAt: DateTime.utc(2026, 10, 15, 14),
  endedAt: DateTime.utc(2026, 10, 15, 15),
  label: label,
  channel: '#wardriving',
);

Future<void> openDrives(WidgetTester tester) async {
  await openDrivesTab(tester);
  await tester.pumpAndSettle();
}

Future<void> openSettings(WidgetTester tester) async {
  await openSettingsTab(tester);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'rejected pings show as "N rejected", not as waiting, and do not enable Upload',
    (tester) async {
      useTallScreen(tester);
      final h = Harness()..approveKey();
      // 5 pings: 3 synced, 2 rejected by the server.
      h.store.seed(
        ended('d1'),
        [for (var i = 0; i < 5; i++) silentPing('p$i')],
        syncedFirst: 3,
        rejectedLast: 2,
      );
      await h.pumpApp(tester);
      await openDrives(tester);

      expect(find.byKey(const ValueKey('rejected-d1')), findsOneWidget);
      expect(find.text('· 2 rejected'), findsOneWidget);
      expect(find.textContaining('not uploaded'), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('unsynced-d1'))).data,
        'Uploaded',
      );
      // Build 76: with nothing waiting there is no Sync at all (it used to sit greyed out), on the card or in its menu.
      expect(find.byKey(const ValueKey('sync-d1')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('menu-d1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('menu-sync-d1')), findsNothing);
      expect(find.byKey(const ValueKey('rename-d1')), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rename-d1')), findsNothing);
      expect(find.byKey(const Key('sync-all')), findsNothing);
      expect(find.text('Everything is uploaded.'), findsOneWidget);

      // One more ping waiting: Sync comes back and the count leaves the rejected ones out.
      h.store.pingsBySession['d1']!.add(silentPing('p5'));
      await h.state.refreshSessions();
      await tester.pumpAndSettle();
      // Round 5 D-4: how much is up, out of what can go up (rejected pings never do).
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('unsynced-d1'))).data,
        '3 of 4 uploaded',
      );
      expect(find.text('· 2 rejected'), findsOneWidget);
      // A labelled "Upload" button (decision 9: "Upload", not "Sync").
      expect(
        tester
            .widget<ButtonStyleButton>(find.byKey(const ValueKey('sync-d1')))
            .onPressed,
        isNotNull,
      );
      expect(find.descendant(of: find.byKey(const ValueKey('sync-d1')), matching: find.text('Upload')), findsOneWidget);

      // The detail screen agrees.
      await tester.tap(find.byKey(const ValueKey('open-d1')));
      await tester.pumpAndSettle();
      expect(find.text('Upload 1'), findsOneWidget);
      await tester.tap(find.byKey(const Key('detail-sync')));
      await tester.pumpAndSettle();
      expect(find.text('Uploaded'), findsWidgets);
      expect(find.text('· 2 rejected'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    },
  );

  testWidgets(
    'rename saves into the drive and the next upload sends the name',
    (tester) async {
      useTallScreen(tester);
      final h = Harness()..approveKey();
      h.store.seed(ended('d1'), [silentPing('p0')], syncedFirst: 1);
      await h.pumpApp(tester);
      await openDrives(tester);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('unsynced-d1'))).data,
        'Uploaded',
      );
      // Build 76: with nothing waiting there is no Sync at all (it used to sit greyed out), on the card or in its menu.
      expect(find.byKey(const ValueKey('sync-d1')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('menu-d1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('menu-sync-d1')), findsNothing);
      expect(find.byKey(const ValueKey('rename-d1')), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('rename-d1')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('menu-d1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rename-d1')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('sent to the server on the next upload'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const Key('rename-field')),
        'Route 3 north',
      );
      await tester.tap(find.byKey(const Key('rename-save')));
      await tester.pumpAndSettle();

      expect(h.store.sessionsById['d1']!.label, 'Route 3 north');
      expect(find.text('Route 3 north'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('unsynced-d1'))).data,
        'Name not uploaded yet',
      );
      expect(find.text('1 drive name waiting to upload'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sync-d1')));
      await tester.pumpAndSettle();
      expect(h.sync.syncedSessions, ['d1']);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('unsynced-d1'))).data,
        'Uploaded',
      );
      await tester.pump(const Duration(seconds: 10));
    },
  );

  testWidgets(
    'changing the server with a key asks first, explains why, and removes the key',
    (tester) async {
      useTallScreen(tester);
      final h = Harness()..approveKey();
      await h.pumpApp(tester);
      await openSettings(tester);
      await scrollSettingsUntil(tester, find.byKey(const Key('masked-key')));
      expect(find.byKey(const Key('masked-key')), findsOneWidget);

      Future<void> enterUrl(String url) async {
        // Build 76: the server URL is on Account > Server (advanced); showSetting opens that page.
        await showSetting(tester, 'server-url');
        await tester.tap(find.byKey(const Key('server-url')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('edit-field')), url);
        await tester.tap(find.byKey(const Key('edit-save')));
        await tester.pumpAndSettle();
      }

      // Same URL: nothing to confirm, nothing changes.
      await enterUrl('https://meshsonar.com/');
      expect(find.byKey(const Key('server-change-dialog')), findsNothing);
      expect(h.settings.saved.driverKey, isNotNull);

      // Another address of the same server (0.5.0): no question, the key stays.
      await enterUrl('https://cmh.meshsonar.com');
      expect(find.byKey(const Key('server-change-dialog')), findsNothing);
      expect(h.settings.saved.serverUrl, 'https://cmh.meshsonar.com');
      expect(h.settings.saved.driverKey, isNotNull);
      await enterUrl('https://meshsonar.com');
      expect(find.byKey(const Key('server-change-dialog')), findsNothing);
      expect(h.settings.saved.serverUrl, 'https://meshsonar.com');
      expect(h.settings.saved.driverKey, isNotNull);

      // Not a plain https alias (http, a port, a sub-path): asks like any other server.
      for (final url in [
        'http://meshsonar.com',
        'https://meshsonar.com:8443',
        'https://cmh.meshsonar.com/api',
      ]) {
        await enterUrl(url);
        expect(
          find.byKey(const Key('server-change-dialog')),
          findsOneWidget,
          reason: url,
        );
        await tester.tap(find.byKey(const Key('server-change-cancel')));
        await tester.pumpAndSettle();
        expect(h.state.settings.serverUrl, 'https://meshsonar.com');
        expect(h.settings.saved.driverKey, isNotNull);
      }

      await enterUrl('https://other.example');
      expect(find.byKey(const Key('server-change-dialog')), findsOneWidget);
      expect(
        find.textContaining('only works on the server that issued it'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('server-change-cancel')));
      await tester.pumpAndSettle();
      expect(h.state.settings.serverUrl, 'https://meshsonar.com');
      expect(h.state.settings.driverKey, isNotNull);

      await enterUrl('https://other.example');
      await tester.tap(find.byKey(const Key('server-change-confirm')));
      await tester.pumpAndSettle();
      expect(h.settings.saved.serverUrl, 'https://other.example');
      expect(h.settings.saved.driverKey, isNull);
      expect(h.settings.saved.keyStatus, DriverKeyStatus.none);
      // Back on the first level, Account offers a new key.
      expect(find.byKey(const Key('settings-page-account-advanced')), findsOneWidget);
      await showSetting(tester, 'key-create');
      expect(find.byKey(const Key('settings-page-account-advanced')), findsNothing);
      expect(find.byKey(const Key('key-create')), findsOneWidget);
    },
  );

  testWidgets('without a key, changing the server needs no confirmation', (
    tester,
  ) async {
    useTallScreen(tester);
    final h = Harness();
    await h.pumpApp(tester);
    await openSettings(tester);
    // Build 76: on Account > Server (advanced).
    expect(find.byKey(const Key('server-url')), findsNothing);
    await showSetting(tester, 'server-url');
    await tester.tap(find.byKey(const Key('server-url')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('edit-field')),
      'https://other.example',
    );
    await tester.tap(find.byKey(const Key('edit-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('server-change-dialog')), findsNothing);
    expect(h.settings.saved.serverUrl, 'https://other.example');
  });

  testWidgets(
    'driver key: account hint names <server>/me and the Devices and keys button opens the native screen',
    (tester) async {
      useTallScreen(tester);
      final h = Harness()
        ..settings.saved = const Settings(
          serverUrl: 'https://mesh.example.org',
        );
      await h.pumpApp(tester);
      await openSettings(tester);
      await scrollSettingsUntil(tester, find.byKey(const Key('account-hint')));
      final hint = tester
          .widget<Text>(find.byKey(const Key('account-hint')))
          .data!;
      expect(
        hint,
        'Also on the website at https://mesh.example.org/me if you sign in there.',
      );
      await showSetting(tester, 'key-website');
      expect(find.text('Devices and keys'), findsOneWidget);
      await tester.tap(find.byKey(const Key('key-website')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('devices-screen')), findsOneWidget, reason: 'native, not a browser hop');
      expect(h.openedUrls, isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Also shown once a key is saved.
      h.settings.saved = const Settings(
        serverUrl: 'https://mesh.example.org',
        driverKey: 'k-123456',
        keyStatus: DriverKeyStatus.pending,
      );
      await h.state.init();
      await tester.pumpAndSettle();
      await showSetting(tester, 'masked-key');
      expect(find.byKey(const Key('masked-key')), findsOneWidget);
      expect(find.byKey(const Key('account-hint')), findsOneWidget);
      expect(find.byKey(const Key('key-website')), findsOneWidget);
    },
  );

  testWidgets(
    'driver key: hidden by default, tap to reveal and copy, hides again, auto-hides after 30 s',
    (tester) async {
      useTallScreen(tester);
      final h = Harness()
        ..settings.saved = const Settings(
          serverUrl: 'https://mesh.example.org',
          driverKey: 'k-abcdef123456',
          keyStatus: DriverKeyStatus.approved,
        );
      await h.pumpApp(tester);
      await openSettings(tester);
      await showSetting(tester, 'masked-key');
      expect(find.text('k-abcdef123456'), findsNothing);
      expect(find.byKey(const Key('revealed-key')), findsNothing);
      expect(find.byKey(const Key('key-info')), findsOneWidget);

      await tester.tap(find.byKey(const Key('key-reveal')));
      await tester.pump();
      expect(find.byKey(const Key('revealed-key')), findsOneWidget);
      expect(find.text('k-abcdef123456'), findsOneWidget);
      expect(find.byKey(const Key('key-copy')), findsOneWidget);

      await tester.tap(find.byKey(const Key('key-reveal')));
      await tester.pump();
      expect(find.text('k-abcdef123456'), findsNothing);

      await tester.tap(find.byKey(const Key('key-reveal')));
      await tester.pump();
      expect(find.text('k-abcdef123456'), findsOneWidget);
      await tester.pump(const Duration(seconds: 31));
      expect(find.text('k-abcdef123456'), findsNothing);
    },
  );
}
