// GET /v1/board as the app reads it: rows, the new and quiet lists, an older server.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/v1/network_api.dart';
import 'package:meshsonar/core/v1/region_board_api.dart';

final now = DateTime.utc(2026, 12, 28, 6);
String k(String c) => c * 64;
String ago({int days = 0, int hours = 0}) => now.subtract(Duration(days: days, hours: hours)).toIso8601String();

Map<String, dynamic> row(String key, {String? name = 'R', String role = 'repeater', String? first, bool sure = true, String? quiet, Object? position = const {'lat': 40.0, 'lon': -83.0}}) =>
    {'key': key, 'name': name, 'role': role, 'position': position, 'firstHeardAt': first, 'firstHeardSure': sure, 'lastHeardAt': ago(hours: 1), 'lastHeardHow': 'path', 'lastDriveAt': null, 'wentQuietAt': quiet, 'days': null};

void main() {
  setUp(resetV1NotLive);

  test('new: sure first dates inside the time, newest first; quiet by when it went quiet; rooms are neither', () {
    final b = RegionBoard.parse({
      'datesReady': true,
      'rows': [
        row(k('a'), first: ago(days: 2)),
        row(k('b'), first: ago(hours: 3)),
        row(k('c'), first: ago(days: 1), sure: false),
        row(k('d'), first: ago(days: 90), quiet: ago(days: 5)),
        row(k('e'), quiet: ago(hours: 2)),
        row(k('f'), quiet: ago(days: 9)),
        row(k('1'), role: 'room', first: ago(hours: 1)),
        {'key': 4},
      ],
    });
    expect(b.rows, hasLength(7));
    expect(b.fresh(1, now).map((r) => r.key), [k('b')]);
    expect(b.fresh(3, now).map((r) => r.key), [k('b'), k('a')]);
    expect(b.quiet(1, now).map((r) => r.key), [k('e')]);
    expect(b.quiet(7, now).map((r) => r.key), [k('e'), k('d')]);
  });

  test('the ID is the first 2 bytes of the key; a missing name and an impossible place are said as such', () {
    final r = BoardRow.tryParse(row('AB12${'0' * 60}', name: ' ', position: {'lat': 140, 'lon': 0}))!;
    expect(r.id, 'AB12');
    expect(r.label, 'No name');
    expect(r.position, isNull);
    expect(r.lastHeardHow, HeardHow.path);
  });

  group('the read', () {
    final was = networkApiFactory;
    tearDown(() => networkApiFactory = was);
    void answer(int status, String body) =>
        networkApiFactory = (b) => NetworkApi(b, client: MockClient((r) async {
              expect(r.url.toString(), 'https://cmh.meshsonar.com/v1/board');
              return http.Response(body, status, headers: {'content-type': 'application/json'});
            }));

    test('reads the envelope', () async {
      answer(200, jsonEncode({'data': {'datesReady': false, 'quietAfterH': 72, 'rows': [row(k('a'))]}, 'meta': {'apiVersion': '1'}}));
      final b = await fetchRegionBoard('https://cmh.meshsonar.com');
      expect(b.datesReady, isFalse);
      expect(b.rows.single.key, k('a'));
    });

    test('a server without the board, with or without a v1 answer, is "not offered"; a busy one is an error', () async {
      answer(404, '<html>');
      await expectLater(fetchRegionBoard('https://cmh.meshsonar.com'), throwsA(isA<BoardNotOffered>()));
      resetV1NotLive();
      answer(404, jsonEncode({'error': {'code': 'not_found', 'message': 'No such endpoint.'}}));
      await expectLater(fetchRegionBoard('https://cmh.meshsonar.com'), throwsA(isA<BoardNotOffered>()));
      answer(503, jsonEncode({'error': {'code': 'busy', 'message': 'Busy.'}}));
      await expectLater(fetchRegionBoard('https://cmh.meshsonar.com'), throwsA(isA<V1Error>()));
    });
  });

  // Answered by the site's own /v1/board (site PR 966) over a scratch database with made-up repeaters.
  test('a real answer of /v1/board: every row, its dates, new and quiet', () async {
    final body = File('test/fixtures/v1/region_board.json').readAsStringSync();
    late Uri asked;
    final b = await http.runWithClient(
      () => fetchRegionBoard('https://cmh.meshsonar.com'),
      () => MockClient((r) async {
        asked = r.url;
        return http.Response(body, 200, headers: {'content-type': 'application/json; charset=utf-8'});
      }),
    );
    expect(asked.path, '/v1/board');
    expect(b.datesReady, isTrue);
    expect(b.rows.map((r) => r.name), [for (var i = 1; i <= 8; i++) 'Rep $i']);
    expect(b.rows.first.id, '1111');
    expect(b.rows.first.position, isNotNull);
    expect(b.rows.first.firstHeardAt, DateTime.parse('2026-12-27T06:09:37.415Z'));
    final at = DateTime.parse('2026-12-28T06:16:42Z');
    expect(b.fresh(1, at).map((r) => r.name), isEmpty, reason: 'Rep 1 came 24 hours and 7 minutes before');
    expect(b.fresh(3, at).map((r) => r.name), ['Rep 1', 'Rep 2']);
    expect(b.fresh(7, at).map((r) => r.name), [for (var i = 1; i <= 6; i++) 'Rep $i']);
    expect(b.quiet(1, at).map((r) => r.name), ['Rep 6', 'Rep 7']);
    expect(b.quiet(7, at).map((r) => r.name), ['Rep 6', 'Rep 7', 'Rep 8']);
  });
}
