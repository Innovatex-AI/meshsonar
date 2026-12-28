// Reads that belong to a place go to the host of the region there. meshsonar.com itself answers them for its own region
// (Columbus): on 1.0.38 a repeater in Boston was "heard nowhere", a hexagon there had no repeaters, and CarPlay listed
// repeaters 423 miles away.
import 'dart:convert' show jsonEncode;
import 'dart:io' show File;

import 'package:flutter_test/flutter_test.dart';
import 'package:h3_ffi/h3_ffi.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/map_links.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/core/region_lookup.dart';
import 'package:meshsonar/core/repeater_reach.dart';
import 'package:meshsonar/core/repeater_sync.dart';

import '../ui/fakes.dart';
import '../support/h3_paths.dart';

const cmh = RegionIndexEntry(code: 'CMH', slug: 'cmh', name: 'Columbus, US', url: 'https://cmh.meshsonar.com', bbox: [-83.5, 39.75, -82.45, 40.65]);
const bos = RegionIndexEntry(code: 'BOS', slug: 'bos', name: 'Boston, US', url: 'https://bos.meshsonar.com', bbox: [-71.6, 42.0, -70.6, 42.8]);

class _Client extends FakeCmatClient {
  _Client(super.baseUrl, this.asked);
  final List<String> asked;
  @override
  Future<List<RepeaterRef>> repeaters(String driverKey) async {
    asked.add('repeaters ${baseUrl.host}');
    return switch (baseUrl.host) {
      'bos.meshsonar.com' => const [RepeaterRef(key: 'b0', name: 'Beacon Hill', lat: 42.36, lon: -71.06)],
      _ => const [RepeaterRef(key: 'c0', name: 'Columbus One', lat: 40.0, lon: -83.0)],
    };
  }

  @override
  Future<RepeaterReach> repeaterReach(String driverKey, String repeaterKey, {double? lat, double? lon, bool h3 = false}) async {
    asked.add('reach ${baseUrl.host}');
    throw const CmatException('stop here');
  }

  @override
  Future<CellLinks> cellLinks(String driverKey, String h3) async {
    asked.add('cell ${baseUrl.host}');
    throw const CmatException('stop here');
  }
}

class _Harness extends Harness {
  final asked = <String>[];
  @override
  FakeCmatClient newClient(Uri u) => _Client(u, asked)..regionsIndexResult = const [cmh, bos];
}

H3? _engine() {
  for (final path in h3LibPaths) {
    if (!File(path).existsSync()) continue;
    try {
      return const H3FfiFactory().byPath(path);
    } catch (_) {}
  }
  return null;
}

void main() {
  final h3 = _engine();
  Future<_Harness> up() async {
    final h = _Harness()..approveKey();
    await h.state.init();
    await h.state.launchSettled.timeout(const Duration(seconds: 20));
    return h;
  }

  test('the repeater list is the viewed region\'s, and is replaced when the region changes', () async {
    final h = await up();
    await h.state.setViewingRegion('BOS');
    await pumpEventQueue();
    expect(h.state.repeaters.map((r) => r.name), ['Beacon Hill']);
    await h.state.setViewingRegion('CMH');
    await pumpEventQueue();
    expect(h.state.repeaters.map((r) => r.name), ['Columbus One']);
    expect(h.asked.where((a) => a == 'repeaters meshsonar.com'), isEmpty, reason: 'the hub only knows Columbus');
  });

  test('a search for a repeater also finds the ones of the whole network, once each, without a chosen region', () async {
    final key = 'ab' * 32;
    final c = MockClient((req) async => req.url.path.endsWith('/network-repeaters')
        ? http.Response(jsonEncode({'v': 1, 'asOf': '2026-10-24T11:00:00Z', 'hidden': 0, 'rows': [[key, 'Beacon Hill', 42.36, -71.06, 2, 1792850000]]}), 200)
        : http.Response('{}', 404));
    final h = Harness()..approveKey(); // no list of regions, so none is known
    h.repeaterSync = RepeaterSync(rosterClient: () => c, networkClient: () => c, parseInIsolate: false);
    await h.state.init();
    await h.state.launchSettled.timeout(const Duration(seconds: 20));
    expect(h.state.viewingRegion, isNull);
    expect(h.state.searchRepeaters(''), isEmpty);
    expect(h.state.searchRepeaters('beacon').map((r) => r.key), [key]);
    expect(h.state.searchRepeaters('ABAB').map((r) => r.name), ['Beacon Hill']);
    expect(h.state.searchRepeaters('beacon', where: (r) => r.isRoom), isEmpty);
  });

  test('where a repeater was heard is asked of the region it stands in, whatever region is viewed', () async {
    final h = await up();
    await h.state.setViewingRegion('CMH');
    h.asked.clear();
    await expectLater(h.state.repeaterReach('ab' * 32, lat: 42.36, lon: -71.06), throwsA(anything));
    await expectLater(h.state.repeaterReach('ab' * 32), throwsA(anything));
    expect(h.asked.where((a) => a.startsWith('reach')), ['reach bos.meshsonar.com', 'reach cmh.meshsonar.com']);
  });

  test('the repeaters of a hexagon are asked of the region it lies in', () async {
    final h = await up();
    await h.state.setViewingRegion('CMH');
    h.state.linkCells = h3;
    h.asked.clear();
    final cell = h3!.geoToCell(const GeoCoord(lat: 42.36, lon: -71.06), 9).toRadixString(16);
    await expectLater(h.state.cellLinks(cell), throwsA(anything));
    expect(h.asked.where((a) => a.startsWith('cell')), ['cell bos.meshsonar.com']);
  }, skip: h3 == null ? 'libh3 not found (Mac: brew install h3; Linux: apt install libh3-1)' : false);
}
