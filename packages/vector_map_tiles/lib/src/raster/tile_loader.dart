import 'dart:async';
import 'dart:math';
import 'dart:ui';

import 'package:executor_lib/executor_lib.dart';
import 'package:flutter/widgets.dart' hide Image;
import 'package:flutter_map/flutter_map.dart' hide TileProvider;
import 'package:vector_tile_renderer/vector_tile_renderer.dart' hide TileLayer;

import '../../vector_map_tiles.dart';
import '../extensions.dart';
import '../grid/slippy_map_translator.dart';
import '../grid/tile_zoom.dart';
import '../rendering/tile_renderer.dart';
import '../stream/tile_supplier.dart';
import '../stream/tile_supplier_raster.dart';
import 'storage_image_cache.dart';

class TileLoader {
  final Theme _theme;
  late final Set<String> _themeSources;
  late String _sourcesKey;
  final SpriteStyle? _sprites;
  final Future<Image> Function()? _spriteAtlas;
  final TileProvider _provider;
  final RasterTileProvider _rasterTileProvider;
  final StorageImageCache _imageCache;
  final TileOffset _tileOffset;
  final int _concurrency;
  final _scale = 2.0;
  late final ConcurrencyExecutor _jobQueue;

  TileLoader(
      this._theme,
      this._sprites,
      this._spriteAtlas,
      this._provider,
      this._rasterTileProvider,
      this._tileOffset,
      this._imageCache,
      this._concurrency) {
    _themeSources = _theme.tileSources;
    _sourcesKey = _theme.tileSources.toList().sorted().join(',');
    _jobQueue = ConcurrencyExecutor(
        delegate: ImmediateExecutor(),
        concurrencyLimit: max(_minJobsInFlight, _concurrency * 2),
        maxQueueSize: _maxOutstandingJobs);
  }

  String get themeIdentity => '${_theme.id}/v${_theme.version}/$_sourcesKey';

  Future<ImageInfo> loadTile(TileCoordinates coords, TileLayer options,
      bool Function() cancelled) async {
    // MeshSonar: with 512-point tiles the TileLayer hands in coordinates on the 512-point grid at the map's own (rounded)
    // zoom: flutter_map applies [TileLayer.zoomOffset] only to the zoom in a URL, never to the coordinates. On that grid,
    // tile (z, x, y) covers exactly the 256-point tile (z + offset, x, y), which is the vector tile to load; it is styled at
    // z, the zoom it is SHOWN at, as MapLibre does. (Build 125 loaded tile (z, x, y) itself: the wrong place, blank streets.)
    final (requestedTile, displayZoom) = vectorTileFor(coords, _tileOffset);
    // MeshSonar: a tile drawn before (an earlier visit, an earlier launch) comes back from its saved picture on disk; the
    // saved picture is keyed on the grid tile and its size, so 256-point renders of older builds are never read as 512s.
    final gridTile = TileIdentity(displayZoom, coords.x.toInt(), coords.y.toInt());
    final variant = 't${options.tileDimension}';
    final cached = await _imageCache.retrieve(gridTile, variant: variant);
    if (cached != null) {
      return ImageInfo(image: cached, scale: _scale);
    }
    final job = _TileJob(requestedTile, displayZoom,
        options.tileDimension.toDouble(), cancelled, gridTile, variant);
    return _jobQueue.submit(Job<_TileJob, ImageInfo>(
        'render $gridTile $variant', _renderJob, job,
        deduplicationKey: 'render $gridTile $variant $themeIdentity'));
  }

  /// MeshSonar: the vector tile to load for grid [coords], and the zoom to style it at (see [loadTile]).
  static (TileIdentity, int) vectorTileFor(
      TileCoordinates coords, TileOffset offset) {
    final displayZoom = coords.z.toInt();
    return (
      TileIdentity(displayZoom + offset.zoomOffset, coords.x.toInt(),
          coords.y.toInt()),
      displayZoom
    );
  }

  Future<ImageInfo> _renderJob(dynamic job) async {
    final info = await _renderTile(
        job.requestedTile, job.displayZoom, job.tileSize, job.cancelled);
    _saveLater(job.gridTile, job.variant, info.image);
    return info;
  }

  /// MeshSonar: the picture is saved to disk AFTER the tile is shown, one at a time (build 124 and earlier awaited a ~25 ms
  /// PNG encode per tile before the tile showed).
  static Future<void> _saves = Future.value();
  void _saveLater(TileIdentity tile, String variant, Image image) {
    final copy = image.clone();
    _saves = _saves.then((_) async {
      try {
        await _imageCache.put(tile, copy, variant: variant);
      } catch (_) {
        // nothing to do: the tile is drawn again next time
      } finally {
        copy.dispose();
      }
    });
  }

  Future<ImageInfo> _renderTile(TileIdentity requestedTile, int displayZoom,
      double tileSize, bool Function() cancelled) async {
    if (cancelled()) {
      throw CancellationException();
    }
    final tileRequest = TileRequest(
        tileId: requestedTile,
        tileSources: _themeSources,
        zoom: displayZoom.toDouble(),
        zoomDetail: displayZoom.toDouble(),
        cancelled: cancelled);
    final spriteAtlas = await _spriteAtlas?.call();
    final tileResponseFuture = _provider.provide(tileRequest);
    // MeshSonar: a tile cancelled while the raster tile below loads fails this future before the await below listens;
    // without this that CancellationException is an uncaught async error. The await below still gets the error.
    tileResponseFuture.ignore();
    final rasterTile = await _rasterTileProvider
        .retrieve(requestedTile.normalize(), skipMissing: true);
    try {
      final tileResponse = await tileResponseFuture;
      final tileset = tileResponse.tileset;
      if (tileset == null) {
        throw 'No tile: $requestedTile';
      }
      final translator = SlippyMapTranslator(_provider.maximumZoom);
      final translation = translator.specificZoomTranslation(requestedTile,
          zoom: tileResponse.identity.z);

      final renderer = TileRenderer(
          theme: _theme,
          textPainterProvider: const DefaultTextPainterProvider(),
          tileState: TileState(
              zoom: displayZoom.toDouble(),
              zoomDetail: displayZoom.toDouble(),
              zoomScale: 0.0,
              rotation: 0.0),
          translation: translation,
          tileset: tileset,
          rasterTileset: rasterTile,
          spriteImage: spriteAtlas,
          sprites: _sprites);

      final size = Size.square(tileSize * _scale);
      final rect = Offset.zero & size;
      if (cancelled()) {
        throw CancellationException();
      }
      final recorder = PictureRecorder();
      final canvas = Canvas(recorder, rect);
      canvas.scale(_scale);
      renderer.render(canvas, size / _scale);

      final picture = recorder.endRecording();
      try {
        final image =
            await picture.toImage(size.width.toInt(), size.height.toInt());
        return ImageInfo(image: image, scale: _scale);
      } finally {
        // A Picture holds a native display list. Without an explicit dispose it
        // is only released when the Dart finalizer runs, and native memory
        // pressure does not drive Dart GC — so rendering tiles faster than the
        // collector runs exhausts the native allocator.
        picture.dispose();
      }
    } finally {
      rasterTile.dispose();
    }
  }
}

class _TileJob {
  final TileIdentity requestedTile;
  final int displayZoom;
  final double tileSize;
  final bool Function() cancelled;
  final TileIdentity gridTile;
  final String variant;

  _TileJob(this.requestedTile, this.displayZoom, this.tileSize, this.cancelled,
      this.gridTile, this.variant);
}

int _maxOutstandingJobs = 100;

/// MeshSonar: a job holds its place while its tile is downloaded, not only while it is drawn, so 8 places (4 workers x 2)
/// left most of a screen waiting on the network behind the first few tiles. Drawing itself is still one tile at a time on
/// the UI thread and parsing stays on the workers.
const int _minJobsInFlight = 16;
