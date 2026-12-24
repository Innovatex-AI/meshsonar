// The Map Definition cache (plan unified-map-system §2.2 / §8b row M2; contract meshsonar-infra
// docs/planning/map-definition-contract.md). Pure Dart.
//
// `GET /api/map/definition?scope=` describes every map: basemaps, layers in drawing order, palettes, symbols, label rules,
// filters, limits, coverage meta. Both clients will render ONLY from it (that is the M2 phase proper; this file is the
// cache under it):
//   - a bundled copy ships in the app (assets/map/map-definition.json = the M1 fixture), so a first launch with no network
//     still has a definition;
//   - the last good copy per scope is kept on disk with its ETag and when it was confirmed;
//   - it is refreshed when older than [MapDefinitionStore.maxAge] (If-None-Match: a 304 costs no body);
//   - a body that fails to parse (or a higher schema `v` than this app reads) NEVER replaces a good copy: the app keeps
//     the copy it has, and a 404 (endpoint not deployed yet) or a network failure changes nothing.
// No identifier is sent; the scope (region / group slug, or none for the hub) is the only parameter.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'map_definition_bundled.g.dart';

/// The schema version this app reads. A definition with a higher `v` is refused (contract rule).
const supportedMapDefinitionV = 2;

/// The definition version this app asks the server for (`?v=2`: the coverage ladder, `labels.spec`, `symbols.set`, `variables`,
/// `packetTypes`). A server that does not know `v` answers version 1, which the same reader accepts.
const requestedMapDefinitionV = 2;

/// The bundled copy (pubspec assets).
const mapDefinitionAsset = 'assets/map/map-definition.json';

class MapDefinition {
  final Map<String, dynamic> json;
  MapDefinition._(this.json);

  int get v => json['v'] as int;

  /// The additive revision inside schema `v` (M3 sent 1; an older definition has none: 0).
  int get schemaMinor => (json['schemaMinor'] as num?)?.toInt() ?? 0;

  /// The feature strings the server advertises (`basemap.topo`, `basemap.satellite`, `layer.estimated`, `layer.redundancy`,
  /// `layer.snrlinks`). An older definition has none: nothing new is offered from it. A client checks the string before it
  /// relies on a feature (contract "Map Definition M3").
  Set<String> get capabilities => {
    for (final c in (json['capabilities'] as List? ?? const [])) if (c is String) c,
  };
  bool hasCapability(String c) => capabilities.contains(c);

  /// FNV-1a hash of the body (cache key, ETag).
  String get version => json['version'] as String;
  Map<String, dynamic> get scope => json['scope'] as Map<String, dynamic>;
  String get scopeSlug => scope['slug'] as String? ?? 'hub';
  List<Map<String, dynamic>> get basemaps => (json['basemaps'] as List).cast<Map<String, dynamic>>();
  List<Map<String, dynamic>> get layers => (json['layers'] as List).cast<Map<String, dynamic>>();
  List<Map<String, dynamic>> get palettes => (json['palettes'] as List).cast<Map<String, dynamic>>();
  Map<String, dynamic> get coverage => json['coverage'] as Map<String, dynamic>;
  Map<String, dynamic>? basemap(String id) => basemaps.where((b) => b['id'] == id).firstOrNull;
  Map<String, dynamic>? layer(String id) => layers.where((l) => l['id'] == id).firstOrNull;

  static MapDefinition? _bundled;

  /// The bundled copy (the M1 fixture, generated into map_definition_bundled.g.dart), parsed once. Always available, with no
  /// I/O, so the first frame and every test render from the definition.
  static MapDefinition get bundled => _bundled ??= MapDefinition.parse(kBundledMapDefinitionJson);

  // ------------------------------------------------------------------------------------------------ typed reading (M2)
  // Everything a map draws comes from these readers: no colour, name, order or default is copied into the app.

  /// The Layers panel groups, in panel order.
  List<MapGroupDef> get groups => [
    for (final g in (json['groups'] as List? ?? const []).cast<Map<String, dynamic>>()) MapGroupDef(g['id'] as String, american(g['name'] as String?) ?? g['id'] as String),
  ];

  /// Every layer, in drawing order (bottom to top).
  List<MapLayerDef> get layerDefs => _layerDefs ??= [for (final l in layers) MapLayerDef.fromJson(l)];
  List<MapLayerDef>? _layerDefs;
  MapLayerDef? layerDef(String id) => layerDefs.where((l) => l.id == id).firstOrNull;

  /// The Layers sheet sections (schemaMinor 10, capability `layers.sections`); empty on an older definition (the app groups
  /// the rows itself then).
  List<LayerSectionDef> get layerSections => _sections ??= [
    if (hasCapability('layers.sections'))
      for (final e in (json['sections'] as List? ?? const [])) if (e is Map) LayerSectionDef.fromJson(e.cast<String, dynamic>()),
  ];
  List<LayerSectionDef>? _sections;

  /// The legend block (schemaMinor 10); the built-in words on an older definition.
  LegendDef get legendDef => _legend ??= json['legend'] is Map ? LegendDef.fromJson((json['legend'] as Map).cast<String, dynamic>()) : LegendDef.builtIn;
  LegendDef? _legend;

  /// The palettes the reader can pick (Standard, Colour-blind safe), in the definition's order.
  List<PaletteDef> get paletteDefs => [
    for (final p in palettes) PaletteDef(p['id'] as String, american(p['name'] as String?) ?? p['id'] as String, american(p['blurb'] as String?) ?? ''),
  ];
  String get defaultPalette => json['defaultPalette'] as String? ?? palettes.first['id'] as String;
  String get defaultBasemap => json['defaultBasemap'] as String? ?? basemaps.first['id'] as String;

  Map<String, dynamic> _palette(String id) => palettes.where((p) => p['id'] == id).firstOrNull ?? palettes.first;

  /// The signal colours of palette [paletteId] on the light or dark theme (contract `palettes[].themes[theme]`). An unknown
  /// palette falls back to the first one (the website's `signalColours`).
  SignalColoursDef signal(String paletteId, {required bool dark}) {
    final t = ((_palette(paletteId)['themes'] as Map)[dark ? 'dark' : 'light'] as Map).cast<String, dynamic>();
    final link = (t['link'] as Map).cast<String, dynamic>();
    final dash = link['dash'];
    return SignalColoursDef(
      bands: [for (final h in (t['bands'] as List)) parseHexColour(h as String)],
      noReplyOutline: parseHexColour(t['noReplyOutline'] as String),
      noReplyPoint: parseHexColour(t['noReplyPoint'] as String),
      link: LinkStyleDef(
        color: parseHexColour(link['color'] as String),
        casing: parseHexColour(link['casing'] as String),
        casingOpacity: (link['casingOpacity'] as num?)?.toDouble() ?? 1,
        width: (link['width'] as num?)?.toDouble() ?? 2,
        dash: dash is List ? [for (final d in dash) (d as num).toDouble()] : null,
      ),
    );
  }

  /// The predicted multipliers of the tile's `o` (`palettes[].predicted[theme]`).
  ({double fill, double hatch, double none}) predicted(String paletteId, {required bool dark}) {
    final m = (((_palette(paletteId)['predicted'] as Map)[dark ? 'dark' : 'light']) as Map).cast<String, dynamic>();
    return (fill: (m['fill'] as num).toDouble(), hatch: (m['hatch'] as num).toDouble(), none: (m['none'] as num).toDouble());
  }

  /// Absolute opacities, radii and hatch sizes (`drawing`).
  Map<String, dynamic> get drawing => (json['drawing'] as Map? ?? const {}).cast<String, dynamic>();
  double drawingValue(String key, double fallback) => (drawing[key] as num?)?.toDouble() ?? fallback;
  double heardValue(String key, double fallback) => ((drawing['heard'] as Map?)?[key] as num?)?.toDouble() ?? fallback;
  double hatchValue(String key, double fallback) => ((drawing['hatch'] as Map?)?[key] as num?)?.toDouble() ?? fallback;

  /// Band labels by band number (0 No reply .. 5 Excellent, 6 Heard, no direct signal).
  Map<int, String> get bandLabels => {
    for (final b in (json['bands'] as List? ?? const []).cast<Map<String, dynamic>>()) b['band'] as int: american(b['label'] as String)!,
  };

  /// `symbols.<name>` as a map (repeater, observer, phone, cluster, drivePing, link, border, selection).
  Map<String, dynamic> symbol(String name) => ((json['symbols'] as Map?)?[name] as Map? ?? const {}).cast<String, dynamic>();

  /// `symbols.<name>.colours.<theme>.<key>` as an ARGB int, or [fallback].
  int symbolColour(String name, String key, {required bool dark, int fallback = 0xFF808080}) {
    final c = symbol(name)['colours'];
    final t = c is Map ? c[dark ? 'dark' : 'light'] : null;
    final v = t is Map ? t[key] : (c is Map ? c[dark ? 'dark' : 'light'] : null);
    return v is String ? parseHexColour(v) : fallback;
  }

  /// `filters.time` / `filters.source`.
  MapFilterDef filter(String id) => MapFilterDef.fromJson(((json['filters'] as Map?)?[id] as Map? ?? const {}).cast<String, dynamic>());

  /// `labels`, `limits`.
  Map<String, dynamic> get labels => (json['labels'] as Map? ?? const {}).cast<String, dynamic>();
  int limit(String key, int fallback) => ((json['limits'] as Map?)?[key] as num?)?.toInt() ?? fallback;

  /// Throws [FormatException] for anything the contract calls unusable: not JSON, `v` missing or higher than
  /// [supportedMapDefinitionV], no `version`, empty `layers` / `palettes` / `basemaps`, no `coverage` object, or a layer /
  /// palette / basemap without an id.
  factory MapDefinition.parse(String body) {
    final Object? j;
    try {
      j = jsonDecode(body);
    } catch (_) {
      throw const FormatException('map definition: not JSON');
    }
    if (j is! Map<String, dynamic>) throw const FormatException('map definition: not an object');
    final v = j['v'];
    if (v is! int || v < 1) throw const FormatException('map definition: no schema version');
    if (v > supportedMapDefinitionV) throw FormatException('map definition: schema v$v is newer than this app ($supportedMapDefinitionV)');
    if (j['version'] is! String || (j['version'] as String).isEmpty) throw const FormatException('map definition: no version');
    if (j['scope'] is! Map) throw const FormatException('map definition: no scope');
    for (final k in ['layers', 'palettes', 'basemaps']) {
      final list = j[k];
      if (list is! List || list.isEmpty) throw FormatException('map definition: no $k');
      for (final e in list) {
        if (e is! Map || e['id'] is! String) throw FormatException('map definition: a $k entry without an id');
      }
    }
    if (j['coverage'] is! Map) throw const FormatException('map definition: no coverage');
    return MapDefinition._(j);
  }
}

/// Where a definition came from.
enum MapDefinitionOrigin { bundled, saved, server }

class MapDefinitionCopy {
  final MapDefinition definition;
  final MapDefinitionOrigin origin;

  /// When the server last confirmed it (200 or 304); null for the bundled copy.
  final DateTime? confirmedAt;
  final String? etag;
  const MapDefinitionCopy(this.definition, this.origin, {this.confirmedAt, this.etag});
}

/// The bundled copy + last good copy per scope + refresh-when-stale.
class MapDefinitionStore {
  final Directory root;
  final Uri origin;
  final http.Client _client;

  /// Reads the bundled copy (rootBundle in the app, a file in tests).
  final Future<String> Function() loadBundled;
  final Duration maxAge;
  DateTime Function() clock;
  MapDefinitionStore({
    required this.root,
    required this.origin,
    http.Client? client,
    required this.loadBundled,
    this.maxAge = const Duration(hours: 1),
    DateTime Function()? clock,
  }) : _client = client ?? http.Client(),
       clock = clock ?? DateTime.now;

  /// The app's store (set at launch by app/map_definition_wiring.dart); null in tests and before launch finishes.
  static MapDefinitionStore? instance;

  final Map<String, MapDefinitionCopy> _mem = {};
  MapDefinitionCopy? _bundled;
  final Map<String, Future<MapDefinitionCopy>> _inflight = {};
  final _changes = StreamController<String>.broadcast();

  /// The scope key ('' = the server's own scope, the hub on meshsonar.com) whose copy changed.
  Stream<String> get changes => _changes.stream;

  static String _key(String? scope) => (scope ?? '').trim().toLowerCase();
  File _file(String key) => File(p.join(root.path, 'map_definition_${key.isEmpty ? '_host' : key}.json'));

  Uri urlFor(String? scope) {
    var base = origin.path;
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    final k = _key(scope);
    return origin.replace(
      path: '$base/api/map/definition',
      queryParameters: {if (k.isNotEmpty) 'scope': k, if (requestedMapDefinitionV > 1) 'v': '$requestedMapDefinitionV'},
      fragment: null,
    );
  }

  Future<MapDefinitionCopy> _bundledCopy() async =>
      _bundled ??= MapDefinitionCopy(MapDefinition.parse(await loadBundled()), MapDefinitionOrigin.bundled);

  /// The best copy for [scope] without the network: the last good saved one, else the bundled one. Never throws for a
  /// damaged saved file (it is ignored); throws only if the bundled copy itself is broken (a build error a test catches).
  Future<MapDefinitionCopy> current([String? scope]) async {
    final k = _key(scope);
    final m = _mem[k];
    if (m != null) return m;
    try {
      final j = jsonDecode(await _file(k).readAsString()) as Map<String, dynamic>;
      final copy = MapDefinitionCopy(
        MapDefinition.parse(j['body'] as String),
        MapDefinitionOrigin.saved,
        confirmedAt: DateTime.tryParse(j['confirmed_at'] as String? ?? ''),
        etag: j['etag'] as String?,
      );
      return _mem[k] = copy;
    } catch (_) {
      return _bundledCopy();
    }
  }

  /// True when [scope]'s copy is the bundled one or was confirmed longer than [maxAge] ago.
  Future<bool> isStale([String? scope]) async {
    final c = await current(scope);
    final at = c.confirmedAt;
    return at == null || clock().difference(at) >= maxAge || clock().isBefore(at);
  }

  /// Refreshes [scope] when stale (or [force]); returns the copy in use afterwards. Never throws: a 404 (not deployed), a
  /// server error, no network, or a body that does not parse all keep the copy the app has.
  Future<MapDefinitionCopy> refreshIfStale([String? scope, bool force = false]) {
    final k = _key(scope);
    return _inflight[k] ??= _refresh(k, force).whenComplete(() {
      _inflight.remove(k); // a block: returning the removed Future would make whenComplete wait for itself
    });
  }

  Future<MapDefinitionCopy> _refresh(String k, bool force) async {
    final have = await current(k);
    if (!force && !await isStale(k)) return have;
    try {
      final etag = have.origin == MapDefinitionOrigin.bundled ? null : have.etag;
      final r = await _client
          .get(urlFor(k), headers: {'accept': 'application/json', 'if-none-match': ?etag})
          .timeout(const Duration(seconds: 15));
      final now = clock().toUtc();
      if (r.statusCode == 304 && etag != null) {
        final copy = MapDefinitionCopy(have.definition, MapDefinitionOrigin.saved, confirmedAt: now, etag: etag);
        await _save(k, jsonEncode(have.definition.json), etag, now);
        return _mem[k] = copy;
      }
      if (r.statusCode != 200) return have;
      final body = utf8.decode(r.bodyBytes);
      final MapDefinition d;
      try {
        d = MapDefinition.parse(body);
      } on FormatException {
        return have; // never replace a good copy with one that failed to parse
      }
      final newEtag = r.headers['etag'];
      await _save(k, body, newEtag, now);
      final copy = MapDefinitionCopy(d, MapDefinitionOrigin.server, confirmedAt: now, etag: newEtag);
      _mem[k] = copy;
      if (have.definition.version != d.version && !_changes.isClosed) _changes.add(k);
      return copy;
    } catch (_) {
      return have;
    }
  }

  Future<void> _save(String k, String body, String? etag, DateTime at) async {
    try {
      await root.create(recursive: true);
      final f = _file(k);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode({'body': body, 'etag': etag, 'confirmed_at': at.toIso8601String()}), flush: true);
      await tmp.rename(f.path);
    } catch (_) {
      // a copy we cannot save only costs a download next launch
    }
  }

  void dispose() => _changes.close();
}

// ------------------------------------------------------------------------------------------------------------------ typed parts

/// The definition is written in British English; the app shows American spelling. Only for text a person reads, never ids.
String? american(String? s) => s
    ?.replaceAll('olour', 'olor')
    .replaceAllMapped(RegExp(r'\b([Gg])rey\b'), (m) => '${m[1]}ray')
    .replaceAll('eighbour', 'eighbor')
    .replaceAll('centre', 'center')
    .replaceAll('metres', 'meters')
    .replaceAll('Color nodes by', 'Color repeaters by');

/// `#RRGGBB` (or `#RRGGBBAA`) as an ARGB int. Throws [FormatException] for anything else.
int parseHexColour(String hex) {
  final h = hex.startsWith('#') ? hex.substring(1) : hex;
  if (h.length == 6) return 0xFF000000 | int.parse(h, radix: 16);
  if (h.length == 8) {
    final v = int.parse(h, radix: 16);
    return ((v & 0xFF) << 24) | (v >> 8);
  }
  throw FormatException('not a colour: $hex');
}

class MapGroupDef {
  final String id, name;
  const MapGroupDef(this.id, this.name);
}

class PaletteDef {
  final String id, name, blurb;
  const PaletteDef(this.id, this.name, this.blurb);
}

class LinkStyleDef {
  final int color, casing;
  final double casingOpacity, width;
  final List<double>? dash;
  const LinkStyleDef({required this.color, required this.casing, required this.casingOpacity, required this.width, this.dash});
}

/// One palette in one theme: `bands[0..6]` (0 = No reply fill, 1-5 Edge..Excellent, 6 = heard, no SNR) as ARGB ints.
class SignalColoursDef {
  final List<int> bands;
  final int noReplyOutline, noReplyPoint;
  final LinkStyleDef link;
  const SignalColoursDef({required this.bands, required this.noReplyOutline, required this.noReplyPoint, required this.link});
}

/// One legend entry of a layer (`layers[].legend[]`): kind band / bands / hatch / outline / faint / step (Redundancy, M3) / symbol.
class LegendEntryDef {
  final String kind;
  final int? band, from, to, step;
  final String? label, note, symbol, state;

  /// The longer explanation behind a short label (schemaMinor 10, capability `legend.detail`); null on an older definition.
  final String? detail;
  const LegendEntryDef({required this.kind, this.band, this.from, this.to, this.step, this.label, this.note, this.symbol, this.state, this.detail});
  factory LegendEntryDef.fromJson(Map<String, dynamic> j) => LegendEntryDef(
    kind: j['kind'] as String? ?? 'symbol',
    band: (j['band'] as num?)?.toInt(),
    from: (j['from'] as num?)?.toInt(),
    to: (j['to'] as num?)?.toInt(),
    step: (j['step'] as num?)?.toInt(),
    label: american(j['label'] as String?),
    note: american(j['note'] as String?),
    symbol: j['symbol'] as String?,
    state: j['state'] as String?,
    detail: american(j['detail'] as String?),
  );
}

/// One layer (`layers[]`).
class MapLayerDef {
  final String id, name, group, style, tap;
  final bool defaultOn, hidesWithTime, panelOnly;
  final double minZoom, maxZoom;
  final String? hint;
  final List<LegendEntryDef> legend;

  /// The Layers sheet section the layer is listed in (schemaMinor 10, `layers.sections`); null on an older definition.
  final String? section;
  const MapLayerDef({
    required this.id,
    required this.name,
    required this.group,
    required this.style,
    required this.tap,
    required this.defaultOn,
    this.hidesWithTime = false,
    this.panelOnly = false,
    this.minZoom = 0,
    this.maxZoom = 22,
    this.hint,
    this.legend = const [],
    this.section,
  });
  factory MapLayerDef.fromJson(Map<String, dynamic> j) => MapLayerDef(
    id: j['id'] as String,
    name: american(j['name'] as String?) ?? j['id'] as String,
    group: j['group'] as String? ?? '',
    style: j['style'] as String? ?? '',
    tap: j['tap'] as String? ?? 'none',
    defaultOn: j['defaultOn'] == true,
    hidesWithTime: j['hidesWithTime'] == true,
    panelOnly: j['panelOnly'] == true,
    minZoom: (j['minZoom'] as num?)?.toDouble() ?? 0,
    maxZoom: (j['maxZoom'] as num?)?.toDouble() ?? 22,
    hint: american(j['hint'] as String?),
    legend: [for (final e in (j['legend'] as List? ?? const [])) if (e is Map) LegendEntryDef.fromJson(e.cast<String, dynamic>())],
    section: j['section'] as String?,
  );
}

/// One section of the Layers sheet (schemaMinor 10, capability `layers.sections`).
class LayerSectionDef {
  final String id, name, kind;
  final String? hint;

  /// The layers listed in it, top row first.
  final List<String> layers;

  /// Layers listed under "Advanced" in it.
  final List<String> advanced;
  final bool collapsed;

  /// Rows the app adds itself (people: "friends").
  final List<String> clientRows;
  const LayerSectionDef({required this.id, required this.name, required this.kind, this.hint, this.layers = const [], this.advanced = const [], this.collapsed = false, this.clientRows = const []});

  static List<String> _strs(Object? v) => [if (v is List) for (final e in v) if (e is String) e];
  factory LayerSectionDef.fromJson(Map<String, dynamic> j) => LayerSectionDef(
    id: j['id'] as String? ?? '',
    name: american(j['name'] as String?) ?? j['id'] as String? ?? '',
    kind: j['kind'] as String? ?? 'layers',
    hint: american(j['hint'] as String?),
    layers: _strs(j['layers']),
    advanced: _strs(j['advanced']),
    collapsed: j['collapsed'] == true,
    clientRows: _strs(j['clientRows']),
  );
}

/// One extra legend entry that is not a layer (schemaMinor 10, `legend.extras`): your position, a cluster bubble, ...
class LegendExtraDef {
  final String id, section, symbol, label;
  final String? detail;

  /// Which maps show it: `all`, `drive` or `live`.
  final String on;
  const LegendExtraDef({required this.id, required this.section, required this.symbol, required this.label, this.detail, this.on = 'all'});
  factory LegendExtraDef.fromJson(Map<String, dynamic> j) => LegendExtraDef(
    id: j['id'] as String? ?? '',
    section: j['section'] as String? ?? 'repeaters',
    symbol: j['symbol'] as String? ?? '',
    label: american(j['label'] as String?) ?? '',
    detail: american(j['detail'] as String?),
    on: j['on'] as String? ?? 'all',
  );
}

/// A Live route line style in the legend (`legend.live.lineStyles.styles[]`).
class LegendLineStyleDef {
  final String id, line, label;
  final String? detail;
  const LegendLineStyleDef({required this.id, required this.line, required this.label, this.detail});
}

/// The top-level `legend` block (schemaMinor 10). [LegendDef.builtIn] is what the app shows with an older definition: the same
/// words, so the panel reads the same on today's server.
class LegendDef {
  /// Sections in panel order: coverage first.
  final List<String> order;
  final String rampLabel, noReplyLabel;
  final List<LegendExtraDef> extras;
  final String liveTitle, packetTypesTitle, lineStylesTitle;
  final List<LegendLineStyleDef> lineStyles;
  const LegendDef({
    required this.order,
    required this.rampLabel,
    required this.noReplyLabel,
    required this.extras,
    required this.liveTitle,
    required this.packetTypesTitle,
    required this.lineStylesTitle,
    required this.lineStyles,
  });

  static const LegendDef builtIn = LegendDef(
    order: ['coverage', 'drive', 'repeaters', 'people', 'appearance'],
    rampLabel: 'Weak to strong',
    noReplyLabel: 'No reply',
    extras: [
      LegendExtraDef(id: 'position', section: 'drive', symbol: 'position', label: 'Your position', detail: 'Where your phone is now. The arrow points the way you are heading.', on: 'drive'),
      LegendExtraDef(id: 'heardTick', section: 'drive', symbol: 'heardtick', label: 'Heard this drive', detail: 'A tick on a repeater that answered at least one of your pings on this drive.', on: 'drive'),
      LegendExtraDef(id: 'cluster', section: 'repeaters', symbol: 'cluster', label: 'Several repeaters', detail: 'The number is how many repeaters are close together here. Zoom in to see each one.'),
      LegendExtraDef(id: 'selected', section: 'repeaters', symbol: 'selected', label: 'Selected', detail: 'The ring marks the one you tapped.'),
      LegendExtraDef(id: 'room', section: 'repeaters', symbol: 'room', label: 'Room server', detail: 'A rounded square is a room server: a radio that keeps a shared message board.'),
      LegendExtraDef(id: 'friend', section: 'people', symbol: 'friend', label: 'Friend', detail: 'A friend who shares their position with you in a MeshTrack group.', on: 'drive'),
      LegendExtraDef(id: 'meet', section: 'people', symbol: 'meet', label: 'Meet point', detail: 'The meeting place your MeshTrack group set.', on: 'drive'),
    ],
    liveTitle: 'Live packets',
    packetTypesTitle: 'Packet colors',
    lineStylesTitle: 'Route lines',
    lineStyles: [
      LegendLineStyleDef(id: 'known', line: 'solid', label: 'Known hop', detail: 'The repeater that passed the packet on is known for sure.'),
      LegendLineStyleDef(id: 'likely', line: 'dashed', label: 'Likely hop', detail: 'The best match for a hop that several repeaters could be.'),
      LegendLineStyleDef(id: 'unplaced', line: 'dotted', label: 'Hop nobody can place', detail: 'A hop that matches no repeater with a known position. Drawn faint.'),
    ],
  );

  static List<String> _strs(Object? v) => [if (v is List) for (final e in v) if (e is String) e];

  /// Reads `legend`; anything missing keeps the built-in value.
  factory LegendDef.fromJson(Map<String, dynamic> j) {
    const b = LegendDef.builtIn;
    final ramp = j['ramp'] is Map ? (j['ramp'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
    final live = j['live'] is Map ? (j['live'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
    final pt = live['packetTypes'] is Map ? (live['packetTypes'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
    final ls = live['lineStyles'] is Map ? (live['lineStyles'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
    final order = _strs(j['order']);
    final extras = [for (final e in (j['extras'] as List? ?? const [])) if (e is Map) LegendExtraDef.fromJson(e.cast<String, dynamic>())];
    final styles = [
      for (final e in (ls['styles'] as List? ?? const []))
        if (e is Map && e['id'] is String && e['label'] is String)
          LegendLineStyleDef(id: e['id'] as String, line: e['line'] as String? ?? 'solid', label: american(e['label'] as String)!, detail: american(e['detail'] as String?)),
    ];
    return LegendDef(
      order: order.isEmpty ? b.order : order,
      rampLabel: american(ramp['label'] as String?) ?? b.rampLabel,
      noReplyLabel: ramp['noReply'] as String? ?? b.noReplyLabel,
      extras: j.containsKey('extras') ? extras : b.extras,
      liveTitle: american(live['title'] as String?) ?? b.liveTitle,
      packetTypesTitle: american(pt['title'] as String?) ?? b.packetTypesTitle,
      lineStylesTitle: american(ls['title'] as String?) ?? b.lineStylesTitle,
      lineStyles: styles.isEmpty ? b.lineStyles : styles,
    );
  }
}

/// The section of a layer when the definition does not say (an older definition): the schemaMinor 10 grouping.
String layerSectionOf(MapLayerDef l) =>
    l.section ??
    switch (l.id) {
      'measured' || 'predicted' || 'heard' || 'redundancy' || 'footprint' => 'coverage',
      'drive' || 'track' || 'zones' || 'pick' || 'plan' => 'drive',
      'observers' || 'phones' => 'people',
      'borders' || 'candidates' => 'appearance',
      _ => 'repeaters',
    };

class MapFilterOptionDef {
  final String id, label;
  final int ms;
  const MapFilterOptionDef(this.id, this.label, this.ms);
}

/// `filters.time` / `filters.source`.
class MapFilterDef {
  final String key, defaultId;
  final bool available;
  final String? note;
  final List<MapFilterOptionDef> options;
  const MapFilterDef({required this.key, required this.defaultId, required this.available, this.note, this.options = const []});
  factory MapFilterDef.fromJson(Map<String, dynamic> j) => MapFilterDef(
    key: j['key'] as String? ?? '',
    defaultId: j['default'] as String? ?? 'all',
    available: j['available'] != false,
    note: american(j['note'] as String?),
    options: [
      for (final o in (j['options'] as List? ?? const []).cast<Map<String, dynamic>>())
        MapFilterOptionDef(o['id'] as String, american(o['label'] as String?) ?? o['id'] as String, (o['ms'] as num?)?.toInt() ?? 0),
    ],
  );
}
