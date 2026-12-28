// Network > Map: the live packet map with replay (AZ-3.3; website twin `/map?panel=live`, a packet's replay link
// `/map?panel=live&t=<time>&packet=<hash>`). Since build 75 on the full map engine (CoverageMap: our basemap, the Map Definition's
// `live` page preset, the Layers button and sheet for page `live`, the one legend chip, the credit line), packets are drawn as they propagate, origin to relays to observers, in the packet type colours
// (packet_type_colors.dart, the website's palette): solid for unique hops, dashed for likely ones, faint grey ghost
// segments with ghost marks for hops nobody can place (never a certain line through them), dotted for the route
// still ahead of a direct packet.
//
// One panel at the bottom (design/map_panel.dart, id `live.main`), collapsed on a phone: its header is the whole chrome
// of the map (status dot and wording, packet count, pause / play). Open, one scrolling body: the scrubber with packet
// density over the chosen window (dropping it replays from that time), the window, speed 0.25x to 8x, jump to live,
// Filters (a modal form: type, observer, My nodes), the feed, then the legend and one plain line per note that says
// honestly where the packets come from (the server's full sentence is behind "Details"). A packet drawn
// on the map is the transient panel `live.focus` above it. Nothing sits at the top of the map.
//
// Battery: the stream is dropped and nothing animates while the section is off screen (TickerMode), the app is in
// the background, or the battery mode is Saver (a banner offers "Show anyway" for this view); frames are capped at
// the battery profile's map frame rate and the ticker sleeps when nothing moves.
//
// Cost: a packet never rebuilds the map. The nodes (and their names) rebuild only when the set of nodes a packet is crossing
// changes, the packet lines and dots are their own layer listening to the controller, and the panels listen to it too; the
// CoverageMap itself is rebuilt only by what the person or the layout changes (Layers, basemap, the panel's height).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show setEquals, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../app/app_state.dart' show AppState;
import '../../../core/power_profile.dart';
import '../../../core/time_format.dart' as tf;
import '../../../core/map_styles.dart' show BaseMapStyle;
import '../../../core/region_lookup.dart';
import '../../../core/v1/seen_names.dart';
import '../../../core/v1/live_api.dart';
import '../../../core/v1/live_geometry.dart';
import '../../../core/v1/live_replay.dart';
import '../../../core/v1/network_api.dart' show NetworkReadSource;
import '../../../core/v1/nodes_api.dart'
    show NodeQuery, NodeRow, nodesApiFactory;
import '../../../core/v1/packets_api.dart'
    show packetsApiFactory, packetTypeLabel, packetTypeWireName;
import '../../app.dart';
import '../../design/anchored_sheet.dart' show MapPanelHostController;
import '../../design/app_surfaces.dart' show showAppSheet;
import '../../design/map_panel.dart';
import '../../design/tokens.dart';
import '../../map/active_map_definition.dart';
import '../../../core/map_definition_pages.dart';
import '../../map/core/map_view_controller.dart';
import '../../map/coverage_map.dart';
import '../../map/layers/app_repeater_feed.dart';
import '../../map/layers/layers_model.dart' show PageLayersModel;
import '../../map/layers/layers_sheet.dart' show showGeneratedLayersSheet;
import '../../map/layers/map_layer.dart' show MapHit, MapLayerState;
import '../../map/layers/region_borders_layer.dart' show regionBorderRings;
import '../../map/layers/registry.dart' show repeatersOn;
import '../../map/layers/repeater_map_source.dart'
    show RepeaterMapSource, kLabelsLayerId, kRosterLayerId;
import '../../map/legend_card.dart' show LegendCard, MapLegendPage, toggleMapLegendPanel;
import '../../map/legend_sheet.dart' show showMapLegend;
import '../../../core/v1/packet_paths.dart';
import '../../map/main_map_focus.dart';
import '../../map/still/paths_view.dart';
import '../../map/region_center.dart' show continentalCenter, idleMapPosition;
import '../../map/map_layers.dart' show PingColorMode;
import '../network_context.dart';
import '../packets/packet_detail_screen.dart';
import '../packets/packet_ui.dart' show ageText, snrText;
import '../retry_missing.dart';
import 'live_map_controller.dart';
import 'live_nodes_layer.dart';
import 'live_map_focus.dart';
import 'live_replay_entry.dart';
import 'packet_type_colors.dart';
import '../../map/look_marker.dart';
import '../../design/adaptive_tiles.dart';

/// Tests: how many times a Live map built its table of every known repeater position (F12).
@visibleForTesting
int liveDebugPositionTableBuilds = 0;

/// The page id the Live map's layer choices are remembered under (Map Definition page `live`).
const String kLiveLayerPage = 'live';

/// The region's box as bounds; null without a usable one.
LatLngBounds? _regionBounds(RegionIndexEntry r) {
  final b = r.bbox;
  if (b == null || b.length != 4 || !(b[0] < b[2] && b[1] < b[3])) return null;
  // A whole region fits below the first name zoom, where only the nodes a packet is crossing are drawn: an empty map on first
  // open. So the map opens on the region's middle, at most about 0.6 degree across (just past zoom 9 on a phone; build 74 opened at 9).
  const halfLon = 0.3, halfLat = 0.26;
  final midLon = (b[0] + b[2]) / 2, midLat = (b[1] + b[3]) / 2;
  final w = math.min((b[2] - b[0]) / 2, halfLon),
      h = math.min((b[3] - b[1]) / 2, halfLat);
  return LatLngBounds(
    LatLng(midLat - h, midLon - w),
    LatLng(midLat + h, midLon + w),
  );
}

/// The middle of a region's box; null without one.
LatLng? regionCentre(RegionIndexEntry r) {
  final b = r.bbox;
  if (b == null || b.length != 4) return null;
  return LatLng((b[1] + b[3]) / 2, (b[0] + b[2]) / 2);
}

/// The layers the full map shows for the network (the toolbar's "Open the full map").
const Set<String> networkMapLayers = {
  kRosterLayerId,
  'observers',
  'snrlinks',
  'estimated',
};

/// "2:02:05 PM" in the time zone the person chose (build 77: the one time formatter, core/time_format.dart).
String clockText(DateTime t) => tf.timeOfDay(t, seconds: true);

/// A moment in a window longer than a day carries its date too ("Nov 3, 2:02:05 PM").
String windowTimeText(DateTime t, String window) => window == '7d' || window == '30d' ? tf.shortDateTime(t, seconds: true) : clockText(t);

const Map<String, String> _windowLabels = {
  '1h': '1 h',
  '6h': '6 h',
  '24h': '24 h',
  '7d': '7 d',
  '30d': '30 d',
};

class NetworkLiveMap extends StatefulWidget {
  final RegionIndexEntry region;

  /// The request that opened the map (a packet to draw, a time); null = plain live.
  final NetworkRequest? request;

  /// Test seams.
  final LiveMapController? controller;
  final bool showBasemap;
  const NetworkLiveMap({
    super.key,
    required this.region,
    this.request,
    this.controller,
    this.showBasemap = true,
  });

  @override
  State<NetworkLiveMap> createState() => _NetworkLiveMapState();
}

class _NetworkLiveMapState extends State<NetworkLiveMap>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver, RetryMissing {
  late final LiveMapController _c;
  late final Ticker _ticker;

  /// The one camera of this map (CoverageMap draws on its controller).
  final MapViewController _view = MapViewController();
  MapController get _map => _view.map;
  bool _mapReady = false;
  Duration _lastFrame = Duration.zero, _lastTick = Duration.zero;
  bool _foreground = true, _visible = true, _saverOverride = false;
  NetworkFavouritesStore? _favs;
  final Map<String, GeoPoint> _observerPos = {};

  /// The region's repeaters and room servers (the `nodes` layer), drawn dim and named under the packets.
  final LiveNodeSource _nodes = LiveNodeSource();
  String? _focusError;

  /// One open panel on this map; the Live panel's resting height (the drawn packet sits on top of it).
  final MapPanelGroup _panels = MapPanelGroup();
  double? _mainExtent;

  /// The map's transient panel slot (Layers, Legend): its panels join [_panels], so the Live panel goes back to its header while
  /// one is open and they never stack. A drawn packet and the Layers panel share the same spot, so one closes the other.
  final MapPanelHostController _host = MapPanelHostController();

  /// True while the map's transient panel (Layers, Legend, a tapped map item) is open: the Live panel is hidden then, so
  /// two sheets never sit on top of each other on a phone (build 76). Closing that panel brings the Live header back.
  bool _hostOpen = false;

  /// The location button was tapped: from then on the map shows where the phone is. Live opens on the region, never on the phone.
  bool _showMe = false;

  /// What the one Layers panel reads and writes on this map (remembered under page `live`).
  PageLayersModel? _layers;
  RepeaterMapSource? _source;
  AppStateRepeaterFeed? _feed;
  AppState? _state;

  /// The paths of the packet the person opened, each in its own color; null while none is open, for one copy ("Replay on map"), and when
  /// none of its lines can be drawn. The panel over the map picks one of them.
  final ValueNotifier<PathsController?> _focusPaths = ValueNotifier(null);
  LiveV2Packet? _focusOf;

  /// The nodes a drawn packet is crossing now; the node layer listens to this, not to every packet.
  final ValueNotifier<Set<String>> _inUse = ValueNotifier(const <String>{});
  late final LatLng _centre =
      regionCentre(widget.region) ?? continentalCenter;
  late final LatLngBounds? _bounds = _regionBounds(widget.region);

  bool get _saver => PowerProfile.current.mode == BatteryMode.saver;
  bool get _active => _foreground && _visible && (!_saver || _saverOverride);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _c =
        widget.controller ??
        LiveMapController(
          baseUrl: widget.region.url,
          regionSlug: widget.region.slug,
        );
    _c.addListener(_changed);
    _ticker = createTicker(_onTick);
    PowerProfile.addListener(_powerChanged);
    _c.start();
    unawaited(untilLoaded(_loadObservers));
    unawaited(untilLoaded(_loadNodes));
    // Live does not open empty (Round 2 N-U2): the latest 20 packets, once, under "Latest packets".
    unawaited(untilLoaded(_c.loadLatest));
    LiveMapFocus.notifier.addListener(_takeFocus);
    final r = widget.request;
    if (r?.packetHash != null) unawaited(_loadFocus(r!.packetHash!, r.mapTime, observationId: r.observationId ?? LiveReplayRequests.take(r.packetHash!)));
    if (r?.packetHash == null && r?.observerId != null) _showObserver(r!.observerId!);
  }

  @override
  void didUpdateWidget(NetworkLiveMap old) {
    super.didUpdateWidget(old);
    // "Replay on map" again for the packet already open (the same map, a new request).
    final r = widget.request;
    if (!identical(r, old.request) && r?.packetHash != null) {
      final obs = r!.observationId ?? LiveReplayRequests.take(r.packetHash!);
      if (obs != null) unawaited(_loadFocus(r.packetHash!, r.mapTime, observationId: obs));
    } else if (!identical(r, old.request) && r?.observerId != null) {
      // After this frame: the filter tells the panels, and they are being built now.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showObserver(r!.observerId!);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_layers == null) {
      // The Layers model of this map: page `live`, started from the definition's `live` preset, drawing the nodes and their names.
      final s = _state = AppScope.read(context);
      final feed = _feed = AppStateRepeaterFeed(s);
      final source = _source = RepeaterMapSource(feed, clock: s.services.clock);
      _layers = PageLayersModel(
        pageId: kLiveLayerPage,
        state: s,
        repeaterSource: source,
        repeaterFeed: feed,
        mapName: 'the Live map',
        drawn: kLiveDrawnLayerIds,
        defaults: liveDefaultLayerState,
      )..addListener(_onLayersChanged);
      _host.addListener(_onHost);
    }
    final v = TickerMode.valuesOf(context).enabled;
    if (v != _visible) _visible = v;
    final f = networkFavourites(context);
    if (!identical(f, _favs)) {
      _favs?.removeListener(_favsChanged);
      _favs = f..addListener(_favsChanged);
    }
    _c.setMyNodes(myNodesOf(context));
    _updatePositions();
    _sync();
  }

  void _favsChanged() {
    if (mounted) _c.setMyNodes(myNodesOf(context));
  }

  void _powerChanged() {
    if (mounted) setState(_sync);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  void _sync() {
    _c.setActive(_active);
    _wake();
  }

  void _changed() {
    if (!mounted) return;
    _wake();
    _syncFocusPaths();
    // The panels and the packet layer listen to the controller themselves; only the nodes in use can move the node layer.
    final use = _nodesInUse();
    if (!setEquals(use, _inUse.value)) {
      _nodes.source.claimedKeys = use; // in use: a full-strength badge, never inside a cluster
      _inUse.value = use;
    }
    // A drawn packet and the Layers panel share one spot: the newest one wins.
    if (_c.focus != null && _host.isOpen) _host.close();
  }

  void _syncFocusPaths({bool placesChanged = false}) {
    final p = _c.focusObservationId == null && !_c.focusAnimating ? _c.focus : null;
    if (identical(p, _focusOf) && !placesChanged) return;
    final same = p != null && _focusOf?.hash == p.hash, old = _focusPaths.value;
    _focusOf = p;
    PathsController? next;
    if (p != null) {
      Place? place(GeoPoint? g) => g == null ? null : (lat: g.lat, lon: g.lon);
      final items = packetPathItems(
        p.paths,
        [for (final o in p.observations) (id: o.id, observer: o.observer, pathId: o.pathId, snr: o.snr)],
        origin: p.origin,
        observerPlace: (id) => place(_c.positions.observer(id)),
        nodePlace: (key) {
          final l = p.legacyPositions[key];
          return l != null ? (lat: l.$1, lon: l.$2) : place(_c.positions.node(key));
        },
      );
      if (same && old != null) {
        old.items = items; // another copy came in: what is picked stays picked
        // The observers' places come after the packet at the start: they belong in the picture too.
        if (placesChanged) _fitFocus();
        return;
      }
      next = PathsController(items);
      if (!next.anyOnMap) {
        next.dispose();
        next = null;
      }
    }
    _focusPaths.value = next;
    _framedPath = next?.one?.n;
    next?.addListener(_onPick);
    if (old != null) WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  /// The path the map is framed on; null = all of them.
  int? _framedPath;
  void _onPick() {
    final n = _focusPaths.value?.one?.n;
    if (n == _framedPath || !mounted) return;
    _framedPath = n;
    _fitFocus();
  }

  void _onLayersChanged() {
    if (mounted) setState(() {});
  }

  void _onHost() {
    if (_host.isOpen && _c.focus != null) _c.clearFocus();
    // One sheet at a time (build 76): the Live panel steps aside while Layers, the legend or a tapped map item is open.
    if (mounted && _host.isOpen != _hostOpen) setState(() => _hostOpen = _host.isOpen);
  }

  /// Runs the ticker only while something moves (it sleeps when idle).
  void _wake() {
    final need = _active && (_c.animating || _c.mode == LiveMode.replay);
    if (need && !_ticker.isActive) {
      _lastFrame = Duration.zero;
      _lastTick = Duration.zero;
      _ticker.start();
    } else if (!need && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    final fps = PowerProfile.current.mapFps.clamp(15, 120);
    final frameUs = 1000000 ~/ fps;
    if (_lastTick != Duration.zero &&
        (elapsed - _lastFrame).inMicroseconds < frameUs) {
      return;
    }
    final dt = _lastTick == Duration.zero ? Duration.zero : elapsed - _lastTick;
    _lastTick = elapsed;
    _lastFrame = elapsed;
    PowerCounters.inc(PowerCounters.mapFrame);
    _c.tick(
      dt > const Duration(milliseconds: 250)
          ? const Duration(milliseconds: 250)
          : dt,
    );
  }

  // ---- positions: the app's node roster, the hop candidates in each packet, the observer list
  //
  // Build 77 (Round 1 F12): the table of every known repeater (the 56,889-point "All MeshCore" set included) is built only when
  // the app's repeater lists themselves change, not on every dependency change of this screen; the observers' positions are read
  // live from [_observerPos], so loading them needs no new table either.
  List<Object?>? _positionsOf;
  Map<String, GeoPoint> _nodePos = const {};

  void _updatePositions() {
    final s = AppScope.maybeOf(context);
    final lists = <Object?>[s?.globalRepeaterSet.rows, s?.regionRepeaterSet.rows];
    final same = _positionsOf != null && identical(lists[0], _positionsOf![0]) && identical(lists[1], _positionsOf![1]);
    if (same) return;
    _positionsOf = lists;
    liveDebugPositionTableBuilds++;
    final nodes = <String, GeoPoint>{};
    if (s != null) {
      for (final r in [
        ...s.globalRepeaterSet.rows,
        ...s.regionRepeaterSet.rows,
      ]) {
        nodes[r.key.toLowerCase()] = GeoPoint(r.lat, r.lon);
      }
    }
    _nodePos = nodes;
    _publishPositions();
  }

  void _publishPositions() {
    _c.setPositions(
      LivePositions(
        node: (k) => _nodePos[k],
        observer: (id) =>
            _observerPos[id] ??
            _observerPos[id.toLowerCase()] ??
            _nodePos[id.toLowerCase()],
      ),
    );
    if (_focusOf != null) _syncFocusPaths(placesChanged: true);
  }

  /// The region's nodes with a position, a few pages of `GET /v1/nodes` (else today's roster). A failure (false) leaves the map as it
  /// was, the packets still draw, and it is asked again ([RetryMissing]).
  Future<bool> _loadNodes() async {
    final api = nodesApiFactory(widget.region.url);
    try {
      final rows = <NodeRow>[];
      String? cursor;
      for (var page = 0; page < 8; page++) {
        final p = await api.nodes(
          const NodeQuery(roles: {'repeater', 'room'}, hasLocation: true),
          cursor: cursor,
          limit: 200,
        );
        rows.addAll(p.rows);
        cursor = p.next;
        if (cursor == null) break;
      }
      if (mounted) setState(() => _nodes.setNodes(rows));
      return true;
    } catch (_) {
      return false; // no nodes drawn; the feed and the packets are unaffected
    } finally {
      api.close();
    }
  }

  /// Keys of the nodes a drawn packet is crossing now (the focused packet and the ones animating): drawn solid and named from
  /// zoom 9 (the label spec's "relaying in Live").
  Set<String> _nodesInUse() {
    final keys = <String>{};
    void add(LiveDrawing? d) {
      if (d == null) return;
      for (final m in d.marks) {
        final id = m.id;
        if (id != null && id.isNotEmpty) keys.add(id.toLowerCase());
      }
    }

    // The paths of an open packet name their own repeaters.
    if (_focusPaths.value == null) add(_c.focusDrawing);
    for (final a in _c.animations) {
      add(a.drawing);
    }
    return keys;
  }

  /// "Show on the live map" of an observer: only what it hears, and the map on it as soon as its place is known.
  String? _goToObserver;
  void _showObserver(String id) {
    _goToObserver = id;
    _c.setFilter(LiveFilter(observerId: id));
    _moveToObserver();
  }

  void _moveToObserver() {
    final p = _observerPos[_goToObserver];
    if (p == null || !mounted) return;
    _goToObserver = null;
    LiveMapFocus.request(LatLng(p.lat, p.lon), 12);
  }

  Future<bool> _loadObservers() async {
    final api = nodesApiFactory(widget.region.url);
    try {
      final page = await api.observers();
      for (final o in page.rows) {
        if (o.position != null) {
          _observerPos[o.id] = GeoPoint(o.position!.lat, o.position!.lon);
        }
      }
      if (mounted) _publishPositions();
      _moveToObserver();
      return true;
    } catch (_) {
      return false; // observers without positions are simply not drawn; the feed still lists who heard each packet
    } finally {
      api.close();
    }
  }

  Future<void> _loadFocus(String hash, DateTime? at, {String? observationId}) async {
    final api = packetsApiFactory(widget.region.url);
    try {
      final d = await api.detail(hash);
      if (!mounted) return;
      final p = LiveV2Packet.fromDetail(d.detail, fallbackTime: at);
      if (observationId != null) {
        _c.replayReception(p, observationId);
      } else {
        _c.showPacket(p);
      }
      _fitFocus();
    } on V1Error catch (e) {
      if (mounted) {
        setState(
          () => _focusError = e.notFound
              ? 'That packet is not on record here.'
              : e.message,
        );
      }
    } finally {
      api.close();
    }
  }

  /// The body of the drawn packet's panel: measured, because one picked path makes it taller than all of them.
  final _focusBody = GlobalKey();

  /// Frames the drawn packet above its panel, once that panel has its new height.
  void _fitFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _fitFocusNow());
    WidgetsBinding.instance.scheduleFrame();
  }

  void _fitFocusNow() {
    if (!mounted) return;
    final d = _c.focusDrawing;
    if (d == null || !_mapReady) return;
    final paths = _focusPaths.value;
    final pts = paths?.framed ?? [for (final p in d.points) LatLng(p.lat, p.lon)];
    if (pts.isEmpty) return;
    if (pts.length == 1) {
      _map.move(pts.first, 12);
    } else {
      final top = paths == null ? 40.0 : 90.0;
      // The two panels under the map, and room for the name under a pin. A low screen keeps a strip of map.
      final under = (_mainExtent ?? kMapPanelHeader) + kMapPanelHeader + (_focusBody.currentContext?.size?.height ?? 90) + 40;
      _map.fitCamera(
        CameraFit.coordinates(
          coordinates: pts,
          padding: EdgeInsets.fromLTRB(40, top, 40, math.max(0, math.min(under, _map.camera.nonRotatedSize.height - top - 80))),
          maxZoom: 13,
        ),
      );
    }
  }

  /// "Open the map" from a small map on a Network page: look at that spot (Round 1 N6).
  void _takeFocus() {
    if (!_mapReady || !mounted || LiveMapFocus.notifier.value == null) return;
    final (at, zoom) = LiveMapFocus.take()!;
    _map.move(at, zoom);
  }

  @override
  void dispose() {
    LiveMapFocus.notifier.removeListener(_takeFocus);
    WidgetsBinding.instance.removeObserver(this);
    PowerProfile.removeListener(_powerChanged);
    _favs?.removeListener(_favsChanged);
    _c.removeListener(_changed);
    _ticker.dispose();
    if (widget.controller == null) _c.dispose();
    _host.removeListener(_onHost);
    _host.dispose();
    _layers?.dispose();
    _source?.dispose();
    _feed?.dispose();
    _inUse.dispose();
    _focusPaths.value?.dispose();
    _focusPaths.dispose();
    _nodes.dispose();
    _view.dispose();
    _panels.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- drawing

  /// The packet lines and dots: their own layer, listening to the controller, so a packet never rebuilds the map or the nodes.
  Widget _packetLayer() => ListenableBuilder(
    listenable: _c,
    builder: (context, _) => _packets(context),
  );

  /// The nodes and their names (under the packets): rebuilt when the set of nodes in use, the layers or the basemap change.
  Widget _nodeLayer(
    MapLayerState layers,
    Brightness brightness,
    BaseMapStyle style,
    ValueChanged<MapHit> onHit,
    NameRoom names,
  ) {
    if (!repeatersOn(layers)) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([_inUse, _focusPaths]),
      builder: (context, _) => Stack(
        fit: StackFit.expand,
        children: liveNodeLayers(
          nodes: _nodes,
          inUse: _inUse.value,
          style: style,
          brightness: brightness,
          showNames: layers.isOn(kLabelsLayerId) && _focusPaths.value == null,
          onHit: onHit,
          names: names,
        ),
      ),
    );
  }

  /// The open packet's paths, over the others.
  Widget _pathsLayer() => ValueListenableBuilder<PathsController?>(
    valueListenable: _focusPaths,
    builder: (context, paths, _) => paths == null ? const SizedBox.shrink() : PathsLayer(key: const Key('live-map-paths'), paths: paths),
  );

  Widget _packets(BuildContext context) {
    final lines = <Polyline>[];
    final circles = <CircleMarker>[];
    final ghost = ghostColor(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final dot = dark ? Colors.white : Colors.black87;

    final marks = <Marker>[];

    void draw(LiveDrawing d, Color color, double progress, double alpha, String originRole) {
      for (final s in d.segments) {
        if (progress <= s.step) continue;
        final f = (progress - s.step).clamp(0.0, 1.0);
        final end = s.a.lerp(s.b, f);
        final pts = [LatLng(s.a.lat, s.a.lon), LatLng(end.lat, end.lon)];
        switch (s.style) {
          case SegmentStyle.solid:
            lines.add(
              Polyline(
                points: pts,
                color: color.withValues(alpha: 0.25 * alpha),
                strokeWidth: 6,
                strokeCap: StrokeCap.round,
              ),
            );
            lines.add(
              Polyline(
                points: pts,
                color: color.withValues(alpha: 0.9 * alpha),
                strokeWidth: 2.5,
              ),
            );
          case SegmentStyle.dashed:
            lines.add(
              Polyline(
                points: pts,
                color: color.withValues(alpha: 0.85 * alpha),
                strokeWidth: 2,
                pattern: StrokePattern.dashed(segments: const [8, 6]),
              ),
            );
          case SegmentStyle.ghost:
            lines.add(
              Polyline(
                points: pts,
                color: ghost.withValues(alpha: 0.45 * alpha),
                strokeWidth: 1.5,
                pattern: StrokePattern.dashed(segments: const [4, 6]),
              ),
            );
          case SegmentStyle.ahead:
            lines.add(
              Polyline(
                points: pts,
                color: color.withValues(alpha: 0.7 * alpha),
                strokeWidth: 2,
                pattern: const StrokePattern.dotted(),
              ),
            );
        }
        if (f < 1 && s.style != SegmentStyle.ghost) {
          circles.add(
            CircleMarker(
              point: pts.last,
              radius: 4,
              color: dot.withValues(alpha: alpha),
              borderColor: color,
              borderStrokeWidth: 2,
            ),
          );
        }
      }
      // The nodes along the way are the person's icon set (MAP: one engine): the origin in its own role and the hops as repeaters,
      // ringed in the packet type colour; the observers that heard it are the set's observer; a hop nobody can place is the set's
      // unknown dot, faint.
      for (final m in d.marks) {
        if (m.kind == MarkKind.ghost && progress <= m.step) continue;
        final p = LatLng(m.point.lat, m.point.lon);
        final Widget symbol = switch (m.kind) {
          MarkKind.ghost => LookMarker(role: 'unknown', freshness: 'stale', opacity: 0.6 * alpha),
          MarkKind.observer => LookMarker(role: 'observer', opacity: alpha),
          MarkKind.origin => LookMarker(role: originRole, ring: color, opacity: alpha),
          MarkKind.hop => LookMarker(role: 'repeater', ring: color, opacity: alpha),
          MarkKind.likelyHop => LookMarker(role: 'repeater', freshness: 'recent', ring: color, opacity: 0.5 * alpha),
        };
        marks.add(Marker(point: p, width: 30, height: 30, child: IgnorePointer(child: Center(child: symbol))));
      }
    }

    // Reduce Motion (Round 1 F11): a packet's whole path is drawn at once and only fades; a replayed copy is drawn whole.
    final still = MediaQuery.disableAnimationsOf(context);
    final fd = _c.focusDrawing;
    if (fd != null && _focusPaths.value == null) draw(fd, packetTypeColor(context, _c.focus!.type), still ? 1e9 : (_c.focusProgress ?? 1e9), 1, liveOriginRole(_c.focus!.origin?.role));
    // Map round 2 (Dec 13 2026, Andy: "when i click a path, i want to see that path on a map not all the others"): with a packet open,
    // every other packet fades to a trace, the same rule as the website's Live.
    final others = fd != null ? 0.15 : 1.0;
    for (final a in _c.animations) {
      final (prog, alpha) = _c.progressOf(a);
      draw(a.drawing, packetTypeColor(context, a.packet.type), still ? 1e9 : prog, alpha * others, liveOriginRole(a.packet.origin?.role));
    }
    // The lines and dots stay the picture (the nodes are drawn under them, MAP slices 2 and 3).
    return Stack(
      fit: StackFit.expand,
      children: [
        PolylineLayer(key: const Key('live-map-lines'), polylines: lines),
        MarkerLayer(key: const Key('live-map-marks'), markers: marks),
        CircleLayer(key: const Key('live-map-heads'), circles: circles),
      ],
    );
  }

  // ---------------------------------------------------------------- UI
  //
  // One panel (rules in design/map_panel.dart). Collapsed, the whole chrome of the Live map is its 56 pt header: the status
  // dot and wording, the packet count, play / pause. Nothing sits at the top of the map. Open: notes, the scrubber, the
  // window, speed, Filters (a modal form), the full map, and the feed. A drawn packet is the transient panel above it.

  @override
  Widget build(BuildContext context) {
    final model = _layers!;
    final st = _showMe ? AppScope.of(context) : _state!;
    final layers = model.layerState;
    final base = model.baseStyle;
    final brightness = Theme.of(context).brightness;
    final rest =
        _mainExtent ?? kMapPanelHeader + MediaQuery.paddingOf(context).bottom;
    final preset = ActiveMapDefinition.current.hasPages
        ? ActiveMapDefinition.current.pagePreset(kLiveLayerPage)
        : null;
    return MapPanelScope(
      group: _panels,
      child: Stack(
        key: const Key('live-map'),
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: CoverageMap(
              key: const Key('live-map-canvas'),
              viewController: _view,
              pings: const [],
              follow: false,
              position: _showMe ? idleMapPosition(st) : null,
              onLocate: () {
                setState(() => _showMe = true);
                unawaited(st.locateNow());
              },
              locating: _showMe && st.locating,
              fallbackCenter: _centre,
              fallbackBounds: _bounds,
              showTiles: widget.showBasemap ? null : false,
              layerState: layers,
              baseStyle: base,
              panelHost: _host,
              // While a transient panel is open it sits at the bottom of the map, in the Live panel's place.
              panelInset: _hostOpen ? MediaQuery.paddingOf(context).bottom : null,
              onLayers: () =>
                  showGeneratedLayersSheet(context, model, host: _host),
              // The same compact chip as Drive (Round 1 F4) and the one shared Legend panel, with Live's packet colours and lines.
              legend: LegendCard(
                key: const Key('live-legend-card'),
                on: layers.on,
                meta: st.coverageV2 ? st.coverageMeta : null,
                drivePanel: false,
                compact: true,
                page: MapLegendPage.live,
                onOpen: _toggleLegend,
              ),
              // Measured coverage on Live (Round 1 decision 4): opt-in, off by default, Live's own switch.
              coverageV2: st.coverageV2 && layers.isOn('measured')
                  ? CoverageV2Inputs(tiles: st.coverageTiles, meta: st.coverageMeta, drawTiles: !st.coverageTiles.offline, fetchCell: st.coverageCell)
                  : null,
              openLegend: () =>
                  showMapLegend(context, pingColors: PingColorMode.snr),
              // The region's border, only when the definition's `live` page has it (a definition without pages draws none, as in build 74).
              regionBorders: preset?.has('borders') == true
                  ? regionBorderRings(widget.region)
                  : const [],
              // The nodes hit-test through the map's own resolver: a tapped node opens the same repeater panel as on Drive.
              hitLayers: (onHit, names) => [
                _nodeLayer(layers, brightness, base, onHit, names),
                _packetLayer(),
                _pathsLayer(),
              ],
              bottomClearance: rest,
              // A tap on empty map closes the transient panel (the drawn packet).
              onMapTap: (_) {
                if (_c.focus != null) _c.clearFocus();
              },
              onMapReady: () {
                _mapReady = true;
                if (_c.focus != null) _fitFocus();
                _takeFocus();
              },
            ),
          ),
          // The panels listen to the controller themselves: a packet rebuilds them, never the map.
          ListenableBuilder(
            listenable: _c,
            builder: (context, _) => Positioned.fill(
              // Kept in the tree (its state and the stream stay), not drawn and not touchable while another sheet is open.
              child: Offstage(
                key: const Key('live-panel-offstage'),
                offstage: _hostOpen,
                child: _mainPanel(context),
              ),
            ),
          ),
          ListenableBuilder(
            listenable: _c,
            builder: (context, _) => switch (_c.focus) {
              final focus? => Positioned.fill(
                bottom: rest,
                child: _focusPanel(context, focus),
              ),
              null => const SizedBox.shrink(),
            },
          ),
        ],
      ),
    );
  }

  /// The legend as the map's transient panel (a second tap on the chip closes it): the one Legend panel of every map.
  void _toggleLegend() {
    final s = _state!, model = _layers!;
    toggleMapLegendPanel(
      host: _host,
      listenable: Listenable.merge([model, s]),
      on: () => model.layerState.on,
      meta: () => s.coverageV2 ? s.coverageMeta : null,
      drivePanel: () => false,
      page: MapLegendPage.live,
    );
  }

  (String, Color) _status(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_saver && !_saverOverride) return ('Paused in Saver mode', cs.outline);
    if (!_foreground) return ('Paused (app in background)', cs.outline);
    switch (_c.mode) {
      case LiveMode.paused:
        return (
          _c.missedWhilePaused > 0
              ? 'Paused · +${_c.missedWhilePaused} new'
              : 'Paused',
          cs.outline,
        );
      case LiveMode.replay:
        final c = _c.replayClock;
        return (
          'Replay ${replaySpeedLabel(_c.speed)} · ${c == null ? '' : windowTimeText(c.playhead, _c.window)}',
          cs.primary,
        );
      case LiveMode.live:
        break;
    }
    return switch (_c.streamState) {
      NetLiveState.live => (
        _c.filter.observerId != null
            ? 'Live · heard by ${SeenNames.of(_c.filter.observerId!) ?? 'one observer'}'
            // The stream counts our own observers only. In a region that has none, packets still come in from outside feeds:
            // "0 observers" would be wrong there. The website leaves it out too.
            : (_c.observersOnline ?? 0) == 0
            ? 'Live'
            : 'Live · ${_c.observersOnline} ${_c.observersOnline == 1 ? 'observer' : 'observers'}',
        cs.primary,
      ),
      NetLiveState.connecting ||
      NetLiveState.idle => ('Connecting', cs.outline),
      NetLiveState.reconnecting => ('Reconnecting…', cs.error),
      NetLiveState.paused => ('Paused', cs.outline),
    };
  }

  Widget _mainPanel(BuildContext context) {
    final (label, color) = _status(context);
    final paused = _c.mode == LiveMode.paused;
    final feed = _c.feed;
    return MapPanel(
      id: 'live.main',
      title: label,
      headerKey: const Key('live-panel-header'),
      leading: Icon(Icons.circle, size: 10, color: color),
      // The panel's own content count (rule 8), never a message count; "· filtered" while filters are on (Round 2 N-U7).
      status: Text(
        _countText(feed.length),
        key: const Key('live-map-count'),
      ),
      action: IconButton(
        key: Key(paused ? 'live-map-play' : 'live-map-pause'),
        tooltip: paused ? 'Play' : 'Pause',
        constraints: const BoxConstraints(
          minWidth: Hit.min,
          minHeight: Hit.min,
        ),
        icon: Icon(paused ? Icons.play_arrow : Icons.pause),
        onPressed: paused ? _c.play : _c.pause,
      ),
      onExtent: (e) => setState(() => _mainExtent = e),
      child: _body(context, label, feed),
    );
  }

  String _countText(int n) => '$n packet${n == 1 ? '' : 's'}${_c.filter.isEmpty ? '' : ' · filtered'}';

  /// What the panel says under the feed: (the one plain line, the full text behind "Details" or null).
  List<(String, String?)> _notes() {
    (String, String?) brief(String full) {
      // First sentence; the rest is behind Details.
      final m = RegExp(r'^(.+?[.!?])\s+(?=\S)').firstMatch(full);
      return m == null ? (full, null) : (m.group(1)!, full);
    }

    return [
      if (_c.source == NetworkReadSource.legacy)
        (
          'Unresolved hops are not drawn.',
          "Today's live feed: only hops the server could place are sent, so unresolved hops are not drawn.",
        ),
      // The server's sentence is internals (counts, thresholds): one plain line, the sentence behind Details.
      if (_c.nodeListTrusted == false)
        (
          'Paths are hidden: not enough hops match known nodes yet.',
          _c.nodeListReason,
        ),
      if (_c.note case final n?) brief(n),
      if (_c.replayError case final n?) brief(n),
      if (_focusError case final n?) brief(n),
    ];
  }

  /// Body order (small screen, the feed is what the person opened the panel for): scrubber, window, controls, feed, then
  /// the legend and the notes. One scroll view, so everything is reachable above the tab bar.
  Widget _body(BuildContext context, String label, List<LiveV2Packet> feed) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final now = DateTime.now().toUtc();
    final count = _countText(feed.length);
    return LayoutBuilder(
      builder: (context, box) => CustomScrollView(
        key: const Key('live-panel-body'),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              Layout.screenMargin,
              0,
              Layout.screenMargin,
              4,
            ),
            sliver: SliverList.list(
              children: [
                // The header's wording in full, only when the header had to cut it.
                if (!mapPanelTitleFits(
                  context,
                  width: box.maxWidth,
                  title: label,
                  status: count,
                  leading: true,
                  action: true,
                ))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      label,
                      key: const Key('live-map-status'),
                      style: t.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                if (_saver && !_saverOverride)
                  Row(
                    key: const Key('live-saver-banner'),
                    children: [
                      Expanded(
                        child: Text(
                          'Saver mode stops the live map to save battery.',
                          style: t.textTheme.bodySmall,
                        ),
                      ),
                      TextButton(
                        key: const Key('live-saver-override'),
                        onPressed: () => setState(() {
                          _saverOverride = true;
                          _sync();
                        }),
                        child: const Text('Show anyway'),
                      ),
                    ],
                  ),
                _Scrubber(controller: _c),
                const SizedBox(height: 4),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Text(
                          'Look back',
                          style: t.textTheme.labelMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                      for (final w in liveWindows.keys)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            key: Key('live-window-$w'),
                            label: Text(_windowLabels[w] ?? w),
                            selected: _c.window == w,
                            // Selected = teal comes from the app's chip theme (build 77, N-V3), as on every tab.
                            onSelected: (_) => unawaited(_c.setWindow(w)),
                          ),
                        ),
                    ],
                  ),
                ),
                // Wrap, not Row: at large text sizes the controls take a second line instead of clipping.
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    // Speed changes a replay only, so it shows only in replay (Round 2 N-U6).
                    if (_c.mode == LiveMode.replay || (_c.mode == LiveMode.paused && _c.replayClock != null))
                    TextButton(
                      key: const Key('live-map-speed'),
                      onPressed: _cycleSpeed,
                      child: Text(
                        'Speed ${replaySpeedLabel(_c.speed)}',
                        semanticsLabel:
                            'Replay speed ${_c.speed} times. Tap to change',
                      ),
                    ),
                    if (_c.mode != LiveMode.live)
                      TextButton.icon(
                        key: const Key('live-map-jump-live'),
                        icon: const Icon(Icons.skip_next),
                        label: const Text('Live'),
                        onPressed: _c.jumpToLive,
                      ),
                    TextButton.icon(
                      key: const Key('live-map-filters'),
                      icon: Icon(
                        _c.filter.isEmpty
                            ? Icons.filter_list
                            : Icons.filter_list_alt,
                      ),
                      label: Text(
                        _c.filter.isEmpty ? 'Filters' : 'Filters on',
                      ),
                      onPressed: () => _openFilters(context),
                    ),
                    TextButton.icon(
                      key: const Key('live-map-open-full'),
                      icon: const Icon(Icons.layers_outlined),
                      label: const Text('Coverage map'),
                      onPressed: () {
                        final c = regionCentre(widget.region);
                        if (c != null) {
                          MainMapFocus.request(
                            c,
                            10,
                            showLayers: networkMapLayers,
                          );
                        }
                        ShellController.of(context)?.openDrive();
                      },
                    ),
                  ],
                ),
                Semantics(
                  header: true,
                  child: Text(
                    // The heading says what a tap does (one line: the first packet stays on screen on a small phone).
                    feed.isEmpty
                        ? (_c.latestLoading ? 'Loading the latest packets' : 'Waiting for packets')
                        : 'Latest packets · tap one for details',
                    key: const Key('live-feed-heading'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.textTheme.titleSmall,
                  ),
                ),
                // With nothing yet: what to expect, or that the filters are why.
                if (feed.isEmpty)
                  Text(
                    _c.filter.isEmpty
                        ? 'Radio messages show here as observers in this region hear them. A quiet region can take a few minutes.'
                        : 'Nothing matches your filters yet. Tap Filters to change them.',
                    key: const Key('live-feed-hint'),
                    style: t.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          SliverList.builder(
            key: const Key('live-feed-list'),
            itemCount: feed.length,
            itemBuilder: (ctx, i) => _FeedRow(
              packet: feed[i],
              now: now,
              onOpen: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => NetworkPacketScreen(
                    baseUrl: widget.region.url,
                    regionSlug: widget.region.slug,
                    hash: feed[i].hash,
                  ),
                ),
              ),
              onDraw: () {
                _c.showPacket(feed[i]);
                _fitFocus();
              },
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              Layout.screenMargin,
              8,
              Layout.screenMargin,
              12,
            ),
            sliver: SliverList.list(
              children: [
                const _Legend(),
                for (final (i, n) in _notes().indexed)
                  _Note(key: Key('live-note-$i'), summary: n.$1, details: n.$2),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The drawn packet: a transient panel above the Live panel. Closed with its X or a tap on empty map.
  Widget _focusPanel(BuildContext context, LiveV2Packet p) {
    final t = Theme.of(context);
    final d = _c.focusDrawing!;
    // One copy ("Replay on map"): who heard it; the whole packet: how many heard it.
    final one = _c.focusObservationId != null && p.observations.length == 1;
    final paths = _focusPaths.value;
    final heard = one ? 'Heard by ${p.observations.single.observer.name}' : '${p.observations.length} heard';
    return MapPanel(
      key: const Key('live-focus-card'),
      id: 'live.focus',
      title: '${packetTypeLabel(p.typeName)} · ${p.hash.substring(0, 8)}',
      leading: Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: packetTypeColor(context, p.type),
          shape: BoxShape.circle,
        ),
      ),
      status: Text(one ? '1 copy' : heard),
      bottomSafe: false,
      onClose: _c.clearFocus,
      closeKey: const Key('live-focus-close'),
      child: Padding(
        key: _focusBody,
        padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, 4, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (paths != null) ...[PathPicker(paths: paths), PathCaption(paths: paths), const SizedBox(height: 4)],
        Wrap(
          // One line when it fits; the buttons go under the text on a narrow phone or with large text.
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text(
              [
                heard,
                if (paths != null && p.paths.length > 1) '${p.paths.length} paths',
                if (d.unplaced > 0)
                  '${d.unplaced} hop${d.unplaced == 1 ? '' : 's'} not placed',
                if (d.isEmpty) 'no known positions to draw',
              ].join(' · '),
              style: t.textTheme.bodySmall,
            ),
            Wrap(
              children: [
                if (one)
                  TextButton(
                    key: const Key('live-focus-play-again'),
                    onPressed: _c.playFocusAgain,
                    child: const Text('Play again'),
                  ),
                TextButton(
                  key: const Key('live-focus-replay'),
                  onPressed: () {
                    final at = p.firstSeen.subtract(const Duration(seconds: 30));
                    _c.clearFocus();
                    unawaited(_c.replayFrom(at));
                  },
                  child: const Text('Replay here'),
                ),
              ],
            ),
          ],
        ),
        ]),
      ),
    );
  }

  void _cycleSpeed() {
    final i = replaySpeeds.indexOf(_c.speed);
    _c.setSpeed(replaySpeeds[(i + 1) % replaySpeeds.length]);
  }

  /// Filters are a form: a modal sheet (rule 9).
  void _openFilters(BuildContext context) {
    final observers = <String, String>{};
    for (final p in _c.allPackets) {
      for (final o in p.observations) {
        observers[o.observer.id] = o.observer.name;
      }
    }
    final chosen = _c.filter.observerId;
    if (chosen != null) observers.putIfAbsent(chosen, () => SeenNames.of(chosen) ?? 'This observer');
    showAppSheet<void>(
      context,
      detents: const [0.6, 0.92],
      builder: (ctx, sc) => ListenableBuilder(
        listenable: _c,
        builder: (ctx, _) =>
            _FilterSheet(controller: sc, live: _c, observers: observers),
      ),
    );
  }
}

/// One plain line (two at most) about where the packets come from; the server's full sentence is behind "Details".
class _Note extends StatefulWidget {
  final String summary;
  final String? details;
  const _Note({super.key, required this.summary, this.details});
  @override
  State<_Note> createState() => _NoteState();
}

class _NoteState extends State<_Note> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final details = widget.details;
    final has =
        details != null &&
        details.trim().isNotEmpty &&
        details.trim() != widget.summary.trim();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.textTheme.bodySmall,
                ),
              ),
              if (has)
                TextButton(
                  key: const Key('live-note-details'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(Hit.min, Hit.min),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => setState(() => _open = !_open),
                  child: Text(
                    _open ? 'Hide' : 'Details',
                    semanticsLabel: _open
                        ? 'Hide details'
                        : 'Details: ${widget.summary}',
                  ),
                ),
            ],
          ),
          if (has && _open)
            Text(
              details,
              key: const Key('live-note-full'),
              style: t.textTheme.bodySmall?.copyWith(
                color: t.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.labelSmall?.copyWith(
      color: t.colorScheme.onSurfaceVariant,
    );
    return Semantics(
      label: 'Path lines: solid, known hop. Dashed, likely hop. Faint dotted, hop nobody can place.',
      excludeSemantics: true,
      child: Wrap(
        spacing: 12,
        runSpacing: 2,
        children: [
          // The same words as the Legend panel and the definition's legend.live (one wording per state, Round 1 N2).
          Text('━ Known hop', style: muted),
          Text('╌ Likely hop', style: muted),
          Text(
            '┈ Hop nobody can place',
            style: muted?.copyWith(color: ghostColor(context)),
          ),
        ],
      ),
    );
  }
}

/// The density bars and the playhead; drag and drop to replay from a time.
class _Scrubber extends StatefulWidget {
  final LiveMapController controller;
  const _Scrubber({required this.controller});
  @override
  State<_Scrubber> createState() => _ScrubberState();
}

class _ScrubberState extends State<_Scrubber> {
  double? _drag; // 0..1 while dragging

  LiveMapController get c => widget.controller;

  double _playheadFrac() {
    final (from, to) = c.windowRange();
    if (c.mode == LiveMode.live) return 1;
    final at = c.replayClock?.playhead ?? to;
    return (at.difference(from).inMilliseconds /
            to.difference(from).inMilliseconds)
        .clamp(0.0, 1.0);
  }

  DateTime _timeAt(double f) {
    final (from, to) = c.windowRange();
    return from.add(
      Duration(milliseconds: (to.difference(from).inMilliseconds * f).round()),
    );
  }

  void _drop(double f) {
    setState(() => _drag = null);
    if (f >= 0.995) {
      c.jumpToLive();
    } else {
      unawaited(c.replayFrom(_timeAt(f)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final frac = _drag ?? _playheadFrac();
    final label = _drag != null
        ? clockText(_timeAt(_drag!))
        : (c.mode == LiveMode.live ? 'Live' : clockText(_timeAt(frac)));
    return Semantics(
      key: const Key('live-map-scrubber'),
      slider: true,
      label: 'Replay time, drag to replay from a moment',
      value: label,
      increasedValue: clockText(_timeAt((frac + 0.05).clamp(0, 1))),
      decreasedValue: clockText(_timeAt((frac - 0.05).clamp(0, 1))),
      onIncrease: () => _drop((frac + 0.05).clamp(0.0, 1.0)),
      onDecrease: () => _drop((frac - 0.05).clamp(0.0, 1.0)),
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          double f(Offset p) => (p.dx / w).clamp(0.0, 1.0);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (d) =>
                setState(() => _drag = f(d.localPosition)),
            onHorizontalDragUpdate: (d) =>
                setState(() => _drag = f(d.localPosition)),
            onHorizontalDragEnd: (_) => _drop(_drag ?? 1),
            onTapUp: (d) => _drop(f(d.localPosition)),
            child: SizedBox(
              height: 44,
              child: CustomPaint(
                painter: _DensityPainter(
                  counts:
                      c.density?.counts.map((e) => e.$2).toList() ?? const [],
                  playhead: frac,
                  bar: t.colorScheme.primary.withValues(alpha: 0.45),
                  head: t.colorScheme.onSurface,
                  base: t.colorScheme.outlineVariant,
                ),
                // The strip is 44 high: its two small labels stop growing at 1.3 so they never cover the bars.
                child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Says what the bars are for: a first-time user does not know this strip can be dragged.
                    Expanded(
                      child: Text(
                        c.density == null && !c.densityLoading
                            ? 'Drag to replay · no activity chart yet'
                            : 'Activity · drag to replay',
                        key: const Key('live-scrubber-hint'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.labelSmall?.copyWith(
                          color: t.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Text(label, style: t.textTheme.labelSmall),
                    ),
                  ],
                )),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DensityPainter extends CustomPainter {
  final List<int> counts;
  final double playhead;
  final Color bar, head, base;
  const _DensityPainter({
    required this.counts,
    required this.playhead,
    required this.bar,
    required this.head,
    required this.base,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final top = 14.0;
    final h = size.height - top;
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      Paint()..color = base,
    );
    if (counts.isNotEmpty) {
      final mx = counts.fold<int>(1, math.max);
      final bw = size.width / counts.length;
      final p = Paint()..color = bar;
      for (var i = 0; i < counts.length; i++) {
        final bh = counts[i] / mx * h;
        if (bh <= 0) continue;
        canvas.drawRect(
          Rect.fromLTWH(
            i * bw + 0.5,
            size.height - bh,
            math.max(1, bw - 1),
            bh,
          ),
          p,
        );
      }
    }
    final x = playhead * size.width;
    canvas.drawLine(
      Offset(x, top - 2),
      Offset(x, size.height),
      Paint()
        ..color = head
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_DensityPainter old) =>
      old.counts != counts || old.playhead != playhead || old.bar != bar;
}

class _FeedRow extends StatelessWidget {
  final LiveV2Packet packet;
  final DateTime now;
  final VoidCallback onOpen, onDraw;
  const _FeedRow({
    required this.packet,
    required this.now,
    required this.onOpen,
    required this.onDraw,
  });

  @override
  Widget build(BuildContext context) {
    final p = packet;
    final text = p.message?.hidden == true
        ? 'Message hidden by a moderator'
        : p.message?.text;
    return AppListTile(
      key: Key('live-feed-row-${p.hash}'),
      leading: Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: packetTypeColor(context, p.type),
          shape: BoxShape.circle,
        ),
      ),
      title: Text(
        p.origin?.name != null
            ? '${packetTypeLabel(p.typeName)}: ${p.origin!.name}'
            : (p.channel != null
                  ? '${packetTypeLabel(p.typeName)} on ${p.channel!.label}'
                  : packetTypeLabel(p.typeName)),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (text != null)
            (text.length > 60 ? '${text.substring(0, 60)}…' : text),
          [
            ageText(p.firstSeen, now),
            '${p.hops} hop${p.hops == 1 ? '' : 's'}',
            'heard by ${p.observations.length}',
            if (p.bestSnr != null) snrText(p.bestSnr),
          ].join(' · '),
        ].join('\n'),
      ),
      isThreeLine: text != null,
      onTap: onOpen,
      // A labelled button, not a bare icon: it says what it does (the row itself opens the packet).
      trailing: TextButton.icon(
        key: Key('live-feed-draw-${p.hash}'),
        style: TextButton.styleFrom(
          minimumSize: const Size(Hit.min, Hit.min),
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        icon: const Icon(Icons.route, size: 18),
        label: const Text('Map', semanticsLabel: 'Draw its path on the map'),
        onPressed: onDraw,
      ),
    );
  }
}

/// The icon set role of a packet's origin (`PacketNode.role`): a role the set draws, else `unknown`.
@visibleForTesting
String liveOriginRole(String? role) => const {'repeater', 'room', 'companion', 'sensor'}.contains(role) ? role! : 'unknown';

class _FilterSheet extends StatelessWidget {
  final ScrollController controller;
  final LiveMapController live;
  final Map<String, String> observers;
  const _FilterSheet({
    required this.controller,
    required this.live,
    required this.observers,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final f = live.filter;
    return ListView(
      key: const Key('live-filter-sheet'),
      controller: controller,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text('Filters', style: t.textTheme.titleLarge)),
              ),
            ),
            if (!f.isEmpty)
              TextButton(
                key: const Key('live-filter-clear'),
                onPressed: () => live.setFilter(LiveFilter.none),
                child: const Text('Clear filters'),
              ),
            TextButton(
              key: const Key('live-filter-done'),
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Text('Done'),
            ),
          ],
        ),
        // Every change applies at once: the count says what the map and the feed now show.
        Text(
          f.isEmpty
              ? 'Showing every packet.'
              : 'Showing ${live.feed.length} of ${live.allPackets.length} packets.',
          key: const Key('live-filter-count'),
          style: t.textTheme.bodySmall?.copyWith(
            color: t.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        AppSwitchListTile(
          key: const Key('live-filter-mine'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Only my nodes'),
          subtitle: Text(
            live.myNodes.isEmpty
                ? 'Star nodes or observers under Nodes, or claim your radio, to use this.'
                : 'Only packets from, through or heard by your starred and claimed nodes.',
          ),
          value: f.myNodesOnly,
          onChanged: (v) => live.setFilter(f.copyWith(myNodesOnly: v)),
        ),
        const SizedBox(height: 8),
        Text('Packet types', style: t.textTheme.titleSmall),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final ty in livePacketTypes)
              FilterChip(
                key: Key('live-filter-type-$ty'),
                avatar: CircleAvatar(
                  backgroundColor: packetTypeColor(context, ty),
                  radius: 6,
                ),
                label: Text(packetTypeLabel(packetTypeWireName(ty))),
                selected: f.types.contains(ty),
                onSelected: (on) => live.setFilter(
                  f.copyWith(
                    types: on ? {...f.types, ty} : ({...f.types}..remove(ty)),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text('Heard by', style: t.textTheme.titleSmall),
        if (observers.isEmpty)
          Text(
            'Observers appear here once packets arrive.',
            style: t.textTheme.bodySmall,
          ),
        RadioGroup<String?>(
          groupValue: f.observerId,
          onChanged: (v) => live.setFilter(
            v == null
                ? f.copyWith(clearObserver: true)
                : f.copyWith(observerId: v),
          ),
          child: Column(
            children: [
              if (observers.isNotEmpty)
                const RadioListTile<String?>(
                  key: Key('live-filter-observer-all'),
                  contentPadding: EdgeInsets.zero,
                  title: Text('All observers'),
                  value: null,
                ),
              for (final e in observers.entries)
                RadioListTile<String?>(
                  key: Key('live-filter-observer-${e.key}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(e.value),
                  value: e.key,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
