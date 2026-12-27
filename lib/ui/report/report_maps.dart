// The drive report's maps. [SceneMap] is a live map (two fingers move it, a mark can be tapped); [SceneStill] a picture of
// the same base map for the cards, and [MapStills] makes those pictures, also for the shared picture and the PDF.
import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Ink;
import 'package:flutter_map/flutter_map.dart';
import 'package:image/image.dart' as img;
import 'package:latlong2/latlong.dart' hide Path;
import 'package:vector_tile_renderer/vector_tile_renderer.dart' as vtr;

import '../../core/basemap.dart';
import '../../core/report/report_pdf_writer.dart' show PdfPicture;
import '../../core/report/report_picture.dart' show StillOf;
import '../../core/report/report_scenes.dart';
import '../../core/report/shapes.dart';
import '../map/basemap_layer.dart';
import '../map/coverage_map.dart' show CoverageMap;
import '../map/map_preview.dart';
import '../map/tile_source.dart' show TileOutcome;
import '../theme.dart';
import 'report_draw.dart';

/// A live map of [scene]. A change of [scene] with the same place on the map keeps where the person moved it to.
class SceneMap extends StatelessWidget {
  final Scene scene;
  final double height;
  final String label;

  /// A mark with an id was tapped, or (null) the map beside every mark.
  final ValueChanged<String?>? onTap;
  const SceneMap({super.key, required this.scene, required this.height, required this.label, this.onTap});

  @override
  Widget build(BuildContext context) {
    final b = scene.bounds;
    if (b == null) return const SizedBox.shrink();
    return Semantics(
      label: label,
      image: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Corners.small),
        child: SizedBox(
          height: height,
          child: MapPreview(
            key: ValueKey(b),
            tiles: CoverageMap.tilesByDefault,
            interaction: MapPreviewInteraction.zoom,
            fit: CameraFit.bounds(
              bounds: LatLngBounds(LatLng(b.south, b.west), LatLng(b.north, b.east)),
              padding: const EdgeInsets.all(24),
              maxZoom: scene.maxZoom,
            ),
            overlays: [_SceneLayer(scene, onTap)],
          ),
        ),
      ),
    );
  }
}

class _SceneLayer extends StatelessWidget {
  final Scene scene;
  final ValueChanged<String?>? onTap;
  const _SceneLayer(this.scene, this.onTap);

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context), inks = ReportInks.of(context), size = camera.size;
    Pt at(p) {
      final o = camera.latLngToScreenOffset(LatLng(p.lat as double, p.lon as double));
      return (o.dx, o.dy);
    }

    final paint = CustomPaint(size: size, painter: ShapePainter(Drawing(size.width, size.height, sceneShapes(scene, at, size.width, size.height, light: !inks.dark)), inks));
    final tap = onTap;
    if (tap == null) return IgnorePointer(child: paint);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapUp: (d) {
        String? id;
        var best = 24.0;
        for (final m in scene.dots) {
          if (m.id == null) continue;
          final (x, y) = at(m.at);
          final far = (Offset(x, y) - d.localPosition).distance;
          if (far <= best) {
            best = far;
            id = m.id;
          }
        }
        tap(id);
      },
      child: paint,
    );
  }
}

/// Makes stills of the base map. One at a time, so a long list of cards never holds up scrolling.
class MapStills {
  static final MapStills shared = MapStills();

  final LinkedHashMap<(BasemapSource, bool, int, int, int), Future<vtr.TileSource?>> _tiles = LinkedHashMap();
  Future<void> _last = Future.value();

  /// The base map of [v], [scale] pixels to a point; null when none of it can be loaded.
  Future<ui.Image?> of(StillView v, {required bool dark, double scale = 2, bool Function()? wanted}) {
    if (!BasemapLayer.enabled) return Future.value();
    final done = Completer<ui.Image?>();
    _last = _last.then((_) async {
      try {
        done.complete(wanted == null || wanted() ? await _make(v, dark, scale).timeout(const Duration(seconds: 20)) : null);
      } catch (_) {
        done.complete(null); // drawn on plain paper instead
      }
    });
    return done.future;
  }

  Future<ui.Image?> _make(StillView v, bool dark, double scale) async {
    final zoom = math.log(v.k * 360 / 256) / math.ln2;
    // 512-point tiles one level down, as the live maps draw them
    final tz = (zoom - 1).round().clamp(0, OurBasemap.maxZoom), n = 1 << tz;
    final west = v.cx - v.w / 2 / v.k, east = v.cx + v.w / 2 / v.k, north = v.cy + v.h / 2 / v.k, south = v.cy - v.h / 2 / v.k;
    double latOf(double m) => (2 * math.atan(math.exp(m * math.pi / 180)) - math.pi / 2) * 180 / math.pi;
    final source = BasemapHealth.instance.sourceFor(inside: viewInsideOurBasemap(west: west, south: latOf(south), east: east, north: latOf(north), zoom: zoom));
    if (source == BasemapSource.none) return null;
    int col(double lon) => ((lon + 180) / 360 * n).floor().clamp(0, n - 1);
    int row(double m) => ((180 - m) / 360 * n).floor().clamp(0, n - 1);
    final want = [for (var x = col(west); x <= col(east); x++) for (var y = row(north); y <= row(south); y++) (x, y)];
    final tiles = await Future.wait([for (final (x, y) in want) _tile(source, dark, tz, x, y)]);
    if (tiles.every((t) => t == null)) return null;

    final rec = ui.PictureRecorder(), canvas = Canvas(rec)..scale(scale);
    canvas
      ..clipRect(Rect.fromLTWH(0, 0, v.w, v.h))
      ..drawColor(basemapBackgroundColor(source, dark: dark) ?? (dark ? MeshSonarColors.dark : MeshSonarColors.light).mapBackground, BlendMode.src);
    final side = 360 / n * v.k, factor = side / 256;
    final renderer = vtr.Renderer(theme: basemapTheme(source, dark: dark));
    for (final (i, (x, y)) in want.indexed) {
      final t = tiles[i];
      if (t == null) continue;
      canvas
        ..save()
        ..translate(v.w / 2 + (360 * x / n - 180 - v.cx) * v.k, v.h / 2 - (180 - 360 * y / n - v.cy) * v.k)
        ..scale(factor);
      renderer.render(_WholeNames(canvas), t, zoomScaleFactor: factor, zoom: math.max(zoom, tz.toDouble()), rotation: 0);
      canvas.restore();
      await Future<void>.delayed(Duration.zero); // let the screen draw between tiles
    }
    final pic = rec.endRecording();
    try {
      return await pic.toImage((v.w * scale).round(), (v.h * scale).round());
    } finally {
      pic.dispose();
    }
  }

  Future<vtr.TileSource?> _tile(BasemapSource source, bool dark, int z, int x, int y) {
    final key = (source, dark, z, x, y), old = _tiles.remove(key);
    if (old != null) return _tiles[key] = old;
    while (_tiles.length >= 24) {
      _tiles.remove(_tiles.keys.first);
    }
    return _tiles[key] = () async {
      try {
        final url = (source == BasemapSource.openFreeMap ? BasemapHealth.instance.openFreeMapTileUrl : OurBasemap.tileUrl).replaceAll('{z}', '$z').replaceAll('{x}', '$x').replaceAll('{y}', '$y');
        final (bytes, outcome) = await BasemapLayer.sharedTiles.loadWithRetry(url, cancel: Completer<void>().future, delays: const [Duration(seconds: 1)]);
        if (outcome != TileOutcome.failed && outcome != TileOutcome.offlineEmpty && !identical(bytes, TileProvider.transparentImage)) {
          final theme = basemapTheme(source, dark: dark);
          final tile = vtr.TileFactory(theme, const vtr.Logger.noop()).create(vtr.VectorTileReader().read(bytes));
          return vtr.TileSource(tileset: vtr.TilesetPreprocessor(theme).preprocess(vtr.Tileset({source.styleSource: tile}), zoom: z + 1));
        }
      } catch (_) {}
      unawaited(Future.microtask(() => _tiles.remove(key))); // ask again next time
      return null;
    }();
  }
}

/// Leaves out a name that would be cut off at the edge of the still or of its tile; everything else is drawn as it comes.
class _WholeNames implements Canvas {
  final Canvas _to;
  _WholeNames(this._to);

  @override
  void drawParagraph(ui.Paragraph paragraph, Offset offset) {
    final m = Matrix4.fromFloat64List(_to.getTransform());
    final at = MatrixUtils.transformRect(m, offset & Size(paragraph.longestLine, paragraph.height));
    final room = _to.getDestinationClipBounds().inflate(1);
    if (at.left >= room.left && at.top >= room.top && at.right <= room.right && at.bottom <= room.bottom) _to.drawParagraph(paragraph, offset);
  }

  // What the tile renderer draws with.
  @override
  void save() => _to.save();
  @override
  void restore() => _to.restore();
  @override
  void translate(double dx, double dy) => _to.translate(dx, dy);
  @override
  void scale(double sx, [double? sy]) => _to.scale(sx, sy);
  @override
  void rotate(double radians) => _to.rotate(radians);
  @override
  void clipRect(Rect rect, {ui.ClipOp clipOp = ui.ClipOp.intersect, bool doAntiAlias = true}) => _to.clipRect(rect, clipOp: clipOp, doAntiAlias: doAntiAlias);
  @override
  void drawPath(Path path, Paint paint) => _to.drawPath(path, paint);
  @override
  void drawRect(Rect rect, Paint paint) => _to.drawRect(rect, paint);
  @override
  void drawImageRect(ui.Image image, Rect src, Rect dst, Paint paint) => _to.drawImageRect(image, src, dst, paint);
  @override
  void drawAtlas(ui.Image atlas, List<RSTransform> transforms, List<Rect> rects, List<Color>? colors, BlendMode? blendMode, Rect? cullRect, Paint paint) =>
      _to.drawAtlas(atlas, transforms, rects, colors, blendMode, cullRect, paint);
  @override
  dynamic noSuchMethod(Invocation call) => super.noSuchMethod(call);
}

/// [StillOf] for the shared picture ([dark] or not) and, as JPEG, for the PDF.
StillOf stillsFor({required bool dark, bool forPdf = false}) => (Scene scene, double w, double h, {double pad = 24, double nameSize = 11.5, double marks = 1}) async {
      final b = scene.bounds;
      if (b == null) return Drawing(w, h, const []);
      final v = stillView(b, w, h, pad: pad, maxZoom: scene.maxZoom), pic = await MapStills.shared.of(v, dark: dark, scale: forPdf ? 2.4 : 2);
      return Drawing(w, h, [
        if (pic == null) RectShape(0, 0, w, h, fill: Ink.muted) else ImageShape(0, 0, w, h, forPdf ? await _jpeg(pic) : pic),
        ...sceneShapes(scene, projectionOf(v), w, h, light: !dark, nameSize: nameSize, marks: marks),
        if (pic != null) TextShape(w - 5, h - 5, kOsmCreditShort, size: math.min(9, h / 18), anchor: Anchor.end, halo: Ink.paper),
      ]);
    };

Future<PdfPicture> _jpeg(ui.Image pic) async {
  final data = (await pic.toByteData(format: ui.ImageByteFormat.rawRgba))!, w = pic.width, h = pic.height;
  pic.dispose();
  return PdfPicture(await compute(_encode, (data.buffer.asUint8List(), w, h)));
}

Uint8List _encode((Uint8List, int, int) x) => img.encodeJpg(img.Image.fromBytes(width: x.$2, height: x.$3, bytes: x.$1.buffer, numChannels: 4), quality: 84);

/// A card's map: a still that appears when it is ready, on plain paper until then.
class SceneStill extends StatefulWidget {
  final Scene scene;
  final double height;
  const SceneStill({super.key, required this.scene, required this.height});
  @override
  State<SceneStill> createState() => _SceneStillState();
}

class _SceneStillState extends State<SceneStill> {
  ui.Image? _pic;
  (StillView, bool)? _for;

  void _load(StillView v, bool dark) {
    if (_for == (v, dark)) return;
    _for = (v, dark);
    final scale = math.min(3.0, MediaQuery.devicePixelRatioOf(context));
    unawaited(MapStills.shared.of(v, dark: dark, scale: scale, wanted: () => mounted && _for == (v, dark)).then((p) {
      if (!mounted || _for != (v, dark)) {
        p?.dispose();
        return;
      }
      setState(() {
        _pic?.dispose();
        _pic = p;
      });
    }));
  }

  @override
  void dispose() {
    _pic?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final b = widget.scene.bounds, w = box.maxWidth, h = widget.height;
        if (b == null) return SizedBox(height: h);
        final inks = ReportInks.of(context), v = stillView(b, w, h, pad: 22, maxZoom: widget.scene.maxZoom);
        _load(v, inks.dark);
        final pic = _pic;
        return CustomPaint(
          size: Size(w, h),
          painter: ShapePainter(
            Drawing(w, h, [
              if (pic == null) RectShape(0, 0, w, h, fill: Ink.muted) else ImageShape(0, 0, w, h, pic),
              ...sceneShapes(widget.scene, projectionOf(v), w, h, light: !inks.dark),
              if (pic != null) TextShape(w - 5, h - 5, kOsmCreditShort, size: 9, anchor: Anchor.end, halo: Ink.paper),
            ]),
            inks,
          ),
        );
      });
}
