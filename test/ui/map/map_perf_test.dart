// Map performance, Nov 28 2026 (Android tablet: "any little zoom took longer than expected"; the Drive base map blank at
// region zoom): shared tile loads, a stall timeout instead of a whole-request one, the User-Agent, the cell picture budget on
// Android and tablets, and no reset of the base map for a connectivity event that is not a return from offline.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/core/user_agent.dart';
import 'package:meshsonar/ui/map/cell_raster_layer.dart';
import 'package:meshsonar/ui/map/tile_source.dart';

import 'tile_source_test.dart' show MemCache, ScriptClient;

const _url = 'https://api.meshsonar.com/basemap/t/na-20261108/8/70/97.bin';

void main() {
  group('tile loads', () {
    test('two layers asking for the same tile at once share ONE request (base map + names pass)', () async {
      final c = ScriptClient(delay: const Duration(milliseconds: 30));
      final p = MeshTileProvider(client: c, cache: MemCache(), gate: TileFetchGate(), stats: MapTileStats());
      final never = Completer<void>().future;
      final a = p.loadWithOutcome(_url, cancel: never);
      final b = p.loadWithOutcome(_url, cancel: never);
      expect(p.debugSharedLoads, 1);
      expect((await a).$1, [1, 2, 3]);
      expect((await b).$1, [1, 2, 3]);
      expect(c.sent, hasLength(1));
      expect(p.debugSharedLoads, 0);
    });

    test('the shared request is cancelled only when every caller has cancelled', () async {
      final c = ScriptClient(delay: const Duration(seconds: 5));
      final stats = MapTileStats();
      final p = MeshTileProvider(client: c, cache: MemCache(), gate: TileFetchGate(), stats: stats);
      final ca = Completer<void>(), cb = Completer<void>();
      final a = p.loadWithOutcome(_url, cancel: ca.future);
      final b = p.loadWithOutcome(_url, cancel: cb.future);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      ca.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(stats.total(TileOutcome.cancelled), 0, reason: 'the other caller still wants it');
      cb.complete();
      expect((await a).$2, TileOutcome.cancelled);
      expect((await b).$2, TileOutcome.cancelled);
    });

    test('a big tile that keeps arriving is not cut off by the timeout; one that stalls is', () async {
      // 6 pieces 40 ms apart = 240 ms in all, with a 100 ms timeout: the old whole-request limit failed it.
      final slow = ScriptClient()
        ..handler = (r) async => http.StreamedResponse(
              Stream.periodic(const Duration(milliseconds: 40), (i) => [i]).take(6),
              200,
              headers: {'cache-control': 'max-age=3600', 'date': 'Sun, 01 Nov 2026 12:00:00 GMT'},
            );
      final p = MeshTileProvider(client: slow, cache: MemCache(), gate: TileFetchGate(), stats: MapTileStats(), timeout: const Duration(milliseconds: 100));
      final r = await p.loadWithOutcome(_url, cancel: Completer<void>().future);
      expect(r.$2, TileOutcome.networkOk);
      expect(r.$1, [0, 1, 2, 3, 4, 5]);

      final stalled = ScriptClient()
        ..handler = (r) async {
          final abort = (r as http.Abortable).abortTrigger!;
          final out = StreamController<List<int>>();
          out.add([1]);
          unawaited(abort.then((_) {
            out.addError(http.RequestAbortedException(r.url));
            unawaited(out.close());
          }));
          return http.StreamedResponse(out.stream, 200);
        };
      final q = MeshTileProvider(client: stalled, cache: MemCache(), gate: TileFetchGate(failuresToOpen: 100), stats: MapTileStats(), timeout: const Duration(milliseconds: 80));
      final s = await q.loadWithOutcome(_url, cancel: Completer<void>().future);
      expect(s.$2, TileOutcome.failed);
    });

    test('every tile request says MeshSonar/<version> (com.meshsonar.app); TileLayer does not replace it', () async {
      AppUserAgent.setVersion('0.48.1');
      addTearDown(() => AppUserAgent.setVersion(null));
      final c = ScriptClient();
      final p = MeshTileProvider(client: c, cache: MemCache(), gate: TileFetchGate(), stats: MapTileStats());
      String? sentUa;
      c.handler = (r) async {
        sentUa = r.headers['User-Agent'];
        return http.StreamedResponse(Stream.value([1]), 200);
      };
      TileLayer(urlTemplate: 'https://x.test/{z}/{x}/{y}.png', tileProvider: p, userAgentPackageName: 'com.meshsonar.app');
      await p.loadWithOutcome(_url, cancel: Completer<void>().future);
      expect(sentUa, 'MeshSonar/0.48.1 (com.meshsonar.app)');
    });
  });

  group('cell picture budget', () {
    test('iPhone keeps 12 MP / 0.45; Android and tablets get 4 MP / 0.7', () {
      CellRasterBudget b(TargetPlatform p, double side) => CellRasterBudget.of(maxPixels: 12e6, rezoomLevels: 0.45, platform: p, shortestSide: side);
      expect([b(TargetPlatform.iOS, 393).maxPixels, b(TargetPlatform.iOS, 393).rezoomLevels], [12e6, 0.45]);
      expect([b(TargetPlatform.android, 411).maxPixels, b(TargetPlatform.android, 411).rezoomLevels], [4e6, 0.7]);
      expect([b(TargetPlatform.iOS, 820).maxPixels, b(TargetPlatform.iOS, 820).rezoomLevels], [4e6, 0.7], reason: 'an iPad is a tablet');
      expect(CellRasterBudget.of(maxPixels: 2e6, rezoomLevels: 1, platform: TargetPlatform.android, shortestSide: 411).maxPixels, 2e6, reason: 'never more than asked for');
    });

    testWidgets('on an Android tablet the layer paints a 4 MP picture and does not repaint for a 0.6 zoom step', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final controller = MapController();
      // one square cell around the centre
      final cells = CellLayerData(
        [CellShape.slice(Float64List.fromList([40, -83, 40.01, -83, 40.01, -82.99, 40, -82.99]), 0, 4, 0)],
        const [CellStyle(Color(0xFF00FF00), Color(0xFF000000))],
      );
      await t.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(800, 1280), devicePixelRatio: 2),
          child: SizedBox(
            width: 800,
            height: 1280,
            child: FlutterMap(
              mapController: controller,
              options: const MapOptions(initialCenter: LatLng(40.005, -82.995), initialZoom: 14),
              children: [CellRasterLayer(key: const Key('cells'), data: cells)],
            ),
          ),
        ),
      ));
      await t.pump();
      await t.pump();
      final st = t.state<CellRasterLayerState>(find.byKey(const Key('cells')));
      expect(st.budget.maxPixels, 4e6);
      expect(st.paints, 1);
      controller.move(const LatLng(40.005, -82.995), 14.6);
      await t.pump();
      await t.pump();
      expect(st.paints, 1, reason: '0.6 levels is inside the 0.7 rezoom');
      debugDefaultTargetPlatformOverride = null;
    });
  });

  test('a connectivity event resets the map tiles only on a return from offline (coverage_map.dart)', () {
    // Android reports every network capability change; each reset took the base map off the map and stranded the tiles
    // still being drawn (vector_map_tiles hands the new layer the old, cancelled image stream).
    final src = File('lib/ui/map/coverage_map.dart').readAsStringSync();
    expect(src, matches(RegExp(r'if \(online && wasOffline\) \{\s*_tileReset\.add\(null\);')));
    expect(src, isNot(contains('if (online) _tileReset.add(null);')));
  });
}
