import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/app/region_answer_uploader.dart';
import 'package:meshsonar/core/privacy_zones.dart';
import 'package:meshsonar/core/wardrive_api.dart';

void main() {
  final repeater = 'ab' * 32;
  late List<http.Request> seen;
  late WardriveApi api;
  setUp(() {
    seen = [];
    api = WardriveApi(Uri.parse('https://meshsonar.com'), client: MockClient((req) async {
      seen.add(req);
      return http.Response(jsonEncode({'stored': 1}), 200);
    }));
  });

  RegionAnswerUploader uploader({
    String? key = 'driver-key-123',
    ({double lat, double lon})? pos = (lat: 40.1, lon: -83.0),
    PrivacyZones zones = const PrivacyZones([]),
    bool enabled = true,
  }) =>
      RegionAnswerUploader(driverKey: () => key, api: () => api, position: () => pos, zones: () => zones, enabled: () => enabled);

  test('an answer goes to repeater-checks with the driver key, lowercase regions and the phone position', () async {
    expect(await uploader().report(repeater.toUpperCase(), ['*', 'CMH', 'cmh-north', 'cmh']), isTrue);
    final r = seen.single;
    expect(r.method, 'POST');
    expect(r.url.toString(), 'https://meshsonar.com/api/cmh/repeater-checks');
    expect(r.headers['x-driver-key'], 'driver-key-123');
    expect(jsonDecode(r.body), {
      'results': [
        {'key': repeater, 'kind': 'regions', 'ok': true, 'regions': ['*', 'cmh', 'cmh-north']},
      ],
      'lat': 40.1,
      'lon': -83.0,
    });
  });

  test('no answer is ok:false; no position known (and no zones) sends no lat/lon; at most 32 regions', () async {
    final u = uploader(pos: null);
    expect(await u.report(repeater, null), isTrue);
    expect(jsonDecode(seen.single.body), {
      'results': [
        {'key': repeater, 'kind': 'regions', 'ok': false},
      ],
    });
    await u.report(repeater, [for (var i = 0; i < 40; i++) 'r$i']);
    expect(((jsonDecode(seen.last.body)['results'] as List).single['regions'] as List), hasLength(32));
  });

  test('nothing is sent without a driver key, with a bad repeater key, or when the server has no repeater checks', () async {
    expect(await uploader(key: null).report(repeater, ['cmh']), isFalse);
    expect(await uploader(key: '').report(repeater, ['cmh']), isFalse);
    expect(await uploader().report('abcd', ['cmh']), isFalse);
    expect(await uploader(enabled: false).report(repeater, ['cmh']), isFalse);
    expect(seen, isEmpty);
  });

  test('privacy zones: inside one, zones not read yet, or zones set with no position = nothing sent', () async {
    const home = PrivacyZones([PrivacyZone(lat: 40.1, lon: -83.0, radiusM: 500)]);
    expect(await uploader(zones: home).report(repeater, ['cmh']), isFalse);
    expect(await uploader(zones: PrivacyZones.notLoaded).report(repeater, ['cmh']), isFalse);
    expect(await uploader(zones: home, pos: null).report(repeater, ['cmh']), isFalse);
    expect(seen, isEmpty);
    expect(await uploader(zones: home, pos: (lat: 40.2, lon: -83.0)).report(repeater, ['cmh']), isTrue, reason: 'outside the zone');
    expect(seen, hasLength(1));
  });

  test('a server error is swallowed', () async {
    api = WardriveApi(Uri.parse('https://meshsonar.com'), client: MockClient((req) async => http.Response('{"error":"nope"}', 500)));
    expect(await uploader().report(repeater, ['cmh']), isFalse);
  });
}
