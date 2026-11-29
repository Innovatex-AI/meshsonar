// The coverage tile disk cache (platform/coverage_tile_disk_cache.dart): one file per tile, an empty file for "nothing
// there", a miss for anything not saved, and a size cap that drops the least recently used files first.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/platform/coverage_tile_disk_cache.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('ms_cov_tiles_'));
  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  test('writes, reads back, keeps an empty tile as empty, and misses what was never saved', () async {
    final c = FileCoverageTileCache(root: () async => root);
    expect(await c.read('a_measured_p_m1_13_1_2'), isNull);
    await c.write('a_measured_p_m1_13_1_2', Uint8List.fromList([1, 2, 3]));
    await c.write('a_predicted_p_p1_12_1_1', Uint8List(0));
    expect(await c.read('a_measured_p_m1_13_1_2'), [1, 2, 3]);
    expect(await c.read('a_predicted_p_p1_12_1_1'), isEmpty);
    final names = Directory('${root.path}/${FileCoverageTileCache.folderName}').listSync().map((e) => e.uri.pathSegments.last).toSet();
    expect(names, {'a_measured_p_m1_13_1_2.mvt', 'a_predicted_p_p1_12_1_1.mvt'});
  });

  test('over the cap the least recently used files go until 80 % of the cap is left; a recent read keeps a file', () async {
    final c = FileCoverageTileCache(root: () async => root, maxBytes: 1000);
    final kb = Uint8List(200);
    for (var i = 0; i < 5; i++) {
      await c.write('t$i', kb);
      // file times have a 1 s grain on some file systems: date them apart
      File('${root.path}/${FileCoverageTileCache.folderName}/t$i.mvt').setLastModifiedSync(DateTime(2026, 1, 1, 0, 0, i));
    }
    expect(c.debugSize, 1000);
    await c.read('t0'); // used now: the newest
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await c.write('t5', kb); // 1200 > 1000: prune to <= 800
    expect(c.debugSize, lessThanOrEqualTo(800));
    expect(await c.read('t0'), isNotNull, reason: 'read a moment ago');
    expect(await c.read('t1'), isNull, reason: 'the least recently used');
    expect(await c.read('t5'), isNotNull);
  });

  test('a folder that cannot be made is a miss and a silent no-op, never an error', () async {
    final file = File('${root.path}/not-a-folder')..writeAsStringSync('x');
    final c = FileCoverageTileCache(root: () async => Directory(file.path));
    await c.write('k', Uint8List.fromList([1]));
    expect(await c.read('k'), isNull);
  });
}
