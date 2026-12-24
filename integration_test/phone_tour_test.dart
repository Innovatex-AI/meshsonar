// The five-tab phone tour (build 90; the old verify_screens tour still expects the pre-83 Network-first app). Shoots every
// tab, a conversation, every Tools page and every Settings section, scrolled top to bottom, for small-phone polish
// (Andy, 2026-12-06: phones first). Run it through scripts/verify_sim.sh:
//   FLOW_TEST=integration_test/phone_tour_test.dart DEVICES="iPhone SE (3rd generation)" scripts/verify_sim.sh <checkout>
// Largest accessibility text: add --dart-define=TOUR_TEXT=3.1 (FLUTTER_DEFINES="--dart-define=TOUR_TEXT=3.1" in scripts/verify_sim.sh), or set
// the simulator's text size. Prints SCREEN / STEP / OVERFLOW lines like verify_screens_test.dart.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:meshsonar/main.dart' as app;
import 'package:meshsonar/ui/settings/settings_index.dart';
import 'package:meshsonar/ui/app.dart';

import 'chat_harness.dart' show closeAntennaSheet;
import 'screens.dart';

final _text = double.tryParse(const String.fromEnvironment('TOUR_TEXT')) ?? 0;
// TOUR_RADIO=1 connects the debug Simulator radio first, so Chats, Contacts and the radio tools have content.
const _radio = String.fromEnvironment('TOUR_RADIO') == '1';
// Build 117: the one Tools list, in its order (Trace path, Discover nearby nodes, Discover regions, ... as in the official app).
const _toolRows = ['my-repeaters', 'drives', 'planner', 'network', 'trace', 'discover', 'regions', 'adverts', 'rxLog', 'noiseFloor', 'telemetry', 'observerJoin', 'observers', 'leaderboard', 'conditions'];
// TOUR_ONLY=step1,step2 runs only those steps (e.g. TOUR_ONLY=contacts-map,tools-conditions); empty runs everything.
const _only = String.fromEnvironment('TOUR_ONLY');

void _say(String s) {
  // ignore: avoid_print
  print(s);
}

Future<void> _scrollShots(WidgetTester t, String prefix) async {
  final down = t
      .stateList<ScrollableState>(find.byType(Scrollable).hitTestable())
      .where((s) => s.axisDirection == AxisDirection.down && s.position.maxScrollExtent > 0)
      .toList();
  if (down.isEmpty) return;
  final pos = down.last.position;
  var i = 1;
  while (pos.pixels < pos.maxScrollExtent - 1 && i < 8) {
    final before = pos.pixels;
    pos.jumpTo((before + pos.viewportDimension * 0.85).clamp(0, pos.maxScrollExtent));
    await pumpFor(t, const Duration(milliseconds: 400));
    if ((pos.pixels - before).abs() < 1) break;
    i++;
    await shot(t, '$prefix-$i');
  }
}

Future<void> _tab(WidgetTester t, String label) async {
  await openShellTab(t, label);
  // A second tap on the tab goes back to its first page.
  if (find.byTooltip('Back').hitTestable().evaluate().isNotEmpty) await openShellTab(t, label);
}

Future<void> _step(String name, Future<void> Function() body) async {
  if (_only.isNotEmpty && !_only.split(',').contains(name)) return;
  try {
    await body();
    _say('STEP $name ok');
  } catch (e) {
    _say('NOTE $name skipped: ${e.toString().split('\n').first}');
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('phone tour: every tab, Tools page and Settings section', (t) async {
    if (_text > 0) t.platformDispatcher.textScaleFactorTestValue = _text;
    await app.main();
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (d) {
      final s = d.exceptionAsString();
      if (s.contains('overflowed')) _say('OVERFLOW ${s.split('\n').first} ${d.context ?? ''}');
      prevOnError?.call(d);
    };
    addTearDown(() => FlutterError.onError = prevOnError);

    // Onboarding, if this is a fresh install.
    if (await waitFor(t, find.text('Skip'), timeout: const Duration(seconds: 10))) {
      await shot(t, 'onboarding-1');
      for (var i = 2; i <= 6 && find.byKey(const Key('onboarding-next')).evaluate().isNotEmpty; i++) {
        await t.tap(find.byKey(const Key('onboarding-next')));
        await pumpFor(t, const Duration(seconds: 1));
        await shot(t, 'onboarding-$i');
      }
    }
    for (final k in ['onboarding-look-around', 'setup-later']) {
      final f = find.byKey(Key(k));
      if (await waitFor(t, f, timeout: const Duration(seconds: 3))) {
        await t.tap(f);
        await pumpFor(t, const Duration(seconds: 1));
      }
    }
    expect(await waitFor(t, find.byKey(const Key('shell-tabs'))), isTrue, reason: 'home shell');

    if (_radio) {
      await _step('connect-simulator', () async {
        final state = AppScope.of(t.element(find.byKey(const Key('shell-tabs'))));
        if (!await state.connectSimulator()) throw StateError('simulated radio did not connect');
        await pumpFor(t, const Duration(seconds: 3));
        await closeAntennaSheet(t);
        await pumpFor(t, const Duration(seconds: 2));
      });
    }

    for (final tab in ['Chats', 'Contacts', 'Map', 'Tools', 'Settings']) {
      await _step('tab-$tab', () async {
        await _tab(t, tab);
        await pumpFor(t, const Duration(seconds: 2));
        await shot(t, 'tab-${tab.toLowerCase()}-1');
        await _scrollShots(t, 'tab-${tab.toLowerCase()}');
      });
    }

    // The map's Layers sheet, tab by tab.
    await _step('map-layers', () async {
      await _tab(t, 'Map');
      await t.tap(find.byKey(const Key('drive-map-layers')));
      for (final tab in ['layers', 'filters', 'style']) {
        final f = find.byKey(Key('layers-tab-$tab'));
        if (!await waitFor(t, f, timeout: const Duration(seconds: 5))) throw StateError('no $tab tab');
        await t.tap(f);
        await pumpFor(t, const Duration(seconds: 1));
        await shot(t, 'map-layers-$tab');
      }
      await t.tap(find.byKey(const Key('layers-done')));
      await pumpFor(t, const Duration(seconds: 1));
    });

    // A conversation: the first row of the Chats list (the debug Simulator radio's Public channel when it is connected).
    await _step('conversation', () async {
      await _tab(t, 'Chats');
      final row = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('conv-'));
      if (!await waitFor(t, row, timeout: const Duration(seconds: 5))) throw StateError('no conversation in the list');
      await t.tap(row.first);
      await pumpFor(t, const Duration(seconds: 2));
      await shot(t, 'conversation');
      await popToRoots(t);
    });

    // Contacts > map button (build 92): everyone who shares a position, with the kind filter.
    await _step('contacts-map', () async {
      await _tab(t, 'Contacts');
      final b = find.byKey(const Key('chat-contacts-map'));
      if (!await waitFor(t, b, timeout: const Duration(seconds: 5))) throw StateError('no map button on Contacts');
      await t.tap(b.first);
      await pumpFor(t, const Duration(seconds: 4));
      await shot(t, 'contacts-map-1');
      await popToRoots(t);
    });

    for (final key in _toolRows) {
      await _step('tools-$key', () async {
        await _tab(t, 'Tools');
        final row = find.byKey(Key('tools-$key'));
        if (!await scrollToFind(t, row, find.byKey(const Key('tools-list')))) throw StateError('no row');
        await t.tap(row);
        await pumpFor(t, const Duration(seconds: 3));
        await shot(t, 'tools-$key-1');
        await _scrollShots(t, 'tools-$key');
        if (key == 'network' || key == 'planner') await _tab(t, 'Chats');
      });
    }

    final state = AppScope.read(t.element(find.byKey(const Key('shell-tabs'))));
    for (final info in visibleSettingsSections(state)) {
      await _step('settings-${info.id}', () async {
        await _tab(t, 'Settings');
        final row = find.byKey(Key('section-nav-${info.id}'));
        if (!await scrollToFind(t, row, find.byKey(const Key('settings-list')))) throw StateError('no row');
        await t.tap(row);
        await pumpFor(t, const Duration(seconds: 2));
        await shot(t, 'settings-${info.id}-1');
        await _scrollShots(t, 'settings-${info.id}');
      });
    }
    _say('VERIFY_DONE');
  }, timeout: const Timeout(Duration(minutes: 30)));
}
