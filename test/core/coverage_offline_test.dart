// Coverage after a dead spot (build 160). After three failed reads the maps draw the saved cells and ask for no tile, so nothing
// ever noticed that the network was back, and the map's own Retry changed nothing on the page.
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/coverage_v2.dart';

void main() {
  late bool up;
  late List<String> asked;
  late CoverageTileStore store;
  late int pageTold, layerTold;

  setUp(() {
    up = false;
    asked = [];
    pageTold = layerTold = 0;
    final client = MockClient((r) async {
      asked.add(r.url.path);
      if (!up) throw http.ClientException('no route');
      return r.url.path.endsWith('meta') ? http.Response('{"bands":[{"band":1,"key":"edge","label":"Edge"}]}', 200) : http.Response('', 204);
    });
    store = CoverageTileStore(CoverageV2Client(Uri.parse('https://x.test'), client: client))..onOfflineChanged = () => pageTold++;
  });

  void want(int x) => store.want(CoverageTileLayer.measured, 'p', '1', 13, x, 1);

  test('three failures: offline, the page hears it once, and no tile is asked for again and again', () {
    fakeAsync((a) {
      for (var x = 0; x < 3; x++) {
        want(x);
      }
      a.flushMicrotasks();
      expect(store.offline, isTrue);
      expect(pageTold, 1);
      final n = asked.length;
      for (var x = 0; x < 9; x++) {
        want(x);
      }
      a.flushMicrotasks();
      expect(asked.length, n);
      expect(store.loading(coverageTileKey(CoverageTileLayer.measured, 'p', '1', 13, 0, 1)), isFalse);
    });
  });

  test('the network comes back: a map on screen notices by itself and the tiles load', () {
    fakeAsync((a) {
      void layer() {
        layerTold++;
        want(0);
      }

      store.addListener(layer);
      want(0);
      a.flushMicrotasks();
      expect(store.offline, isTrue);
      final n = asked.length;
      a.elapse(CoverageTileStore.probeEvery);
      expect(asked.length, n + 1, reason: 'one small read, not a tile per layer');
      expect(store.offline, isTrue);
      up = true;
      a.elapse(CoverageTileStore.probeEvery);
      expect(store.offline, isFalse);
      expect(pageTold, 2);
      expect(store.has(coverageTileKey(CoverageTileLayer.measured, 'p', '1', 13, 0, 1)), isTrue);
      store.removeListener(layer);
    });
  });

  test('no map on screen: no reads in the background', () {
    fakeAsync((a) {
      void layer() {}
      store.addListener(layer);
      for (var x = 0; x < 3; x++) {
        want(x);
      }
      a.flushMicrotasks();
      store.removeListener(layer);
      final n = asked.length;
      a.elapse(const Duration(minutes: 5));
      expect(asked.length, n);
      expect(a.pendingTimers, isEmpty);
    });
  });

  test('Retry: the page and the layers are told, and the tile is asked for at once', () {
    fakeAsync((a) {
      void layer() => want(0);
      store.addListener(layer);
      want(0);
      a.flushMicrotasks();
      expect(store.offline, isTrue);
      up = true;
      store.networkFailures = 0; // what every Retry does
      a.flushMicrotasks();
      expect(pageTold, 2);
      expect(store.has(coverageTileKey(CoverageTileLayer.measured, 'p', '1', 13, 0, 1)), isTrue);
      store.removeListener(layer);
    });
  });
}
