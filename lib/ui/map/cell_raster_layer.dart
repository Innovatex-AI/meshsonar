// Hexagon / square cell layers drawn from a cached picture instead of thousands of widgets-worth of polygons per frame.
//
// Why: flutter_map's PolygonLayer projects and re-culls EVERY polygon each time the camera moves, and the camera moves every
// frame while following a car. With 4,000 network cells that was 7 ms of build time per frame on a fast Mac (more on a phone),
// plus a 100+ ms stall whenever the host rebuilt the list. (Measured: docs/MAP_PERFORMANCE.md.)
//
// How: the cells are painted ONCE into a picture around the view (about 1.6x the screen, at the zoom it was painted for) and
// rasterised to an image on the raster thread. Every frame after that is one image draw with the camera's transform: constant
// cost, whatever the number of cells. The picture is repainted only when
//   * the cell data or its colours changed,
//   * the zoom moved more than [rezoomLevels] from the painted zoom (the image would be blurry or tiny), or
//   * the view is about to run off the painted area (a drive scrolls the map until it does).
// Until the new picture is ready the old one keeps drawing, so nothing flickers. Cells are culled by bounding box when painted.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/hex_cells.dart' show HexPoint;

/// Fill and outline of one kind of cell.
@immutable
class CellStyle {
  final Color fill;
  final Color border;
  final double borderWidth;

  /// Diagonal hatch lines drawn inside the cells (the Predicted coverage layer); null = none.
  final Color? hatch;

  final double hatchWidth;

  /// The colour of the cell as a dot ([CellLayerData.dotBelowZoom], or a single-vertex shape); null = [fill]. Transparent =
  /// left out there (predicted "no coverage" is not drawn zoomed out).
  final Color? dot;

  /// > 0: the dot is a hollow ring of this stroke width (the Heard layer, coverage-v2-colours.md "Heard"), not a filled square.
  final double dotRing;
  const CellStyle(this.fill, this.border, [this.borderWidth = 1.0, this.hatch, this.dot, this.hatchWidth = 2, this.dotRing = 0]);

  @override
  bool operator ==(Object other) =>
      other is CellStyle &&
      other.fill == fill &&
      other.border == border &&
      other.borderWidth == borderWidth &&
      other.hatch == hatch &&
      other.hatchWidth == hatchWidth &&
      other.dot == dot &&
      other.dotRing == dotRing;

  @override
  int get hashCode => Object.hash(fill, border, borderWidth, hatch, hatchWidth, dot, dotRing);
}

/// Repeat of the hatch lines, logical px (coverage-v2-colours.md: 8 px, 45 degrees rising left to right).
const double kHatchSpacing = 8;

/// One cell: its outline as lat/lon pairs and a bounding box for culling.
class CellShape {
  final Float64List ll; // lat0, lon0, lat1, lon1, ...
  final double minLat, maxLat, minLon, maxLon;
  final int style;
  CellShape._(this.ll, this.minLat, this.maxLat, this.minLon, this.maxLon, this.style);

  factory CellShape(List<HexPoint> boundary, int style) {
    final ll = Float64List(boundary.length * 2);
    var minLat = 90.0, maxLat = -90.0, minLon = 180.0, maxLon = -180.0;
    for (var i = 0; i < boundary.length; i++) {
      final b = boundary[i];
      ll[2 * i] = b.lat;
      ll[2 * i + 1] = b.lon;
      minLat = math.min(minLat, b.lat);
      maxLat = math.max(maxLat, b.lat);
      minLon = math.min(minLon, b.lon);
      maxLon = math.max(maxLon, b.lon);
    }
    return CellShape._(ll, minLat, maxLat, minLon, maxLon, style);
  }

  /// A shape from flat lat/lon pairs ([from], [to]) vertex indexes into [src]: one vertex = a point (drawn as a dot).
  factory CellShape.slice(Float64List src, int from, int to, int style) {
    final ll = Float64List.sublistView(src, 2 * from, 2 * to);
    var minLat = 90.0, maxLat = -90.0, minLon = 180.0, maxLon = -180.0;
    for (var i = 0; i < ll.length; i += 2) {
      final la = ll[i], lo = ll[i + 1];
      if (la < minLat) minLat = la;
      if (la > maxLat) maxLat = la;
      if (lo < minLon) minLon = lo;
      if (lo > maxLon) maxLon = lo;
    }
    return CellShape._(ll, minLat, maxLat, minLon, maxLon, style);
  }

  int get points => ll.length ~/ 2;
}

/// Everything the layer draws, prepared once. Compare by identity: a new object means "repaint".
class CellLayerData {
  final List<CellShape> shapes;
  final List<CellStyle> styles;

  /// Below this zoom every cell is drawn as a [dotPx] square at its centre (coverage v2 D11: a res-11 cell is under ~2 px
  /// there); null = always outlines. Single-vertex shapes are dots at every zoom.
  final double? dotBelowZoom;
  final double dotPx;
  const CellLayerData(this.shapes, this.styles, {this.dotBelowZoom, this.dotPx = 2.5});

  /// True when every cell is drawn as a dot at [zoom].
  bool dotsAt(double zoom) => dotBelowZoom != null && zoom < dotBelowZoom!;
  static const CellLayerData empty = CellLayerData([], []);

  /// Builds the data from [count] cells: [boundary] gives each outline, [styleOf] each cell's look (equal looks share one entry).
  factory CellLayerData.build(int count, List<HexPoint> Function(int i) boundary, CellStyle Function(int i) styleOf) {
    final styles = <CellStyle>[];
    final index = <CellStyle, int>{};
    final shapes = <CellShape>[];
    for (var i = 0; i < count; i++) {
      final st = styleOf(i);
      final si = index.putIfAbsent(st, () {
        styles.add(st);
        return styles.length - 1;
      });
      shapes.add(CellShape(boundary(i), si));
    }
    return CellLayerData(shapes, styles);
  }

  bool get isEmpty => shapes.isEmpty;
}

/// Web-Mercator pixel coordinates (flutter_map's default CRS) at [zoom].
double mercX(double lon, double zoom) => 256 * math.pow(2, zoom) * (lon + 180) / 360;
double mercY(double lat, double zoom) {
  final s = math.sin(lat.clamp(-85.05112878, 85.05112878) * math.pi / 180);
  return 256 * math.pow(2, zoom) * (0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi));
}

double unmercLon(double x, double zoom) => x / (256 * math.pow(2, zoom)) * 360 - 180;
double unmercLat(double y, double zoom) {
  final n = math.pi - 2 * math.pi * y / (256 * math.pow(2, zoom));
  return 180 / math.pi * math.atan(0.5 * (math.exp(n) - math.exp(-n)));
}

/// A painted area: the picture, its centre and zoom, its size in logical pixels, and (once rasterised) the image.
class CellRender {
  final ui.Picture picture;
  ui.Image? image;
  final LatLng center;
  final double zoom;
  final double width, height;
  final double ratio;
  final CellLayerData data;
  final int cellsDrawn;
  CellRender(this.picture, this.center, this.zoom, this.width, this.height, this.ratio, this.data, this.cellsDrawn);

  void dispose() {
    picture.dispose();
    image?.dispose();
  }
}

/// Paints the cells of [data] visible in a [width] x [height] (logical px) area centred on [center] at [zoom].
CellRender paintCells(CellLayerData data, LatLng center, double zoom, double width, double height, double ratio) {
  final cx = mercX(center.longitude, zoom), cy = mercY(center.latitude, zoom);
  final west = unmercLon(cx - width / 2, zoom), east = unmercLon(cx + width / 2, zoom);
  final north = unmercLat(cy - height / 2, zoom), south = unmercLat(cy + height / 2, zoom);
  final fills = List<ui.Path?>.filled(data.styles.length, null);
  final dots = List<ui.Path?>.filled(data.styles.length, null);
  final dotMode = data.dotsAt(zoom);
  final half = data.dotPx / 2;
  var drawn = 0;
  for (final s in data.shapes) {
    if (s.maxLat < south || s.minLat > north || s.maxLon < west || s.minLon > east) continue;
    final n = s.points;
    if (n == 0) continue;
    if (dotMode || n < 3) {
      if ((data.styles[s.style].dot ?? data.styles[s.style].fill).a == 0) continue;
      drawn++;
      final x = mercX((s.minLon + s.maxLon) / 2, zoom) - cx, y = mercY((s.minLat + s.maxLat) / 2, zoom) - cy;
      final r = Rect.fromLTRB(x - half, y - half, x + half, y + half);
      if (data.styles[s.style].dotRing > 0) {
        (dots[s.style] ??= ui.Path()).addOval(r);
      } else {
        (dots[s.style] ??= ui.Path()).addRect(r);
      }
      continue;
    }
    drawn++;
    final path = fills[s.style] ??= ui.Path();
    path.moveTo(mercX(s.ll[1], zoom) - cx, mercY(s.ll[0], zoom) - cy);
    for (var i = 1; i < n; i++) {
      path.lineTo(mercX(s.ll[2 * i + 1], zoom) - cx, mercY(s.ll[2 * i], zoom) - cy);
    }
    path.close();
  }
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.scale(ratio);
  canvas.translate(width / 2, height / 2);
  for (var i = 0; i < fills.length; i++) {
    final p = fills[i];
    if (p == null) continue;
    final st = data.styles[i];
    if (st.fill.a > 0) canvas.drawPath(p, Paint()..color = st.fill);
    final hatch = st.hatch;
    if (hatch != null) {
      canvas.save();
      canvas.clipPath(p);
      final b = p.getBounds();
      final paint = Paint()
        ..color = hatch
        ..strokeWidth = st.hatchWidth;
      // 45 degree lines rising left to right (screen y grows down: x + y = k * spacing) on a fixed grid, so neighbouring
      // cells line up into one pattern.
      final k0 = ((b.left + b.top) / kHatchSpacing).floor(), k1 = ((b.right + b.bottom) / kHatchSpacing).ceil();
      for (var k = k0; k <= k1; k++) {
        final c = k * kHatchSpacing; // x = c - y
        canvas.drawLine(Offset(c - b.top, b.top), Offset(c - b.bottom, b.bottom), paint);
      }
      canvas.restore();
    }
    if (st.borderWidth > 0 && st.border.a > 0) {
      canvas.drawPath(
        p,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = st.borderWidth
          ..strokeJoin = StrokeJoin.round
          ..color = st.border,
      );
    }
  }
  for (var i = 0; i < dots.length; i++) {
    final p = dots[i];
    if (p == null) continue;
    final st = data.styles[i];
    final paint = Paint()..color = st.dot ?? st.fill;
    if (st.dotRing > 0) {
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = st.dotRing;
    }
    canvas.drawPath(p, paint);
  }
  return CellRender(rec.endRecording(), center, zoom, width, height, ratio, data, drawn);
}

/// Decides whether [render] still serves [camera]: same data, a zoom close enough, and the whole screen inside the painted area.
bool renderCovers(CellRender render, MapCamera camera, CellLayerData data, {double rezoomLevels = 0.45, double inset = 0.06}) {
  if (!identical(render.data, data)) return false;
  if ((camera.zoom - render.zoom).abs() > rezoomLevels) return false;
  // Crossing the dots / hexagons switch always repaints: a dot picture must never stand in at a hexagon zoom (Andy's z14 field
  // shot, Nov 8: a fine dot-matrix where hexagons belong), nor the reverse.
  if (data.dotsAt(camera.zoom) != data.dotsAt(render.zoom)) return false;
  final s = math.pow(2, camera.zoom - render.zoom).toDouble();
  final o = camera.latLngToScreenOffset(render.center);
  final rot = camera.rotationRad;
  final cr = math.cos(rot), sr = math.sin(rot);
  final size = camera.nonRotatedSize;
  final hw = render.width / 2 * (1 - inset) * s, hh = render.height / 2 * (1 - inset) * s;
  for (final c in [Offset.zero, Offset(size.width, 0), Offset(0, size.height), Offset(size.width, size.height)]) {
    // screen -> render axes: undo the rotation about the origin point.
    final d = c - o;
    final lx = d.dx * cr + d.dy * sr;
    final ly = -d.dx * sr + d.dy * cr;
    if (lx.abs() > hw || ly.abs() > hh) return false;
  }
  return true;
}

/// Draws [render] with [camera]'s transform (an image when rasterised, else the picture).
void drawRender(Canvas canvas, CellRender render, MapCamera camera) {
  final o = camera.latLngToScreenOffset(render.center);
  final s = math.pow(2, camera.zoom - render.zoom).toDouble();
  canvas.save();
  canvas.translate(o.dx, o.dy);
  canvas.rotate(camera.rotationRad);
  canvas.scale(s);
  final img = render.image;
  if (img != null) {
    canvas.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      Rect.fromLTWH(-render.width / 2, -render.height / 2, render.width, render.height),
      Paint()..filterQuality = FilterQuality.medium,
    );
  } else {
    canvas.drawPicture(render.picture);
  }
  canvas.restore();
}

/// How big a cell picture may be and how far the zoom may move before it is repainted, for the device the map is on.
///
/// iPhone (and any phone that is not Android): the widget's own numbers (12 MP, 0.45 zoom levels), unchanged.
/// Android, and any tablet (shortest side >= 600 logical px): at most [constrainedMaxPixels] (4 MP) and a repaint every
/// [constrainedRezoom] (0.7) zoom levels. A tablet's picture (1.5 x the screen's diagonal, squared) at 1.5 px per point is
/// 12 MP or more, and each repaint is a full paint plus a toImage of that size; an Android tablet tester saw every zoom
/// step lag ("any little zoom took longer than expected"). The pixel ratio stays min(dpr, 1.5) and drops further to fit.
class CellRasterBudget {
  final double maxPixels;
  final double rezoomLevels;
  const CellRasterBudget(this.maxPixels, this.rezoomLevels);

  static const double constrainedMaxPixels = 4e6;
  static const double constrainedRezoom = 0.7;

  /// True for a device that gets the smaller budget.
  static bool constrained({required TargetPlatform platform, required double shortestSide}) =>
      platform == TargetPlatform.android || shortestSide >= 600;

  /// The budget for a layer asking for [maxPixels] / [rezoomLevels] on [platform] with a screen of [shortestSide] points.
  static CellRasterBudget of({required double maxPixels, required double rezoomLevels, required TargetPlatform platform, required double shortestSide}) =>
      constrained(platform: platform, shortestSide: shortestSide)
          ? CellRasterBudget(math.min(maxPixels, constrainedMaxPixels), math.max(rezoomLevels, constrainedRezoom))
          : CellRasterBudget(maxPixels, rezoomLevels);
}

/// A flutter_map child layer drawing [data] from a cached picture.
class CellRasterLayer extends StatefulWidget {
  final CellLayerData data;

  /// The picture is repainted when the camera zoom moves this many levels from the painted one (at least
  /// [CellRasterBudget.constrainedRezoom] on Android and tablets).
  final double rezoomLevels;

  /// Pixel budget of the cached image (width x height x ratio^2); the ratio drops to fit (at most
  /// [CellRasterBudget.constrainedMaxPixels] on Android and tablets).
  final double maxPixels;
  const CellRasterLayer({super.key, required this.data, this.rezoomLevels = 0.45, this.maxPixels = 12e6});

  /// Pictures painted by every cell layer so far (the health recorder samples the difference).
  static int totalPaints = 0;

  @override
  State<CellRasterLayer> createState() => CellRasterLayerState();
}

class CellRasterLayerState extends State<CellRasterLayer> {
  CellRender? _render;
  bool _scheduled = false;
  int _gen = 0;

  /// Painted pictures so far and cells in the newest one (tests, the health recorder).
  int paints = 0;
  int get cellsInPicture => _render?.cellsDrawn ?? 0;

  @override
  void dispose() {
    _gen++;
    _render?.dispose();
    super.dispose();
  }

  /// The budget the last build used (tests).
  CellRasterBudget get budget => _budget;
  CellRasterBudget _budget = const CellRasterBudget(12e6, 0.45);

  void _schedule(MapCamera camera, double dpr) {
    if (_scheduled) return;
    _scheduled = true;
    final snapshot = camera;
    scheduleMicrotask(() {
      _scheduled = false;
      if (!mounted) return;
      _paint(snapshot, dpr);
    });
  }

  // What the newest picture was painted for. A camera taller or wider than the largest picture (4000 px a side) can never be
  // covered: painting again for the same camera gives the same picture, so it is not repainted (that looped every frame).
  Object? _paintedData;
  MapCamera? _paintedCamera;

  bool _wouldRepaintSame(MapCamera camera, CellLayerData data) {
    final p = _paintedCamera;
    return p != null &&
        identical(_paintedData, data) &&
        p.zoom == camera.zoom &&
        p.center == camera.center &&
        p.rotation == camera.rotation &&
        p.nonRotatedSize == camera.nonRotatedSize;
  }

  void _paint(MapCamera camera, double dpr) {
    final data = widget.data;
    _paintedData = data;
    _paintedCamera = camera;
    final size = camera.nonRotatedSize;
    final diag = math.sqrt(size.width * size.width + size.height * size.height);
    // A square that covers the screen at ANY rotation, with margin to drive in before the next paint.
    final side = (diag * 1.5).clamp(300.0, 4000.0);
    var ratio = math.min(dpr, 1.5);
    ratio = math.min(ratio, math.sqrt(_budget.maxPixels / (side * side)));
    var zoom = (camera.zoom * 4).round() / 4;
    // Keep the painted zoom on the camera's side of the dots / hexagons switch (12.9 must not round up to hexagons, 13.1 down to dots).
    if (data.dotsAt(zoom) != data.dotsAt(camera.zoom)) zoom = data.dotsAt(camera.zoom) ? (camera.zoom * 4).floor() / 4 : (camera.zoom * 4).ceil() / 4;
    if (data.dotsAt(zoom) != data.dotsAt(camera.zoom)) zoom = camera.zoom;
    final r = paintCells(data, camera.center, zoom, side, side, ratio);
    final old = _render;
    _render = r;
    paints++;
    CellRasterLayer.totalPaints++;
    old?.dispose();
    if (mounted) setState(() {});
    final gen = ++_gen;
    r.picture
        .toImage((side * ratio).ceil(), (side * ratio).ceil())
        .then((img) {
          if (!mounted || gen != _gen || _render != r) {
            img.dispose();
            return;
          }
          r.image = img;
          setState(() {});
        })
        .catchError((Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final screen = MediaQuery.maybeSizeOf(context);
    _budget = CellRasterBudget.of(
      maxPixels: widget.maxPixels,
      rezoomLevels: widget.rezoomLevels,
      platform: defaultTargetPlatform,
      shortestSide: screen == null ? 0 : screen.shortestSide,
    );
    final data = widget.data;
    if (data.isEmpty) {
      if (_render != null) {
        _render!.dispose();
        _render = null;
      }
      return const SizedBox.shrink();
    }
    final r = _render;
    if (r == null || (!renderCovers(r, camera, data, rezoomLevels: _budget.rezoomLevels) && !_wouldRepaintSame(camera, data))) {
      _schedule(camera, dpr);
    }
    if (r == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(size: Size.infinite, painter: _CellPainter(r, camera)),
      ),
    );
  }
}

class _CellPainter extends CustomPainter {
  final CellRender render;
  final MapCamera camera;
  _CellPainter(this.render, this.camera);

  @override
  void paint(Canvas canvas, Size size) => drawRender(canvas, render, camera);

  @override
  bool shouldRepaint(_CellPainter old) => true;
}
