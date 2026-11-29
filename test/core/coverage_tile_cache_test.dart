// Coverage tiles, map-perf (Nov 28 2026): per-layer version tokens from /api/coverage/meta `tileVersions` (the `v` a tile
// request sends and the key it is cached under), the old global version when a server does not send them, and the disk cache
// the tile store reads before the network.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/coverage_v2.dart';
import 'package:meshsonar/core/user_agent.dart';

Map<String, dynamic> _meta() => jsonDecode(File('test/fixtures/coverage_v2/meta.json').readAsStringSync()) as Map<String, dynamic>;
Uint8List _tile() => File('test/fixtures/coverage_v2/measured-13-2207-3102.mvt').readAsBytesSync();

class _MemDisk implements CoverageTileByteCache {
  final Map<String, Uint8List> files = {};
  int reads = 0, writes = 0;
  bool broken = false;
  @override
  Future<Uint8List?> read(String key) async {
    reads++;
    if (broken) throw const FileSystemException('unreadable');
    return files[key];
  }

  @override
  Future<void> write(String key, Uint8List bytes) async {
    writes++;
    files[key] = bytes;
  }
}

void main() {
  group('version tokens', () {
    test('an old server (no tileVersions): the global version, heard its own, as before', () {
      final m = CoverageMeta.fromJson({..._meta(), 'heardVersion': 9});
      expect(m.tileVersions, isEmpty);
      expect(m.versionTokenFor(CoverageTileLayer.measured), '${m.version}');
      expect(m.versionTokenFor(CoverageTileLayer.predictedSummary), '${m.version}');
      expect(m.versionTokenFor(CoverageTileLayer.heard), '9');
    });

    test('tileVersions: each layer its own token; a missing or unsafe one falls back to the global version', () {
      final m = CoverageMeta.fromJson({
        ..._meta(),
        'tileVersions': {'measured': 'm123', 'predicted': 'p45', 'heard': 'h9', 'measuredSummary': 'ms123.4', 'predictedSummary': 'ps45/../6'},
      });
      expect(m.versionTokenFor(CoverageTileLayer.measured), 'm123');
      expect(m.versionTokenFor(CoverageTileLayer.predicted), 'p45');
      expect(m.versionTokenFor(CoverageTileLayer.heard), 'h9');
      expect(m.versionTokenFor(CoverageTileLayer.measuredSummary), 'ms123.4');
      expect(m.versionTokenFor(CoverageTileLayer.predictedSummary), '${m.version}', reason: 'a token with / is never put in a URL or a file name');
      // the saved meta (raw JSON) reads back the same
      expect(CoverageMeta.fromJsonString(m.toJsonString())!.versionTokenFor(CoverageTileLayer.measured), 'm123');
    });

    test('a tile request sends the token as v; an unversioned "0" sends no v', () async {
      final seen = <Uri>[];
      final ua = <String?>[];
      final c = CoverageV2Client(Uri.parse('https://meshsonar.com'), userAgent: AppUserAgent.value, client: MockClient((r) async {
        seen.add(r.url);
        ua.add(r.headers['user-agent']);
        return http.Response('', 204);
      }));
      await c.tile(CoverageTileLayer.measuredSummary, 7, 34, 47, preset: 'sf7bw62.5', version: 'ms123.4');
      await c.tile(CoverageTileLayer.measured, 13, 1, 2, preset: 'sf7bw62.5', version: '0');
      await c.tile(CoverageTileLayer.measured, 13, 1, 2, preset: 'sf7bw62.5', version: '101');
      expect(seen.map((u) => u.query), ['preset=sf7bw62.5&v=ms123.4', 'preset=sf7bw62.5', 'preset=sf7bw62.5&v=101']);
      expect(ua, everyElement(startsWith('MeshSonar')));
    });

    test('keys differ by token, so a new token of one layer never serves its old tiles and leaves the others alone', () {
      expect(coverageTileKey(CoverageTileLayer.measured, 'p', 'm1', 13, 1, 2), isNot(coverageTileKey(CoverageTileLayer.measured, 'p', 'm2', 13, 1, 2)));
      expect(coverageTileKey(CoverageTileLayer.measured, 'p', 'm1', 13, 1, 2), 'measured|p|m1|13/1/2');
    });
  });

  group('disk cache', () {
    CoverageTileStore storeWith(_MemDisk disk, {required void Function() onCall, bool fail = false, bool empty = false}) => CoverageTileStore(
      CoverageV2Client(Uri.parse('https://meshsonar.com'), client: MockClient((r) async {
        onCall();
        if (fail) throw http.ClientException('offline');
        return empty ? http.Response('', 204) : http.Response.bytes(_tile(), 200);
      })),
      disk: disk,
      decode: (b, l, z, x, y) async => decodeCoverageTile(b, l, z, x, y),
    );

    test('a fetched tile is written under host, layer, preset, token and z/x/y; the next store reads it with no request', () async {
      final disk = _MemDisk();
      var calls = 0;
      final a = storeWith(disk, onCall: () => calls++);
      a.want(CoverageTileLayer.measured, 'sf7bw62.5', 'm123', 13, 2207, 3102);
      await a.idle();
      await Future<void>.delayed(Duration.zero); // the write is not awaited by the store
      expect(calls, 1);
      expect(disk.files.keys, ['meshsonar.com_measured_sf7bw62.5_m123_13_2207_3102']);

      // a new run (a new store, empty memory): the tile comes from disk
      final b = storeWith(disk, onCall: () => calls++, fail: true);
      b.want(CoverageTileLayer.measured, 'sf7bw62.5', 'm123', 13, 2207, 3102);
      await b.idle();
      expect(calls, 1, reason: 'no request for a tile on disk');
      expect(b.fromDisk, 1);
      expect(b.peek(coverageTileKey(CoverageTileLayer.measured, 'sf7bw62.5', 'm123', 13, 2207, 3102))!.length, greaterThan(0));
      expect(b.offline, isFalse);

      // a new token for the layer: fetched again (offline here, so not in memory)
      b.want(CoverageTileLayer.measured, 'sf7bw62.5', 'm124', 13, 2207, 3102);
      await b.idle();
      expect(calls, 2);
      expect(b.has(coverageTileKey(CoverageTileLayer.measured, 'sf7bw62.5', 'm124', 13, 2207, 3102)), isFalse);
    });

    test('a 204 is kept as an empty tile; an unversioned tile ("0") is never kept on disk', () async {
      final disk = _MemDisk();
      var calls = 0;
      final s = storeWith(disk, onCall: () => calls++, empty: true);
      s.want(CoverageTileLayer.predicted, 'p', 'p45', 12, 1, 1);
      s.want(CoverageTileLayer.predicted, 'p', '0', 12, 1, 2);
      await s.idle();
      await Future<void>.delayed(Duration.zero);
      expect(disk.files.length, 1);
      expect(disk.files.values.single, isEmpty);
      expect(disk.reads, 1, reason: 'the unversioned tile does not look on disk either');
      final again = storeWith(disk, onCall: () => calls++);
      again.want(CoverageTileLayer.predicted, 'p', 'p45', 12, 1, 1);
      await again.idle();
      expect(calls, 2);
      expect(again.peek(coverageTileKey(CoverageTileLayer.predicted, 'p', 'p45', 12, 1, 1))!.length, 0);
    });

    test('an unreadable or damaged saved tile is fetched again', () async {
      final disk = _MemDisk()..files['meshsonar.com_measured_p_m1_13_2207_3102'] = Uint8List.fromList([1, 2, 3, 4, 5]);
      var calls = 0;
      final s = CoverageTileStore(
        CoverageV2Client(Uri.parse('https://meshsonar.com'), client: MockClient((r) async {
          calls++;
          return http.Response.bytes(_tile(), 200);
        })),
        disk: disk,
        decode: (b, l, z, x, y) async => b.length < 8 ? throw const FormatException('damaged') : decodeCoverageTile(b, l, z, x, y),
      );
      s.want(CoverageTileLayer.measured, 'p', 'm1', 13, 2207, 3102);
      await s.idle();
      expect(calls, 1);
      expect(s.peek(coverageTileKey(CoverageTileLayer.measured, 'p', 'm1', 13, 2207, 3102))!.length, greaterThan(0));
      disk.broken = true;
      s.clear();
      s.want(CoverageTileLayer.measured, 'p', 'm1', 13, 2207, 3102);
      await s.idle();
      expect(calls, 2);
    });

    test('revision moves when a tile lands and on clear (the layer redraws only then)', () async {
      final s = storeWith(_MemDisk(), onCall: () {});
      final r0 = s.revision;
      s.want(CoverageTileLayer.measured, 'p', 'm1', 13, 2207, 3102);
      await s.idle();
      expect(s.revision, greaterThan(r0));
      final r1 = s.revision;
      s.clear();
      expect(s.revision, greaterThan(r1));
    });
  });

  test('User-Agent: MeshSonar/<version> (com.meshsonar.app), never anything else', () {
    AppUserAgent.setVersion(null);
    expect(AppUserAgent.value, 'MeshSonar (com.meshsonar.app)');
    AppUserAgent.setVersion('0.48.1');
    expect(AppUserAgent.value, 'MeshSonar/0.48.1 (com.meshsonar.app)');
    AppUserAgent.setVersion('1.0\r\nX: y');
    expect(AppUserAgent.value, 'MeshSonar/1.0Xy (com.meshsonar.app)');
    AppUserAgent.setVersion(null);
  });
}
