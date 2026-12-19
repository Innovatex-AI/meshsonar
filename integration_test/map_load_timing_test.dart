// Map load timing (Dec 19 2026, slow maps; docs/MAP_SPEED.md). Opens a full-screen map with the real street map at real views
// and prints MAPTIME lines: milliseconds from the map's first frame until every street tile on screen is drawn (Flutter's
// image cache has no pending tile for 300 ms). "cold" = no tile on the phone (disk and memory emptied); "warm" = tile data on
// disk, nothing drawn yet in memory. Run the same file on two builds to compare:
//   flutter test integration_test/map_load_timing_test.dart -d <simulator or phone id>
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/core/basemap.dart';
import 'package:meshsonar/ui/map/basemap_layer.dart';
import 'package:meshsonar/ui/map/tile_source.dart';
import 'package:path_provider/path_provider.dart';

/// No disk cache for the tile bytes the app keeps (cold runs).
class _NoCache implements MapCachingProvider {
  final Map<String, CachedMapTile> mem = {};
  bool keep = false;
  @override
  bool get isSupported => true;
  @override
  Future<CachedMapTile?> getTile(String url) async => keep ? mem[url] : null;
  @override
  Future<void> putTile({required String url, required CachedMapTileMetadata metadata, Uint8List? bytes}) async {
    if (bytes != null) mem[url] = (bytes: bytes, metadata: metadata);
  }
}

typedef View = (String, LatLng, double);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const views = <View>[
    ('cmh-z13', LatLng(39.9612, -82.9988), 13),
    ('cmh-z15', LatLng(39.9612, -82.9988), 15),
    ('aus-z13', LatLng(30.2672, -97.7431), 13),
    ('aus-z11', LatLng(30.2672, -97.7431), 11),
    ('bos-z13', LatLng(42.3601, -71.0589), 13),
    ('yyc-z12', LatLng(51.0447, -114.0719), 12),
  ];
  final looks = <(String, List<BasemapLook>)>[
    ('road', [BasemapLook.road]),
    ('coverage', [BasemapLook.dataBase, BasemapLook.dataLabels]),
  ];

  Future<void> emptyDisk() async {
    final d = Directory('${(await getTemporaryDirectory()).path}/.vector_map');
    if (await d.exists()) await d.delete(recursive: true);
  }

  Future<int> drawn(WidgetTester t) async {
    final sw = Stopwatch()..start();
    var quietSince = sw.elapsedMilliseconds;
    var started = false; // local timing fix: the quiet window starts once the first tile is pending (or after 5 s)
    while (sw.elapsedMilliseconds < 30000) {
      await t.pump(const Duration(milliseconds: 16));
      if (PaintingBinding.instance.imageCache.pendingImageCount > 0) {
        started = true;
        quietSince = sw.elapsedMilliseconds;
      } else if ((started || sw.elapsedMilliseconds >= 5000) && sw.elapsedMilliseconds - quietSince >= 300) {
        return quietSince;
      }
    }
    return -1;
  }

  testWidgets('map load timing', (t) async {
    final results = <String>[];
    for (final (lookName, layers) in looks) {
      for (final (name, centre, zoom) in views) {
        final cache = _NoCache();
        for (final run in ['cold', 'warm']) {
          cache.keep = run == 'warm';
          if (run == 'cold') await t.runAsync(emptyDisk);
          PaintingBinding.instance.imageCache.clear();
          PaintingBinding.instance.imageCache.clearLiveImages();
          final tiles = MeshTileProvider(cache: cache);
          await t.pumpWidget(MaterialApp(
            home: FlutterMap(
              key: ValueKey('$lookName-$name-$run'),
              options: MapOptions(initialCenter: centre, initialZoom: zoom),
              children: [for (final l in layers) BasemapLayer(key: ValueKey('b-$l'), dark: true, look: l, tiles: tiles)],
            ),
          ));
          final ms = await drawn(t);
          final line = 'MAPTIME $lookName $name $run ${ms}ms';
          results.add(line);
          // ignore: avoid_print
          print(line);
          await t.pumpWidget(const SizedBox());
          await t.pump(const Duration(seconds: 4));
          tiles.close();
        }
      }
    }
    // ignore: avoid_print
    print('MAPTIME SUMMARY\n${results.join('\n')}');
  }, timeout: const Timeout(Duration(minutes: 20)));
}
