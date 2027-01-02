// What the Drive screen's map and the full-screen map show, shared between them: the drive's pings, where we are,
// the heard snapshot, the selected repeater and the layer toggles.
//
// Built once by the Drive screen and handed to the full-screen route, so both stay in sync (select a repeater in
// one, it's selected in the other) and the GPS stream is subscribed once. Everything heavy is recomputed only when
// a ping finishes or the repeater list changes, never per frame.
import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui show FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:h3_flutter/h3_flutter.dart' show H3;
import 'package:latlong2/latlong.dart';

import '../../app/nicknames.dart';
import '../../core/neighbor_regions.dart';
import '../../core/analyze_model.dart' show formatInt;
import '../../app/app_state.dart';
import '../../core/api.dart' show PublicCoverage;
import '../../core/coverage_v2.dart' show CoverageTileStore, presetSf;
import '../../core/backbone.dart';
import '../../core/m3_data.dart';
import '../../core/map_basemaps.dart';
import '../../core/region_m3_api.dart';
import '../../core/coverage_query.dart';
import '../../core/heard.dart';
import '../../core/hex_cells.dart' show loadHexEngine;
import '../../core/map_filter.dart';
import '../../core/map_prefs.dart';
import '../../core/map_styles.dart';
import '../../core/model.dart';
import '../../core/coverage_timeline.dart';
import '../../core/drive_store.dart' show MapHealthStore;
import '../../core/frame_stats.dart';
import '../../core/heading.dart' show CompassSource;
import '../../core/map_health.dart';
import '../../core/region_timeline_api.dart';
import '../../core/network_coverage.dart';
import '../../core/region_overview_api.dart' show RegionObserver, RegionObservers;
import '../../core/region_repeaters_api.dart';
import '../../core/repeater_sync.dart' show SyncTrigger;
import '../../radio/radio_api.dart';
import '../../radio/simulator.dart' show defaultSimulatedRepeaters;
import '../map/active_map_definition.dart';
import '../map/coverage_timeline_controller.dart';
import '../../core/repeater_points.dart' show MapRepeaterRow, isPlaceable;
import '../map/layers/app_repeater_feed.dart';
import '../map/layers/layers_model.dart';
import '../map/layers/map_layer.dart';
import '../map/layers/observer_layer.dart' show positionedObservers;
import '../map/layers/registry.dart';
import '../map/layers/region_borders_layer.dart' show NeighborBorder, regionBorderRings;
import '../map/layers/new_quiet_model.dart' show NewQuietChoice, NewQuietFeed;
import '../map/layers/repeater_map_source.dart';
import '../map/layers/repeater_sprites.dart' show RepeaterFreshness, freshnessOfActivity;
import '../map/cell_raster_layer.dart' show CellRasterLayer;
import '../map/live_puck.dart';
import '../map/core/map_view_controller.dart';
import '../map/tile_source.dart' show MapTileStats;
import '../map/tile_source.dart' as tiles show currentMapSource;
import '../map/map_layers.dart';
import '../map/main_map_focus.dart' show MainMapFocus;
import '../region/region_common.dart' show regionApiFactory;

class DriveMapModel extends ChangeNotifier implements MapLayersModel {
  @override
  final AppState state;
  DriveMapModel(
    this.state, {
    int repeaterIsolateThreshold = 2000,
    this.cellIsolateThreshold = 600,
    CompassSource? compass,
    MapHealthSink? healthSink,
    MapPrefs? prefs,
    this.pageId = kDriveLayerPage,
    Future<EstimatesAnswer> Function(String baseUrl, String slug)? estimates,
    Future<LinkGraph> Function(String baseUrl, String slug, {required bool allSources, required bool drive})? linkGraph,
    Future<RegionRepeaters> Function(String baseUrl, String regionSlug)? roster,
  }) : _prefs = prefs ?? MapPrefs.shared,
       // ignore: prefer_initializing_formals
       _compass = compass,
      health = MapHealthRecorder(
        sink: healthSink ?? _sinkFor(state),
        clock: state.services.clock,
      ) {
    // The M3 / roster fetchers are set before the first load below (tests pass stubs here; the app uses the region client).
    if (estimates != null) estimatesFetcher = estimates;
    if (linkGraph != null) linkGraphFetcher = linkGraph;
    if (roster != null) regionRepeatersFetcher = roster;
    _wireHealth();
    _prefs.addListener(_syncHealth);
    // The remembered layer choices of this page (LayerPrefs, read synchronously: main loads the file before the first frame), so
    // there is no flash of defaults. Repeater names fall back to the old Settings.mapRepeaterLabels key until chosen here.
    _lp = _prefs.layerPrefs(pageId);
    _layerState = _withPlan(layerStateFromPrefs(_lp, labelsFallback: state.settings.mapRepeaterLabels));
    _planSeq = MainMapFocus.overlay.requestSeq;
    MainMapFocus.overlay.addListener(_onPlanOverlay);
    _query = _queryFromPrefs(_lp);
    _filter = MapFilter(age: _ageFor(_query.since));
    repeaterFeed = AppStateRepeaterFeed(state, fallbackRoster: _fallbackRoster);
    repeaterSource = RepeaterMapSource(repeaterFeed, clock: state.services.clock, isolateThreshold: repeaterIsolateThreshold)
      ..dedupeAgainstRoster = _layerState.isOn(kRosterLayerId);
    state.addListener(_onState);
    ActiveMapDefinition.notifier.addListener(_onDefinition);
    _onState();
    // A remembered window / source / detail is asked for now, not on the next zoom.
    if (_query != const CoverageQuery()) _scheduleCoverageFetch(immediate: true);
  }

  /// The page-config id the layer choices are remembered under (`drive`; the Analyze map gets its own later).
  @override
  final String pageId;
  final MapPrefs _prefs;
  late LayerPrefs _lp;

  // The remembered "Detail" pin (p.res) is no longer read: the chips are gone (coverage v2 D1; the old path is automatic by zoom).
  static CoverageQuery _queryFromPrefs(LayerPrefs p) => CoverageQuery(
    since: CoverageSince.values.where((e) => e.name == p.since).firstOrNull ?? CoverageSince.all,
    source: CoverageSource.values.where((e) => e.name == p.source).firstOrNull ?? CoverageSource.all,
  );

  // The `plan` layer on the Drive map (plan §4.5 J4/J5): plan nodes and targets sent with "open the map with this overlay"
  // (MainMapFocus.overlay). It is on exactly while that overlay has something to draw (or a request asked for it), off by
  // default, and never remembered: a saved choice for it is ignored and none is written, so the Drive map opens as before.
  int _planSeq = 0;

  MapLayerState _withPlan(MapLayerState n) {
    final o = MainMapFocus.overlay;
    return n.toggle(kPlanLayerId, o.isActive || o.requestedLayers.contains(kPlanLayerId));
  }

  void _onPlanOverlay() {
    if (_disposed) return;
    final o = MainMapFocus.overlay;
    var n = _layerState;
    if (o.requestSeq != _planSeq) {
      _planSeq = o.requestSeq;
      // The other layers a request asks for are switched on like the person did it (remembered).
      for (final id in o.requestedLayers) {
        if (id != kPlanLayerId && kMapLayerIds.contains(id) && layerOffered(id)) n = n.toggle(id, true);
      }
    }
    layerState = _withPlan(n);
  }

  void _saveLayerPrefs(LayerPrefs next) {
    _lp = next;
    _prefs.setLayerPrefs(pageId, next);
  }

  /// Widget tests and the benchmark feed fixes through the fake location instead of the engine's [AppState.rawFixes].
  @visibleForTesting
  static Stream<GeoFix> Function(AppState state)? debugFixes;

  /// Network cell sets bigger than this are built (H3 boundaries) off the UI isolate.
  final int cellIsolateThreshold;

  /// "Map and GPS health": per-10-second samples written into the drive folder (map_health.jsonl). The ping engine can write to
  /// the same sink with its own `kind` (see lib/core/map_health.dart).
  final MapHealthRecorder health;

  /// What the map's camera reports (mode, zoom, frames driven); the health sample reads it.
  final CameraTelemetry telemetry = CameraTelemetry();

  final CompassSource? _compass;
  StreamSubscription<double>? _compassSub;

  static MapHealthSink _sinkFor(AppState state) {
    final store = state.services.store;
    if (store is MapHealthStore) return DriveStoreHealthSink(store as MapHealthStore, () => state.currentSession?.id);
    return MemoryHealthSink();
  }

  /// Bumped after each health sample (the on-screen overlay listens).
  final ValueNotifier<int> healthTick = ValueNotifier<int>(0);

  int _lastCellPaints = 0;

  void _wireHealth() {
    health.onSample = (_) => healthTick.value++;
    health.providers['puck'] = (w) {
      final j = puck.stats.toJson(w);
      puck.stats.reset();
      return j;
    };
    health.providers['camera'] = telemetry.cameraJson;
    health.providers['tiles'] = (w) {
      final j = <String, Object?>{...MapTileStats.instance.takeWindow()};
      j['source'] = tiles.currentMapSource(MapTileStats.instance, state.services.clock()).name;
      return j;
    };
    health.providers['layers'] = (w) {
      final n = CellRasterLayer.totalPaints;
      final d = n - _lastCellPaints;
      _lastCellPaints = n;
      return {'cell_paints': d};
    };
  }

  /// Records while a drive runs AND map health is switched on (Diagnostics overlay, or [MapHealthRecorder.enabled]); the frame
  /// timings callback exists only then (battery plan A11).
  bool _timings = false;
  void _syncHealth() {
    if (_disposed) return;
    final want = _fixSource != null && (MapHealthRecorder.enabled || _prefs.healthOverlay);
    if (want && !health.running) {
      health.start();
    } else if (!want && health.running) {
      health.stop();
    }
    if (want != _timings) {
      _timings = want;
      if (want) {
        SchedulerBinding.instance.addTimingsCallback(_onTimings);
      } else {
        SchedulerBinding.instance.removeTimingsCallback(_onTimings);
      }
    }
  }

  void _onTimings(List<ui.FrameTiming> ts) {
    if (!health.running) return;
    var worst = 0.0, late = 0;
    for (final f in ts) {
      final c = math.max(f.buildDuration.inMicroseconds, f.rasterDuration.inMicroseconds) / 1000;
      if (c > 50) {
        late++;
        worst = math.max(worst, c);
      }
    }
    // A frame over 50 ms is what can make a ping late: it goes into the drive's trace (the sink limits it to 4 a second).
    if (late > 0) state.driveHealthSink.record('frame', {'late_ms': worst.round(), 'worst_ms': worst.round(), 'n': late});
    for (final f in ts) {
      health.onFrame(FrameSample(f.buildDuration.inMicroseconds / 1000, f.rasterDuration.inMicroseconds / 1000, f.totalSpan.inMicroseconds / 1000));
    }
  }

  /// The two repeater lists the map draws (`network`: every MeshCore repeater; `repeaters`: the viewed region's roster),
  /// read from the repeater sync through AppState.
  @override
  late final AppStateRepeaterFeed repeaterFeed;

  /// Render-ready points + cluster indexes for both repeater layers (built off the UI isolate for big lists).
  @override
  late final RepeaterMapSource repeaterSource;

  List<DrivePing> _pings = const [];

  /// Every ping of the drive on screen (the current drive, or the last one after Stop).
  List<DrivePing> get pings => _pings;

  List<HeardView> _heard = const [];

  /// Who's in range, frozen at the last ping (live first).
  List<HeardView> get heard => _heard;

  /// The live puck: the dot's motion and the ping rings/lines animation (lib/ui/map/live_puck.dart). Every GPS fix goes to
  /// it directly; it repaints its own layers per frame, so a fix does NOT rebuild the map (see [_onFix]).
  late final PuckController puck = PuckController(clock: state.services.clock);

  GeoFix? _fix;
  GeoFix? _notifiedFix;
  DateTime? _notifiedAt;
  EngineState _engineState = EngineState.idle;
  int _pingsResolved = -1;

  /// The live fix behind [position] (continuous while driving, via the same subscription), for callers that
  /// need more than lat/lon -- e.g. its reported accuracy for a live GPS-accuracy indicator.
  GeoFix? get fix => _fix ?? (state.driving ? state.status.lastFix : null);
  @override
  LatLng? get position {
    final f = fix;
    return f == null ? null : LatLng(f.lat, f.lon);
  }

  String? _selected;

  /// Map key of the repeater picked in the heard box or on the map.
  String? get selected => _selected;
  void select(String? key) {
    if (key == _selected) return;
    _selected = key;
    notifyListeners();
  }

  // Which layers are on (registry ids, lib/ui/map/layers/registry.dart) plus their modes: the one layer system. Every change is
  // remembered (LayerPrefs, Drive plan 7.2); the filter drawer, the timeline position and the selection are not.
  late MapLayerState _layerState;
  String? _definitionScope;

  String? _bordersCode;
  List<List<LatLng>> _borders = const [];

  /// The viewed region's border rings (the Region borders layer), parsed once per region.
  List<List<LatLng>> get regionBorders {
    final r = state.viewingRegion;
    if (r?.code != _bordersCode) {
      _bordersCode = r?.code;
      _borders = regionBorderRings(r);
    }
    return _borders;
  }

  String? _neighborsCode;
  int _neighborsOf = 0;
  List<NeighborBorder> _neighbors = const [];

  /// The borders and names of the regions around the viewed one, while the map also shows their repeaters.
  List<NeighborBorder> get neighborBorders {
    if (!_layerState.isOn(kNetworkLayerId)) return const [];
    final r = AppStateRepeaterFeed.scopeRegion(state), idx = state.regionIndex;
    if (r?.code != _neighborsCode || idx.length != _neighborsOf) {
      _neighborsCode = r?.code;
      _neighborsOf = idx.length;
      _neighbors = r == null ? const [] : [for (final n in neighborRegions(r, idx)) (name: n.name, rings: regionBorderRings(n))];
    }
    return _neighbors;
  }
  @override
  MapLayerState get layerState => _layerState;

  /// The Friends layer draws (MeshTrack in the build and the switch on).
  bool get friendsOn => state.meshTrack != null && _layerState.isOn(kFriendsLayerId);
  set layerState(MapLayerState n) {
    if (n == _layerState) return;
    final was = _layerState;
    _layerState = n;
    repeaterSource.dedupeAgainstRoster = n.isOn(kRosterLayerId);
    // Remember what the person changed (not the whole state, so a layer added later arrives with its own default).
    final toggles = {..._lp.toggles};
    for (final id in kMapLayerIds) {
      if (id == kPlanLayerId) continue; // session only (see _withPlan)
      if (n.isOn(id) != was.isOn(id)) toggles[id] = n.isOn(id);
    }
    final modes = {..._lp.modes};
    for (final e in n.mode.entries) {
      if (was.mode[e.key] != e.value) modes[e.key] = e.value;
    }
    _saveLayerPrefs(_lp.copyWith(toggles: toggles, modes: modes));
    notifyListeners();
    // Settings.mapRepeaterLabels is still written: the drive report reads it for its map.
    if (n.isOn(kLabelsLayerId) != was.isOn(kLabelsLayerId) && n.isOn(kLabelsLayerId) != state.settings.mapRepeaterLabels) {
      unawaited(state.updateSettings(state.settings.copyWith(mapRepeaterLabels: n.isOn(kLabelsLayerId))));
    }
    bool turnedOn(String id) => n.isOn(id) && !was.isOn(id);
    if (turnedOn(kRosterLayerId) || turnedOn(kNetworkLayerId)) repeaterSource.refreshAges();
    if (turnedOn(kRosterLayerId) && _regionRepeaters.isEmpty && repeaterFeed.region.rows.isEmpty) unawaited(loadRegionRepeaters());
    if (turnedOn('observers') || turnedOn('phones')) unawaited(loadObservers());
    _followBoard();
    if (turnedOn('estimated') || turnedOn('snrlinks') || turnedOn('redundancy')) loadM3Data();
  }

  /// Turns one registry layer on or off (each definition layer is its own switch, as on the website: Repeaters and All
  /// MeshCore repeaters are two layers).
  /// The app's "heard this drive" highlight follows them: on while either repeater layer is on.
  @override
  void setLayer(String id, bool on) {
    var n = _layerState.toggle(id, on);
    if (id == kRosterLayerId || id == kNetworkLayerId) n = n.toggle('heard', n.isOn(kRosterLayerId) || n.isOn(kNetworkLayerId));
    layerState = n;
  }

  /// The Repeaters scope: This region (false) / All MeshCore (true).
  bool get repeatersAll => repeatersAllScope(_layerState);
  set repeatersAll(bool all) => layerState = withRepeaterScope(_layerState, all: all);

  /// How the Pings and Your-coverage layers colour (By SNR / Heard).
  /// While a drive runs the map shows about a third of the repeater names (build 76); this is the person's "show them all"
  /// for this session (Layers > Labels). Not saved: every launch starts with the readable map.
  bool get allNamesWhileDriving => _allNamesWhileDriving;
  bool _allNamesWhileDriving = false;
  set allNamesWhileDriving(bool v) {
    if (v == _allNamesWhileDriving) return;
    _allNamesWhileDriving = v;
    notifyListeners();
  }

  @override
  PingColorMode get pingColors => pingColorModeOf(_layerState);
  @override
  set pingColors(PingColorMode m) => layerState = _layerState.withMode('pings', m == PingColorMode.result ? 'result' : 'snr');

  /// "Reset layers": every layer, the Pings mode and the network coverage options back to the defaults, and forgets the saved
  /// choices. The base map, the filter and the timeline position are not layers and stay.
  @override
  void resetLayers() {
    _saveLayerPrefs(LayerPrefs.empty);
    final was = _layerState;
    _layerState = _withPlan(defaultLayerState());
    repeaterSource.dedupeAgainstRoster = _layerState.isOn(kRosterLayerId);
    if (_layerState.isOn(kLabelsLayerId) != state.settings.mapRepeaterLabels) {
      unawaited(state.updateSettings(state.settings.copyWith(mapRepeaterLabels: _layerState.isOn(kLabelsLayerId))));
    }
    _rebuildNetworkCells();
    final q = CoverageQuery(until: _query.until);
    final queryChanged = q != _query;
    _query = q;
    notifyListeners();
    if (queryChanged) _scheduleCoverageFetch(immediate: true);
    if (_layerState.isOn(kRosterLayerId) && !was.isOn(kRosterLayerId) && _regionRepeaters.isEmpty && repeaterFeed.region.rows.isEmpty) {
      unawaited(loadRegionRepeaters());
    }
  }

  // The region's whole repeater roster for the "Region repeaters" layer. Fetched the first time the layer is
  // switched on (or by [loadRegionRepeaters] / [regionRepeaters]=, e.g. when the region switcher changes region).
  List<RegionRepeater> _regionRepeaters = const [];
  bool _regionRepeatersLoading = false;
  bool _regionRepeatersFailed = false;
  bool _regionRepeatersLoaded = false;
  RosterRegion? _regionRepeatersRegion;

  FallbackRoster _fallbackRoster() => FallbackRoster(
    region: _regionRepeatersRegion,
    rows: _regionRepeaters,
    state: _regionRepeatersLoading
        ? MapFeedState.loading
        : (_regionRepeatersFailed ? MapFeedState.failed : (_regionRepeatersLoaded ? MapFeedState.ready : MapFeedState.idle)),
  );

  /// Test seam / wiring seam: how the roster is fetched.
  Future<RegionRepeaters> Function(String baseUrl, String regionSlug) regionRepeatersFetcher = fetchRegionRepeaters;

  /// Roster pins for the map; empty until loaded.
  List<RegionRepeater> get regionRepeaters => _regionRepeaters;
  set regionRepeaters(List<RegionRepeater> v) {
    _regionRepeaters = v;
    _regionRepeatersLoaded = true;
    repeaterFeed.refresh();
    notifyListeners();
  }

  bool get regionRepeatersLoading => _regionRepeatersLoading;

  /// Loads the roster of [slug] at [baseUrl], defaulting to the region the phone is in (else the server's active
  /// region). Failures leave the layer empty (it is a bonus layer, never an error screen).
  Future<void> loadRegionRepeaters({String? baseUrl, String? slug}) async {
    final region = state.currentRegion ?? state.viewingRegion;
    final site = state.noRegionYet ? null : state.siteConfig?.region;
    final url = baseUrl ?? region?.url ?? site?.url;
    final sl = slug ?? region?.slug ?? site?.slug;
    if (url == null || sl == null || _regionRepeatersLoading) return;
    _regionRepeatersLoading = true;
    _regionRepeatersRegion = RosterRegion(slug: sl, name: region?.name ?? sl.toUpperCase(), baseUrl: url);
    repeaterFeed.refresh();
    try {
      final r = await regionRepeatersFetcher(url, sl);
      _regionRepeaters = r.positioned;
      _regionRepeatersFailed = false;
      _regionRepeatersLoaded = true;
    } catch (_) {
      // leave whatever was there; the layers sheet says it failed (with Retry)
      _regionRepeatersFailed = true;
    } finally {
      _regionRepeatersLoading = false;
      if (!_disposed) {
        repeaterFeed.refresh();
        notifyListeners();
      }
    }
  }

  // ---------- observers layer (the viewed region's `region-observers` rows with a public position) ----------
  List<RegionObserver> _observers = const [];
  MapFeedState _observersState = MapFeedState.idle;
  String? _observersSlug;
  int _observersSeq = 0;
  int _connectionSeen = 0;

  /// Test seam: how a region's observers are fetched (the same client the Observers panel uses).
  Future<RegionObservers> Function(String baseUrl) observersFetcher = (b) async {
    final api = regionApiFactory(b);
    try {
      return await api.observers();
    } finally {
      api.close();
    }
  };

  /// The viewed region's observers that have a public position (what the layer draws).
  List<RegionObserver> get observers => _observers;
  MapFeedState get observersState => _observersState;

  /// Fetches the viewed region's observers (once per region unless [force]). Failures leave what was there and show
  /// as failed in the layers sheet.
  Future<void> loadObservers({bool force = false}) async {
    final v = state.viewingRegion;
    if (v == null) return;
    if (!force && _observersSlug == v.slug && (_observersState == MapFeedState.ready || _observersState == MapFeedState.loading)) return;
    final seq = ++_observersSeq;
    if (_observersSlug != v.slug) _observers = const [];
    _observersSlug = v.slug;
    _observersState = _observers.isEmpty ? MapFeedState.loading : _observersState;
    notifyListeners();
    try {
      final r = await observersFetcher(v.url);
      if (_disposed || seq != _observersSeq) return;
      _observers = List.unmodifiable(positionedObservers(r.rows));
      _observersState = MapFeedState.ready;
    } catch (_) {
      if (_disposed || seq != _observersSeq) return;
      _observersState = _observers.isEmpty ? MapFeedState.failed : MapFeedState.stale;
    }
    notifyListeners();
  }

  // ---------- New and quiet repeaters (GET /v1/board) ----------
  /// The viewed region's board, read only while the layer is on.
  late final NewQuietFeed newQuiet = NewQuietFeed(clock: () => state.services.clock())..addListener(notifyListeners);
  NewQuietChoice get newQuietChoice => NewQuietChoice.parse(_layerState.modeOf(kNewQuietLayerId));
  set newQuietChoice(NewQuietChoice c) => layerState = _layerState.withMode(kNewQuietLayerId, c.mode);

  /// The layer draws: switched on and its repeaters are here. Until then the map keeps its own repeaters.
  bool get newQuietShown => _layerState.isOn(kNewQuietLayerId) && newQuiet.board != null;

  /// What the map draws: while New and quiet shows, its dots and names stand in for the repeater lists. The repeaters heard this
  /// drive stay.
  MapLayerState get drawnLayerState {
    if (!newQuietShown) return _layerState;
    var s = _layerState;
    for (final id in const [kRosterLayerId, kNetworkLayerId, kLabelsLayerId, 'estimated']) {
      s = s.toggle(id, false);
    }
    return s;
  }

  void _followBoard() {
    final v = _layerState.isOn(kNewQuietLayerId) ? state.viewingRegion : null;
    newQuiet.follow(v == null ? null : RosterRegion(slug: v.slug, name: v.name, baseUrl: v.url));
  }

  LayerStatus _newQuietStatus() {
    if (!_layerState.isOn(kNewQuietLayerId)) return const LayerStatus(LayerAvailability.ready);
    if (state.viewingRegion == null) return const LayerStatus(LayerAvailability.empty, detail: 'Pick a region to see its repeaters');
    final c = newQuietChoice;
    final n = (c.fresh ? newQuiet.fresh(c.days).length : 0) + (c.quiet ? newQuiet.quiet(c.days).length : 0);
    return _m3Feed(newQuiet.state, n, what: (n) => '${formatInt(n)} ${n == 1 ? 'repeater' : 'repeaters'}', none: 'None in the last ${c.timeLabel.toLowerCase()}');
  }

  // ---------- M3 layers: Estimated positions, Redundancy, Links by SNR (plan unified-map-system §8b M3-2) ----------
  // Data is asked only while the layer is on, only for a viewed region (the hub has no roster of its own), and only when the Map
  // Definition in use advertises the layer (`layer.estimated` / `layer.redundancy` / `layer.snrlinks`). Nothing is invented: a
  // layer with no data says so in the Layers sheet, and the server's estimated positions are drawn exactly as given.
  EstimatesAnswer? _estimates;
  Set<String> _rosterPositioned = const {};
  Map<String, RepeaterFreshness> _rosterFreshness = const {};
  MapFeedState _estimatesState = MapFeedState.idle;
  String? _estimatesSlug;
  int _estimatesSeq = 0;

  LinkGraph? _graph;
  MapFeedState _graphState = MapFeedState.idle;
  String? _graphSlug;
  bool _graphAll = false, _graphDrive = false;
  int _graphSeq = 0;

  /// Test seams: how the two answers are fetched.
  Future<EstimatesAnswer> Function(String baseUrl, String slug) estimatesFetcher = (u, s) => fetchRegionEstimates(u, s);
  Future<LinkGraph> Function(String baseUrl, String slug, {required bool allSources, required bool drive}) linkGraphFetcher =
      (u, s, {required allSources, required drive}) => fetchRegionLinkGraph(u, s, allSources: allSources, drive: drive);

  /// True when the Map Definition in use offers layer [id] (its capability string AND the layer entry).
  bool layerOffered(String id) {
    if (id == kFriendsLayerId) return state.meshTrack != null; // MeshTrack in this build
    final d = ActiveMapDefinition.current;
    final cap = switch (id) {
      'estimated' => capLayerEstimated,
      'redundancy' => capLayerRedundancy,
      'snrlinks' => capLayerSnrLinks,
      _ => null,
    };
    return cap == null || (d.hasCapability(cap) && d.layerDef(id) != null);
  }

  bool _m3On(String id) => layerOffered(id) && _layerState.isOn(id) && state.viewingRegion != null;

  /// The estimated positions that are still without a position in the roster, ready to draw (empty until loaded or when the layer is off).
  List<RepeaterEstimate> get estimatesToShow => !_m3On('estimated') || _estimates == null ? const [] : estimatesToDraw(_estimates!, _rosterPositioned);
  RepeaterFreshness freshnessOfEstimate(String key) => _rosterFreshness[key] ?? RepeaterFreshness.stale;
  MapFeedState get estimatesState => _estimatesSlug == state.viewingRegion?.slug ? _estimatesState : MapFeedState.idle;

  /// Redundancy cells (hidden while a time window / source filter looks at the past: the drive rows have one window).
  RedundancyResult? get redundancy {
    final g = _graph;
    if (!_m3On('redundancy') || coverageFiltered || g == null || !_graphDrive) return null;
    if (!identical(_redFor, g)) {
      _redFor = g;
      _redResult = redundancyCells(g); // memoised: the map keys its drawn picture on the identity of this list
    }
    return _redResult;
  }

  LinkGraph? _redFor, _snrFor;
  RedundancyResult? _redResult;
  List<SnrLink> _snrResult = const [];
  String? _snrKey;

  /// Backbone only (Layers > Links by SNR): the links carrying half the observed traffic and their repeaters, as the website's
  /// Map Controls > Backbone (?bb=on). Session only, like All names while driving.
  bool get backboneOnly => _backboneOnly;
  bool _backboneOnly = false;
  set backboneOnly(bool v) {
    if (v == _backboneOnly) return;
    _backboneOnly = v;
    notifyListeners();
  }

  List<SnrLink>? _bbFor;
  Backbone _bb = Backbone.empty;

  /// The backbone of the links now loaded (empty while Links by SNR is off or loading).
  Backbone get backbone {
    final all = _allSnrLines;
    if (!identical(_bbFor, all)) {
      _bbFor = all;
      _bb = backboneOf(all);
    }
    return _bb;
  }

  /// What the Links by SNR layer draws: every line, or only the backbone's.
  List<SnrLink> get snrLinesToShow => _backboneOnly ? backbone.links : _allSnrLines;

  /// Links by SNR lines (memoised on the graph, the definition and the preset).
  List<SnrLink> get _allSnrLines {
    final g = _graph;
    if (!_m3On('snrlinks') || g == null || !_graphAll) return const [];
    final d = ActiveMapDefinition.current;
    final sf = presetSf(state.coverageMeta.defaultPreset);
    final key = '${d.version}/$sf';
    if (!identical(_snrFor, g) || _snrKey != key) {
      _snrFor = g;
      _snrKey = key;
      _snrResult = snrLinks(g, d, sf: sf);
    }
    return _snrResult;
  }

  MapFeedState get linkGraphState => _graphSlug == state.viewingRegion?.slug ? _graphState : MapFeedState.idle;

  /// Fetches what the M3 layers that are on need (estimates + roster; the link graph with the parameters the layers ask for).
  void loadM3Data({bool force = false}) {
    if (_m3On('estimated')) unawaited(loadEstimates(force: force));
    if (_m3On('snrlinks') || _m3On('redundancy')) unawaited(loadLinkGraph(force: force));
  }

  Future<void> loadEstimates({bool force = false}) async {
    final v = state.viewingRegion;
    if (v == null) return;
    if (!force && _estimatesSlug == v.slug && (_estimatesState == MapFeedState.ready || _estimatesState == MapFeedState.loading)) return;
    final seq = ++_estimatesSeq;
    if (_estimatesSlug != v.slug) {
      _estimates = null;
      _rosterPositioned = const {};
      _rosterFreshness = const {};
    }
    _estimatesSlug = v.slug;
    _estimatesState = _estimates == null ? MapFeedState.loading : _estimatesState;
    notifyListeners();
    try {
      // The roster tells which estimated repeaters have a position since (those are not drawn) and how fresh each one is.
      final results = await Future.wait<Object>([estimatesFetcher(v.url, v.slug), regionRepeatersFetcher(v.url, v.slug)]);
      if (_disposed || seq != _estimatesSeq) return;
      final roster = results[1] as RegionRepeaters;
      _estimates = results[0] as EstimatesAnswer;
      _rosterPositioned = {for (final r in roster.rows) if (r.hasPosition) r.key};
      _rosterFreshness = {for (final r in roster.rows) r.key: freshnessOfActivity(r.status)};
      _estimatesState = MapFeedState.ready;
    } catch (_) {
      if (_disposed || seq != _estimatesSeq) return;
      _estimatesState = _estimates == null ? MapFeedState.failed : MapFeedState.stale;
    }
    notifyListeners();
  }

  Future<void> loadLinkGraph({bool force = false}) async {
    final v = state.viewingRegion;
    if (v == null) return;
    final all = _m3On('snrlinks'), drive = _m3On('redundancy'); // fetched even while a time filter hides it, so clearing the filter needs no wait
    if (!all && !drive) return;
    final same = _graphSlug == v.slug && (_graphAll || !all) && (_graphDrive || !drive);
    if (!force && same && (_graphState == MapFeedState.ready || _graphState == MapFeedState.loading)) return;
    final seq = ++_graphSeq;
    if (_graphSlug != v.slug) {
      _graph = null;
      _graphAll = _graphDrive = false;
    }
    _graphSlug = v.slug;
    _graphState = _graph == null ? MapFeedState.loading : _graphState;
    notifyListeners();
    // One request serves both layers: every source when Links by SNR is on, the drive rows when Redundancy is on (what a
    // previous answer already held is kept in the request, so toggling the second layer never drops the first one's data).
    final wantAll = all || _graphAll, wantDrive = drive || _graphDrive;
    try {
      final g = await linkGraphFetcher(v.url, v.slug, allSources: wantAll, drive: wantDrive);
      if (_disposed || seq != _graphSeq) return;
      _graph = g;
      _graphAll = wantAll;
      _graphDrive = wantDrive;
      _graphState = MapFeedState.ready;
    } catch (_) {
      if (_disposed || seq != _graphSeq) return;
      _graphState = _graph == null ? MapFeedState.failed : MapFeedState.stale;
    }
    notifyListeners();
  }

  /// The Layers sheet's switch state and the line under it for the M3 layers.
  LayerStatus _m3Status(String id) {
    String plural(int n, String one, String many) => '${formatInt(n)} ${n == 1 ? one : many}';
    // Off: nothing is asked for or counted, so it can always be switched on.
    if (!_m3On(id)) return const LayerStatus(LayerAvailability.ready);
    // The link graph in hand may lack what this layer needs while the fuller answer is on its way.
    MapFeedState graphState(bool has) => linkGraphState == MapFeedState.ready && !has ? MapFeedState.loading : linkGraphState;
    switch (id) {
      case 'estimated':
        final shown = estimatesToShow;
        return _m3Feed(estimatesState, shown.length, what: (n) => '${plural(n, 'repeater', 'repeaters')} placed', none: 'None in this region');
      case 'snrlinks':
        return _m3Feed(graphState(_graphAll), snrLinesToShow.length, what: (n) => plural(n, 'link', 'links'), none: 'No links in this region yet');
      default:
        if (coverageFiltered) return const LayerStatus(LayerAvailability.ready, detail: kHiddenByFilter);
        final r = redundancy;
        return _m3Feed(graphState(_graphDrive), r?.cells.length ?? 0, what: (n) => plural(n, 'cell', 'cells'), none: 'Nothing measured here yet');
    }
  }

  LayerStatus _m3Feed(MapFeedState s, int count, {required String Function(int) what, required String none}) {
    switch (s) {
      case MapFeedState.unsupported:
        return const LayerStatus(LayerAvailability.unsupported, detail: 'Not available on this server yet');
      case MapFeedState.idle:
      case MapFeedState.loading:
        return const LayerStatus(LayerAvailability.loading, detail: 'Loading…');
      case MapFeedState.failed:
        return const LayerStatus(LayerAvailability.failed, detail: "Couldn't load. Check the connection and retry.", canRetry: true);
      case MapFeedState.ready:
        return count == 0 ? LayerStatus(LayerAvailability.empty, detail: none) : LayerStatus(LayerAvailability.ready, detail: what(count));
      case MapFeedState.stale:
        return LayerStatus(LayerAvailability.stale, detail: '${what(count)} · older copy', canRetry: true);
    }
  }

  // ---------- layer availability (the generated layers sheet) ----------
  MapFeedState get _coverageState {
    // A saved copy served because the live fetch failed counts as stale even though the fetch itself "succeeded" (F5).
    if (state.networkCoverage != null) return (state.networkCoverageFailed || state.networkCoverageFromCache) ? MapFeedState.stale : MapFeedState.ready;
    if (state.networkCoverageLoading) return MapFeedState.loading;
    return state.networkCoverageFailed ? MapFeedState.failed : MapFeedState.idle;
  }

  /// The switch state and the line under it for registry layer [id].
  @override
  LayerStatus statusOf(String id) => id == kNewQuietLayerId ? _newQuietStatus() : (id == 'estimated' || id == 'snrlinks' || id == 'redundancy') ? _m3Status(id) : layerStatus(
    id,
    MapLayerInputs(
      coverageState: _coverageState,
      coverageCells: _networkCells.length,
      coverageSavedAt: state.networkCoverageSavedAt,
      coverageV2: coverageV2,
      coverageHeard: state.coverageHeard,
      tilesOffline: coverageV2 && state.coverageTiles.offline,
      coverageFiltered: coverageFiltered,
      everyRegion: state.noRegionYet,
      observersState: _observersSlug == state.viewingRegion?.slug ? _observersState : MapFeedState.idle,
      observersWithPosition: _observers.length,
      regionName: state.viewingRegion?.name,
    ),
    repeaters: repeaterSource,
  );

  /// Retry for a layer whose status says it can be retried.
  @override
  Future<void> retry(String id) async {
    switch (id) {
      case 'measured':
      case 'predicted':
      case kHeardCellsLayerId:
        if (coverageV2) {
          state.coverageTiles.networkFailures = 0;
          notifyListeners();
          unawaited(state.refreshCoverageMeta());
        }
        await state.refreshNetworkCoverage();
      case 'observers':
        await loadObservers(force: true);
      case kNewQuietLayerId:
        await newQuiet.load();
      case 'estimated':
        await loadEstimates(force: true);
      case 'snrlinks':
      case 'redundancy':
        await loadLinkGraph(force: true);
      case kRosterLayerId:
        if (state.repeaterSync == null || (repeaterFeed.region.rows.isEmpty && _regionRepeatersRegion != null)) {
          await loadRegionRepeaters();
        } else {
          await state.syncRepeaterLists(SyncTrigger.force);
        }
      case kNetworkLayerId:
        await state.syncRepeaterLists(SyncTrigger.force);
    }
  }

  // Network-wide coverage (every driver's measured cells, not just this drive's pings): the background
  // "where hasn't this been driven" layer. Recomputed only when AppState's own fetch identity changes (see
  // _onState below), same memoise-on-identity convention as [repeaters].
  static final H3? _h3 = loadHexEngine();
  PublicCoverage? _networkSrc;
  List<NetworkCell> _networkCells = const [];

  /// Network-wide measured coverage cells for the map's background layer; empty until the first fetch answers.
  List<NetworkCell> get networkCells => _networkCells;

  int _cellsSeq = 0;

  /// Builds [networkCells] from the fetched coverage: in place for a small set (returns true), on another isolate for a big one
  /// (H3 boundaries for thousands of cells would stall the UI; the map keeps the old cells until the new ones land).
  bool _rebuildNetworkCells() {
    final src = _networkSrc;
    final seq = ++_cellsSeq;
    if (src == null) {
      _networkCells = const [];
      return true;
    }
    if (src.cells.length < cellIsolateThreshold) {
      _networkCells = buildNetworkCells(src, _h3);
      return true;
    }
    unawaited(
      Isolate.run(() => buildNetworkCells(src, loadHexEngine())).then<void>((r) {
        if (_disposed || seq != _cellsSeq) return;
        _networkCells = r;
        notifyListeners();
      }, onError: (Object _) {
        if (_disposed || seq != _cellsSeq) return;
        _networkCells = buildNetworkCells(src, _h3); // no isolate here: do it in place
        notifyListeners();
      }),
    );
    return false;
  }

  bool get simulated => state.radioKind == RadioKind.simulator;

  /// The one camera for the whole app session (Drive plan 9.4 step 5): one map instance, so a panel detent change never loses
  /// the view.
  final MapViewController mapView = MapViewController();

  /// The simulator's own (made-up) repeaters, so a Simulator drive shows where they are like a real one would.
  static final List<RepeaterRef> simulatorRepeaters = [
    for (final r in defaultSimulatedRepeaters()) RepeaterRef(key: r.keyHex, name: r.name, lat: r.lat, lon: r.lon),
  ];
  static final RepeaterLookup _simLookup = RepeaterLookup([(RepeaterSource.none, simulatorRepeaters)]);

  List<RepeaterRef>? _repSrc;
  bool _repSim = false;
  Map<String, String> _repNicks = const {};
  List<RepeaterRef> _repeaters = const [];

  /// Repeaters to draw: the CMAT list, plus the simulator's in Simulator mode.
  List<RepeaterRef> get repeaters {
    final src = state.repeaters;
    final sim = simulated;
    if (!identical(src, _repSrc) || sim != _repSim || !identical(nicknames.value, _repNicks)) {
      _repSrc = src;
      _repNicks = nicknames.value;
      _repSim = sim;
      final all = sim ? [...src, ...simulatorRepeaters] : src;
      _repeaters = !all.any((r) => nicknameOf(r.key) != null)
          ? all
          : [for (final r in all) if (nicknameOf(r.key) case final n?) RepeaterRef(key: r.key, name: n, lat: r.lat, lon: r.lon, kind: r.kind) else r];
    }
    return _repeaters;
  }

  List<Object>? _knownSrc;
  List<MapRepeaterRow> _known = const [];

  /// Every repeater and room server a "nearest" list may name: the viewed region's roster as the map holds it, the
  /// ones drawn from [repeaters], and the whole-network list while its layer is on. A repeater in view on the map is
  /// always in here.
  List<MapRepeaterRow> get knownRepeaters {
    final roster = repeaterFeed.region.rows, drawn = repeaters;
    final network = layerState.isOn(kNetworkLayerId) ? repeaterFeed.global.rows : const <MapRepeaterRow>[];
    final was = _knownSrc;
    if (was != null && identical(was[0], roster) && identical(was[1], drawn) && identical(was[2], network)) return _known;
    _knownSrc = [roster, drawn, network];
    final byKey = <String, MapRepeaterRow>{};
    for (final r in roster) {
      final role = repeaterFeed.rosterDetail(r.key)?.role;
      if (role == null || role == 'repeater' || role == 'room') byKey[r.key.toLowerCase()] = r;
    }
    for (final r in drawn) {
      byKey.putIfAbsent(r.key.toLowerCase(), () => MapRepeaterRow(key: r.key, name: r.name, lat: r.lat, lon: r.lon, isRoom: r.isRoom));
    }
    for (final r in network) {
      byKey.putIfAbsent(r.key.toLowerCase(), () => r);
    }
    return _known = List.unmodifiable(byKey.values.where(isPlaceable));
  }

  List<HeardView> _snapshot() {
    final list = heardSnapshot(state.heard);
    if (!simulated) return list;
    final last = state.recentPings.isEmpty ? null : state.recentPings.first;
    return [
      for (final h in list)
        if (h.ref != null)
          h
        else
          () {
            final m = _simLookup.resolve(h.id);
            final ref = m.ref;
            if (ref == null) return h;
            return HeardView(
              id: h.id,
              label: ref.name,
              ref: ref,
              snrDb: h.snrDb,
              bestSnrDb: h.bestSnrDb,
              rssiDbm: h.rssiDbm,
              timesHeard: h.timesHeard,
              distanceM: last == null ? null : haversineM(last.lat, last.lon, ref.lat, ref.lon),
              phase: h.phase,
              pingsAgo: h.pingsAgo,
              holdLeft: h.holdLeft,
              lastPingIndex: h.lastPingIndex,
            );
          }(),
    ];
  }

  /// Display name for a heard id: the heard list's label (covers the simulator's repeaters), else AppState's.
  String labelFor(String id) {
    final k = id.toLowerCase();
    for (final h in _heard) {
      if (h.id == k) return nicknameOf(h.ref?.key ?? '') ?? h.label;
    }
    return state.repeaterLabel(k);
  }

  int _pingsSeen = -1;
  int _pingCount = -1;
  RepeaterLookup? _lookup;
  bool _driving = false;
  int _hold = -1;
  bool _sim = false;

  StreamSubscription<GeoFix>? _fixSub;
  LocationSource? _fixSource;

  void _onState() {
    final s = state;
    var changed = false;

    // Pings: refetch only when the count changes (a new ping, a new drive, or the drive was deleted).
    final emptyNow = s.recentPings.isEmpty && !s.driving;
    final count = emptyNow ? 0 : s.pingCount;
    if (count != _pingCount || s.driving != _driving) {
      _pingCount = count;
      final all = emptyNow ? const <DrivePing>[] : s.drivePings;
      if (all.length != _pings.length || (all.isNotEmpty && _pings.isNotEmpty && all.last.id != _pings.last.id)) {
        _pings = all;
        changed = true;
      } else if (all.isEmpty && _pings.isNotEmpty) {
        _pings = const [];
        changed = true;
      }
    }

    // Heard snapshot: once per ping, or when names/positions or the hold change.
    final seen = s.heard.pingsSeen;
    if (seen != _pingsSeen ||
        !identical(s.lookup, _lookup) ||
        s.heard.holdPings != _hold ||
        s.driving != _driving ||
        simulated != _sim) {
      _sim = simulated;
      _pingsSeen = seen;
      _lookup = s.lookup;
      _hold = s.heard.holdPings;
      _heard = _snapshot();
      if (_selected != null && s.driving && !_driving) _selected = null;
      changed = true;
    }
    if (s.driving != _driving) {
      _driving = s.driving;
      changed = true;
    }
    if (s.settings.baseMapStyle != _styleId) {
      _styleId = s.settings.baseMapStyle;
      changed = true;
    }

    // Every map renders from the viewed scope's Map Definition (its layers, names and defaults; the hub's has no observers).
    final scope = s.viewingRegion?.slug ?? '';
    if (scope != _definitionScope) {
      _definitionScope = scope;
      unawaited(ActiveMapDefinition.follow(scope));
    }

    // The viewed region changed: the timeline's first-data date is per region, so go back to live and reload it.
    final rc = s.viewingRegion?.code;
    if (rc != _timelineRegion) {
      final first = _timelineRegion == null;
      _timelineRegion = rc;
      if (!first) timeline.regionChanged();
      // On by default now (the definition): loaded for the first region too, not only after a change.
      if (_layerState.isOn('observers') || _layerState.isOn('phones')) unawaited(loadObservers());
      loadM3Data();
    }
    _followBoard();

    // The connection is back: the layers that failed without it are asked for again, those that loaded are not.
    if (s.connectionReturned != _connectionSeen) {
      _connectionSeen = s.connectionReturned;
      bool failed(MapFeedState f) => f == MapFeedState.failed || f == MapFeedState.stale;
      if (failed(_observersState)) unawaited(loadObservers(force: true));
      if (failed(_estimatesState) && _m3On('estimated')) unawaited(loadEstimates(force: true));
      if (failed(_graphState)) unawaited(loadLinkGraph(force: true));
      if (failed(newQuiet.state)) unawaited(newQuiet.load());
    }

    _watchTiles();

    // Network-wide coverage: a new fetch (initial, or after a server change) redraws the background layer even
    // if nothing else about the drive changed (most often: the fetch lands before anyone has started driving).
    if (!identical(s.networkCoverage, _networkSrc)) {
      _networkSrc = s.networkCoverage;
      if (_rebuildNetworkCells()) changed = true;
    }

    // Live position while driving (permission was granted by Start drive).
    final src = s.driving ? s.activeLocation : null;
    if (!identical(src, _fixSource)) {
      unawaited(_fixSub?.cancel());
      _fixSub = null;
      _fixSource = src;
      if (src == null) {
        _fix = null;
        puck.reset();
        _syncHealth();
        unawaited(_compassSub?.cancel());
        _compassSub = null;
        changed = true;
      } else {
        puck.reset();
        _syncHealth();
        unawaited(_compassSub?.cancel());
        _compassSub = _compass?.headings.listen(puck.onCompass, onError: (Object _) {});
        _notifiedFix = null;
        _notifiedAt = null;
        try {
          _fixSub = (debugFixes?.call(state) ?? state.rawFixes).listen(_onFix, onError: (Object _) {});
        } catch (_) {}
      }
    }

    // Ping animation: rings when the engine starts a ping, the answer when it is saved.
    final es = s.status.state;
    if (es == EngineState.pinging && _engineState != EngineState.pinging && s.driving) puck.pingSent();
    _engineState = es;
    if (s.driving) {
      final n = s.settings.discoveryMode ? s.pingCount : s.txPingCount; // an overheard packet answers no ping
      if (_pingsResolved >= 0 && n > _pingsResolved) {
        puck.pingResolved(heard: s.lastPingAnswered ?? false);
      }
      _pingsResolved = n;
    } else {
      _pingsResolved = -1;
    }
    if (changed) notifyListeners();
  }

  /// A live GPS fix. The dot moves on every one (it repaints itself); the model, and with it the whole map and the
  /// numbers beside it, is only told when the phone moved [_slowStepM] or [_slowEvery] has passed: rebuilding thousands
  /// of hexagons and markers once a second is what made the dot hop and stutter.
  static const double _slowStepM = 100;
  static const Duration _slowEvery = Duration(seconds: 6);

  void _onFix(GeoFix f) {
    _fix = f;
    puck.onFix(f);
    final was = _notifiedFix;
    final now = state.services.clock();
    health.maybeSample(now);
    final due = was == null ||
        _notifiedAt == null ||
        now.difference(_notifiedAt!) >= _slowEvery ||
        (f.lat - was.lat).abs() * 111320 + (f.lon - was.lon).abs() * 85000 >= _slowStepM;
    if (due) {
      _notifiedFix = f;
      _notifiedAt = now;
      notifyListeners();
    }
  }

  /// A new definition (the server's copy arrived): what is offered (basemaps, M3 layers) may have changed.
  void _onDefinition() {
    if (_disposed) return;
    loadM3Data();
    notifyListeners();
  }

  // ---------- base map style (street / dark / topo), the filter drawer and the coverage % of what is in view ----------
  late String _styleId = state.settings.baseMapStyle;

  /// The base map drawn under everything: the saved choice (Settings.baseMapStyle), or Chart when the Map Definition in use does
  /// not offer it (Topo / Satellite from a cached definition that predates M3, or one whose server dropped the capability).
  @override
  BaseMapStyle get baseStyle => BaseMapStyle.effective(BaseMapStyle.parse(state.settings.baseMapStyle), ActiveMapDefinition.current);

  /// The base maps the person may pick now (the definition's `capabilities`): the picker and the cycler show exactly these.
  @override
  List<BaseMapStyle> get availableBaseStyles => BaseMapStyle.availableFor(ActiveMapDefinition.current);
  @override
  void setBaseStyle(BaseMapStyle v) {
    if (v == baseStyle || !availableBaseStyles.contains(v)) return;
    unawaited(state.updateSettings(state.settings.copyWith(baseMapStyle: v.id)));
  }

  /// The cycler button: the next offered style.
  void cycleBaseStyle() => setBaseStyle(baseStyle.nextAvailable(availableBaseStyles));

  MapFilter _filter = MapFilter.none;
  @override
  MapFilter get filter => _filter;
  set filter(MapFilter f) {
    if (f == _filter) return;
    _filter = f;
    notifyListeners();
  }

  List<DrivePing>? _vpSrc;
  MapFilter? _vpFilter;
  List<DrivePing> _vp = const [];

  /// [pings] with the filter applied: what the map draws (the hexagons follow it too). [pings] itself stays whole.
  List<DrivePing> get visiblePings {
    if (_filter.isNone) return _pings;
    if (!identical(_pings, _vpSrc) || _filter != _vpFilter) {
      _vpSrc = _pings;
      _vpFilter = _filter;
      _vp = _filter.pings(_pings, state.services.clock());
    }
    return _vp;
  }

  List<NetworkCell>? _vcSrc;
  MapFilter? _vcFilter;
  List<NetworkCell> _vc = const [];

  /// [networkCells] with the filter applied.
  List<NetworkCell> get visibleNetworkCells {
    if (_filter.isNone) return _networkCells;
    if (!identical(_networkCells, _vcSrc) || _filter != _vcFilter) {
      _vcSrc = _networkCells;
      _vcFilter = _filter;
      _vc = _filter.cells(_networkCells, state.services.clock());
    }
    return _vc;
  }

  GeoBounds? _bounds;

  /// The part of the world the map shows now (null until the map reports it).
  GeoBounds? get visibleBounds => _bounds;
  Timer? _boundsTimer;

  /// The map reports its view as it moves; the figures settle 250 ms after the last move.
  void onMapBounds(GeoBounds b) {
    if (b == _bounds) return;
    final first = _bounds == null;
    _bounds = b;
    _boundsTimer?.cancel();
    if (first) {
      notifyListeners();
      return;
    }
    _boundsTimer = Timer(const Duration(milliseconds: 250), () {
      if (!_disposed) notifyListeners();
    });
  }

  // ---------- coverage v2 (tiles + This drive + inspector) and the network-coverage filters (since, source, timeline) ----------
  /// The server offers coverage v2 (site-config capability); otherwise the old public-coverage path draws (D12).
  @override
  bool get coverageV2 => state.coverageV2;

  /// The window, source or timeline looks at something other than "everything, now". Tiles have no time or source filter, so
  /// then the measured layer draws the `metric=mean` cells for that query and the predicted layer (today's estimate) hides.
  /// The map filters (pings heard or not, one repeater, my pings only) count too: tiles cannot follow them, so before this "My pings
  /// only" left everyone's coverage on the map.
  bool get coverageFiltered => _query.until != null || _query.since != CoverageSince.all || _query.source != CoverageSource.all || !_filter.isNone;

  /// How many of the Filters sheet's choices narrow the map. The time counts once (it sets the pings' age and the coverage window).
  int get activeFilterCount =>
      _filter.copyWith(age: AgeFilter.any).activeCount +
      (_query.since != CoverageSince.all || _filter.age != AgeFilter.any ? 1 : 0) +
      (_query.source != CoverageSource.all ? 1 : 0);

  /// The Filters sheet's one Time choice: the coverage measured in it, and my pings no older than it.
  void setTimeWindow(CoverageSince v) {
    filter = _filter.copyWith(age: _ageFor(v));
    coverageQuery = _query.copyWith(since: v);
  }

  /// Every filter off (the timeline position is not one of them).
  void clearFilters() {
    filter = MapFilter.none;
    coverageQuery = CoverageQuery(until: _query.until);
  }

  static AgeFilter _ageFor(CoverageSince v) => switch (v) {
    CoverageSince.all => AgeFilter.any,
    CoverageSince.month => AgeFilter.month,
    CoverageSince.week => AgeFilter.week,
    CoverageSince.day || CoverageSince.hour => AgeFilter.day,
  };

  /// The coverage layers come from the tiles (live, unfiltered, reachable); false = from the saved / filtered JSON cells.
  bool get drawTiles => coverageV2 && !coverageFiltered && !state.coverageTiles.offline;

  CoverageTileStore? _tilesListened;
  bool _tilesOffline = false;
  void _watchTiles() {
    if (!coverageV2) return;
    final t = state.coverageTiles;
    if (identical(t, _tilesListened)) return;
    _tilesListened?.removeListener(_onTiles);
    _tilesListened = t..addListener(_onTiles);
  }

  void _onTiles() {
    final off = _tilesListened?.offline ?? false;
    if (off != _tilesOffline && !_disposed) {
      _tilesOffline = off;
      notifyListeners();
    }
  }

  late CoverageQuery _query;

  /// The layer's filters; `res == null` means automatic by zoom.
  @override
  CoverageQuery get coverageQuery => _query;
  set coverageQuery(CoverageQuery q) {
    if (q == _query) return;
    final was = _query;
    _query = q;
    // Window and source are remembered; the timeline's "as of" is not (always Live on launch).
    if (q.since != was.since || q.source != was.source) {
      _saveLayerPrefs(
        _lp.copyWith(
          clearRes: true,
          since: q.since.name,
          clearSince: q.since == CoverageSince.all,
          source: q.source.name,
          clearSource: q.source == CoverageSource.all,
        ),
      );
    }
    notifyListeners();
    _scheduleCoverageFetch(immediate: true);
  }

  /// The coverage-growth slider ("as of" date). Owned here so the layer sheet and the map label share one state.
  late final CoverageTimelineController timeline = CoverageTimelineController(
    getQuery: () => _query,
    setQuery: (q) => coverageQuery = q,
    baseUrl: () => state.viewingRegion?.url ?? state.siteConfig?.region.url ?? state.client.baseUrl.toString(),
    fetchTimeline: (u) => state.noRegionYet ? Future.value() : timelineFetcher(u),
    clock: state.services.clock,
    budget: RateBudget(),
  )..addListener(notifyListeners);
  String? _timelineRegion;

  /// Test seam: how the region's first-data date is fetched.
  Future<RegionTimeline?> Function(String baseUrl) timelineFetcher = fetchRegionTimeline;

  double? _zoom;

  /// The resolution actually requested: res 11 with coverage v2 (one cell size, D1); on the old path the one for the map's
  /// zoom (res 9 until the map reports).
  int get effectiveRes => coverageV2 ? 11 : (_zoom == null ? 9 : coverageResForZoom(_zoom!));

  /// Called by the map as it zooms; on the old path a new resolution band re-fetches (debounced). v2 never refetches on zoom.
  void onMapZoom(double zoom) {
    _zoom = zoom;
    if (!coverageV2) _scheduleCoverageFetch();
  }

  Timer? _fetchTimer;
  void _scheduleCoverageFetch({bool immediate = false}) {
    _fetchTimer?.cancel();
    void go() {
      if (_disposed) return;
      final res = effectiveRes;
      final shown = state.networkCoverage?.grid.res;
      final asked = state.coverageQuery;
      if (!immediate && (coverageV2 || shown == res) && asked.since == _query.since && asked.source == _query.source && asked.until == _query.until) return;
      unawaited(state.refreshNetworkCoverage(query: CoverageQuery(res: res, since: _query.since, source: _query.source, until: _query.until)));
    }

    if (immediate) {
      go();
    } else {
      _fetchTimer = Timer(const Duration(milliseconds: 250), go);
    }
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _fetchTimer?.cancel();
    _boundsTimer?.cancel();
    newQuiet.dispose();
    timeline.dispose();
    mapView.dispose();
    state.removeListener(_onState);
    ActiveMapDefinition.notifier.removeListener(_onDefinition);
    MainMapFocus.overlay.removeListener(_onPlanOverlay);
    _tilesListened?.removeListener(_onTiles);
    repeaterSource.dispose();
    repeaterFeed.dispose();
    unawaited(_fixSub?.cancel());
    unawaited(_compassSub?.cancel());
    health.stop(flush: false);
    _prefs.removeListener(_syncHealth);
    if (_timings) SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    puck.dispose();
    healthTick.dispose();
    super.dispose();
  }
}
