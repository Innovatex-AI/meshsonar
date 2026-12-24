// The Status check card on My repeaters: what it says with and without a radio, and that the daily switch starts off.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/repeater_checks.dart';
import 'package:meshsonar/radio/inbound.dart';
import 'package:meshsonar/radio/repeater_admin.dart';
import 'package:meshsonar/ui/my_repeaters/my_repeaters_screen.dart';

class _Radio implements CheckRadio {
  @override
  Future<List<RadioContact>> contacts() async => const [];
  @override
  RepeaterAdminSession session(RadioContact c) => throw StateError('nothing to ask');
  @override
  Future<String?> password(String k, {required bool ask}) async => null;
  @override
  Future<void> resetRoute(String k) async {}
  @override
  Future<void> restoreRoute(RadioContact before) async {}
}

void main() {
  RepeaterChecks make({required bool connected, required Set<String> owned}) => RepeaterChecks(
        radio: () => connected ? _Radio() : null,
        owned: () => owned,
        idle: () => true,
        onBattery: (_, __, ___) {},
        clock: () => DateTime.utc(2026, 12, 24),
        delay: (_) async {},
      );
  Future<void> show(WidgetTester t, RepeaterChecks c) => t.pumpWidget(MaterialApp(
        home: Scaffold(body: ListenableBuilder(listenable: c, builder: (_, __) => ChecksCard(checks: c, nameOf: (k) => k))),
      ));

  testWidgets('no radio: says to connect, and Check all is off', (t) async {
    await show(t, make(connected: false, owned: {'aa' * 32}));
    expect(find.text('Connect your radio to check them.'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const Key('my-repeaters-check-all'))).onPressed, isNull);
  });

  testWidgets('with a radio: says what is asked; the daily check is off until turned on', (t) async {
    final c = make(connected: true, owned: {'aa' * 32, 'bb' * 32});
    await show(t, c);
    expect(find.text('Asks your 2 claimed repeaters for battery and uptime.'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const Key('my-repeaters-check-all'))).onPressed, isNotNull);
    expect(c.daily, isFalse);
    await t.tap(find.text('Check once a day'));
    await t.pumpAndSettle();
    expect(c.daily, isTrue);
  });
}
