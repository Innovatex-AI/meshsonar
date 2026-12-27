// My repeaters alerts (app 1.0): turning alerts on registers for push and sends the whole list (muted ones left out), the quiet
// time and mute changes re-send, turning off deletes this phone on the server, and the settings survive a restart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/app/my_repeater_alerts.dart';
import 'package:meshsonar/core/repeater_watch_api.dart';
import 'package:meshsonar/platform/push_channel.dart';

const k1 = '4f199584624bb836b6236a1becf56c22dc204f37e5775eda542895a88c4c164c';
const k2 = 'c48e58a12ba6d3040af2806c373e80452ef09c6a06b4d67eb82fa9cd3b69af65';

void main() {
  late Directory dir;
  final calls = <http.Request>[];
  final watched = <Uri?>[];
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mra');
    calls.clear();
    watched.clear();
  });
  // The store's last save can still be landing in the folder when a test ends: retry the delete briefly instead of
  // failing on "Directory not empty".
  tearDown(() async {
    for (var i = 0; i < 20; i++) {
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
        return;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  MyRepeaterAlerts make({String? key = 'drv', Object? token = const (token: 'ab12', env: 'sandbox'), int status = 200, bool supported = true, bool android = false, String pushStatus = 'denied'}) {
    final c = MockClient((r) async {
      calls.add(r);
      if (status != 200) return http.Response(jsonEncode({'error': 'Too many changes. Try again later.'}), status);
      if (r.method == 'DELETE') return http.Response(jsonEncode({'removed': true}), 200);
      final b = jsonDecode(r.body) as Map;
      return http.Response(
        jsonEncode({
          'device': {'quietMin': b['quietMin'], 'enabled': true},
          'repeaters': [
            for (final x in b['repeaters'] as List) {'key': x['key'], 'label': x['label'], 'state': 'ok', 'quietAfterMin': 720, 'hoursHeard7d': 20},
          ],
        }),
        200,
      );
    });
    return MyRepeaterAlerts(
      file: File('${dir.path}/my_repeater_alerts.json'),
      baseUrl: () => Uri.parse('https://meshsonar.com/'),
      driverKey: () => key,
      registerPush: () async => token as PushToken?,
      apiFactory: (b) => RepeaterWatchApi(b, client: c),
      pushSupported: () => supported,
      fetches: () => android,
      watch: (u) async => watched.add(u),
      pushStatus: () async => pushStatus,
    );
  }

  test('on: one PUT to /api/cmh/repeater-watch with the driver key, token, quiet time and the list without muted ones', () async {
    final a = make();
    await a.setList([(key: k2, label: 'Westside'), (key: k1.toUpperCase(), label: 'Hilltop')]);
    expect(calls, isEmpty, reason: 'nothing is sent while alerts are off');
    await a.setMuted(k2, true);
    expect(await a.setEnabled(true), isTrue);
    final put = calls.single;
    expect(put.method, 'PUT');
    expect(put.url.toString(), 'https://meshsonar.com/api/cmh/repeater-watch');
    expect(put.headers['x-driver-key'], 'drv');
    final body = jsonDecode(put.body) as Map;
    expect(body['token'], 'ab12');
    expect(body['env'], 'sandbox');
    expect(body['quietMin'], quietDefaultMin);
    expect(body['repeaters'], [
      {'key': k1, 'label': 'Hilltop'},
    ]);
    expect(a.enabled, isTrue);
    expect(a.watches(k1), isTrue);
    expect(a.watches(k2), isFalse);
    expect(a.watched(k1)?.state, WatchState.ok);
    expect(a.watched(k1)?.quietAfterMin, 720);
  });

  test('quiet time and unmute send the list again; off sends DELETE with the token', () async {
    final a = make();
    await a.setList([(key: k1, label: 'Hilltop'), (key: k2, label: null)]);
    await a.setEnabled(true);
    await a.setQuietMin(60);
    expect((jsonDecode(calls.last.body) as Map)['quietMin'], 60);
    await a.setQuietMin(61);
    expect(calls, hasLength(2), reason: 'not a choice');
    await a.setMuted(k2, true);
    expect(((jsonDecode(calls.last.body) as Map)['repeaters'] as List).map((e) => (e as Map)['key']), [k1]);
    await a.setEnabled(false);
    expect(calls.last.method, 'DELETE');
    expect(jsonDecode(calls.last.body), {'token': 'ab12'});
    expect(a.enabled, isFalse);
    expect(a.watched(k1), isNull);
  });

  test('Android: says so to the server, starts fetching once the server has the list, stops when turned off', () async {
    final a = make(android: true, status: 429);
    await a.setList([(key: k1, label: 'Hilltop')]);
    expect(await a.setEnabled(true), isFalse);
    expect(watched, isEmpty, reason: 'the server has no list yet');
    calls.clear();
    final b = make(android: true);
    await b.setList([(key: k1, label: 'Hilltop')]);
    expect(await b.setEnabled(true), isTrue);
    expect((jsonDecode(calls.single.body) as Map)['platform'], 'android');
    expect(watched, [Uri.parse('https://meshsonar.com/api/cmh/repeater-watch')]);
    await b.setEnabled(false);
    expect(watched.last, isNull);

    calls.clear();
    final iphone = make();
    await iphone.setEnabled(true);
    expect((jsonDecode(calls.single.body) as Map).containsKey('platform'), isFalse);
  });

  test('saved across a restart: on, quiet time, muted, list', () async {
    final a = make();
    await a.setList([(key: k1, label: 'Hilltop'), (key: k2, label: 'W')]);
    await a.setEnabled(true);
    await a.setQuietMin(720);
    await a.setMuted(k2, true);
    final b = make();
    await b.load();
    expect(b.enabled, isTrue);
    expect(b.quietMin, 720);
    expect(b.isMuted(k2), isTrue);
    calls.clear();
    await b.sync();
    expect(((jsonDecode(calls.single.body) as Map)['repeaters'] as List).single, {'key': k1, 'label': 'Hilltop'});
  });

  test('notifications refused, no key, a computer and a server error each leave alerts off with plain words', () async {
    final denied = make(token: null);
    expect(await denied.setEnabled(true), isFalse);
    expect(denied.enabled, isFalse);
    expect(denied.error, contains('Notifications are off'));
    expect(calls, isEmpty);

    // Allowed, but no token came back (no internet, Apple did not answer): not a permission problem.
    final noToken = make(token: null, pushStatus: 'authorized');
    expect(await noToken.setEnabled(true), isFalse);
    expect(noToken.error, 'This phone could not register for alerts. Check the connection and try again.');

    final noKey = make(key: null);
    expect(await noKey.setEnabled(true), isFalse);
    expect(noKey.error, contains('key'));

    final computer = make(supported: false);
    expect(await computer.setEnabled(true), isFalse);
    expect(computer.error, contains('iPhone or Android'));

    final busy = make(status: 429);
    expect(await busy.setEnabled(true), isFalse);
    expect(busy.enabled, isFalse);
    expect(busy.error, 'Too many changes. Try again later.');
  });

  test('the account: its mutes and quiet time are taken over and sent on, without being told back; own changes are told', () async {
    final a = make();
    await a.setList([(key: k1, label: 'Hilltop'), (key: k2, label: 'Westside')]);
    await a.setEnabled(true);
    final told = <String>[];
    a.onMuted = (k, m) => told.add('$k $m');
    a.onQuietMin = (m) => told.add('$m');
    await a.takeAccount({k2}, 720);
    final b = jsonDecode(calls.last.body) as Map;
    expect(b['quietMin'], 720);
    expect([for (final r in b['repeaters'] as List) r['key']], [k1]);
    expect(told, isEmpty);
    final n = calls.length;
    await a.takeAccount({k2}, 720);
    expect(calls.length, n, reason: 'nothing changed, nothing sent');
    await a.setMuted(k2, false);
    await a.setQuietMin(60);
    expect(told, ['$k2 false', '60']);
  });

  test('follows the account while closed: one removed on another device leaves, one claimed there joins, the last one too', () async {
    final a = make();
    await a.setList([(key: k1, label: 'Hilltop')]);
    await a.setEnabled(true);
    await a.follow(keep: {k2}, claimed: [(key: k2, label: 'Westside')]);
    expect([for (final r in (jsonDecode(calls.last.body) as Map)['repeaters'] as List) r['key']], [k2]);
    await a.follow(keep: {}, claimed: []);
    expect((jsonDecode(calls.last.body) as Map)['repeaters'], isEmpty);
  });
}
