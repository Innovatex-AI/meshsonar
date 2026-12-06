// Phones first (Andy, 2026-12-06): every tab, every Tools page and every Settings section on an iPhone SE (375x667)
// at default text and at the largest accessibility text, light and dark, with no layout overflow anywhere.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/settings/settings_index.dart';

import 'fakes.dart';

/// Runs [body] and returns the layout overflows Flutter reported while it ran (other errors still fail the test).
Future<List<String>> _overflows(Future<void> Function() body) async {
  final found = <String>[];
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
    final text = d.exceptionAsString();
    if (text.contains('overflowed')) {
      found.add('$text\n${d.informationCollector?.call().take(3).join('\n') ?? ''}');
    } else {
      old?.call(d);
    }
  };
  try {
    await body();
  } finally {
    FlutterError.onError = old;
  }
  return found;
}

Future<Harness> _pump(WidgetTester tester, double scale, bool dark) async {
  tester.view.physicalSize = const Size(375, 667);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  final h = Harness();
  await h.pumpApp(tester, lastTab: 'chat');
  await settleLive(tester);
  return h;
}

const _toolRows = ['drives', 'trace', 'discover', 'adverts', 'rxLog', 'noiseFloor', 'telemetry', 'leaderboard', 'network', 'planner'];

void main() {
  for (final scale in [1.0, 3.1]) {
    for (final dark in [false, true]) {
      final label = 'SE ${scale}x ${dark ? 'dark' : 'light'}';

      testWidgets('$label: the five tabs fit', (tester) async {
        await _pump(tester, scale, dark);
        final bad = await _overflows(() async {
          for (final tab in ['Chats', 'Contacts', 'Map', 'Tools', 'Settings']) {
            await tapShellTab(tester, tab);
            await settleLive(tester);
          }
        });
        expect(bad, isEmpty, reason: bad.join('\n---\n'));
      });

      testWidgets('$label: every Tools page fits', (tester) async {
        await _pump(tester, scale, dark);
        final bad = <String>[];
        for (final key in _toolRows) {
          final row = find.byKey(Key('tools-$key'));
          await tapShellTab(tester, 'Tools');
          if (find.byTooltip('Back').evaluate().isNotEmpty) await tapShellTab(tester, 'Tools');
          expect(find.byTooltip('Back'), findsNothing, reason: 'back on the Tools list before $key');
          final list = find.descendant(of: find.byKey(const Key('tools-list')), matching: find.byType(Scrollable)).first;
          tester.state<ScrollableState>(list).position.jumpTo(0);
          await tester.pump();
          await tester.scrollUntilVisible(row, 120, scrollable: list, maxScrolls: 200);
          Scrollable.ensureVisible(tester.element(row), alignment: 0.4);
          await tester.pumpAndSettle();
          bad.addAll((await _overflows(() async {
            await tester.tap(row);
            await settleLive(tester);
          }))
              .map((e) => '[$key] $e'));
          if (key == 'network' || key == 'planner') await tapShellTab(tester, 'Chats');
        }
        expect(bad, isEmpty, reason: bad.join('\n---\n'));
      });

      testWidgets('$label: every Settings section fits', (tester) async {
        final h = await _pump(tester, scale, dark);
        final bad = <String>[];
        for (final info in visibleSettingsSections(h.state)) {
          await openSettingsTab(tester);
          final row = find.byKey(Key('section-nav-${info.id}'));
          await tester.scrollUntilVisible(row, 120,
              scrollable: find.descendant(of: find.byKey(const Key('settings-list')), matching: find.byType(Scrollable)).first,
              maxScrolls: 200);
          Scrollable.ensureVisible(tester.element(row), alignment: 0.4);
          await tester.pumpAndSettle();
          bad.addAll((await _overflows(() async {
            await tester.tap(row);
            await settleLive(tester);
            expect(row.hitTestable(), findsNothing, reason: '${info.id} opened as a page of its own');
            // Scroll the whole section so every row is built at least once.
            final s = find.byType(Scrollable);
            for (var i = 0; i < 40 && s.evaluate().isNotEmpty; i++) {
              await tester.drag(s.last, const Offset(0, -500));
              await tester.pump(const Duration(milliseconds: 50));
            }
            await settleLive(tester);
          }))
              .map((e) => '[${info.id}] $e'));
        }
        expect(bad, isEmpty, reason: bad.join('\n---\n'));
      });
    }
  }
}
