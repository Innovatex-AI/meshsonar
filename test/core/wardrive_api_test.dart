import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/core/drive_context_wire.dart' show ContextUpload;
import 'package:meshsonar/core/wardrive_api.dart';

void main() {
  test('rules: defaults where a region set nothing; bad values fall back; floods off; the shared interval', () {
    expect(WardriveRules.fromJson(null), WardriveRules.defaults);
    final r = WardriveRules.fromJson({'floodBudgetPerHour': 10, 'floodScope': 'us-oh', 'freshnessDays': 21, 'forcedMode': null, 'pathHashBytes': 2});
    expect([r.floodBudgetPerHour, r.floodScope, r.freshnessDays, r.forcedMode, r.pathHashBytes], [10, 'us-oh', 21, null, 2]);
    expect(WardriveRules.fromJson({'floodBudgetPerHour': -3, 'floodScope': 'Bad!', 'pathHashBytes': 4}), WardriveRules.defaults);
    expect(WardriveRules.defaults.floodBudgetPerHour, 120);
    expect(WardriveRules.defaults.floodInterval(1), const Duration(seconds: 30));
    expect(WardriveRules.defaults.floodInterval(3), const Duration(seconds: 30), reason: 'per driver: other drivers do not stretch it');
    expect(const WardriveRules(floodBudgetPerHour: 60).floodInterval(), const Duration(minutes: 1));
    expect(r.floodInterval(1), const Duration(minutes: 6));
    expect(WardriveRules.fromJson({'floodBudgetPerHour': 240}).floodBudgetPerHour, 120, reason: 'never more than two a minute');
    expect(const WardriveRules(forcedMode: ForcedMode.discovery).floodInterval(1), isNull);
    expect(const WardriveRules(floodBudgetPerHour: 0).floodsOff, isTrue);
  });

  test('the driver\'s flood gap: own switch first, then the region, then the slower of the region budget and Flood every', () {
    const d = WardriveRules.defaults;
    expect(driverFloodGap(floodsOn: true, floodEverySec: 30, rules: d).gap, const Duration(seconds: 30));
    expect(driverFloodGap(floodsOn: true, floodEverySec: 60, rules: d).gap, const Duration(minutes: 1));
    final off = driverFloodGap(floodsOn: false, floodEverySec: 30, rules: d);
    expect([off.gap, off.why], [null, 'Floods are off in Settings › Driving']);
    final region = driverFloodGap(floodsOn: true, floodEverySec: 30, rules: const WardriveRules(forcedMode: ForcedMode.discovery));
    expect([region.gap, region.why], [null, 'This region has floods off']);
    expect(driverFloodGap(floodsOn: true, floodEverySec: 30, rules: const WardriveRules(floodBudgetPerHour: 10)).gap, const Duration(minutes: 6),
        reason: 'a region admin\'s lower budget wins');
    expect(driverFloodGap(floodsOn: true, floodEverySec: 30, rules: d, checkin: const Duration(minutes: 2)).gap, const Duration(minutes: 2));
    expect(driverFloodGap(floodsOn: true, floodEverySec: 60, rules: d, checkin: const Duration(seconds: 30)).gap, const Duration(minutes: 1),
        reason: 'the driver\'s own limit wins when it is slower');
  });

  test('settings: floods on, check and flood every 30 s by default, saved only when changed, values snap to 30 s steps', () {
    const s = Settings();
    expect([s.floodsOn, s.floodEverySec, s.intervalSec], [true, 30, 30]);
    expect(s.toJson().containsKey('wardrive_floods'), isFalse);
    expect(s.toJson().containsKey('flood_every_sec'), isFalse);
    final c = s.copyWith(floodsOn: false, floodEverySec: 90, intervalSec: 60);
    final back = Settings.fromJson(c.toJson());
    expect([back.floodsOn, back.floodEverySec, back.intervalSec], [false, 90, 60]);
    expect(Settings.fromJson({...s.toJson(), 'flood_every_sec': 999}).floodEverySec, 120);
    expect(s.copyWith(floodEverySec: 0).floodEverySec, 30);
    expect(s.copyWith(intervalSec: 45).intervalSec, 60, reason: 'a saved 45 s check gap becomes 60 s');
    // 1.0.24 files: "Floods a minute" 1 = a flood every 60 s, 2 = every 30 s.
    expect(Settings.fromJson({...s.toJson(), 'floods_per_minute': 1}).floodEverySec, 60);
    expect(Settings.fromJson({...s.toJson(), 'floods_per_minute': 2}).floodEverySec, 30);
  });

  test('client: rules by slug, check-in with the driver key, checks due and reported', () async {
    final seen = <http.Request>[];
    final c = MockClient((req) async {
      seen.add(req);
      return switch (req.url.path) {
        '/api/cmh/wardrive-rules' => http.Response(jsonEncode({'regions': [{'slug': 'cmh', 'rules': {'floodBudgetPerHour': 120, 'freshnessDays': 3}}]}), 200),
        '/api/cmh/wardrive-checkin' => http.Response(jsonEncode({'region': 'cmh', 'rules': {}, 'activeDrivers': 2, 'floodIntervalSec': 360, 'validForSec': 120}), 200),
        '/api/cmh/repeater-checks-due' => http.Response(jsonEncode({'regions': ['ab' * 32], 'basic': []}), 200),
        _ => http.Response(jsonEncode({'stored': 1}), 200),
      };
    });
    final api = WardriveApi(Uri.parse('https://meshsonar.com'), client: c);
    expect((await api.rules())['cmh'], WardriveRules.defaults);
    final a = await api.checkin('k' * 32, lat: 40, lon: -83, mode: DriveMode.standard, sending: true);
    expect([a.region, a.activeDrivers, a.floodInterval], ['cmh', 2, const Duration(minutes: 6)]);
    expect(seen[1].headers['x-driver-key'], 'k' * 32);
    expect(jsonDecode(seen[1].body), {'lat': 40, 'lon': -83, 'mode': 'standard', 'sending': true});
    expect((await api.checksDue('k' * 32, ['ab' * 32])).regions, ['ab' * 32]);
    await api.reportChecks('k' * 32, [RepeaterCheckResult.regions('ab' * 32, ok: true, regions: ['*', 'cmh'])], lat: 40, lon: -83);
    expect(jsonDecode(seen.last.body), {'results': [{'key': 'ab' * 32, 'kind': 'regions', 'ok': true, 'regions': ['*', 'cmh']}], 'lat': 40, 'lon': -83});
  });

  test('repeater-regions: a public GET with the key, parsed; only "*" is no region; a bad answer throws', () async {
    final seen = <http.Request>[];
    var body = <String, Object?>{'key': 'ab' * 32, 'name': 'Hill', 'regions': ['*', 'cmh'], 'regionsAt': '2026-12-20T10:00:00Z', 'regionsOk': true, 'noRegion': false};
    final api = WardriveApi(Uri.parse('https://meshsonar.com/'), client: MockClient((req) async {
      seen.add(req);
      return http.Response(jsonEncode(body), 200);
    }));
    final r = await api.repeaterRegions('AB' * 32);
    expect(seen.single.method, 'GET');
    expect(seen.single.url.toString(), 'https://meshsonar.com/api/cmh/repeater-regions?key=${'ab' * 32}');
    expect(seen.single.headers.containsKey('x-driver-key'), isFalse);
    expect([r.name, r.named, r.regionsAt, r.regionsOk, r.noRegion], ['Hill', ['cmh'], DateTime.utc(2026, 12, 20, 10), true, false]);
    body = {'key': 'ab' * 32, 'regions': ['*'], 'regionsAt': null, 'regionsOk': true, 'noRegion': false};
    expect((await api.repeaterRegions('ab' * 32)).noRegion, isTrue);
    body = {'key': 'ab' * 32, 'name': 'Hill', 'regions': null, 'regionsAt': null, 'regionsOk': null, 'noRegion': false};
    final n = await api.repeaterRegions('ab' * 32);
    expect([n.regions, n.noRegion], [null, false]);
    body = {'nope': 1};
    await expectLater(api.repeaterRegions('ab' * 32), throwsA(isA<WardriveApiException>()));
  });

  test('a "no answer" ping: outcome no_answer on a v1.3 body, its local key never on the wire, never a ping nobody heard', () {
    final p = DrivePing(id: 'a', ts: DateTime.utc(2026, 12, 15), lat: 40, lon: -83, windowMs: 7000, noAnswer: true);
    expect(p.heardNothing, isFalse);
    expect(DrivePing.fromJson(p.toJson()).noAnswer, isTrue);
    final b = DriveBatch(
        app: const AppInfo(name: 'MeshSonar'),
        session: DriveSession(id: 's', startedAt: DateTime.utc(2026, 12, 15), channel: '#wardriving'),
        pings: [p],
        context: const ContextUpload(weather: false),
        v13: true);
    final j = (b.toJson()['pings'] as List).single as Map;
    expect(j['outcome'], 'no_answer');
    expect(j.containsKey('no_answer'), isFalse);
  });

  test('settings: Survey survives JSON and is written only when on', () {
    expect(const Settings().survey, isFalse);
    expect(const Settings().toJson().containsKey('survey_mode'), isFalse);
    expect(Settings.fromJson(const Settings().copyWith(survey: true).toJson()).survey, isTrue);
  });
}
