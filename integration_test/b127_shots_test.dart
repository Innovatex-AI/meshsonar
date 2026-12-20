// Build 127 release screenshots (local only, not committed). Prints `SCREEN <name>` for scripts/verify_sim.sh (HARNESS=1),
// then VERIFY_DONE. Real app screens where they exist; the repeater admin, login sheet and radio-battery pill use the same
// fake repeater / fake Bluetooth radio the widget tests use.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/core/privacy_zones.dart';
import 'package:meshsonar/core/startup_location.dart';
import 'package:meshsonar/main.dart' as app;
import 'package:meshsonar/radio/login_outcome.dart';
import 'package:meshsonar/ui/app.dart' show AppScope;
import 'package:meshsonar/ui/drive_screen.dart';
import 'package:meshsonar/ui/network/nodes/node_screen.dart';
import 'package:meshsonar/ui/radios/repeater_admin/login_sheet.dart';
import 'package:meshsonar/ui/radios/repeater_admin/repeater_dashboard_screen.dart';
import 'package:meshsonar/ui/settings/privacy_zones_screen.dart';
import 'package:meshsonar/ui/settings_screen.dart' show openSettingsTarget;
import 'package:meshsonar/ui/theme.dart';

import '../test/ui/fakes.dart' as fk;
import '../test/ui/radios/admin_rig.dart' as rig;
import 'drive_visual_test.dart' as dv;
import 'screens.dart';

AppState _st(WidgetTester t) => AppScope.read(t.element(find.byType(Scaffold).first));
NavigatorState _nav(WidgetTester t) => t.state<NavigatorState>(find.byType(Navigator).first);

Future<void> _scrollTo(WidgetTester t, String key) async {
  final f = find.byKey(Key(key));
  if (f.evaluate().isEmpty) {
    final sc = find.byType(Scrollable).evaluate().where((e) => (e.widget as Scrollable).axis == Axis.vertical);
    if (sc.isNotEmpty) {
      await t.scrollUntilVisible(f, 150, scrollable: find.byWidget(sc.last.widget), maxScrolls: 40);
    }
  }
  if (f.evaluate().isEmpty) throw StateError('$key not found');
  await t.ensureVisible(f.first);
  await pumpFor(t, const Duration(milliseconds: 600));
}

Future<void> _real(WidgetTester t, Future<void> Function() f) async {
  await t.runAsync(f);
  await t.pump(const Duration(milliseconds: 50));
}

Future<void> _waitText(WidgetTester t, String s, {int secs = 20}) async {
  if (!await waitFor(t, find.textContaining(s), timeout: Duration(seconds: secs))) throw StateError('"$s" never showed');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('build 127 shots', (t) async {
    FlutterError.onError = (d) {
      final s = d.exceptionAsString();
      if (s.contains('Barometer is not available')) return;
      // ignore: avoid_print
      print('${s.contains('overflow') ? 'OVERFLOW' : 'EXC'} ${s.split('\n').take(3).join(' | ')}');
    };
    await app.main();
    var quietSince = DateTime.now();
    final promptEnd = DateTime.now().add(const Duration(seconds: 60));
    while (DateTime.now().isBefore(promptEnd)) {
      await t.pump(const Duration(milliseconds: 200));
      for (final k in ['onboarding-skip', 'telemetry-keep']) {
        final f = find.byKey(Key(k));
        if (f.evaluate().isNotEmpty) {
          await t.tap(f.first, warnIfMissed: false);
          quietSince = DateTime.now();
        }
      }
      final shell = find.byWidgetPredicate((w) => w.key == const Key('shell-tabs') || w.key == const Key('shell-rail')).evaluate().isNotEmpty;
      if (shell && DateTime.now().difference(quietSince) > const Duration(seconds: 8)) break;
    }
    final st = _st(t);
    await st.refreshLocationAccess();
    if (st.locationAccess != LocationAccess.granted) st.debugSetLocationAccess(LocationAccess.granted);

    await dv.step('account-qr', () async {
      openSettingsTarget(_nav(t), 'driver-key');
      await pumpFor(t, const Duration(seconds: 2));
      if (find.byKey(const Key('key-have')).evaluate().isNotEmpty) {
        await _scrollTo(t, 'key-have');
        await t.tap(find.byKey(const Key('key-have')));
        await pumpFor(t, const Duration(seconds: 1));
      }
      await _scrollTo(t, 'key-scan');
      await _waitText(t, 'Scan the QR code from the website');
      await shot(t, 'b127-03-account-qr');
      await popToRoots(t);
    });

    await dv.step('settings-driving', () async {
      openSettingsTarget(_nav(t), 'floods-on');
      await pumpFor(t, const Duration(seconds: 2));
      await _scrollTo(t, 'floods-per-minute');
      await _scrollTo(t, 'floods-on');
      await t.drag(find.byKey(const Key('floods-on')), const Offset(0, 120));
      await pumpFor(t, const Duration(seconds: 1));
      await _waitText(t, 'Floods to #wardriving');
      await _waitText(t, 'Floods a minute, at most');
      await shot(t, 'b127-01-settings-driving-floods');
      await popToRoots(t);
    });

    await dv.step('privacy-zones', () async {
      await st.privacyZones.setZones(const [PrivacyZone(lat: 39.9612, lon: -83.0007, radiusM: 400, label: 'Home')]);
      _nav(t).push(MaterialPageRoute<void>(builder: (_) => const PrivacyZonesScreen()));
      await pumpFor(t, const Duration(seconds: 4));
      if (!await waitFor(t, find.byKey(const Key('zone-tile-0')))) throw StateError('zone list empty');
      await shot(t, 'b127-11-privacy-zones-list');
      await _scrollTo(t, 'zone-add');
      await t.tap(find.byKey(const Key('zone-add')));
      await pumpFor(t, const Duration(seconds: 3));
      if (!await waitFor(t, find.byKey(const Key('zone-add-banner')))) throw StateError('no add banner');
      await shot(t, 'b127-12-privacy-zones-add');
      await popToRoots(t);
      await st.privacyZones.setZones(const []);
    });

    await dv.step('node-regions', () async {
      _nav(t).push(MaterialPageRoute<void>(
          builder: (_) => const NetworkNodeScreen(
              baseUrl: 'https://cmh.meshsonar.com', regionSlug: 'cmh', nodeKey: '13f0e87c694d705624bef353062ac9ed5029648744a407fab27770c23c536789')));
      // The page is a lazy list: the Regions row is built only once it is scrolled near, so scroll for it (retry while loading).
      var found = false;
      for (var i = 0; i < 8 && !found; i++) {
        await pumpFor(t, const Duration(seconds: 3));
        try {
          await _scrollTo(t, 'repeater-regions-line');
          found = true;
        } catch (_) {
          // Back to the top before the next try (scrollUntilVisible only scrolls down).
          final sc = find.byType(Scrollable).evaluate().where((e) => (e.widget as Scrollable).axis == Axis.vertical);
          if (sc.isNotEmpty) {
            (sc.last as StatefulElement).state is ScrollableState
                ? ((sc.last as StatefulElement).state as ScrollableState).position.jumpTo(0)
                : null;
          }
        }
      }
      if (!found) throw StateError('no Regions line on the node page');
      await pumpFor(t, const Duration(seconds: 2));
      await shot(t, 'b127-10-node-regions');
      await popToRoots(t);
    });

    // From here the fakes: each pumps its own tree in the app's theme.
    ThemeMode mode() => Theme.of(t.element(find.byType(Scaffold).first)).brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light;
    final themeMode = mode();
    var hostN = 0;
    Widget host(Widget home) => MaterialApp(
        key: ValueKey('host-${hostN++}'),
        debugShowCheckedModeBanner: false,
        theme: meshSonarTheme(Brightness.light),
        darkTheme: meshSonarTheme(Brightness.dark),
        themeMode: themeMode,
        home: home);

    await dv.step('login-sheet', () async {
      final m = LoginSheetModel(
          title: 'INNO-OB-2',
          keyHex: 'df${'0a' * 31}',
          routeLine: '2 hops · 5a › c3',
          attempt: (pw, {required guest, required route}) async => const LoginOutcome(LoginKind.admin),
          queueAhead: () => 0,
          resetRoute: () async {});
      await t.pumpWidget(host(Builder(builder: (c) {
        return Scaffold(
            body: Center(
                child: FilledButton(key: const Key('open-login'), onPressed: () => showLoginSheet(c, model: m), child: const Text('Log in'))));
      })));
      await pumpFor(t, const Duration(seconds: 1));
      await t.tap(find.byKey(const Key('open-login')));
      if (!await waitFor(t, find.byKey(const Key('login-route')))) throw StateError('no route row');
      await pumpFor(t, const Duration(seconds: 1));
      await shot(t, 'b127-08-login-route-row');
    });

    await dv.step('repeater-admin', () async {
      late rig.AdminRig r;
      await _real(t, () async {
        r = await rig.makeRig(gateByFirmware: true);
        await r.controller.login('secret');
      });
      await t.pumpWidget(host(RepeaterDashboardScreen(controller: r.controller, keyHex: r.rep.keyHex, ownsController: false, routeLine: 'Via 3', resetRoute: () async {})));
      for (var i = 0; i < 20; i++) {
        await _real(t, () => Future<void>.delayed(const Duration(milliseconds: 50)));
      }
      await _waitText(t, 'Nothing asked yet');
      await shot(t, 'b127-05-admin-after-login');
      await t.ensureVisible(find.byKey(const Key('dash-request-status')));
      await t.pump();
      await t.tap(find.byKey(const Key('dash-request-status')), warnIfMissed: false);
      for (var i = 0; i < 300 && find.byKey(const Key('status-packets')).evaluate().isEmpty; i++) {
        await _real(t, () => Future<void>.delayed(const Duration(milliseconds: 50)));
      }
      if (find.byKey(const Key('status-packets')).evaluate().isEmpty) {
        // ignore: avoid_print
        print('DIAG admin: tap gave no status (loading=${r.controller.loadingStatus}); calling refreshStatus, as the button does');
        await _real(t, () => r.controller.refreshStatus());
        for (var i = 0; i < 100 && find.byKey(const Key('status-packets')).evaluate().isEmpty; i++) {
          await _real(t, () => Future<void>.delayed(const Duration(milliseconds: 50)));
        }
      }
      if (find.byKey(const Key('status-packets')).evaluate().isEmpty) throw StateError('status never came');
      await pumpFor(t, const Duration(seconds: 1));
      await shot(t, 'b127-06-admin-after-request-status');
      await _scrollTo(t, 'row-settings');
      await t.tap(find.byKey(const Key('row-settings')));
      await pumpFor(t, const Duration(seconds: 1));
      if (!await waitFor(t, find.byKey(const Key('section-radio')))) throw StateError('no radio section');
      await t.tap(find.byKey(const Key('section-radio')));
      for (var i = 0; i < 200 && r.controller.loadingSections.contains('radio') || i < 10; i++) {
        await _real(t, () => Future<void>.delayed(const Duration(milliseconds: 20)));
      }
      await pumpFor(t, const Duration(seconds: 1));
      await shot(t, 'b127-07-admin-settings-section-open');
      await _real(t, () => r.link.close());
    });

    await dv.step('map-pill-battery', () async {
      final h = fk.Harness();
      await _real(t, () async {
        await h.state.init();
        await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
      });
      h.state.radioBatteryEvery = const Duration(hours: 1);
      for (var i = 0; i < 100 && !h.state.connected; i++) {
        await _real(t, () => Future<void>.delayed(const Duration(milliseconds: 50)));
      }
      await t.pumpWidget(AppScope(state: h.state, child: host(const DriveScreen())));
      // Let the pill's own first battery read finish (the fake radio reports none), then give it the reading.
      for (var i = 0; i < 20; i++) {
        await _real(t, () => Future<void>.delayed(const Duration(milliseconds: 100)));
      }
      await _real(t, () => h.state.readRadioBattery());
      h.state.radioBatteryMv.value = 3900;
      final okPill = await waitFor(t, find.byKey(const Key('capsule-battery')), timeout: const Duration(seconds: 5));
      if (!okPill) {
        final rw = find.byKey(const Key('capsule-radio'));
        // ignore: avoid_print
        print('DIAG pill: connected=${h.state.connected} mv=${h.state.radioBatteryMv.value} radioWord=${rw.evaluate().isEmpty ? '-' : t.widget<Text>(rw.first).data} chip=${find.byKey(const Key('connection-chip')).evaluate().length}');
        throw StateError('no battery in the pill');
      }
      await pumpFor(t, const Duration(seconds: 4));
      await shot(t, 'b127-02-map-pill-battery');
    });

    // ignore: avoid_print
    print('VERIFY_DONE');
  }, timeout: const Timeout(Duration(minutes: 15)));
}
