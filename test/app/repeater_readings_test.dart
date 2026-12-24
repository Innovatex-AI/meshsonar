import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/app/repeater_readings.dart';
import 'package:meshsonar/core/wardrive_api.dart';
import 'package:meshsonar/radio/tools/device_settings.dart' show BatteryChemistry;

void main() {
  final repeater = 'ab' * 32;
  late List<http.Request> seen;
  late int status;
  late bool sharing, supported;
  late DateTime now;
  setUp(() {
    seen = [];
    status = 200;
    sharing = supported = true;
    now = DateTime.utc(2026, 12, 24, 12);
  });
  RepeaterReadings make({File? file, String? key = 'driver-key-123'}) => RepeaterReadings(
      driverKey: () => key,
      api: () => WardriveApi(Uri.parse('https://meshsonar.com'), client: MockClient((req) async {
            seen.add(req);
            return http.Response(jsonEncode({'stored': 1}), status);
          })),
      sharing: () => sharing,
      supported: () => supported,
      clock: () => now,
      file: file);
  List sent(int i) => jsonDecode(seen[i].body)['readings'] as List;

  test('a reading goes to repeater-readings with its time and nothing about the person', () async {
    expect(await make().add(repeater.toUpperCase(), now, volts: 3.861, tempC: 21.5), isTrue);
    expect(seen.single.url.toString(), 'https://meshsonar.com/api/cmh/repeater-readings');
    expect(seen.single.headers['x-driver-key'], 'driver-key-123');
    expect(jsonDecode(seen.single.body), {
      'readings': [{'key': repeater, 'at': '2026-12-24T12:00:00.000Z', 'batteryMv': 3861, 'tempC': 21.5}],
    });
  });

  test('sharing off, a bad key, or a board that answers 0 V: nothing kept or sent', () async {
    final r = make();
    expect(await r.add(repeater, now, volts: 0), isFalse);
    expect(await r.add('abcd', now, volts: 3.9), isFalse);
    sharing = false;
    expect(await r.add(repeater, now, volts: 3.9), isFalse);
    expect(seen, isEmpty);
    expect(r.queued, 0);
  });

  test('no signal or an older server: it waits on the phone, survives a restart, goes later; 7 days old is dropped', () async {
    final dir = Directory.systemTemp.createTempSync('rr');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = File('${dir.path}/repeater_readings.json');
    supported = false;
    await make(file: f).add(repeater, now.subtract(const Duration(days: 6)), volts: 3.9);
    expect(seen, isEmpty);
    supported = true;
    status = 503;
    final r = make(file: f);
    await r.add(repeater, now, volts: 3.8);
    expect((r.queued, sent(0).length), (2, 2));
    status = 200;
    now = now.add(const Duration(days: 2));
    final again = make(file: f);
    expect(await again.flush(), isTrue);
    expect(sent(1).single['batteryMv'], 3800);
    expect(make(file: f).queued, 0);
  });

  test('a refused batch is dropped, not sent for ever; discard empties what waits', () async {
    status = 400;
    final r = make();
    await r.add(repeater, now, volts: 3.8);
    expect(r.queued, 0);
    status = 503;
    await r.add(repeater, now, volts: 3.8);
    expect(r.queued, 1);
    r.discard();
    expect(r.queued, 0);
  });

  test('the battery type is kept per repeater and goes with the reading on screen', () async {
    final dir = Directory.systemTemp.createTempSync('rr');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = File('${dir.path}/repeater_readings.json');
    final r = make(file: f);
    expect(r.typeOf(repeater), isNull);
    await r.setType(repeater, BatteryChemistry.lifepo4, last: (at: now, volts: 3.31, tempC: null));
    expect(sent(0).single, {'key': repeater, 'at': '2026-12-24T12:00:00.000Z', 'batteryMv': 3310, 'battery': 'lifepo4'});
    expect(make(file: f).typeOf(repeater), BatteryChemistry.lifepo4);
  });
}
