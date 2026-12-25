// Dec 19 2026 (slow maps): the street map is drawn as 512-point tiles one zoom level down, as MapLibre and the website draw it,
// so a screen needs a quarter of the tiles (downloads and renders) it did with 256-point tiles. The vendored vector_map_tiles
// (packages/vector_map_tiles) honours the tile offset in raster mode; the package as published ignored it there.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:meshsonar/core/basemap.dart';
import 'package:meshsonar/ui/map/basemap_layer.dart';
import 'package:vector_map_tiles/vector_map_tiles.dart';

class _NoTiles extends VectorTileProvider {
  final List<TileIdentity> asked = [];
  @override
  int get maximumZoom => 14;
  @override
  int get minimumZoom => 0;
  @override
  TileOffset get tileOffset => TileOffset.DEFAULT; // the layer already asks one zoom down; the provider must not shift again
  @override
  Future<Uint8List> provide(TileIdentity tile) {
    asked.add(tile);
    throw ProviderException(message: 'none', retryable: Retryable.none, statusCode: 404);
  }
}

TileImage _tileAt(int z) => TileImage(
  vsync: const TestVSync(),
  coordinates: TileCoordinates(0, 0, z),
  imageProvider: MemoryImage(TileProvider.transparentImage),
  onLoadComplete: (_) {},
  onLoadError: (_, _, _) {},
  tileDisplay: const TileDisplay.instantaneous(),
  errorImage: null,
  cancelLoading: Completer<void>(),
);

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
    expect(layer.maxNativeZoom, 19, reason: 'the grid zoom is the map zoom; the vector tile is one below it');
    expect(layer.minNativeZoom, 1, reason: 'no vector tile below zoom 0');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 4)); // the package trims its caches 3 s after a layer mounts
  });

  // Dec 25 2026: a map that opens far out and moves in showed a state's name as tall as the screen until the right tiles came.
  testWidgets('a tile drawn more than 4 times its size is hidden, a closer one stands in', (t) async {
    await t.pumpWidget(MaterialApp(
      home: FlutterMap(
        options: const MapOptions(initialCenter: LatLng(39.96, -83.0), initialZoom: 8),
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
    final context = t.element(find.byType(TileLayer));
    bool shown(int z) => (layer.tileBuilder!(context, const SizedBox(), _tileAt(z)) as Visibility).visible;
    expect([for (final z in [3, 4, 5, 6, 7, 8, 9]) shown(z)], [false, false, false, true, true, true, true]);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 4));
  });

  // Build 125 shipped with blank street maps: flutter_map applies zoomOffset only to URLs, so the coordinates the loader gets
  // are on the 512-point grid at the MAP zoom, and the loader asked for that tile number at that zoom (the wrong place).
  test('a 512-point grid tile at map zoom 13 over Columbus loads the z12 vector tile that covers it, styled at 13', () {
    // flutter_map's own grid maths: the tile under Columbus at zoom 13 on a 512-point grid
    const camera = (lat: 39.9612, lon: -82.9988, zoom: 13);
    final crs = const Epsg3857();
    final p = crs.latLngToOffset(const LatLng(39.9612, -82.9988), camera.zoom.toDouble());
    final grid = TileCoordinates((p.dx / 512).floor(), (p.dy / 512).floor(), camera.zoom);
    final (tile, styleZoom) = TileLoader.vectorTileFor(grid, TileOffset.mapbox);
    expect((tile.z, tile.x, tile.y), (12, 1103, 1551), reason: 'Columbus is in z12 tile 1103/1551');
    expect(styleZoom, 13);
    final (same, z) = TileLoader.vectorTileFor(const TileCoordinates(2206, 3102, 13), TileOffset.DEFAULT);
    expect((same.z, same.x, same.y, z), (13, 2206, 3102, 13), reason: '256-point tiles: unchanged');
  });

  test('the app layer asks for 512-point tiles and sizes its downloads for the screen', () {
    expect(BasemapTuning.requestConcurrencyFor(const Size(402, 874)), 12);
    expect(BasemapTuning.requestConcurrencyFor(const Size(834, 1194)), 16);
  });
}
