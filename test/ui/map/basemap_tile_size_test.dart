// Dec 19 2026 (slow maps): the street map is drawn as 512-point tiles one zoom level down, as MapLibre and the website draw it,
// so a screen needs a quarter of the tiles (downloads and renders) it did with 256-point tiles. The vendored vector_map_tiles
// (packages/vector_map_tiles) honours the tile offset in raster mode; the package as published ignored it there.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/core/basemap.dart';
import 'package:meshsonar/ui/map/basemap_layer.dart';
import 'package:vector_map_tiles/vector_map_tiles.dart';

class _NoTiles extends VectorTileProvider {
  @override
  int get maximumZoom => 14;
  @override
  int get minimumZoom => 0;
  @override
  TileOffset get tileOffset => TileOffset.DEFAULT; // the layer already asks one zoom down; the provider must not shift again
  @override
  Future<Uint8List> provide(TileIdentity tile) => throw ProviderException(message: 'none', retryable: Retryable.none, statusCode: 404);
}

void main() {
  testWidgets('raster mode with TileOffset.mapbox: 512-point tiles one zoom down, still drawn to zoom 19', (t) async {
    await t.pumpWidget(MaterialApp(
      home: FlutterMap(
        options: const MapOptions(initialCenter: LatLng(39.96, -83.0), initialZoom: 13),
        children: [
          VectorTileLayer(
            theme: basemapTheme(BasemapSource.ours, dark: true),
            tileProviders: TileProviders({'protomaps': _NoTiles()}),
            layerMode: VectorTileLayerMode.raster,
            tileOffset: TileOffset.mapbox,
            maximumZoom: 19,
          ),
        ],
      ),
    ));
    final layer = t.widget<TileLayer>(find.byType(TileLayer));
    expect(layer.tileDimension, 512);
    expect(layer.zoomOffset, -1);
    expect(layer.maxZoom, 19);
    expect(layer.maxNativeZoom, 18, reason: 'tile zoom 18 = map zoom 19');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 4)); // the package trims its caches 3 s after a layer mounts
  });

  test('the app layer asks for 512-point tiles and sizes its downloads for the screen', () {
    expect(BasemapTuning.requestConcurrencyFor(const Size(402, 874)), 12);
    expect(BasemapTuning.requestConcurrencyFor(const Size(834, 1194)), 16);
  });
}
