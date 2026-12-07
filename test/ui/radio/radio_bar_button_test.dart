// The radio button in the top bar of every tab (lib/ui/radio/radio_bar_button.dart): it always says where the link stands
// and one tap opens the radio page (Andy, Dec 6 2026: "I need an easy way to access my radio").
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/connect_screen.dart';
import 'package:meshsonar/ui/design/tokens.dart';
import 'package:meshsonar/ui/radio/radio_bar_button.dart';

import '../fakes.dart';

Future<void> _pump(WidgetTester tester, Harness h) async {
  await tester.pumpWidget(AppScope(
    state: h.state,
    child: MaterialApp(
      theme: meshSonarTheme(Brightness.dark),
      home: Scaffold(appBar: AppBar(title: const Text('Tools'), actions: const [RadioBarButton()])),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('no radio: an orange Connect that opens the radio page', (tester) async {
    final h = Harness();
    await h.state.init();
    await _pump(tester, h);
    final b = find.byKey(const Key('radio-bar-button'));
    expect(find.descendant(of: b, matching: find.text('Connect')), findsOneWidget);
    await tester.tap(b);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ConnectScreen), findsOneWidget);
  });

  testWidgets('connected: a green dot and the radio name, cut to fit', (tester) async {
    final h = Harness();
    await h.state.init();
    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    await _pump(tester, h);
    final b = find.byKey(const Key('radio-bar-button'));
    expect(find.descendant(of: b, matching: find.text('Connect')), findsNothing);
    final name = h.state.selfInfo?.name ?? h.state.device?.name ?? 'Radio';
    final shown = name.length > RadioBarButton.maxName ? '${name.substring(0, RadioBarButton.maxName - 1)}…' : name;
    expect(find.descendant(of: b, matching: find.text(shown)), findsOneWidget);
    await h.state.disconnect();
    await tester.pump(const Duration(seconds: 2));
    expect(find.descendant(of: b, matching: find.text('Connect')), findsOneWidget, reason: 'it follows the link');
  });
}
