// One "Radio battery low" notice per discharge, on two low readings, never without a believable voltage or while charging.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/alerts/radio_battery_watch.dart';
import 'package:meshsonar/radio/tools/device_settings.dart';

void main() {
  var said = <String>[];
  final alerts = <String>[];
  RadioBatteryWatch watch() => RadioBatteryWatch(
        notified: () => said,
        setNotified: (k) async => said = k,
        alert: (n, p, mv) async => alerts.add('$n $p'),
      );
  bool read(RadioBatteryWatch w, int mv, [String key = 'aa']) => w.reading(radioKey: key, name: 'Truck', mv: mv);

  setUp(() {
    said = [];
    alerts.clear();
    activeBatteryChemistry = BatteryChemistry.liIon;
  });
  tearDown(() => activeBatteryChemistry = BatteryChemistry.liIon);

  test('two low readings give one notice, then quiet until charged, also after a restart', () {
    var w = watch();
    expect(read(w, 3600), isTrue, reason: 'read again soon');
    expect(alerts, isEmpty);
    read(w, 3590);
    expect(alerts, ['Truck 14']);
    read(w, 3500);
    read(w, 3700); // 30 %: a rebound, not a charge
    read(w, 3500);
    read(w, 3490);
    w = watch(); // the app restarted
    read(w, 3480);
    read(w, 3470);
    expect(alerts, hasLength(1));
    read(w, 4100); // charged
    read(w, 3590);
    read(w, 3590);
    expect(alerts, hasLength(2));
  });

  test('a single dip is not a low battery', () {
    final w = watch();
    read(w, 3600);
    read(w, 3850);
    read(w, 3600);
    expect(alerts, isEmpty);
  });

  test('no battery, USB power and charging are silent', () {
    final w = watch();
    for (final mv in [0, 0, 120, 120, 2500, 2500]) {
      expect(read(w, mv), isFalse);
    }
    read(w, 3500);
    read(w, 3560);
    read(w, 3610);
    expect(alerts, isEmpty);
  });

  test('the battery type decides what low is, and radios are counted apart', () {
    activeBatteryChemistry = BatteryChemistry.lifepo4;
    final w = watch();
    read(w, 3300);
    read(w, 3300); // 70 % of a LiFePO4 cell
    expect(alerts, isEmpty);
    read(w, 3100);
    read(w, 3100, 'bb');
    expect(alerts, isEmpty, reason: 'one reading each');
    read(w, 3090, 'bb');
    expect(alerts, hasLength(1));
  });
}
