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

    await dv.step('node-regions', () async {
      _nav(t).push(MaterialPageRoute<void>(
          builder: (_) => const NetworkNodeScreen(
              baseUrl: 'https://cmh.meshsonar.com', regionSlug: 'cmh', nodeKey: '13f0e87c694d705624bef353062ac9ed5029648744a407fab27770c23c536789')));
      for (var i = 0; i < 60 && find.text('Loading this node\u2026').evaluate().isNotEmpty; i++) {
        await pumpFor(t, const Duration(milliseconds: 500));
      }
      await pumpFor(t, const Duration(seconds: 3));
      final err = find.byKey(const Key('node-error'));
      // ignore: avoid_print
      print('DIAG node: loading=${find.text('Loading this node\u2026').evaluate().isNotEmpty} error=${err.evaluate().isEmpty ? '-' : t.widget<Text>(err.first).data} '
          'title=${find.byKey(const Key('node-title')).evaluate().isEmpty ? '-' : t.widget<Text>(find.byKey(const Key('node-title')).first).data} '
          'regionsLine=${find.byKey(const Key('repeater-regions-line')).evaluate().length} listViews=${find.byType(ListView).evaluate().length}');
      final line = find.byKey(const Key('repeater-regions-line'));
      final list = find.descendant(of: find.byKey(const Key('network-node-screen')), matching: find.byType(Scrollable)).first;
      for (var i = 0; i < 10 && line.evaluate().isEmpty; i++) {
        await pumpFor(t, const Duration(seconds: 2));
        if (line.evaluate().isEmpty) {
          try {
            await t.scrollUntilVisible(line, 200, scrollable: list, maxScrolls: 25);
          } catch (_) {
            (t.state(list) as ScrollableState).position.jumpTo(0);
          }
        }
      }
      if (line.evaluate().isEmpty) {
        (t.state(list) as ScrollableState).position.jumpTo(0);
        await shot(t, 'b127-10-node-regions-DEBUG');
        throw StateError('no Regions line on the node page');
      }
      await t.ensureVisible(line);
      await pumpFor(t, const Duration(seconds: 2));
      await shot(t, 'b127-10-node-regions');
    });

    // ignore: avoid_print
    print('VERIFY_DONE');
  }, timeout: const Timeout(Duration(minutes: 15)));
}
