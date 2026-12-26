// The Status check card on My repeaters: what it says with and without a radio, and that the daily switch starts off.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/repeater_checks.dart';
import 'package:meshsonar/core/units.dart';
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
  test('uptime in the list is one short figure', () {
    expect([for (final n in [20, 90, 3600, 86399, 86400, 172800, 433921]) shortUptime(n)], ['1 min', '1 min', '1 h', '23 h', '24 h', '2 days', '5 days']);
    final at = DateTime.utc(2026, 12, 26, 1);
    expect(checkLine(RepeaterCheck(at, CheckOutcome.answered, volts: 3.86, uptimeSecs: 3600), at, units: const Units(UnitSystem.imperial)), 'Checked just now: 3.86 V, up 1 h');
    expect(checkLine(RepeaterCheck(at, CheckOutcome.answered, volts: 3.9, tempC: -6.7, uptimeSecs: 433921), at, units: const Units(UnitSystem.imperial)), 'Checked just now: 3.90 V, 20 °F, up 5 days');
  });

  RepeaterChecks make({required bool connected, required Set<String> owned}) => RepeaterChecks(
        radio: () => connected ? _Radio() : null,
        owned: () => owned,
        idle: () => true,
        onReading: (_, _, _, _) {},
        clock: () => DateTime.utc(2026, 12, 24),
        delay: (_) async {},
      );
  Future<void> show(WidgetTester t, RepeaterChecks c) => t.pumpWidget(MaterialApp(
        home: Scaffold(body: ListenableBuilder(listenable: c, builder: (_, _) => ChecksCard(checks: c, nameOf: (k) => k))),
      ));

  testWidgets('no radio: says to connect, and Check all is off', (t) async {
    await show(t, make(connected: false, owned: {'aa' * 32}));
    expect(find.text('Connect your radio to check them.'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const Key('my-repeaters-check-all'))).onPressed, isNull);
  });

  testWidgets('with a radio: says what is asked; the daily check is off until turned on', (t) async {
    final c = make(connected: true, owned: {'aa' * 32, 'bb' * 32});
    await show(t, c);
    expect(find.text('Asks your 2 claimed repeaters for battery, temperature and uptime.'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const Key('my-repeaters-check-all'))).onPressed, isNotNull);
    expect(c.daily, isFalse);
    await t.tap(find.text('Check once a day'));
    await t.pumpAndSettle();
    expect(c.daily, isTrue);
  });
}
