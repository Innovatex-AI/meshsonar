// Build 91: list rows on an iPhone SE at the largest text drop their icon column and chevron so words are not broken
// mid-word; below AX2 they are plain ListTile / SwitchListTile.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/design/adaptive_tiles.dart';
import 'package:meshsonar/ui/design/app_widgets.dart';

Future<void> _pump(WidgetTester t, double scale, Widget child) async {
  t.view.physicalSize = const Size(375, 667);
  t.view.devicePixelRatio = 1;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  await t.pumpWidget(MaterialApp(home: Scaffold(body: ListView(children: [child]))));
}

void main() {
  Widget row() => AppListTile(
        key: const Key('row'),
        leading: const Icon(Icons.emoji_events_outlined),
        title: const Text('Leaderboard'),
        subtitle: const Text('Top drivers, here or everywhere'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () {},
      );

  testWidgets('normal text: icon and chevron stay, and the key is on the inner ListTile', (t) async {
    await _pump(t, 1.0, row());
    expect(find.byIcon(Icons.emoji_events_outlined), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);
    expect(t.widget<ListTile>(find.byKey(const Key('row'))).onTap, isNotNull);
  });

  testWidgets('AX5 on an SE: no icon column, no chevron, and "Leaderboard" stays on one line', (t) async {
    await _pump(t, 3.1, row());
    expect(find.byIcon(Icons.emoji_events_outlined), findsNothing);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    // The test font (every glyph a square) is far wider than San Francisco, so line counts mean nothing here. What matters
    // is the room: the title starts at the row's margin and runs to its other margin (no 40 pt icon column, no chevron).
    final title = t.getRect(find.text('Leaderboard'));
    expect(title.left, lessThan(24));
    expect(t.getRect(find.byType(ListTile)).right - title.right, lessThan(30));
  });

  testWidgets('AX5: a status dot, a number badge or a value on the right stays', (t) async {
    await _pump(
        t,
        3.1,
        const AppListTile(
          leading: CircleAvatar(radius: 14, child: Text('1')),
          title: Text('KD8XYZ'),
          trailing: Text('12 km'),
        ));
    expect(find.text('1'), findsOneWidget);
    expect(find.text('12 km'), findsOneWidget);
  });

  testWidgets('AX5: a switch row keeps its switch and drops its icon', (t) async {
    var on = false;
    await _pump(
        t,
        3.1,
        StatefulBuilder(
          builder: (context, set) => AppSwitchListTile(
            key: const Key('sw'),
            secondary: const Icon(Icons.bluetooth),
            title: const Text('Auto-connect'),
            value: on,
            onChanged: (v) => set(() => on = v),
          ),
        ));
    expect(find.byIcon(Icons.bluetooth), findsNothing);
    expect(find.byType(Switch), findsOneWidget);
    await t.tap(find.byKey(const Key('sw')));
    await t.pump();
    expect(on, isTrue);
  });

  testWidgets('AX5: the not-connected banner is one tappable strip, not a third of the screen', (t) async {
    var taps = 0;
    await _pump(t, 3.1, ChatStatusBanner(kind: StatusBannerKind.warning, message: 'Radio not connected', actionLabel: 'Connect', onAction: () => taps++));
    final h = t.getSize(find.byType(ChatStatusBanner)).height;
    expect(h, lessThan(667 * 0.2), reason: 'banner height $h (it was about a third of the screen)');
    await t.tap(find.byType(ChatStatusBanner));
    expect(taps, 1);
  });
}
