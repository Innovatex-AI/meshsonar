// The refresh line: an open page reads again at the chosen time, never while it is out of sight, and one press asks once.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart' show Settings;
import 'package:meshsonar/ui/drive/drive_clock.dart' show UiForeground;
import 'package:meshsonar/ui/network/nodes/node_ui.dart' show UpdatedLine;

void main() {
  final loaded = DateTime.utc(2026, 12, 24, 12);
  var now = loaded, asked = 0, pressed = 0;
  Completer<void>? answer;

  Widget page({bool shown = true}) => MaterialApp(
        home: TickerMode(
          enabled: shown,
          child: Scaffold(
            body: UpdatedLine(at: loaded, clock: () => now, onReturn: () => asked++, onRefresh: () {
              pressed++;
              return (answer = Completer<void>()).future;
            }),
          ),
        ),
      );
  Future<void> pass(WidgetTester t, Duration d) async {
    for (var s = 0; s < d.inSeconds; s += 5) {
      now = now.add(const Duration(seconds: 5));
      await t.pump(const Duration(seconds: 5));
    }
  }

  setUp(() {
    now = loaded;
    asked = pressed = 0;
  });
  tearDown(UiForeground.debugReset);

  testWidgets('an open page reads again after a minute, and a read that brought nothing is not asked for again at once', (t) async {
    await t.pumpWidget(page());
    await pass(t, const Duration(seconds: 55));
    expect(asked, 0);
    await pass(t, const Duration(seconds: 15));
    expect(asked, 1);
    await pass(t, const Duration(seconds: 50));
    expect(asked, 1);
  });

  testWidgets('behind another tab, or with the app in the background, it asks nothing and catches up when it is seen again', (t) async {
    await t.pumpWidget(page(shown: false));
    await pass(t, const Duration(minutes: 5));
    expect(asked, 0);
    await t.pumpWidget(page());
    await t.pump();
    expect(asked, 1);
    UiForeground.notifier.value = false;
    await pass(t, const Duration(minutes: 5));
    expect(asked, 1);
    UiForeground.notifier.value = true;
    await t.pump();
    expect(asked, 2);
  });

  testWidgets('the button: one press asks once, then rests 10 seconds', (t) async {
    await t.pumpWidget(page());
    final button = find.byKey(const Key('refresh-now'));
    await t.tap(button);
    await t.pump();
    await t.tap(button, warnIfMissed: false);
    expect(pressed, 1);
    answer!.complete();
    await t.pump();
    await t.tap(button, warnIfMissed: false);
    expect(pressed, 1);
    await t.pump(const Duration(seconds: 10));
    await t.tap(button);
    expect(pressed, 2);
    answer!.complete();
    await t.pump(const Duration(seconds: 10));
  });

  test('the choice is kept with the settings, and only the seven times are taken', () {
    expect(Settings.fromJson(const Settings().copyWith(refreshMinutes: 30).toJson()).refreshMinutes, 30);
    expect(Settings.fromJson(const {'refresh_minutes': 3}).refreshMinutes, 1);
  });
}
