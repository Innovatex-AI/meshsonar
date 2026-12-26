// Dec 25 2026: on a Wi-Fi with no internet (or bars and no data) the phone says "online", and the map was blank without a word.
// In a file of its own: the tile cache is made once per run and needs its folder from the start.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/core/map_styles.dart';
import 'package:meshsonar/core/network_kind.dart';
import 'package:meshsonar/ui/map/coverage_map.dart';
import 'package:meshsonar/ui/theme.dart';

import '../fakes.dart';

void main() {
  testWidgets('no server answers: the map says so, and finds out by itself when one does again', (tester) async {
    var up = false;
    CoverageMap.debugNetwork = FakeNetworkMonitor(NetworkKind.wifi);
    CoverageMap.debugTileClient = MockClient((_) async => up ? http.Response('', 204) : throw const SocketException('no route'));
    final dir = Directory.systemTemp.createTempSync('ms-no-internet');
    addTearDown(() {
      CoverageMap.debugNetwork = null;
      CoverageMap.debugTileClient = null;
      dir.deleteSync(recursive: true);
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final pill = find.byKey(const Key('map-needs-network'));
    // The cache reads real files and the wait between probes is real time (3 s first), so real and test time both pass.
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 400 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(seconds: 1));
      }
    }

    await tester.pumpWidget(MaterialApp(
      theme: meshSonarTheme(Brightness.light),
      home: const Scaffold(body: CoverageMap(pings: [], showTiles: true, baseStyle: BaseMapStyle.satellite, fallbackCenter: LatLng(39.96, -83.0))),
    ));
    expect(pill, findsNothing);
    await until(() => pill.evaluate().isNotEmpty);
    expect(pill, findsOneWidget);
    up = true;
    await until(() => pill.evaluate().isEmpty);
    expect(pill, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
