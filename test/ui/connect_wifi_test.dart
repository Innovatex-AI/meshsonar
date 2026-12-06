// Build 84 Wi-Fi radios on the Connect screen: the row, the address sheet (bad address says how to write it, a good one
// connects as tcp:host:port), and the screen and sheet on an iPhone SE at large text (build 89 polish: phones first).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/connect_screen.dart';

import 'fakes.dart';

Future<Harness> _open(WidgetTester tester, {double w = 390, double h = 844, double scale = 1, Brightness b = Brightness.light}) async {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final hs = Harness();
  await hs.state.init();
  await tester.pumpWidget(AppScope(
    state: hs.state,
    child: MaterialApp(theme: ThemeData(brightness: b), home: const ConnectScreen()),
  ));
  await tester.pumpAndSettle();
  return hs;
}

Future<void> _openSheet(WidgetTester tester) async {
  final row = find.byKey(const Key('connect-wifi'));
  await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a bad address says how to write one; a good one connects to tcp:host:port', (tester) async {
    final h = await _open(tester);
    await _openSheet(tester);
    expect(find.byKey(const Key('wifi-address')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('wifi-address')), 'not an address!');
    await tester.tap(find.byKey(const Key('wifi-connect')));
    await tester.pumpAndSettle();
    expect(find.text('Enter an address like 192.168.1.40 or 192.168.1.40:5000.'), findsOneWidget);
    final before = h.bt.connects;
    await tester.enterText(find.byKey(const Key('wifi-address')), '192.168.1.40');
    await tester.tap(find.byKey(const Key('wifi-connect')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('wifi-address')), findsNothing, reason: 'the sheet closed');
    expect(h.bt.connects, greaterThan(before), reason: 'the Wi-Fi id goes through the same connect path');
    expect(h.state.device?.id, 'tcp:192.168.1.40:5000');
  });

  for (final scale in [1.0, 2.0, 3.1]) {
    for (final b in Brightness.values) {
      testWidgets('iPhone SE at text x$scale ${b.name}: the Wi-Fi row and its sheet fit, Connect stays reachable', (tester) async {
        await _open(tester, w: 375, h: 667, scale: scale, b: b);
        expect(tester.takeException(), isNull);
        await _openSheet(tester);
        expect(tester.takeException(), isNull);
        final connect = find.byKey(const Key('wifi-connect'));
        expect(connect, findsOneWidget);
        expect(tester.getRect(connect).bottom, lessThanOrEqualTo(667));
        expect(tester.getSize(connect).height, greaterThanOrEqualTo(44));
      });
    }
  }
}
