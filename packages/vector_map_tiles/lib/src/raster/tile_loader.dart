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
  // ignore: unused_field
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
    final requestedTile =
        TileIdentity(coords.z.toInt(), coords.x.toInt(), coords.y.toInt());
    // MeshSonar: the TileLayer asks for tiles [_tileOffset] zoom levels below the map's zoom, each drawn
    // [options.tileDimension] (512) points wide, as MapLibre does: the tile is styled at the zoom it is SHOWN at.
    final displayZoom = requestedTile.z - _tileOffset.zoomOffset;
    // MeshSonar: no PNG disk cache in front of or behind the render (it encoded every tile to PNG, ~25 ms and ~230 KB a
    // tile, and the tile waited for that before it showed). Flutter's ImageCache keeps rendered tiles in memory across
    // every map; the vector bytes stay on disk.
    final job = _TileJob(requestedTile, displayZoom,
        options.tileDimension.toDouble(), cancelled);
    return _jobQueue.submit(Job<_TileJob, ImageInfo>(
        'render $requestedTile', _renderJob, job,
        deduplicationKey: 'render $requestedTile $themeIdentity'));
  }

  Future<ImageInfo> _renderJob(dynamic job) => _renderTile(
      job.requestedTile, job.displayZoom, job.tileSize, job.cancelled);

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

  _TileJob(this.requestedTile, this.displayZoom, this.tileSize, this.cancelled);
}

int _maxOutstandingJobs = 100;

/// MeshSonar: a job holds its place while its tile is downloaded, not only while it is drawn, so 8 places (4 workers x 2)
/// left most of a screen waiting on the network behind the first few tiles. Drawing itself is still one tile at a time on
/// the UI thread and parsing stays on the workers.
const int _minJobsInFlight = 16;
