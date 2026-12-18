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
    expect(WardriveRules.defaults.floodBudgetPerHour, 60);
    expect(WardriveRules.defaults.floodInterval(1), const Duration(minutes: 1));
    expect(WardriveRules.defaults.floodInterval(3), const Duration(minutes: 1), reason: 'per driver: other drivers do not stretch it');
    expect(r.floodInterval(1), const Duration(minutes: 6));
    expect(WardriveRules.fromJson({'floodBudgetPerHour': 120}).floodBudgetPerHour, 60, reason: 'never more than one a minute');
    expect(const WardriveRules(forcedMode: ForcedMode.discovery).floodInterval(1), isNull);
    expect(const WardriveRules(floodBudgetPerHour: 0).floodsOff, isTrue);
  });

  test('client: rules by slug, check-in with the driver key, checks due and reported', () async {
    final seen = <http.Request>[];
    final c = MockClient((req) async {
      seen.add(req);
      return switch (req.url.path) {
        '/api/cmh/wardrive-rules' => http.Response(jsonEncode({'regions': [{'slug': 'cmh', 'rules': {'floodBudgetPerHour': 60, 'freshnessDays': 14}}]}), 200),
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
