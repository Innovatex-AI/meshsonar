// The map's own remembered choices, kept apart from the big Settings object so a map change never touches the upload/engine
// settings code. Pure Dart: the file is read and written through the two callbacks the platform hands in
// (lib/platform/map_prefs_store.dart); tests use none and get plain in-memory preferences.
//
//   headingUp       the map turns so the direction of travel is up (default off: north-up).
//   (auto_resume_sec, the old "re-centre by itself" timer, was removed Nov 10 2026: a moved map stays put until Recenter.
//   An old file's key is ignored and dropped on the next save.)
//   zoomBySpeed     zoom out gently at highway speed (default off: the zoom stays where the person put it).
//   basemapCachePurged  the basemap render version whose old disk renders were deleted (once per version).
//   healthOverlay   the small "Map and GPS health" readout on the map (Settings > Diagnostics).
//   layers          per map page (`drive`, `plan`, `detail`; [kMapLayerPages]): which layers are on or off, the Pings colour mode, and the network
//                   coverage options (colour by, detail, window, source). See [LayerPrefs]. Drive plan 7.2 (fix F11).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show ChangeNotifier, immutable, mapEquals;

/// How big the person wants things on every map (Andy, Nov 22 2026, app-next-pass item 7: "a way to make each bigger or smaller,
/// nothing too elaborate"). One choice for Label size (names) and one for Icon size (node badges, observer and phone markers).
enum MapSizeChoice {
  small('small', 'Small', 0.85),
  normal('normal', 'Normal', 1.0),
  large('large', 'Large', 1.25),
  extraLarge('xl', 'Extra large', 1.5);

  final String id, label;

  /// The one-letter label on the segmented control (S / M / L / XL; the website's Style tab says the same).
  String get short => switch (this) {
    small => 'S',
    normal => 'M',
    large => 'L',
    extraLarge => 'XL',
  };

  /// What sizes are multiplied by.
  final double scale;
  const MapSizeChoice(this.id, this.label, this.scale);

  static MapSizeChoice parse(Object? id) => values.firstWhere((c) => c.id == id, orElse: () => normal);
}

/// The page-config ids [MapPrefs.layerPrefs] is kept under.
const String kDriveLayerPage = 'drive';

/// The Plan tab's full-screen map (release 0.38, Master Planner): its own remembered layers, apart from the Drive map's.
const String kPlanLayerPage = 'plan';

/// Every small map on a detail page (a repeater, a drive, a cell; ui/map/map_preview.dart). A layer with no choice here
/// follows the Drive map's choice (see [MapPrefs.previewLayerOn]).
const String kDetailLayerPage = 'detail';

/// The pages a [LayerPrefs] can be kept under, in the order the file writes them.
const List<String> kMapLayerPages = [kDriveLayerPage, kPlanLayerPage, kDetailLayerPage];

/// What one map page remembers about its layers (Drive plan 7.2): only choices the person made. A layer with no entry in
/// [toggles] takes the registry default, so a layer added later arrives with its own default instead of "off".
///
/// NOT remembered, by design: the filter drawer, the timeline position (always Live on launch) and the selection.
@immutable
class LayerPrefs {
  /// Layer id to on/off, for layers the person has switched.
  final Map<String, bool> toggles;

  /// Layer id to mode (`pings`: `snr` | `result`).
  final Map<String, String> modes;

  /// Network coverage options, as the enum names / wire words; null = default (Best SNR, Auto detail, All, All).
  final String? colorBy;

  /// Pinned H3 resolution 7..11, null = Auto.
  final int? res;
  final String? since;
  final String? source;
  const LayerPrefs({this.toggles = const {}, this.modes = const {}, this.colorBy, this.res, this.since, this.source});

  static const LayerPrefs empty = LayerPrefs();

  bool get isEmpty => toggles.isEmpty && modes.isEmpty && colorBy == null && res == null && since == null && source == null;

  LayerPrefs copyWith({
    Map<String, bool>? toggles,
    Map<String, String>? modes,
    String? colorBy,
    bool clearColorBy = false,
    int? res,
    bool clearRes = false,
    String? since,
    bool clearSince = false,
    String? source,
    bool clearSource = false,
  }) => LayerPrefs(
    toggles: toggles ?? this.toggles,
    modes: modes ?? this.modes,
    colorBy: clearColorBy ? null : (colorBy ?? this.colorBy),
    res: clearRes ? null : (res ?? this.res),
    since: clearSince ? null : (since ?? this.since),
    source: clearSource ? null : (source ?? this.source),
  );

  Map<String, Object?> toJson() => {
    if (toggles.isNotEmpty) 'on': {for (final e in (toggles.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))) e.key: e.value},
    if (modes.isNotEmpty) 'mode': {for (final e in (modes.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))) e.key: e.value},
    if (colorBy != null) 'color_by': colorBy,
    if (res != null) 'res': res,
    if (since != null) 'since': since,
    if (source != null) 'source': source,
  };

  /// Tolerant: anything of the wrong shape is ignored (a damaged or future file leaves the defaults).
  static LayerPrefs fromJson(Object? j) {
    if (j is! Map) return empty;
    Map<String, T> typed<T>(Object? m) => m is Map ? {for (final e in m.entries) if (e.key is String && e.value is T) e.key as String: e.value as T} : <String, T>{};
    final r = j['res'];
    return LayerPrefs(
      toggles: typed<bool>(j['on']),
      modes: typed<String>(j['mode']),
      colorBy: j['color_by'] is String ? j['color_by'] as String : null,
      res: r is int && r >= 7 && r <= 11 ? r : null,
      since: j['since'] is String ? j['since'] as String : null,
      source: j['source'] is String ? j['source'] as String : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LayerPrefs &&
      mapEquals(other.toggles, toggles) &&
      mapEquals(other.modes, modes) &&
      other.colorBy == colorBy &&
      other.res == res &&
      other.since == since &&
      other.source == source;
  @override
  int get hashCode => Object.hash(Object.hashAllUnordered(toggles.entries.map((e) => '${e.key}=${e.value}')), Object.hashAllUnordered(modes.entries.map((e) => '${e.key}=${e.value}')), colorBy, res, since, source);
}

/// The person's Map look, as ids of the Map Definition (`symbols.set.sets`, `labels.spec.look`). An id this app version does not know
/// is kept as it is and drawn as the default (a newer server may add a set).
@immutable
class MapLookChoice {
  /// `beacon` | `chart` | `pulse`.
  final String iconSet;

  /// What a name says: `both` (hash + name) | `name` | `hash`.
  final String labelShow;

  /// `pill` | `outline` | `caps`.
  final String labelStyle;

  /// `plex-sans` | `plex-mono` | `noto` ("Standard": the system font in the app).
  final String labelFont;

  /// `white` | `grey` | `warm` | `status`.
  final String labelInk;
  const MapLookChoice({this.iconSet = 'beacon', this.labelShow = 'both', this.labelStyle = 'pill', this.labelFont = 'plex-sans', this.labelInk = 'white'});

  static const MapLookChoice standard = MapLookChoice();

  MapLookChoice copyWith({String? iconSet, String? labelShow, String? labelStyle, String? labelFont, String? labelInk}) => MapLookChoice(
    iconSet: iconSet ?? this.iconSet,
    labelShow: labelShow ?? this.labelShow,
    labelStyle: labelStyle ?? this.labelStyle,
    labelFont: labelFont ?? this.labelFont,
    labelInk: labelInk ?? this.labelInk,
  );

  Map<String, Object?> toJson() => {'set': iconSet, 'show': labelShow, 'style': labelStyle, 'font': labelFont, 'ink': labelInk};

  /// Tolerant: a missing or damaged entry falls back field by field (the same keys as the website's `ms.map.look`).
  static MapLookChoice fromJson(Object? j) {
    if (j is! Map) return standard;
    String s(String k, String d) => j[k] is String && (j[k] as String).isNotEmpty ? j[k] as String : d;
    return MapLookChoice(
      iconSet: s('set', standard.iconSet),
      labelShow: s('show', standard.labelShow),
      labelStyle: s('style', standard.labelStyle),
      labelFont: s('font', standard.labelFont),
      labelInk: s('ink', standard.labelInk),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MapLookChoice &&
      other.iconSet == iconSet &&
      other.labelShow == labelShow &&
      other.labelStyle == labelStyle &&
      other.labelFont == labelFont &&
      other.labelInk == labelInk;
  @override
  int get hashCode => Object.hash(iconSet, labelShow, labelStyle, labelFont, labelInk);
}

class MapPrefs extends ChangeNotifier {
  MapPrefs({this.read, this.write});

  /// The shared instance the app uses; opened by the platform at start (see openSharedMapPrefs).
  static final MapPrefs shared = MapPrefs();

  Future<String?> Function()? read;
  Future<void> Function(String json)? write;

  bool _headingUp = false;
  bool _zoomBySpeed = false;
  bool _healthOverlay = false;
  MapSizeChoice _labelSize = MapSizeChoice.normal, _iconSize = MapSizeChoice.normal;
  String? _colourBy;
  MapLookChoice _look = MapLookChoice.standard;
  int _basemapCachePurged = 0;
  final Map<String, LayerPrefs> _layers = {};
  final Set<String> _tipsSeen = {};
  bool _loaded = false;
  Future<void>? _loading;

  bool get headingUp => _headingUp;
  bool get zoomBySpeed => _zoomBySpeed;
  bool get healthOverlay => _healthOverlay;

  /// Label size and Icon size, Small / Normal / Large, on every map; saved on the device (default Normal).
  MapSizeChoice get labelSize => _labelSize;
  MapSizeChoice get iconSize => _iconSize;
  set labelSize(MapSizeChoice v) => _set(() => _labelSize = v, _labelSize != v);
  set iconSize(MapSizeChoice v) => _set(() => _iconSize = v, _iconSize != v);
  double get labelScale => _labelSize.scale;

  /// "Colour nodes by" (Map Definition `variables.colourBy`: `none`, `status`, `hash`, `role`); null = the definition's default.
  String? get colourBy => _colourBy;
  set colourBy(String? v) => _set(() => _colourBy = v, _colourBy != v);
  double get iconScale => _iconSize.scale;

  /// The Map look (Andy, Dec 11 2026; the website's Style tab): icon set, what a name says, its style, font and colour. One choice for
  /// every map, saved on the device; never on an account.
  MapLookChoice get look => _look;
  set look(MapLookChoice v) => _set(() => _look = v, _look != v);

  /// Picks an icon set. Like the website, a new set brings its own name style and font (`symbols.set.sets[].label`).
  void pickIconSet(String id, {required String labelStyle, required String labelFont}) =>
      look = _look.copyWith(iconSet: id, labelStyle: labelStyle, labelFont: labelFont);

  /// Back to the defaults (Beacon, name + hash, pill, Plex Sans, white; sizes Normal).
  void resetLook() => _set(() {
    _look = MapLookChoice.standard;
    _labelSize = MapSizeChoice.normal;
    _iconSize = MapSizeChoice.normal;
  }, _look != MapLookChoice.standard || _labelSize != MapSizeChoice.normal || _iconSize != MapSizeChoice.normal);

  /// The basemap render version whose old disk renders were already deleted (ui/map/basemap_cache.dart); 0 = never.
  int get basemapCachePurged => _basemapCachePurged;
  set basemapCachePurged(int v) => _set(() => _basemapCachePurged = v, _basemapCachePurged != v);
  bool get loaded => _loaded;

  /// The one-time map tips already shown on this device (build 77, Round 1 N8: `cell`, `repeater`, `longpress`).
  bool tipSeen(String id) => _tipsSeen.contains(id);
  void markTipSeen(String id) => _set(() => _tipsSeen.add(id), !_tipsSeen.contains(id));

  /// The remembered layer choices of map page [pageId] (read synchronously: the file is loaded before the first frame, see
  /// openSharedMapPrefs in main). [LayerPrefs.empty] when nothing was chosen.
  LayerPrefs layerPrefs(String pageId) => _layers[pageId] ?? LayerPrefs.empty;

  /// Whether a map on [pageId] should draw layer [layerId], given [fallback] (what the page itself asks for): the page's own
  /// choice wins, then (for every page but the Drive map) the Drive map's choice, then [fallback]. So a person who switched
  /// Predicted coverage off on the Drive map does not see it again on every preview, and a page can still keep its own choice.
  bool previewLayerOn(String pageId, String layerId, {required bool fallback}) {
    final own = layerPrefs(pageId).toggles[layerId];
    if (own != null) return own;
    if (pageId != kDriveLayerPage) {
      final drive = layerPrefs(kDriveLayerPage).toggles[layerId];
      if (drive != null) return drive;
    }
    return fallback;
  }

  /// Remembers [p] for [pageId]; an empty one forgets the page ("Reset layers").
  void setLayerPrefs(String pageId, LayerPrefs p) {
    if (p == layerPrefs(pageId)) return;
    p.isEmpty ? _layers.remove(pageId) : _layers[pageId] = p;
    notifyListeners();
    unawaited(_save());
  }

  set headingUp(bool v) => _set(() => _headingUp = v, _headingUp != v);
  set zoomBySpeed(bool v) => _set(() => _zoomBySpeed = v, _zoomBySpeed != v);
  set healthOverlay(bool v) => _set(() => _healthOverlay = v, _healthOverlay != v);

  void _set(void Function() apply, bool changed) {
    if (!changed) return;
    apply();
    notifyListeners();
    unawaited(_save());
  }

  Map<String, Object?> toJson() => {
    'heading_up': _headingUp,
    'zoom_by_speed': _zoomBySpeed,
    'health_overlay': _healthOverlay,
    if (_labelSize != MapSizeChoice.normal) 'label_size': _labelSize.id,
    if (_iconSize != MapSizeChoice.normal) 'icon_size': _iconSize.id,
    if (_colourBy != null) 'colour_by': _colourBy,
    if (_look != MapLookChoice.standard) 'look': _look.toJson(),
    if (_basemapCachePurged != 0) 'basemap_cache_purged': _basemapCachePurged,
    if (_layers.isNotEmpty) 'layers': {for (final e in _layers.entries) e.key: e.value.toJson()},
    if (_tipsSeen.isNotEmpty) 'tips_seen': (_tipsSeen.toList()..sort()),
  };

  void applyJson(Object? j) {
    if (j is! Map) return;
    if (j['heading_up'] is bool) _headingUp = j['heading_up'] as bool;
    if (j['zoom_by_speed'] is bool) _zoomBySpeed = j['zoom_by_speed'] as bool;
    if (j['health_overlay'] is bool) _healthOverlay = j['health_overlay'] as bool;
    _labelSize = MapSizeChoice.parse(j['label_size']);
    _iconSize = MapSizeChoice.parse(j['icon_size']);
    _colourBy = j['colour_by'] is String ? j['colour_by'] as String : null;
    _look = MapLookChoice.fromJson(j['look']);
    if (j['basemap_cache_purged'] is int) _basemapCachePurged = j['basemap_cache_purged'] as int;
    if (j['tips_seen'] is List) {
      _tipsSeen
        ..clear()
        ..addAll([for (final t in j['tips_seen'] as List) if (t is String) t]);
    }
    final ls = j['layers'];
    if (ls is Map) {
      _layers.clear();
      for (final e in ls.entries) {
        if (e.key is! String) continue;
        final p = LayerPrefs.fromJson(e.value);
        if (!p.isEmpty) _layers[e.key as String] = p;
      }
    }
  }

  /// Reads the saved choices once (a missing or damaged file leaves the defaults).
  Future<void> load() => _loading ??= () async {
    try {
      final s = await read?.call();
      if (s != null && s.isNotEmpty) {
        applyJson(jsonDecode(s));
        notifyListeners();
      }
    } catch (_) {
      // defaults
    }
    _loaded = true;
  }();

  Future<void> _save() async {
    try {
      await write?.call(jsonEncode(toJson()));
    } catch (_) {
      // a read-only disk: the choice holds for this session
    }
  }
}
