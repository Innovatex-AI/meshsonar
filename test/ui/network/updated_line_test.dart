// "Updated 5 min ago" loads its page again when someone comes back to it after a while, and never while it stays in front.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/drive/drive_clock.dart' show UiForeground;
import 'package:meshsonar/ui/network/nodes/node_ui.dart' show UpdatedLine;

void main() {
  final loaded = DateTime.utc(2026, 12, 24, 12);
  var now = loaded, asked = 0;

  Widget page({required bool shown}) => MaterialApp(
        home: TickerMode(enabled: shown, child: Scaffold(body: UpdatedLine(at: loaded, clock: () => now, onReturn: () => asked++))),
      );

  setUp(() {
    now = loaded;
    asked = 0;
  });
  tearDown(UiForeground.debugReset);

  testWidgets('back from another tab: an old page loads again, a fresh one does not', (t) async {
    await t.pumpWidget(page(shown: true));
    await t.pumpWidget(page(shown: false));
    now = loaded.add(const Duration(minutes: 2));
    await t.pumpWidget(page(shown: true));
    await t.pump();
    expect(asked, 0);
    await t.pumpWidget(page(shown: false));
    now = loaded.add(const Duration(minutes: 10));
    await t.pumpWidget(page(shown: true));
    await t.pump();
    expect(asked, 1);
  });

  testWidgets('the app opened again after a while loads the page again', (t) async {
    await t.pumpWidget(page(shown: true));
    now = loaded.add(const Duration(minutes: 10));
    UiForeground.notifier.value = false;
    UiForeground.notifier.value = true;
    await t.pump();
    expect(asked, 1);
  });

  testWidgets('a page that stays in front is never polled', (t) async {
    await t.pumpWidget(page(shown: true));
    now = loaded.add(const Duration(minutes: 30));
    await t.pump(const Duration(minutes: 30));
    expect(asked, 0);
    expect(find.textContaining('Updated 30 min ago'), findsOneWidget);
  });
}
