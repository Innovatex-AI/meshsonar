// The app's road / dark basemap: our own Protomaps vector tiles, OpenFreeMap as the keyless fallback (plan
// unified-map-system-plan-2026-11-08.md §2.3, M2). Same tiles, same styles and same fallback rules as the website
// (meshcore-insights src/components/tools/map-style.ts). Pure Dart.
//
// Why vector, drawn on the phone: the app's map engine is flutter_map, which draws raster tiles natively and vector tiles
// through vector_map_tiles. Neither our tile server nor OpenFreeMap serves
// raster tiles, and a raster render farm would be a new server to run; vector_map_tiles renders our .bin tiles to
// images on the phone (raster mode, so every overlay keeps working as before) with labels as Flutter text in SF Pro.
// So no glyph files are needed in the app and the server's Noto glyphs are only for the website (decision M2, HANDOFF).
//
// Where the tiles are: https://api.meshsonar.com/basemap/t/<archive>/{z}/{x}/{y}.bin (meshsonar-infra stack/basemap).
// Fallback (automatic): the health probe `/basemap/t/<archive>.json` fails (4 s, at most once a minute for the whole app);
// [tileErrorsToFallback] tile errors in a row mid-session; or the view shows ground the extract does not hold, at any zoom (back to ours when it returns).
// No map at all (the chart grid only) when OpenFreeMap also fails. OpenStreetMap's community server is never used
// (test/lint/no_osm_tile_server_test.dart).
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import 'basemap_styles.g.dart';

/// Our basemap host and the current North America extract.
class OurBasemap {
  static const origin = 'https://api.meshsonar.com/basemap';

  /// Archive name = build date; a new extract is a new name (and a new URL, so no edge cache is ever stale).
  /// Keep equal to the website's `BASEMAP.archive`.
  static const archive = 'na-20261108';

  /// [west, south, east, north] of the extract.
  static const bounds = <double>[-170, 7, -50, 84];
  static const maxZoom = 14;
  static const tileUrl = '$origin/t/$archive/{z}/{x}/{y}.bin';
  static const tileJsonUrl = '$origin/t/$archive.json';
  static const attribution = 'Protomaps © OpenStreetMap contributors';
}

/// OpenFreeMap (keyless, OpenMapTiles schema). Its tile URL carries a weekly build name, so it is read from the TileJSON;
/// [defaultTileUrl] is used until that answer arrives.
class OpenFreeMapBasemap {
  static const tileJsonUrl = 'https://tiles.openfreemap.org/planet';
  static const defaultTileUrl = 'https://tiles.openfreemap.org/planet/20261101_080013_pt/{z}/{x}/{y}.pbf';
  static const maxZoom = 14;
  static const attribution = 'OpenFreeMap © OpenStreetMap contributors';
}

/// Where the basemap is drawn from.
enum BasemapSource {
  /// Our tiles (api.meshsonar.com/basemap).
  ours,

  /// OpenFreeMap, the fallback.
  openFreeMap,

  /// Neither answers: only the chart grid.
  none,
}

extension BasemapSourceX on BasemapSource {
  /// The source-id the style's layers read ('protomaps' or 'openmaptiles').
  String get styleSource => this == BasemapSource.openFreeMap ? 'openmaptiles' : 'protomaps';

  /// The credit line for this source (always on the map).
  String get attribution => switch (this) {
    BasemapSource.openFreeMap => OpenFreeMapBasemap.attribution,
    _ => OurBasemap.attribution,
  };
}

/// THE basemap render version: the one number to bump when anything about how a basemap tile is drawn changes (a style edit,
/// a palette change, a renderer option). It is part of every theme's identity (id + version), and vector_map_tiles keys its
/// rendered-tile caches, in memory and on disk, on that identity, so a bump makes every old render unreachable; the disk cache
/// folder carries it too (ui/map/basemap_cache.dart), and the folders of other versions are deleted once.
/// History: 1 = builds 57 to 71, where no style had an id and all seven shared "default / none" (tiles of one style were
/// served for every other style). 2 = build 72, every style has its own id. 3 = build 77, the dark map's names are brighter and
/// the data-first, base-only and names-only looks arrive (a phone drops every render build 76 cached).
const int basemapRenderVersion = 5;

/// The identity the renderer caches a style's tiles under: `<id>/v<version>`. Distinct for every style.
String basemapStyleIdentity(Map<String, dynamic> style) => '${style['id']}/v${(style['metadata'] as Map?)?['version']}';

/// Which of our Protomaps looks a vector layer draws.
///
/// Whole maps (ground, roads and names in one layer):
///  - [road]: the Road / Light / Dark map.
///  - [topo]: the Topo palette (the Map Definition's `basemaps[topo].topo` overrides over Protomaps' light / dark flavour).
///  - [data]: the data-first road map (build 77), drawn while coverage is on: no building outlines until street zoom, side
///    streets dimmer than main roads, brighter water, fewer street names, names in full ink on a solid halo.
/// A map in two passes, so the names can be drawn ABOVE the coverage (build 77, F2):
///  - [dataBase] / [topoBase]: the same map without its names (no symbol layer at all).
///  - [dataLabels] / [topoLabels]: only its names (symbol layers only), in the light or the dark ink.
///  - [labels]: only the town and road names over Satellite imagery (black flavour, one look for both themes).
/// A names-only look is drawn from OUR tiles only: OpenFreeMap has no names-only style, so on the fallback a base look draws
/// OpenFreeMap's whole map (names included, under the coverage as before build 77) and a names look draws nothing.
enum BasemapLook {
  road,
  topo,
  labels,
  data,
  dataBase,
  dataLabels,
  topoBase,
  topoLabels;

  /// Only names: no ground, water or road lines. Drawn above other layers; never from OpenFreeMap; no background colour.
  bool get isLabelsOnly => this == labels || this == dataLabels || this == topoLabels;

  /// A map without its names (its names are the matching [labelsPass]).
  bool get isBaseOnly => this == dataBase || this == topoBase;

  /// The names-only look that completes this base-only look; null for every other look.
  BasemapLook? get labelsPass => switch (this) {
    BasemapLook.dataBase => BasemapLook.dataLabels,
    BasemapLook.topoBase => BasemapLook.topoLabels,
    _ => null,
  };
}

/// The style JSON (vector_tile_renderer subset, generated from the website's styles) for a source, theme and [look]. OpenFreeMap
/// has one look (its Positron / Dark, names included): every whole-map and base-only look falls back to it, and a names-only
/// look has no OpenFreeMap equivalent (never asked: ui/map/basemap_layer.dart draws nothing).
Map<String, dynamic> basemapStyle(BasemapSource source, {required bool dark, BasemapLook look = BasemapLook.road}) {
  if (source != BasemapSource.openFreeMap) {
    switch (look) {
      case BasemapLook.dataBase:
      case BasemapLook.topoBase:
        return _split(source, dark, look, look == BasemapLook.dataBase ? BasemapLook.data : BasemapLook.topo, names: false);
      case BasemapLook.dataLabels:
      case BasemapLook.topoLabels:
        return _split(source, dark, look, look == BasemapLook.dataLabels ? BasemapLook.data : BasemapLook.topo, names: true);
      default:
    }
  }
  final json = switch ((source, dark, look)) {
    (BasemapSource.openFreeMap, false, _) => openfreemapLightStyleJson,
    (BasemapSource.openFreeMap, true, _) => openfreemapDarkStyleJson,
    (_, _, BasemapLook.labels) => protomapsLabelsStyleJson,
    (_, false, BasemapLook.topo) => protomapsTopoLightStyleJson,
    (_, true, BasemapLook.topo) => protomapsTopoDarkStyleJson,
    (_, false, BasemapLook.data) => protomapsDataLightStyleJson,
    (_, true, BasemapLook.data) => protomapsDataDarkStyleJson,
    (_, false, _) => protomapsLightStyleJson,
    (_, true, _) => protomapsDarkStyleJson,
  };
  return _parsed.putIfAbsent(json, () => withBasemapIdentity(jsonDecode(json) as Map<String, dynamic>));
}

/// One half of the whole map [of]: its names ([names] true: the symbol layers) or everything else. The half has an identity of
/// its own (`<whole map's id>-labels` / `-base`), so its renders are never mixed with the whole map's in the tile caches.
Map<String, dynamic> _split(BasemapSource source, bool dark, BasemapLook look, BasemapLook of, {required bool names}) =>
    _splits.putIfAbsent((dark, look), () {
      final whole = basemapStyle(source, dark: dark, look: of);
      final id = '${whole['id']}-${names ? 'labels' : 'base'}';
      return {
        ...whole,
        'id': id,
        'name': id,
        'layers': [
          for (final l in whole['layers'] as List)
            if (((l as Map)['type'] == 'symbol') == names) l,
        ],
      };
    });

final Map<(bool, BasemapLook), Map<String, dynamic>> _splits = {};

final Map<String, Map<String, dynamic>> _parsed = {};

/// [style] with the identity the renderer needs: its own `id` (the generator bakes it; a style without one falls back to its
/// `name`, and one with neither is refused: under the renderer's "default" id it would share every other style's cached tiles)
/// and the current [basemapRenderVersion] as `metadata.version`.
Map<String, dynamic> withBasemapIdentity(Map<String, dynamic> style) {
  final id = style['id'] ?? style['name'];
  if (id is! String || id.isEmpty || id == 'default') {
    throw StateError('a basemap style needs its own id (got "$id"): without one its tiles are cached under another style');
  }
  return {
    ...style,
    'id': id,
    'metadata': {...?(style['metadata'] as Map?)?.cast<String, dynamic>(), 'version': '$basemapRenderVersion'},
  };
}

/// True when our extract fills the whole view. Up to zoom 5 the extract holds whole tiles, so the ground reaches to the edge of
/// the outermost tile that touches its bounds; past that edge the server has nothing. Until build 176 every view up to zoom 3
/// counted as inside: a wide tablet zoomed out over North America showed blank strips to the east and south, and any other
/// part of the world showed nothing.
bool viewInsideOurBasemap({required double west, required double south, required double east, required double north, required double zoom}) {
  final b = OurBasemap.bounds;
  var (w, s, e, n) = (b[0] - 1, b[1] - 1, b[2] + 1, b[3] + 1);
  if (zoom <= 5) {
    // 512-point tiles: one zoom level below the camera's (BasemapLayer, TileOffset.mapbox)
    final tiles = math.pow(2, math.max(0, zoom.round() - 1)).toDouble();
    double lon(double x) => x / tiles * 360 - 180;
    double lat(double y) => math.atan(_sinh(math.pi * (1 - 2 * y / tiles))) * 180 / math.pi;
    double col(double lon) => (lon + 180) / 360 * tiles;
    double row(double lat) => (1 - math.log(math.tan(math.pi / 4 + lat * math.pi / 360)) / math.pi) / 2 * tiles;
    w = lon(col(b[0]).floorToDouble());
    e = lon(col(b[2]).ceilToDouble());
    s = lat(row(b[1]).ceilToDouble());
    n = 90; // the map ends at 85 degrees, in the extract's top row
  }
  const slack = 1e-6;
  return west >= w - slack && east <= e + slack && south >= s - slack && north <= n + slack;
}

double _sinh(double x) => (math.exp(x) - math.exp(-x)) / 2;

/// The app-wide health of both tile servers. One probe of ours per [probeEvery] (website: one per page per minute),
/// [probeTimeout] budget; [tileErrorsToFallback] tile errors in a row mark a server down until the next probe.
class BasemapHealth {
  static const probeEvery = Duration(minutes: 1);
  static const probeTimeout = Duration(seconds: 4);
  static const tileErrorsToFallback = 4;

  static BasemapHealth instance = BasemapHealth();

  final http.Client Function() _client;
  DateTime Function() clock;
  BasemapHealth({http.Client Function()? client, DateTime Function()? clock}) : _client = client ?? http.Client.new, clock = clock ?? DateTime.now;

  bool? _oursUp; // null = not probed yet (treated as up: the website also starts on ours)
  DateTime? _probedAt;
  Future<bool>? _probe;
  int _oursErrors = 0, _ofmErrors = 0;
  bool _ofmDown = false;
  DateTime? _ofmDownAt;
  String _ofmTileUrl = OpenFreeMapBasemap.defaultTileUrl;
  bool _ofmTileJsonAsked = false;
  final _changes = StreamController<void>.broadcast();

  /// Fires when the chosen source may have changed.
  Stream<void> get changes => _changes.stream;

  /// OpenFreeMap's current tile URL template.
  String get openFreeMapTileUrl => _ofmTileUrl;

  bool get oursUp => _oursUp ?? true;
  bool get openFreeMapUp {
    final at = _ofmDownAt;
    if (_ofmDown && at != null && clock().difference(at) >= probeEvery) _ofmDown = false; // try it again after a minute
    return !_ofmDown;
  }

  /// Probes our server unless a probe ran in the last [probeEvery]. Never throws.
  Future<bool> check() {
    final at = _probedAt;
    final p = _probe;
    if (p != null && at != null && clock().difference(at) < probeEvery) return p;
    _probedAt = clock();
    http.Client? c;
    Future<bool> ask() async {
      try {
        c = _client();
        final r = await c!.get(Uri.parse(OurBasemap.tileJsonUrl)).timeout(probeTimeout);
        return r.statusCode == 200;
      } catch (_) {
        return false;
      } finally {
        c?.close();
      }
    }

    final f = ask().then((ok) {
          final was = oursUp;
          _oursUp = ok;
          if (ok) _oursErrors = 0;
          if (was != ok) _changes.add(null);
          return ok;
        });
    _probe = f;
    return f;
  }

  /// Reads OpenFreeMap's TileJSON once per run (only when the fallback is first needed). Never throws.
  Future<void> resolveOpenFreeMap() async {
    if (_ofmTileJsonAsked) return;
    _ofmTileJsonAsked = true;
    http.Client? c;
    try {
      c = _client();
      final r = await c.get(Uri.parse(OpenFreeMapBasemap.tileJsonUrl)).timeout(const Duration(seconds: 6));
      if (r.statusCode != 200) return;
      final tiles = (jsonDecode(r.body) as Map<String, dynamic>)['tiles'];
      final url = tiles is List && tiles.isNotEmpty ? tiles.first : null;
      if (url is String && url.startsWith('https://tiles.openfreemap.org/') && url.contains('{z}')) {
        if (url != _ofmTileUrl) {
          _ofmTileUrl = url;
          _changes.add(null);
        }
      }
    } catch (_) {
      // keep the default URL
    } finally {
      c?.close();
    }
  }

  /// A tile came back from [source].
  void tileOk(BasemapSource source) {
    if (source == BasemapSource.ours) {
      _oursErrors = 0;
    } else if (source == BasemapSource.openFreeMap) {
      _ofmErrors = 0;
    }
  }

  /// A tile request to [source] failed (network or HTTP error; a 204 empty tile is not an error).
  void tileFailed(BasemapSource source) {
    if (source == BasemapSource.ours) {
      if (++_oursErrors >= tileErrorsToFallback && oursUp) {
        _oursUp = false;
        _probedAt = clock(); // the next probe in a minute may bring it back
        _probe = Future.value(false);
        _changes.add(null);
      }
    } else if (source == BasemapSource.openFreeMap) {
      if (++_ofmErrors >= tileErrorsToFallback && !_ofmDown) {
        _ofmDown = true;
        _ofmDownAt = clock();
        _ofmErrors = 0;
        _changes.add(null);
      }
    }
  }

  /// The source for a view: ours when it is up and the view is inside the extract, else OpenFreeMap, else none.
  BasemapSource sourceFor({required bool inside}) {
    if (inside && oursUp) return BasemapSource.ours;
    if (openFreeMapUp) return BasemapSource.openFreeMap;
    return inside ? BasemapSource.ours : BasemapSource.none; // ours "down" but nothing else: keep trying ours
  }

  /// Tests: forget everything.
  void resetForTest() {
    _oursUp = null;
    _probedAt = null;
    _probe = null;
    _oursErrors = _ofmErrors = 0;
    _ofmDown = false;
    _ofmDownAt = null;
    _ofmTileUrl = OpenFreeMapBasemap.defaultTileUrl;
    _ofmTileJsonAsked = false;
  }
}
