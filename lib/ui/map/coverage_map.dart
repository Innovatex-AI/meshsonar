// CoverageMap: the live wardrive map, reusable on the Drive screen, the full-screen map and the drive detail screen.
//
// Usage:
//   CoverageMap(
//     pings: pings,                       // every ping to draw, any order (dots coloured by result or SNR)
//     repeaters: state.repeaters,         // RepeaterRef cache: repeater markers, name on tap
//     position: LatLng(fix.lat, fix.lon), // optional "you are here"; follow mode keeps it where it is on the screen
//     repeaterLabel: state.repeaterLabel, // optional: prefix -> display name for the link labels
//     heard: heardSnapshot(state.heard),  // optional: live/holding/stale repeaters (Drive screen)
//     layerState: kDefaultLayerState,     // optional: which registry layers are on (and the Pings colour mode)
//     networkCells: cells,                // optional: network-wide coverage cells (GET public-coverage)
//   )
//
// Live drive: pass `position` and leave `follow: true`. Follow keeps the position where it is on the screen (never re-pins it,
// never zooms). Any pan, zoom, pinch or rotate turns follow off and the camera is then never moved by code (pings, fixes,
// coverage, panel changes) until the Recenter button is tapped (lib/core/camera_follow.dart). Drive detail: pass
// `follow: false, fitToPings: true` to frame the whole drive.
//
// What's drawn, bottom to top:
//   1. A chart grid on the map background (so the map looks intentional with no tiles / no signal).
//   2. OpenStreetMap tiles (colour-graded to the theme; cached; failures fall back to the grid, never an error).
//   3. Network-wide measured coverage (every driver, GET /api/cmh/public-coverage, gated by
//      the `measured` layer): a quiet "where hasn't this been driven" background layer. Only cells the
//      network actually measured are tinted; everywhere else is left blank map — that absence is the gap
//      indicator, so there is no "no data" placeholder for it.
//   5. Links. With [heard]: from the current position to every LIVE heard repeater with a known location, solid
//      when heard on the latest ping, dashed while it is holding, each with a distance label. Without [heard]:
//      from the latest ping to each repeater it heard; they fade over ~15 s.
//   5b. Network layers (registry ids, layers/registry.dart): the global "All MeshCore repeaters" layer (`network`,
//      off by default) and the region roster (`repeaters`) as clustered painters from a [RepeaterMapSource], then
//      the viewed region's observers with a public position (`observers`). Taps open detail sheets through
//      showMapHitSheet (sheets/map_hit_sheet.dart); a cluster zooms to its members.
//   6. Repeaters (neutral badges). Heard ones pop up and glow while live, then grey out when stale. Tap for the name.
//   7. Ping dots: heard = the palette's SNR ramp by best SNR (-10 → +10 dB; red → yellow → green on Standard) or plain green
//      in "result" mode; heard nothing = grey. The newest dot pulses once.
//   (Measured / Predicted coverage v2 are MVT tiles coloured by the mean-SNR band, coverage_bands.dart.)
//   8. Current position.
//
// Efficiency: inputs are snapshots taken once per ping (the heard list, the ping list); derived lists (sorted pings,
// the repeater marker set) are memoised on input identity, so a rebuild between pings costs nothing new. Markers are
// culled to the visible bounds by flutter_map's MarkerLayer.
//
// Widget keys (for tests): 'map-ping-<pingId>' (the dot: a DecoratedBox whose BoxDecoration.color is the result),
// 'map-repeater-<key>' (+ 'map-repeater-state-<key>-<fresh|holding|stale|idle>'), 'map-repeater-label',
// 'layer-network-paint' / 'layer-repeaters-paint' (the clustered layers), 'map-observer-<key>', 'map-network-legend',
// 'map-network-attribution',
// 'map-heard-label-<key>', 'map-link-distance-<key>', 'map-position', 'map-recenter', 'map-compass', 'map-offline',
// 'map-attribution', 'map-simulated'; the plan layer's 'plan-layer', 'plan-links-layer', 'plan-node-<id>' (layers/plan_layer.dart).
//
// Extension points (release 0.38, plan §4.5 item 1; added without changing what the Drive map does by default):
//   - [planOverlay]: the provider hook of the `plan` layer (layers/plan_overlay.dart). Drawn on top of everything while the
//     `plan` layer is on. The main map ([takesFocusRequests]) defaults to [MainMapFocus.overlay] and applies each focus
//     request's overlay (layers, plan, targets) to it.
//   - [onPlanNode]: a tap on a plan node (a [PlanNodeHit], which wins every tap). Without one, a map drawing a plan opens the
//     plan node sheet (layers/plan_node_sheet.dart: Navigate, Remove plan from map).
//   - [onLongPress]: a long-press on bare map (a [LongPressHit], "drop a pin"); a long-press on a plan node is a [PlanNodeHit]
//     for [onPlanNode]. Without one a long-press does nothing (as before).
//   - [extraLayers]: the host's own flutter_map layers, drawn above every map layer and under the plan layer (the planner's
//     coverage footprint, ui/plan/modes/footprint_layer.dart). Empty by default.
//   - [onPlanNodeDrag] / [onPlanNodeDragEnd]: long-press a plan node's marker and drag it ('plan-drag-<id>' handles over the
//     plan's nodes, never the targets). Null (the default, the Drive map) = no handles, nothing changes.
//   - [takesFocusRequests] false (the default) keeps a secondary map (the planner's, a detail map) from taking "Open the map
//     here" requests meant for the Drive map.
import '../../core/analyze_model.dart' show formatInt;
import '../../core/time_format.dart' as tf;
import 'dart:async' show StreamController, StreamSubscription, Timer, unawaited;
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'package:h3_flutter/h3_flutter.dart' show GeoCoord, H3;

import '../../core/heard.dart' show RepeaterLookup, haversineM;
import '../../core/coverage_query.dart' show coverageResForZoom;
import '../../core/api.dart' show CmatException;
import '../../core/hex_cells.dart';
import '../../core/map_links.dart';
import '../../core/repeater_reach.dart' show ReachTotals;
import '../../core/model.dart';
import '../../core/region_overview_api.dart' show RegionObserver;
import '../../core/region_repeaters_api.dart' show RegionRepeater;
import '../../core/network_coverage.dart';
import '../../core/coverage_v2.dart';
import '../../core/map_definition_v2.dart';
import 'coverage_bands.dart';
import 'coverage_tiles_layer.dart';
import 'sheets/coverage_cell_sheet.dart';
import 'sheets/coverage_summary_sheet.dart';
import '../../core/camera_follow.dart';
import '../../core/heading.dart' show shortestArc;
import '../../core/map_health.dart' show CameraTelemetry;
import '../../core/map_prefs.dart';
import '../theme.dart';
import '../widgets.dart';
import 'cell_sheet.dart';
import 'region_center.dart' show continentalCenter, continentalZoom;
import '../../app/app_state.dart' show AppState;
import '../app.dart' show AppScope;
import 'layers/link_lines_layer.dart';
import 'layers/map_layer.dart';
import 'layers/observer_layer.dart';
import 'layers/repeater_painter_layer.dart';
import 'layers/repeater_sprites.dart' show RepeaterFreshness, freshnessOfAdvertBand, freshnessOfAge, freshnessOfRosterBand;
import 'layers/registry.dart' show definitionLayerIds, kDefaultLayerState, kHeardCellsLayerId, kPlanLayerId;
import 'layers/plan_layer.dart' show planLayerWidgets, planNodeAt;
import 'layers/plan_node_sheet.dart' show showPlanNodeSheet;
import 'layers/plan_overlay.dart';
import '../design/app_haptics.dart' show AppHaptics;
import 'layers/region_borders_layer.dart';
import '../../core/map_basemaps.dart' show MapBasemaps;
import 'active_map_definition.dart';
import 'main_map_focus.dart';
import 'layers/repeater_map_source.dart';
import 'layers/repeater_name_labels.dart';
import 'map_info_panel.dart';
import '../../core/map_filter.dart' show GeoBounds;
import '../../core/map_styles.dart';
import 'cell_raster_layer.dart';
import 'tile_source.dart';
import '../../core/network_kind.dart';
import '../../platform/network_monitor.dart';
import '../../core/basemap.dart' show BasemapSource, BasemapLook;
import '../../platform/map_prefs_store.dart' show openSharedMapPrefs;
import 'live_puck.dart';
import 'map_layers.dart';
import 'core/map_hit_resolver.dart';
import 'core/map_view_controller.dart';
import 'overlays/attribution_line.dart';
import 'overlays/credits_sheet.dart';
import 'overlays/map_overlay_host.dart';
import 'parts/chart_grid.dart';
import 'parts/map_chips.dart';
import 'overlays/map_controls.dart';
import 'parts/map_compass.dart';
import 'parts/map_markers.dart';
import 'parts/simulated_tag.dart';
import 'parts/source_chip.dart';

export 'parts/simulated_tag.dart' show SimulatedTag;
export 'sheets/map_hit_sheet.dart' show MapHitHandler;
import 'basemap_layer.dart';
import 'map_size_controls.dart' show colourByNow;
import 'node_symbol.dart' show nodeTintArgb, rosterTintId;
import 'parts/ping_dots_layer.dart';
import 'parts/map_status_pill.dart';
import 'parts/map_feedback.dart';
import 'satellite_layers.dart';
import 'layers/m3_layers.dart';
import '../design/anchored_sheet.dart';
import '../design/map_panel.dart';
import '../../core/m3_data.dart' show RedundancyCell, RepeaterEstimate, SnrLink;
import 'sheets/map_hit_sheet.dart';
import '../ping_detail_sheet.dart' show PingDetailSheet;
import 'sheets/observer_sheet.dart' show ObserverSheet, ObserverSheetContext;
import 'sheets/repeater_sheet.dart' show RepeaterListSheet, RepeaterSheet, RepeaterSheetContext;
import '../claims/claim_widgets.dart' show OwnedByYouChip;

/// A line from a ping to a repeater it heard.
class PingLink {
  final RepeaterRef repeater;
  final double? snr;
  const PingLink(this.repeater, this.snr);
}

/// The cached repeater whose key starts with [prefix], if exactly one matches (prefixes can be 1 byte, so ambiguous
/// matches are skipped rather than guessed).
RepeaterRef? resolveRepeater(List<RepeaterRef> repeaters, String prefix) {
  final p = prefix.toLowerCase();
  if (p.isEmpty) return null;
  RepeaterRef? hit;
  for (final r in repeaters) {
    if (r.key.startsWith(p)) {
      if (hit != null) return null;
      hit = r;
    }
  }
  return hit;
}

/// Links from [ping] to every repeater it heard that has a known location, with that repeater's SNR.
List<PingLink> linksFor(DrivePing ping, List<RepeaterRef> repeaters) {
  final best = <String, double?>{};
  void add(String rep, double? snr) {
    final k = rep.toLowerCase();
    final cur = best[k];
    if (!best.containsKey(k) || (snr != null && (cur == null || snr > cur))) best[k] = snr;
  }

  for (final e in ping.echoes) {
    add(e.repeater, e.snrDb);
  }
  if (ping.neighbor != null) add(ping.neighbor!.repeater, ping.neighbor!.localSnrDb);
  final out = <PingLink>[];
  final seen = <String>{};
  for (final e in best.entries) {
    final r = resolveRepeater(repeaters, e.key);
    if (r != null && seen.add(r.key)) out.add(PingLink(r, e.value));
  }
  return out;
}

/// The colour a ping is drawn in.
Color pingColor(MeshSonarColors c, DrivePing p, [PingColorMode mode = PingColorMode.snr]) =>
    mode == PingColorMode.result
    ? (p.heardNothing ? c.silent : c.snrStrong)
    : c.forPing(heard: !p.heardNothing, snr: bestSnr(p));

/// The colour of one of the drive's own hexagons ([HexCell]) in [mode] (Drive plan 7.3 F3): By SNR = the best SNR in the hexagon
/// (heard without a reading is band 6 grey, nothing heard is the No-reply colour); Heard / not = the same green the Pings layer uses
/// when any ping in the hexagon was heard, grey when none was.
Color hexColor(MeshSonarColors c, HexCell h, PingColorMode mode) => mode == PingColorMode.result
    ? (h.wasHeard ? c.snrStrong : c.silent)
    : (h.wasHeard ? c.forPing(heard: true, snr: h.bestSnrDb) : c.silent);

/// Colour for a network-coverage [CoverageLevel] on the old path (a server without coverage v2): the website's former discrete
/// `/coverage` steps (standard palette: red -> yellow -> green, no blue since build 51), from the chosen colour palette
/// ([MeshSonarColors.levelColor]). [CoverageLevel.none] (nothing heard) is the No-reply colour and [CoverageLevel.unknown] (heard,
/// signal unknown) is band 6 in every palette.
Color networkLevelColor(BuildContext context, CoverageLevel level) => MeshSonarColors.of(context).levelColor(level);

/// The colour matrix [style]'s online raster tiles are drawn through. Since M2 none: Chart / Light / Dark are our vector
/// tiles already drawn in the website's light / dark styles, and Topo and Satellite are drawn as served.
List<double>? tileMatrixFor(BaseMapStyle style, List<double> themeMatrix) =>
    style.ungraded ? null : (style.forcesDark ? kDarkTileMatrix : themeMatrix);

/// What a map needs to draw coverage v2 (see [CoverageMap.coverageV2]).
@immutable
class CoverageV2Inputs {
  final CoverageTileStore tiles;
  final CoverageMeta meta;

  /// Tiles draw (live, unfiltered, online); false = the measured layer draws the JSON cells and the predicted layer hides.
  final bool drawTiles;

  /// The inspector read (`/api/coverage/cell/{h3}`); null = the panel shows what the tap knows.
  final Future<CoverageCellInfo> Function(String h3)? fetchCell;

  /// The server has the Heard (no ping) layer (`capabilities.coverageHeard`).
  final bool heard;
  const CoverageV2Inputs({required this.tiles, required this.meta, this.drawTiles = true, this.fetchCell, this.heard = false});
}

/// Where names may stand on a map: clear of its edges by [inset] and off the boxes of [avoid] (panels, buttons, region names).
typedef NameRoom = ({EdgeInsets inset, List<Rect> Function(Size size) avoid, Object version});

class CoverageMap extends StatefulWidget {
  /// Pings to draw. Order doesn't matter; the newest (by timestamp) gets the links and the pulse.
  final List<DrivePing> pings;

  /// Known repeaters (from the CMAT repeater cache).
  final List<RepeaterRef> repeaters;

  /// When each of [repeaters] was last heard, by key, for a map without the repeater layers (they bring their own times).
  /// Without a time a repeater reads "not heard for over 14 days".
  final Map<String, DateTime>? repeaterLastHeard;

  /// Current position, if known. With a [puck] this is the slow position (it refreshes every ~20 m or 2 s, enough for
  /// labels and the first zoom-in); the dot and the camera follow the puck itself, frame by frame.
  final LatLng? position;

  /// The live puck (lib/ui/map/live_puck.dart): when set, the dot, heading cone, ping rings and the lines
  /// to the repeaters that heard the latest ping are drawn from it without rebuilding the map on each GPS fix.
  final PuckController? puck;

  /// Follow [position] (keeping it where it is on the screen) until the person moves the map.
  final bool follow;

  /// Frame all pings when the map first opens (drive detail). Ignored if there are fewer than 2 pings.
  final bool fitToPings;

  /// Draw links from the newest ping to the repeaters it heard.
  final bool showLinks;

  /// Allow pan/zoom.
  final bool interactive;

  /// Allow two-finger rotation; shows a compass that turns the map back to north-up.
  final bool rotatable;

  /// Load OpenStreetMap tiles. Defaults to on, except under `flutter test` (no network, no plugins there).
  final bool? showTiles;

  /// Prefix -> display name (falls back to the repeater's cached name).
  final String Function(String prefix)? repeaterLabel;

  /// Where to centre when there's nothing else to centre on: the viewed region's centre (from regions-index).
  /// Null (index never loaded) shows a whole-world view rather than guessing a city.
  final LatLng? fallbackCenter;

  /// The viewed region's bounds, when known: with no position and no pings the map frames these (not just their centre).
  final LatLngBounds? fallbackBounds;

  /// Extra space at the edges for overlays drawn on top of the map by the parent (e.g. a chip row).
  final EdgeInsets overlayPadding;

  /// Who's in range this drive (live first). When set, repeater markers and links follow it.
  final List<HeardView>? heard;

  /// Network-wide measured coverage cells (e.g. from `CmatClient.publicCoverage()`), drawn as the background
  /// "where hasn't this been driven" layer when the `measured` layer is on. Empty/not-yet-loaded draws
  /// nothing — there is no placeholder for "no data"; absence of a drawn cell is the point.
  final List<NetworkCell> networkCells;

  /// The region's whole repeater roster, drawn (clustered, tap for a sheet) when the `repeaters` layer is on.
  /// Used only when no [repeaterSource] is given; with one, the roster comes from the source.
  final List<RegionRepeater> regionRepeaters;

  /// Both repeater lists, render-ready (global `network` layer + region roster `repeaters` layer). Owned by the host
  /// (e.g. DriveMapModel); the map never disposes it.
  final RepeaterMapSource? repeaterSource;

  /// Which registry layers are on, plus the Pings colour mode (`modeOf('pings')`). The one layer system (Drive plan 7.1).
  final MapLayerState? layerState;

  /// The viewed region's observers with a public position, drawn when the `observers` layer is on.
  final List<RegionObserver> observers;

  /// Display name of the region [observers] belong to (for the observer sheet).
  final String? observersRegionName;

  /// M3-2 layers (core/m3_data.dart), each drawn only when its layer is on and the host passes data: the server's estimated
  /// positions (drawn exactly as given), the Redundancy cells and the Links by SNR lines.
  final List<RepeaterEstimate> estimates;
  final RepeaterFreshness Function(String key)? estimateFreshness;
  final List<RedundancyCell> redundancyCells;
  final List<SnrLink> snrLinks;

  /// "Open repeater page" from a repeater sheet (null = no button).
  final void Function(BuildContext context, RepeaterPoint point)? openRepeaterPage;

  /// Repeater (map key) to highlight and bring into view, e.g. tapped in the heard box.
  final String? highlightKey;

  /// Called when a repeater marker is tapped (null = selection cleared).
  final ValueChanged<String?>? onSelectRepeater;

  /// Show the "SIMULATED GPS & RADIO" tag.
  final bool simulated;

  /// Reports the map zoom as it changes (the coverage layer picks its H3 resolution from it).
  final ValueChanged<double>? onZoomChanged;

  /// H3 resolution (7..11) for the drive's own hexagons when the person pinned one in the coverage options; null =
  /// automatic, the resolution for the map's current zoom ([coverageResForZoom], the same table the network layer uses),
  /// so the drive's cells rescale as you zoom.
  final int? hexRes;

  /// Coverage v2 (server capability `coverageV2`): the tile store and meta for the Measured / Predicted layers, whether the tiles
  /// draw now, and the cell inspector read. Also switches "This drive" to res-11 mean-SNR cells. Null = the old path.
  final CoverageV2Inputs? coverageV2;

  /// The colour key for what this map is drawing (see map_key.dart): shown in the Credits sheet, not on the map. Null = none.
  final Widget? mapKey;

  /// The viewed region's border rings (the definition's `borders` layer, region_borders_layer.dart); empty = none.
  final List<List<LatLng>> regionBorders;

  /// The regions around the viewed one, named (shown with their repeaters); empty = none.
  final List<NeighborBorder> neighborBorders;

  /// The legend card (legend_card.dart), shown under the top-leading chips; null = none.
  final Widget? legend;

  /// This is the main map (the Drive tab's): it answers "Open the map here" from previews (main_map_focus.dart).
  final bool takesFocusRequests;

  /// The tab whose focus requests this map takes ([MapFocusRequest.target]): `drive` (default) or `plan`.
  final String focusTarget;

  /// A drive is running on this map (the Drive tab's): repeater names use the smaller driving budget so the road reads at a
  /// glance. The Names switch in Layers still turns them all off or back on.
  final bool fewerNames;

  /// A drive is running. The moment it starts, the map goes to the driver and follows, wherever it was looking.
  final bool driving;

  /// "What do the colours mean?" in the Credits sheet. Null = no button.
  final VoidCallback? openLegend;

  /// The camera and follow state shared with the host (the Drive model owns one for the whole app session, so the in-tab map and
  /// the expanded map are the same camera). Null = this map makes its own and disposes it.
  final MapViewController? viewController;

  // Overlay slots (MapOverlayHost, overlays/map_overlay_host.dart). The map mounts the host and the attribution line itself, so
  // no screen can forget the credit; screens only fill the slots.
  final Widget? banner;
  final Widget? topLeading;
  final Widget? topTrailing;
  final Widget? bottom;

  /// New Drive screen: when set, the map's controls slot holds the fixed-slot [MapControlColumn] (Layers + Recenter / heading +
  /// Compass) and this opens the layers sheet. Null = the older FAB buttons.
  final VoidCallback? onLayers;

  /// The location button with no live puck (no drive running): asks the app for a fresh fix (AppState.locateNow). With it the
  /// button is always shown, even before the phone was ever located, and a tap always recentres and locates; without it the
  /// button keeps the drive's three states. [locating] = a fix is being waited for (the button shows a spinner).
  final VoidCallback? onLocate;
  final bool locating;


  /// Overlay clearances (see MapOverlayHost.topClearance / bottomClearance): the full-bleed Drive map keeps its slots out of the
  /// status bar and above the panel without ever being resized.
  final double topClearance;
  final double bottomClearance;

  /// Where the credit pill sits (build 77, Round 1 decision 5): this far above the map's bottom, at ONE fixed spot just above
  /// the panel's resting height. It never rides up with the panel; a panel pulled up over it covers it. Null = [bottomClearance]
  /// as it is when no transient panel is open (a map with no panel of its own).
  final double? creditClearance;

  /// A card of the host's own that floats over the map (the Drive card of a tablet), in the map's coordinates: names keep out of it.
  final Rect? hostCard;

  /// The map's one transient panel slot (design/anchored_sheet.dart): the inspector, a tapped observer, and whatever the
  /// host shows through this controller (layers, legend). Null = the map keeps its own.
  final MapPanelHostController? panelHost;

  /// Where the transient panel's bottom edge sits, from the bottom of the map: the resting top of the persistent panel under
  /// it. Null = [bottomClearance].
  final double? panelInset;

  /// The base map under the data (street / dark / topo cycler).
  final BaseMapStyle baseStyle;

  /// Called (after the frame) with the part of the world on screen when the map opens and as it moves: the host works out
  /// the coverage % of the view from it.
  final ValueChanged<GeoBounds>? onBoundsChanged;

  /// What the camera tells the "Map and GPS health" recorder (mode, zoom, frames driven). Optional.
  final CameraTelemetry? telemetry;

  /// The remembered map choices (heading-up, auto re-centre, zoom by speed). Null = the app-wide [MapPrefs.shared].
  final MapPrefs? prefs;

  /// What the `plan` layer draws (the provider hook). Null = [MainMapFocus.overlay] on the main map, nothing elsewhere.
  final PlanOverlayController? planOverlay;

  /// A tap (or long-press) on a plan node. Null = the plan node sheet.
  final MapHitHandler<PlanNodeHit>? onPlanNode;

  /// A long-press on bare map (drop a pin). Null = a long-press does nothing.
  final MapHitHandler<LongPressHit>? onLongPress;

  /// Show [onLongPress] as the "map-more" (…) button, beside Layers in the control column (a row, so the column keeps its
  /// height: build 113 found a fifth slot on top reaching the status capsule on a 375x667 phone). Long-press still works.
  final bool moreButton;

  /// Host layers drawn above every map layer and under the plan layer (the planner's coverage footprint). Empty = none.
  final List<Widget> extraLayers;

  /// Host layers that hit-test through the map's own one-tap resolver (build 77, Round 1 F1): [extraLayers] that need the
  /// map's taps. Network > Live draws its nodes here, so a node there opens the same repeater panel as on Drive. The names of
  /// such a layer keep to [names], the room the map's own names have.
  final List<Widget> Function(ValueChanged<MapHit> onHit, NameRoom names)? hitLayers;

  /// A host layer that writes names on the map: it gets the taps' resolver, whether the map under it is dark, the room the names
  /// have at the edges, and the cards they must not go under (New and quiet repeaters).
  final Widget Function(ValueChanged<MapHit> onHit, NameRoom names, {required bool darkMap})? namedLayer;

  /// Where [namedLayer]'s dots stand: the names of the regions around keep off them.
  final List<LatLng> namedLayerMarks;

  /// Dragging a plan node (not a target): a long-press on its marker picks it up, every move reports where it is now, and
  /// [onPlanNodeDragEnd] reports where it was let go. Null = plan nodes cannot be dragged (a long-press on one is a
  /// [PlanNodeHit], as before).
  final void Function(String nodeId, LatLng at)? onPlanNodeDrag;
  final void Function(String nodeId, LatLng at)? onPlanNodeDragEnd;

  /// A tap anywhere on the map (before any hit is resolved), and the map becoming ready. Null (the default, the Drive and Plan
  /// maps) = nothing extra happens. The Live map closes its drawn packet on a tap and fits a packet once the camera exists.
  final void Function(LatLng at)? onMapTap;
  final VoidCallback? onMapReady;

  const CoverageMap({
    super.key,
    required this.pings,
    this.repeaters = const [],
    this.repeaterLastHeard,
    this.position,
    this.follow = true,
    this.puck,
    this.fitToPings = false,
    this.showLinks = true,
    this.interactive = true,
    this.rotatable = false,
    this.showTiles,
    this.repeaterLabel,
    this.fallbackCenter,
    this.fallbackBounds,
    this.overlayPadding = EdgeInsets.zero,
    this.heard,
    this.networkCells = const [],
    this.regionRepeaters = const [],
    this.repeaterSource,
    this.layerState,
    this.observers = const [],
    this.observersRegionName,
    this.estimates = const [],
    this.estimateFreshness,
    this.redundancyCells = const [],
    this.snrLinks = const [],
    this.openRepeaterPage,
    this.highlightKey,
    this.onSelectRepeater,
    this.simulated = false,
    this.onZoomChanged,
    this.coverageV2,
    this.hexRes,
    this.mapKey,
    this.regionBorders = const [],
    this.neighborBorders = const [],
    this.legend,
    this.takesFocusRequests = false,
    this.focusTarget = 'drive',
    this.fewerNames = false,
    this.driving = false,
    this.openLegend,
    this.viewController,
    this.banner,
    this.topLeading,
    this.topTrailing,
    this.bottom,
    this.onLayers,
    this.onLocate,
    this.locating = false,
    this.topClearance = 0,
    this.bottomClearance = 0,
    this.creditClearance,
    this.hostCard,
    this.panelHost,
    this.panelInset,
    this.baseStyle = BaseMapStyle.chart,
    this.onBoundsChanged,
    this.telemetry,
    this.prefs,
    this.planOverlay,
    this.onPlanNode,
    this.onLongPress,
    this.moreButton = true,
    this.extraLayers = const [],
    this.hitLayers,
    this.namedLayer,
    this.namedLayerMarks = const [],
    this.onPlanNodeDrag,
    this.onPlanNodeDragEnd,
    this.onMapTap,
    this.onMapReady,
  });

  /// True unless running under `flutter test`.
  /// Tests only: the HTTP client the tile provider uses (serves real tile files from disk).
  static http.Client? debugTileClient;

  /// Tests only: the phone's network (null = connectivity_plus).
  @visibleForTesting
  static NetworkMonitor? debugNetwork;
  static final NetworkMonitor _phoneNetwork = ConnectivityNetworkMonitor();

  static bool tilesByDefault = () {
    try {
      return !Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return true;
    }
  }();

  /// The H3 engine, also the drive report's; tests swap in one loaded by path.
  static H3? hexEngine = loadHexEngine();

  static const String userAgentPackageName = 'com.meshsonar.app';

  /// The one-time map tips (Round 1 N8). Off under `flutter test` (they would sit over every other test's map); tests of the
  /// tips turn it on.
  static bool showTips = () {
    try {
      return !Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return true;
    }
  }();

  /// Build 77 (Round 1 F2): the base map's names drawn as a second vector layer above the coverage on the full maps. False keeps
  /// one layer (names inside the base, under the coverage), the switch for a device that fails the map performance gate with
  /// two vector layers (docs/MAP_PERFORMANCE.md).
  static bool labelsAbove = true;

  @override
  State<CoverageMap> createState() => _CoverageMapState();
}

/// The slots of the map in drawing order, bottom to top: the definition's layer order, then the app's own slots, with the base
/// map's names right above the last coverage layer.
List<String> coverageMapPaintOrder() {
  final out = <String>[];
  for (final id in definitionLayerIds(ActiveMapDefinition.current)) {
    final slot = switch (id) {
      'predicted' || kHeardCellsLayerId || 'measured' => 'measured',
      kRosterLayerId || kNetworkLayerId => kNetworkLayerId,
      'phones' => 'observers',
      _ => id,
    };
    if (!out.contains(slot)) out.add(slot);
  }
  for (final slot in const ['borders', 'measured', 'hexes', 'links', kNetworkLayerId, 'observers']) {
    if (!out.contains(slot)) out.add(slot); // a definition without the layer still gets the app's drawing (switch is off)
  }
  // An estimated position is a guess: it goes under the repeaters, so it never covers one or the number on a group of them.
  if (out.remove('estimated')) out.insert(out.indexOf(kNetworkLayerId), 'estimated');
  // The base map's names go right above the last coverage layer (F2): over the cells, under links, repeaters and people.
  final lastCoverage = math.max(out.indexOf('measured'), out.indexOf('hexes'));
  out.insert(lastCoverage + 1, 'basemapLabels');
  return out;
}

/// The coverage layers that turn the data-first base map and the names-above pass on (BaseMapStyle.resolve).
const Set<String> kCoverageLayerIds = {'measured', 'predicted', kHeardCellsLayerId, 'hexes', 'redundancy'};

class _CoverageMapState extends State<CoverageMap> {
  static final StrokePattern _dashed = StrokePattern.dashed(segments: const [10, 8]);
  late final MapViewController _vc = widget.viewController ?? MapViewController();
  late final bool _ownsVc = widget.viewController == null;
  MapController get _controller => _vc.map;
  final MapHitResolver _hits = MapHitResolver();

  // The transient panel slot. One at a time: a panel the host shows replaces the inspector, a new selection replaces it.
  MapPanelHostController? _ownHost;
  MapPanelHostController? _listenedHost;
  MapPanelHostController get _panelHost => widget.panelHost ?? (_ownHost ??= MapPanelHostController());
  double get _panelInset => widget.panelInset ?? widget.bottomClearance;

  void _syncPanelHost() {
    final h = _panelHost;
    if (identical(h, _listenedHost)) return;
    _listenedHost?.removeListener(_onPanelHost);
    _listenedHost = h
      ..addListener(_onPanelHost)
      ..closeInspector = _clearLinks;
  }

  void _onPanelHost() {
    if (!mounted) return;
    // Something else took the slot: the inspector and its lines go away.
    if (_panelHost.isOpen) _clearLinks();
    setState(() {});
  }

  /// A tap on empty map: the transient panel closes and the lines are put away.
  void _tapOnNothing() {
    _panelHost.close();
    _clearLinks();
  }
  bool _ready = false;
  // Follow state: the camera drives itself until the person moves the map (lib/core/camera_follow.dart).
  CameraFollow get _fc => _vc.follow;
  MapPrefs get _prefs => widget.prefs ?? MapPrefs.shared;
  DateTime _now() => widget.puck?.clock() ?? DateTime.now();
  bool get _follow => _fc.following;
  set _follow(bool v) {
    if (v) {
      _fc.resume();
    } else {
      _vc.followOffset = null;
      _fc.userMoved();
    }
  }

  double get _userZoom => _vc.userZoom;
  set _userZoom(double v) => _vc.userZoom = v;
  double get _zoomOffset => _vc.zoomOffset;
  set _zoomOffset(double v) => _vc.zoomOffset = v;
  ValueNotifier<double> get _rotationN => _vc.rotation;
  DateTime _lastBounds = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _boundsTimer;
  final StreamController<void> _tileReset = StreamController<void>.broadcast();
  MeshTileProvider? _tileProvider;
  final MapTileStats _tileStats = MapTileStats.instance;
  StreamSubscription<NetworkKind>? _netSub;

  /// The phone has no network (connectivity); Topo and Satellite then say so instead of leaving a blank map.
  final ValueNotifier<bool> _offline = ValueNotifier<bool>(false);
  String? _selectedRepeater;
  double? _lastZoom;

  /// The camera zoom as last seen (before the first camera event: the zoom the map opened at).
  double? _zoomNow;

  // Memoised on input identity (see the header comment).
  List<DrivePing>? _sortedSrc;
  List<DrivePing> _sorted = const [];
  DrivePing? _latestCache;
  List<RepeaterRef>? _markerSrcRepeaters;
  List<HeardView>? _markerSrcHeard;
  List<RepeaterRef> _markerRepeaters = const [];
  Map<String, HeardView> _heardByKey = const {};

  // The drive's repeaters as painter badges, rebuilt only when their inputs change (the label placer keys on identity).
  List<RepeaterBadge> _badges = const [];
  Object? _badgeKey;

  /// Heard > roster > network (plan 6.1): the drive's repeaters are drawn as badges; both lists leave those keys out of
  /// their points and clusters, and lend their colour band and last advert to the badge.
  List<RepeaterBadge> _badgesFor(RepeaterMapSource? roster, RepeaterMapSource? network, bool on, String? legacyLitId, Set<String> legacyLit) {
    final key = Object.hash(
      identityHashCode(_markerRepeaters),
      identityHashCode(_heardByKey),
      roster?.revision,
      network?.revision,
      identical(roster, network),
      on,
      _captions,
      legacyLitId,
      _selectedRepeater,
      widget.heard == null,
      identityHashCode(widget.repeaterLastHeard),
    );
    if (_badgeKey == key) return _badges;
    // "Heard this drive" draws only the repeaters this drive heard, the newest ping's, and the selected one (F2); every other
    // known repeater is the roster / network layers' business.
    final drawn = on ? [for (final r in _markerRepeaters) if (_drawnAsHeard(r.key, legacyLit)) r] : const <RepeaterRef>[];
    final claimed = {for (final r in drawn) r.key};
    for (final s in {?roster, ?network}) {
      s.claimedKeys = claimed;
    }
    final out = <RepeaterBadge>[];
    if (on) {
      for (final r in drawn) {
        final h = _heardByKey[r.key];
        final info = roster?.claimedInfo(r.key) ?? network?.claimedInfo(r.key);
        final heard = h != null || legacyLit.contains(r.key);
        final RepeaterFreshness f;
        if (heard) {
          f = RepeaterFreshness.fresh;
        } else if (info != null) {
          f = info.layerId == kRosterLayerId ? freshnessOfRosterBand(info.band) : freshnessOfAdvertBand(info.band);
        } else {
          f = freshnessOfAge(widget.repeaterLastHeard?[r.key], DateTime.now());
        }
        out.add(RepeaterBadge(
          key: r.key,
          name: _plainName(r),
          lat: r.lat,
          lon: r.lon,
          isRoom: r.isRoom,
          freshness: f,
          heard: heard,
          heardLast: h != null && h.pingsAgo == 0,
          lastSeen: info?.lastSeen ?? widget.repeaterLastHeard?[r.key],
          snr: _captions && h != null && h.live && h.snrDb != null ? formatSnrShort(h.snrDb!) : null,
        ));
      }
    }
    _badgeKey = key;
    return _badges = out;
  }

  // Without a host RepeaterMapSource, [CoverageMap.regionRepeaters] is drawn through a source of our own (rebuilt only
  // when that list's identity changes).
  StaticRepeaterMapFeed? _ownFeed;
  RepeaterMapSource? _ownSource;
  List<RegionRepeater>? _ownSrc;

  RepeaterMapSource? _rosterSource() {
    if (widget.repeaterSource != null) return widget.repeaterSource;
    final list = widget.regionRepeaters;
    if (list.isEmpty && _ownSource == null) return null;
    if (!identical(list, _ownSrc)) {
      _ownSrc = list;
      if (_ownFeed == null) {
        _ownFeed = StaticRepeaterMapFeed();
        _ownSource = RepeaterMapSource(_ownFeed!);
      }
      _ownFeed!.setRoster(null, list);
    }
    return _ownSource;
  }

  // ---------- link lines: tap a repeater -> a line to every cell it was heard in; tap a cell -> a line to every repeater ----------
  String? _linkId;
  bool _linkBusy = false;
  String? _linkError;
  int _linkGen = 0;
  int _linkUnplaced = 0;
  LinkSet Function(int res)? _linkBuild;
  LinkSet? _linkSet;
  int _linkSetRes = -1;
  NetworkCell? _panelCell;

  /// Coverage v2 inspector: the tapped res-11 cell and its answer (null while loading or when the read failed).
  ({String h3, double lat, double lon})? _panelV2;
  CoverageCellInfo? _v2Info;

  /// MAP slice 1: the tap card of a summary hexagon (the tapped id is a res 5 to 10 cell, not a res-11 one).
  CoverageSummaryInfo? _summaryInfo;
  DrivePing? _panelPing;
  final ScrollController _pingScroll = ScrollController();
  RepeaterPoint? _panelPoint;
  ReachTotals? _reachTotals;

  /// The measured cells the tapped repeater was heard in: the coverage map's own cells, the same number at every zoom (the lines are
  /// drawn to bigger hexagons when zoomed out).
  int _reachCells = 0;

  AppState? _appOrNull() {
    final w = context.getElementForInheritedWidgetOfExactType<AppScope>()?.widget;
    return w is AppScope ? w.notifier : null;
  }

  /// The lines at the resolution drawn now (a repeater's reach is re-bucketed when the zoom crosses a band).
  LinkSet? _currentLinks() {
    // The `links` switch gates every link line, the live puck lines and the ones drawn after a tap (Drive plan 7.3 F9).
    if (!(widget.layerState ?? kDefaultLayerState).isOn('links')) return null;
    final build = _linkBuild;
    if (build == null) return null;
    final res = hexResolution;
    if (_linkSet == null || _linkSetRes != res) {
      _linkSet = build(res);
      _linkSetRes = res;
    }
    return _linkSet;
  }


  /// Puts the inspector and its lines away; false when there was nothing to put away.
  bool _clearLinks() {
    if (!mounted || (_linkId == null && _panelCell == null && _panelPoint == null && _panelPing == null && _panelV2 == null)) return false;
    _linkGen++;
    setState(() {
      _linkId = null;
      _linkBuild = null;
      _linkSet = null;
      _linkBusy = false;
      _linkError = null;
      _linkUnplaced = 0;
      _panelCell = null;
      _panelV2 = null;
      _v2Info = null;
      _summaryInfo = null;
      _panelPoint = null;
      _panelPing = null;
      _reachTotals = null;
    });
    return true;
  }

  /// What a tap at [p] hits on the coverage v2 layers, top first: this drive's cells, measured (tiles or saved cells), then
  /// predicted. Zoomed in (hexagons) it is the res-11 cell under the finger; zoomed out (dots) the nearest dot within 12 px.
  ({String h3, double lat, double lon})? _coverageHit(CoverageV2Inputs v2, MapLayerState ls, LatLng p) {
    final h3 = CoverageMap.hexEngine;
    if (h3 == null) return null;
    final zoom = _controller.camera.zoom;
    String cellOf(double lat, double lon) => hexId(h3.geoToCell(GeoCoord(lon: lon, lat: lat), kCoverageV2Res));
    final dots = zoom < v2.meta.hexFromZoom;
    final tz = coverageTileZoom(zoom);
    // MAP slice 1: below the res-11 hexagons the picture is the summary hexagons; a tap on one opens its summary card.
    final ladder = ActiveMapDefinition.current.coverageLadder;
    if (ladder != null && v2.drawTiles && ladder.drawsAt(zoom)) {
      final sz = ladder.tileZoom(zoom);
      for (final (layer, on) in [
        (CoverageTileLayer.measuredSummary, ls.isOn('measured')),
        (CoverageTileLayer.predictedSummary, ls.isOn('predicted')),
      ]) {
        if (!on) continue;
        final h = coverageTileHit(v2.tiles, layer, v2.meta, p.latitude, p.longitude, sz);
        if (h?.h3 != null) return (h3: h!.h3!, lat: p.latitude, lon: p.longitude);
      }
    }
    if (!dots) {
      final id = cellOf(p.latitude, p.longitude);
      final drawn = (ls.isOn('hexes') && _ensureHexes().any((h) => h.id == id)) ||
          (ls.isOn('measured') &&
              (v2.drawTiles
                  ? coverageTileHit(v2.tiles, CoverageTileLayer.measured, v2.meta, p.latitude, p.longitude, tz) != null
                  : widget.networkCells.any((n) => n.cell?.h3 == id))) ||
          (ls.isOn('predicted') && v2.drawTiles && coverageTileHit(v2.tiles, CoverageTileLayer.predicted, v2.meta, p.latitude, p.longitude, tz) != null) ||
          (v2.heard && ls.isOn(kHeardCellsLayerId) && v2.drawTiles &&
              coverageTileHit(v2.tiles, CoverageTileLayer.heard, v2.meta, p.latitude, p.longitude, tz) != null);
      return drawn ? (h3: id, lat: p.latitude, lon: p.longitude) : null;
    }
    // Dots: 12 px in degrees of longitude at this zoom (latitude is close enough at these sizes).
    final r = 12 * 360 / (256 * math.pow(2, zoom));
    ({double lat, double lon})? best;
    var bestD = r * r;
    void consider(double lat, double lon) {
      final d = (lat - p.latitude) * (lat - p.latitude) + (lon - p.longitude) * (lon - p.longitude);
      if (d <= bestD) {
        bestD = d;
        best = (lat: lat, lon: lon);
      }
    }

    if (ls.isOn('hexes')) {
      for (final h in _ensureHexes()) {
        if (h.center != null) consider(h.center!.lat, h.center!.lon);
      }
    }
    if (best == null && ls.isOn('measured')) {
      if (v2.drawTiles) {
        final h = coverageTileHit(v2.tiles, CoverageTileLayer.measured, v2.meta, p.latitude, p.longitude, tz, radiusDeg: r);
        if (h != null) consider(h.lat, h.lon);
      } else {
        for (final n in widget.networkCells) {
          if (n.cell != null) consider(n.cell!.lat, n.cell!.lon);
        }
      }
    }
    if (best == null && v2.heard && ls.isOn(kHeardCellsLayerId) && v2.drawTiles) {
      final h = coverageTileHit(v2.tiles, CoverageTileLayer.heard, v2.meta, p.latitude, p.longitude, tz, radiusDeg: r);
      if (h != null) consider(h.lat, h.lon);
    }
    if (best == null && ls.isOn('predicted') && v2.drawTiles && zoom >= v2.meta.predictedFromZoom) {
      final h = coverageTileHit(v2.tiles, CoverageTileLayer.predicted, v2.meta, p.latitude, p.longitude, tz, radiusDeg: r);
      if (h != null) consider(h.lat, h.lon);
    }
    final b = best;
    return b == null ? null : (h3: cellOf(b.lat, b.lon), lat: b.lat, lon: b.lon);
  }

  /// Opens the inspector for one res-11 cell and draws lines to the repeaters that served it (keys resolved to names the same
  /// way cell-links does: an exact key, else a unique prefix among the drawn repeaters).
  Future<void> _showCoverageCell(CoverageV2Inputs v2, String id, double lat, double lon) async {
    _panelHost.close(); // the newest thing the person tapped takes the one transient slot
    if ((h3ResolutionOf(id) ?? kCoverageV2Res) < kCoverageV2Res) return _showSummaryCell(v2, id, lat, lon);
    final h3 = CoverageMap.hexEngine;
    var cLat = lat, cLon = lon;
    if (h3 != null) {
      final g = h3.cellToGeo(BigInt.parse(id, radix: 16));
      cLat = g.lat;
      cLon = g.lon;
    }
    _beginLinks('cell:$id', 'This cell');
    setState(() {
      _panelV2 = (h3: id, lat: cLat, lon: cLon);
      _v2Info = null;
      _panelCell = null;
      _panelPoint = null;
      _panelPing = null;
    });
    final fetch = v2.fetchCell;
    if (fetch == null) {
      setState(() => _linkBusy = false);
      return;
    }
    final gen = _linkGen;
    try {
      final info = await fetch(id);
      if (!mounted || gen != _linkGen) return;
      final reps = info.measured?.repeaters ?? const <CoverageCellRepeater>[];
      final placed = cellEnds(
        CellLinks(h3: id, links: [for (final r in reps) CellLink(key: r.key, pings: r.n, bestSnr: r.snrMax, medianSnr: r.snrMean)]),
        _placeRepeater,
      );
      setState(() {
        _v2Info = info;
        _linkBusy = false;
        _linkUnplaced = placed.unplaced;
        _linkBuild = (_) => LinkSet(id: 'cell:$id', lat: cLat, lon: cLon, title: 'This cell', ends: placed.ends, unplaced: placed.unplaced);
      });
    } catch (e) {
      if (!mounted || gen != _linkGen) return;
      setState(() {
        _linkBusy = false;
        _linkError = "Couldn't load this cell. Check your connection.";
      });
    }
  }

  /// The tap card of a summary hexagon: no link lines (it is a picture of many cells), just what it was rolled up from.
  Future<void> _showSummaryCell(CoverageV2Inputs v2, String id, double lat, double lon) async {
    _beginLinks('summary:$id', 'This area');
    setState(() {
      _panelV2 = (h3: id, lat: lat, lon: lon);
      _v2Info = null;
      _summaryInfo = null;
      _panelCell = null;
      _panelPoint = null;
      _panelPing = null;
    });
    final gen = _linkGen;
    try {
      final info = await v2.tiles.client.summary(id, preset: v2.meta.defaultPreset);
      if (!mounted || gen != _linkGen) return;
      setState(() {
        _summaryInfo = info;
        _linkBusy = false;
      });
    } catch (_) {
      if (!mounted || gen != _linkGen) return;
      setState(() {
        _linkBusy = false;
        _linkError = "Couldn't load this area. Check your connection.";
      });
    }
  }

  /// "Zoom in" on a summary card: one rung closer, centred on the area.
  void _zoomIntoSummary(CoverageV2Inputs v2, double lat, double lon) {
    final z = _controller.camera.zoom;
    final ladder = ActiveMapDefinition.current.coverageLadder;
    final next = z < (ladder?.hexFromZoom ?? 13) ? (z + 1.5).clamp(0.0, (ladder?.hexFromZoom ?? 13) + 0.5) : z + 1;
    _clearLinks();
    _controller.move(LatLng(lat, lon), next.toDouble());
  }

  void _beginLinks(String id, String title) {
    _linkGen++;
    setState(() {
      _linkId = id;
      _linkBusy = true;
      _linkError = null;
      _linkBuild = null;
      _linkSet = null;
      _linkUnplaced = 0;
    });
  }

  bool _isRefusal(Object e) => e is CmatException && (e.status == 401 || e.status == 403);

  String _linkFailure(Object e) => e is CmatException && (e.status == 429)
      ? 'Too many requests. Try again in a minute.'
      : 'Couldn\'t load the links. Check your connection.';

  Future<void> _showRepeaterLinks(RepeaterPoint p) async {
    _panelHost.close(); // the newest thing the person tapped takes the one transient slot
    final app = _appOrNull();
    final h3 = CoverageMap.hexEngine;
    if (app == null || h3 == null || !app.reachEnabled) {
      _clearLinks();
      setState(() => _panelPoint = p); // the panel still opens with what the sheet knows
      return;
    }
    _beginLinks('repeater:${p.key}', p.name);
    setState(() {
      _panelPoint = p;
      _panelCell = null;
      _panelPing = null;
      _reachTotals = null;
    });
    final gen = _linkGen;
    try {
      final r = await app.repeaterReach(p.key, lat: p.lat, lon: p.lon);
      if (!mounted || gen != _linkGen) return;
      setState(() {
        _linkBusy = false;
        _reachTotals = r.reach.totals;
        _reachCells = r.reach.cells.length;
        _linkBuild = (res) => LinkSet(id: 'repeater:${p.key}', lat: p.lat, lon: p.lon, title: p.name, ends: reachEnds(r.reach, h3, res));
      });
    } catch (e) {
      if (!mounted || gen != _linkGen) return;
      if (_isRefusal(e)) {
        // The server refused the public read (401/403): fall back to the panel alone, silently (Drive plan 7.3 F8).
        _clearLinks();
        setState(() => _panelPoint = p);
        return;
      }
      setState(() {
        _linkBusy = false;
        _linkError = _linkFailure(e);
      });
    }
  }

  ({double lat, double lon, String name})? _placeRepeater(String key) {
    for (final src in [_rosterSource(), widget.repeaterSource]) {
      if (src == null) continue;
      for (final layer in [kRosterLayerId, kNetworkLayerId]) {
        final pts = src.pointsOf(layer);
        var i = pts.indexOf(key);
        // cell-links ids can be a prefix (2 bytes or more) of the repeater's key: take it only when exactly one matches.
        if (i < 0 && key.length >= 4) {
          for (var j = 0; j < pts.length; j++) {
            if (!pts.key[j].startsWith(key)) continue;
            if (i >= 0) return null; // ambiguous: not placed rather than guessed
            i = j;
          }
        }
        if (i >= 0) return (lat: pts.lat[i], lon: pts.lon[i], name: pts.name[i]);
      }
    }
    final r = _refFor(key) ?? _refForPrefix(key);
    return r == null ? null : (lat: r.lat, lon: r.lon, name: _nameFor(r));
  }

  /// The drive's own repeater whose key starts with [id] (echo ids are short prefixes), only when exactly one does.
  RepeaterRef? _refForPrefix(String id) {
    if (id.length < 2) return null;
    _ensureMarkers();
    RepeaterRef? hit;
    for (final r in _markerRepeaters) {
      if (!r.key.startsWith(id.toLowerCase())) continue;
      if (hit != null) return null;
      hit = r;
    }
    return hit;
  }

  Future<void> _showCellLinks(NetworkCell n) async {
    _panelHost.close(); // the newest thing the person tapped takes the one transient slot
    final c = n.cell, id = c?.h3;
    final app = _appOrNull();
    if (c == null || id == null || app == null || !app.cellLinksEnabled) {
      _clearLinks();
      setState(() => _panelCell = n);
      return;
    }
    _beginLinks('cell:$id', 'This cell');
    setState(() {
      _panelCell = n;
      _panelPoint = null;
      _panelPing = null;
    });
    final gen = _linkGen;
    try {
      final got = await app.cellLinks(id);
      if (!mounted || gen != _linkGen) return;
      final placed = cellEnds(got, _placeRepeater);
      setState(() {
        _linkBusy = false;
        _linkUnplaced = placed.unplaced;
        _linkBuild = (_) => LinkSet(id: 'cell:$id', lat: c.lat, lon: c.lon, title: 'This cell', ends: placed.ends, unplaced: placed.unplaced);
      });
    } catch (e) {
      if (!mounted || gen != _linkGen) return;
      if (_isRefusal(e)) {
        _clearLinks();
        setState(() => _panelCell = n);
        return;
      }
      setState(() {
        _linkBusy = false;
        _linkError = _linkFailure(e);
      });
    }
  }

  String _panelSummary() {
    if (_linkBusy) return 'Finding links…';
    if (_linkError != null) return _linkError!;
    final set = _currentLinks();
    final n = set?.ends.length ?? 0;
    if (_panelPoint != null) {
      if (_reachTotals == null) return roleLine(_panelPoint!);
      return _reachCells == 0 ? 'Not heard yet' : '${formatInt(_reachCells)} ${_reachCells == 1 ? 'cell' : 'cells'}';
    }
    final c = _panelCell?.cell;
    if (set == null) return c == null ? 'Coverage cell' : '${c.heard} of ${c.pings} pings heard';
    final base = n == 0 ? 'No mapped repeater heard here' : '$n ${n == 1 ? 'repeater' : 'repeaters'} heard here';
    return _linkUnplaced > 0 ? '$base (+$_linkUnplaced not on the map)' : base;
  }

  static String roleLine(RepeaterPoint p) => p.isRoom ? 'Room server' : 'Repeater';

  Widget? _panel(BuildContext context) {
    final p = _panelPoint, cell = _panelCell, ping = _panelPing, v2 = _panelV2;
    if (p == null && cell == null && ping == null && v2 == null) return null;
    if (v2 != null && p == null && ping == null && (h3ResolutionOf(v2.h3) ?? kCoverageV2Res) < kCoverageV2Res) {
      final cv2 = widget.coverageV2;
      return MapInfoPanel(
        key: ValueKey('info-panel-summary-${v2.h3}'),
        title: 'This area', // as "This cell" close by: short, so the figures beside it stand in full
        summary: _linkBusy ? 'Loading…' : (_linkError ?? coverageSummaryLine(_summaryInfo)),
        line: !_linkBusy && _linkError == null && _summaryInfo != null ? '' : null, // the card has the same figures in words
        busy: _linkBusy,
        body: CoverageSummarySheet(
          info: _summaryInfo,
          meta: cv2?.meta ?? CoverageMeta.fallback,
          onZoomIn: cv2 == null ? null : () => _zoomIntoSummary(cv2, v2.lat, v2.lon),
        ),
        onClose: _clearLinks,
        bottomSafe: _panelInset == 0,
      );
    }
    if (v2 != null && p == null && ping == null) {
      final set = _currentLinks();
      final info = _v2Info;
      final mine = _ensureHexes().where((h) => h.id == v2.h3).firstOrNull;
      final meta = widget.coverageV2?.meta ?? CoverageMeta.fallback;
      return MapInfoPanel(
        key: ValueKey('info-panel-v2-${v2.h3}'),
        // Short: a phone's closed panel holds it beside "Predicted excellent".
        title: 'This cell',
        summary: _linkBusy
            ? 'Loading…'
            : (_linkError ?? coverageCellSummary(info, meta, mine: mine, unplaced: _linkUnplaced)),
        line: !_linkBusy && _linkError == null && info != null && _linkUnplaced == 0 ? '' : null, // the card starts with the same figures
        busy: _linkBusy,
        body: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CoverageCellSheet(info: info, meta: meta, mine: mine, h3: v2.h3, repeaterName: (k) => _placeRepeater(k)?.name),
            if (!_linkBusy && _linkError == null && (set?.ends.isNotEmpty ?? false)) CellRepeaterList(ends: set!.ends),
          ],
        ),
        onFit: !_linkBusy && (set?.ends.isNotEmpty ?? false) ? _fitLinks : null,
        onClose: _clearLinks,
        bottomSafe: _panelInset == 0,
      );
    }
    if (ping != null) {
      final set = _currentLinks();
      // The panel names the repeaters the lines lead to, also those only the map knows.
      final lookup = (_appOrNull()?.lookup ?? RepeaterLookup.empty).withMore([
        for (final e in set?.ends ?? const <LinkEnd>[]) RepeaterRef(key: e.id.toLowerCase(), name: e.name ?? '', lat: e.lat, lon: e.lon),
      ]);
      final n = set?.ends.length ?? 0;
      final best = bestSnr(ping);
      final heard = repeatersHeard(ping);
      final one = heard.length == 1 ? lookup.resolve(heard.first) : null;
      final summary = ping.kind == PingKind.rx
          ? 'Heard a packet'
          : ping.heardNothing
          ? 'Heard nothing'
          : heard.length == 1
          ? 'Heard ${one != null && (one.known || one.ambiguous) ? one.label : '1 repeater'}${best == null ? '' : '  ·  ${formatSnrShort(best)} dB'}${_linkUnplaced > 0 ? '  ·  not on the map' : ''}'
          : 'Heard ${heard.length} repeaters${best == null ? '' : '  ·  best ${formatSnrShort(best)} dB'}${_linkUnplaced > 0 ? '  ·  $_linkUnplaced not on the map' : ''}';
      return MapInfoPanel(
        key: ValueKey('info-panel-ping-${ping.id}'),
        title: 'Ping at ${tf.timeOfDay(ping.ts)}',
        summary: summary,
        busy: false,
        body: PingDetailSheet(ping: ping, lookup: lookup, embedded: true),
        scrollController: _pingScroll,
        onFit: n > 0 ? _fitLinks : null,
        onClose: _clearLinks,
        bottomSafe: _panelInset == 0,
      );
    }
    final set = _currentLinks();
    final canFit = !_linkBusy && _linkError == null && (set?.ends.isNotEmpty ?? false);
    final here = widget.position ?? (_latest == null ? null : LatLng(_latest!.lat, _latest!.lon));
    final units = AppScope.unitsOf(context);
    final Widget body;
    if (p != null) {
      body = RepeaterInspectorBody(
        showReach: _linkId != null && !_linkBusy,
        totals: _reachTotals,
        cells: _reachCells,
        distance: (km) => units.distance(km * 1000),
        details: RepeaterSheet(
          point: p,
          dismissOnOpen: false,
          scrollable: false,
          ctx: RepeaterSheetContext(position: here, openRegionPage: widget.openRepeaterPage, units: units),
        ),
      );
    } else {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CellSheet(cell: cell!),
          if (_linkId != null && !_linkBusy && _linkError == null) CellRepeaterList(ends: set?.ends ?? const []),
        ],
      );
    }
    return MapInfoPanel(
      key: ValueKey('info-panel-${p?.key ?? cell!.id}'),
      title: p?.name ?? 'Coverage cell',
      badge: p != null && (_appOrNull()?.ownsRadio(p.key) ?? false) ? const OwnedByYouChip() : null,
      summary: _panelSummary(),
      // Beside a long repeater name the header has room for "19 cells"; the open panel has the name in full.
      line: p == null ? null : _linkError == null ? p.name : '${p.name}: $_linkError',
      busy: _linkBusy,
      body: body,
      onFit: canFit ? _fitLinks : null,
      onClose: _clearLinks,
        bottomSafe: _panelInset == 0,
    );
  }

  /// A repeater from the drive's own list (the amber markers) as the point the panel works with: the network or
  /// roster row when one has it, else what the marker knows.
  RepeaterPoint _pointForRef(RepeaterRef r) {
    for (final src in [_rosterSource(), widget.repeaterSource]) {
      if (src == null) continue;
      for (final layer in [kRosterLayerId, kNetworkLayerId]) {
        final i = src.pointsOf(layer).indexOf(r.key);
        if (i >= 0) return src.pointAt(layer, i);
      }
    }
    return RepeaterPoint(
      layerId: kNetworkLayerId,
      source: RepeaterPointSource.global,
      key: r.key,
      name: _nameFor(r),
      isRoom: r.isRoom,
      lat: r.lat,
      lon: r.lon,
      band: 0,
    );
  }

  /// Tap a ping dot: a line to every repeater that heard it, labelled with its SNR, and the ping's own details.
  void _showPingLinks(DrivePing p) {
    _panelHost.close(); // the newest thing the person tapped takes the one transient slot
    final app = _appOrNull();
    final lookup = app?.lookup;
    final ends = <LinkEnd>[];
    var unplaced = 0;
    for (final e in p.echoes) {
      final ref = lookup?.resolve(e.repeater).ref;
      final placed = ref != null ? (lat: ref.lat, lon: ref.lon, name: _nameFor(ref)) : _placeRepeater(e.repeater);
      if (placed == null) {
        unplaced++;
        continue;
      }
      ends.add(LinkEnd(lat: placed.lat, lon: placed.lon, id: e.repeater, name: placed.name, pings: 1, snr: e.snrDb));
    }
    _linkGen++;
    setState(() {
      _linkId = 'ping:${p.id}';
      _linkBusy = false;
      _linkError = null;
      _linkUnplaced = unplaced;
      _panelPing = p;
      _panelPoint = null;
      _panelCell = null;
      _reachTotals = null;
      _linkSet = null;
      _linkBuild = (_) => LinkSet(id: 'ping:${p.id}', lat: p.lat, lon: p.lon, title: 'Ping', ends: ends, unplaced: unplaced);
    });
  }

  void _fitLinks() {
    final s = _currentLinks();
    if (s == null || s.ends.isEmpty) return;
    setState(() => _follow = false); // the person framed these links: keep that view until Recenter
    // The room between the buttons at the top and the inspector's header (the button that asks for this folds the panel to it).
    var room = widget.overlayPadding + EdgeInsets.only(top: widget.topClearance, bottom: _panelInset + mapPanelHeaderHeight(context));
    // An open panel (the drive's) keeps its room, or the links end behind it. Only where that leaves less than 80 points,
    // as on a phone on its side, do the edges give way.
    final size = _controller.camera.nonRotatedSize, most = math.max(size.height - 64 - 80, 0.0);
    if (room.vertical > most) room *= (most / room.vertical).clamp(0.0, 1.0);
    _controller.fitCamera(CameraFit.coordinates(
      coordinates: [LatLng(s.lat, s.lon), for (final e in s.ends) LatLng(e.lat, e.lon)],
      padding: room + const EdgeInsets.all(32),
      maxZoom: 15,
    ));
  }

  /// A tap on a badge of the drive's own repeaters: select it and show its panel, a second tap puts it away.
  void _onBadgeTap(RepeaterBadge b) {
    final r = _refFor(b.key);
    if (r == null) return;
    _hits.submit(MapHitCandidate(MapHitKind.repeater, () {
      final on = _selectedRepeater != r.key;
      _select(on ? r.key : null);
      if (on) {
        _showRepeaterLinks(_pointForRef(r));
      } else {
        _clearLinks();
      }
    }));
  }

  /// A tap on a clustered repeater layer or an observer (cells come through [MapOptions.onTap]).
  void _onHit(MapHit hit) {
    if (hit is RepeaterHit || hit is ClusterHit) MapPrefs.shared.markTipSeen('repeater');
    // One tap, one decision (MapHitResolver): the same tap also reaches the map itself and any marker under the finger.
    _hits.submit(MapHitCandidate(hit is ObserverHit ? MapHitKind.observer : MapHitKind.repeater, () => _applyHit(hit)));
  }

  void _applyHit(MapHit hit) {
    if (!mounted) return;
    if (hit is ClusterHit && hit.colocated.length <= 1) setState(() => _follow = false); // the camera moves to it
    final here = widget.position ?? (_latest == null ? null : LatLng(_latest!.lat, _latest!.lon));
    if (hit is RepeaterHit) {
      _showRepeaterLinks(hit.point);
      return;
    }
    if (hit is ClusterHit && hit.colocated.length == 1) {
      _showRepeaterLinks(hit.colocated.single);
      return;
    }
    // An observer and repeaters stacked on one spot sit on the map: the transient panel, not a modal sheet.
    if (hit is ObserverHit) {
      _showHitPanel(
        // The sheet names the observer itself; the header says what kind of thing was tapped.
        title: 'Observer',
        status: null,
        child: ObserverSheet(observer: hit.observer, regionName: hit.regionName, ctx: ObserverSheetContext(position: here)),
      );
      return;
    }
    if (hit is ClusterHit && hit.colocated.length > 1) {
      _showHitPanel(
        title: 'Repeaters',
        status: null,
        child: RepeaterListSheet(points: hit.colocated, onPick: _showRepeaterLinks),
      );
      return;
    }
    showMapHitSheet(
      context,
      hit,
      controller: _controller,
      repeaterContext: RepeaterSheetContext(position: here, openRegionPage: widget.openRepeaterPage),
      observerContext: ObserverSheetContext(position: here),
      onPlanNode: widget.onPlanNode ?? _planNodeSheet,
      onLongPress: widget.onLongPress,
    );
  }

  /// Shows [child] as the map's transient panel `drive.hit` (closed by its X, a tap on empty map, or the next thing tapped).
  void _showHitPanel({required String title, required String? status, required Widget child}) {
    _panelHost.show(
      id: kHitPanelId,
      builder: (context) => MapPanel(
        id: kHitPanelId,
        title: title,
        status: status == null ? null : Text(status),
        bottomSafe: _panelInset == 0,
        onClose: () => _panelHost.close(kHitPanelId),
        child: child,
      ),
    );
  }

  // Hexagons: the H3 library is loaded once; the roll-up reruns only when the ping list changes.
  List<DrivePing>? _hexSrc;
  int _hexSrcLen = -1;
  int _hexSrcRes = -1;
  List<HexCell> _hexCells = const [];

  /// The resolution the drive's hexagons are drawn at: the pinned one, else the one for the current zoom.
  /// Small captions on the map (ring distances, link distances, heard names) are drawn from this zoom; zoomed out to a
  /// whole region they only pile on top of the repeater bubbles.
  static const double captionMinZoom = 10;
  bool get _captions => (_zoomNow ?? _initialZoom) >= captionMinZoom;

  int get hexResolution => (widget.hexRes ?? coverageResForZoom(_zoomNow ?? _initialZoom)).clamp(7, 11);

  List<HexCell> _ensureHexes() {
    final h3 = CoverageMap.hexEngine;
    if (h3 == null) return const [];
    final v2 = widget.coverageV2 != null;
    final res = v2 ? 11 : hexResolution;
    if (identical(_hexSrc, widget.pings) && _hexSrcLen == widget.pings.length && _hexSrcRes == res) return _hexCells;
    _hexSrc = widget.pings;
    _hexSrcLen = widget.pings.length;
    _hexSrcRes = res;
    try {
      _hexCells = v2 ? buildDriveCells(widget.pings, h3, sf: presetSf(widget.coverageV2!.meta.defaultPreset)) : buildHexCells(widget.pings, h3, res: res);
    } catch (_) {
      _hexCells = const [];
    }
    return _hexCells;
  }

  DrivePing? get _latest {
    _ensureSorted();
    return _latestCache;
  }

  void _ensureSorted() {
    if (identical(_sortedSrc, widget.pings)) return;
    _sortedSrc = widget.pings;
    // Oldest first so the newest dots are on top.
    _sorted = List.of(widget.pings)..sort((a, b) => a.ts.compareTo(b.ts));
    DrivePing? l;
    for (final p in widget.pings) {
      if (l == null || p.ts.isAfter(l.ts) || (p.ts == l.ts && p.id != l.id && identical(p, widget.pings.first))) l = p;
    }
    _latestCache = l;
  }

  void _ensureMarkers() {
    if (identical(_markerSrcRepeaters, widget.repeaters) && identical(_markerSrcHeard, widget.heard)) return;
    _markerSrcRepeaters = widget.repeaters;
    _markerSrcHeard = widget.heard;
    final byKey = <String, HeardView>{};
    final extra = <RepeaterRef>[];
    final known = {for (final r in widget.repeaters) r.key};
    for (final h in widget.heard ?? const <HeardView>[]) {
      final ref = h.ref;
      if (ref == null) continue;
      byKey.putIfAbsent(ref.key, () => h);
      // Heard repeaters found in another directory (not CMAT's list) still get a marker.
      if (known.add(ref.key)) extra.add(ref);
    }
    _heardByKey = byKey;
    _markerRepeaters = extra.isEmpty ? widget.repeaters : [...widget.repeaters, ...extra];
  }

  LatLng get _initialCenter {
    if (widget.position != null) return widget.position!;
    final l = _latest;
    if (l != null) return LatLng(l.lat, l.lon);
    // Nothing of our own: the viewed region comes before the mean of whatever repeaters happen to be loaded.
    if (widget.fallbackCenter != null) return widget.fallbackCenter!;
    if (widget.repeaters.isNotEmpty) {
      var lat = 0.0, lon = 0.0;
      for (final r in widget.repeaters) {
        lat += r.lat;
        lon += r.lon;
      }
      return LatLng(lat / widget.repeaters.length, lon / widget.repeaters.length);
    }
    return continentalCenter;
  }

  double get _initialZoom {
    if (widget.position != null || widget.pings.isNotEmpty) return 13.6;
    if (widget.fallbackCenter != null) return 8;
    if (widget.repeaters.isNotEmpty) return 11;
    return continentalZoom;
  }

  CameraFit? get _initialFit {
    if (_hadCamera) return null;
    if (widget.fitToPings && widget.pings.length >= 2) {
      return CameraFit.coordinates(
        coordinates: [for (final p in widget.pings) LatLng(p.lat, p.lon)],
        padding: const EdgeInsets.all(40) + widget.overlayPadding,
        maxZoom: 15.5, // a short drive should still show its streets, not upscaled blurry tiles
      );
    }
    // Nothing of our own (no position, no pings): the viewed region's bounds come first.
    if (widget.position == null && widget.pings.isEmpty && widget.fallbackBounds != null) {
      return CameraFit.bounds(bounds: widget.fallbackBounds!, padding: const EdgeInsets.all(24) + widget.overlayPadding, maxZoom: 12);
    }
    // Nothing of our own to frame yet (no position, no pings): frame the network-coverage cells instead, so the
    // background layer is actually visible on first open rather than requiring a manual pan to find it.
    if (widget.position == null && widget.pings.isEmpty && widget.networkCells.isNotEmpty) {
      return CameraFit.coordinates(
        coordinates: [for (final n in widget.networkCells) for (final b in n.boundary) LatLng(b.lat, b.lon)],
        padding: const EdgeInsets.all(40) + widget.overlayPadding,
        maxZoom: 15,
      );
    }
    return null;
  }

  /// True when a map was mounted on this controller before: its camera is kept, the starting fit is not applied again.
  bool _hadCamera = false;

  @override
  void initState() {
    super.initState();
    // What is on the map when it opens is the baseline: only cells and repeaters that arrive later flash or ring.
    _noteNewCells();
    _noteFirstHeard();
    _selectedRepeater = widget.highlightKey;
    _hadCamera = _vc.initialised;
    if (!_hadCamera) {
      _vc.initialised = true;
      if (!widget.follow) _fc.userMoved();
    }
    _hits.onNothing = _tapOnNothing;
    _syncPanelHost();
    _watchOverlays();
    if (widget.takesFocusRequests) {
      MainMapFocus.notifier.addListener(_onFocusRequest);
      MainMapFocus.zoomRequest.addListener(_onZoomRequest);
    }
    _prefs.addListener(_onPrefs);
    if (widget.puck != null) unawaited(openSharedMapPrefs());
    _watchCoverage();
    if (widget.showTiles ?? CoverageMap.tilesByDefault) _watchNetwork();
  }

  /// The phone's own view of the network closes or opens the tile gate at once (no doomed requests while offline).
  /// Dev builds only (screenshot harness): switching the forced-offline switch back off re-asks for every tile, like regaining the network.
  void _onForcedOffline() {
    if (!TileFetchGate.debugForceOffline.value) _tileReset.add(null);
  }

  // The network came back after failed tile requests: every tile layer is asked again (throttled, see TileReask).
  final TileReask _reask = TileReask();
  Timer? _reaskTimer;
  void _onTilesRecovered() {
    if (!mounted || _reaskTimer != null) return;
    _reaskTimer = Timer(_reask.waitAt(DateTime.now()), () {
      _reaskTimer = null;
      if (!mounted) return;
      _reask.done(DateTime.now());
      _tileReset.add(null);
      _retryCoverage();
    });
  }

  // No server answers while the phone says it is online: the map says so, and asks for one tile now and then until one does.
  Timer? _probeTimer;
  void _onUnreachable() {
    _probeTimer?.cancel();
    _probeTimer = null;
    if (!mounted) return;
    if (_tiles().gate.unreachable.value) _probeTimer = Timer.periodic(const Duration(seconds: 20), (_) => unawaited(_tiles().probe()));
  }

  void _watchNetwork() {
    _tiles().gate.unreachable.addListener(_onUnreachable);
    TileFetchGate.debugForceOffline.addListener(_onForcedOffline);
    _tiles().gate.recoveries.addListener(_onTilesRecovered);
    final net = CoverageMap.debugNetwork ?? CoverageMap._phoneNetwork;
    unawaited(net.current().then((k) {
      _tiles().gate.setPhoneOnline(k != NetworkKind.offline);
      _offline.value = k == NetworkKind.offline;
    }, onError: (Object _) {}));
    _netSub = net.changes.listen((k) {
      final online = k != NetworkKind.offline;
      final wasOffline = _offline.value;
      _tiles().gate.setPhoneOnline(online);
      _offline.value = !online;
      // Tiles that failed while offline are asked for again: only when the phone COMES BACK online. Android reports every
      // change of the network's capabilities (signal, bandwidth) as a connectivity event (connectivity_plus 7.3,
      // onCapabilitiesChanged, plus one right after the map subscribes), and each reset took the base map off the map and
      // stranded the tiles still being drawn: the Drive base map at region zoom stayed blank (MS-Tab, Nov 28 2026).
      if (online && wasOffline) {
        _tileReset.add(null);
        _retryCoverage();
      }
    }, onError: (Object _) {});
  }

  void _onPrefs() {
    if (!mounted) return;
    final was = _headingUpApplied;
    if (was && !_prefs.headingUp) _northUp(); // heading-up off: the map turns back to north
    _headingUpApplied = _prefs.headingUp;
    setState(() {});
  }

  bool _headingUpApplied = false;

  MeshTileProvider _tiles() => _tileProvider ??= MeshTileProvider(client: CoverageMap.debugTileClient);

  @override
  void didUpdateWidget(CoverageMap old) {
    super.didUpdateWidget(old);
    _watchCoverage();
    if (!identical(old.layerState, widget.layerState)) WidgetsBinding.instance.addPostFrameCallback((_) => _updateStatus());
    if (!identical(old.pings, widget.pings) || old.pings.length != widget.pings.length) _noteNewCells();
    if (!identical(old.heard, widget.heard)) _noteFirstHeard();
    if (old.follow != widget.follow) _follow = widget.follow;
    if (!old.driving && widget.driving) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _goToMe();
      });
    }
    // The viewed region changed (or the index finished loading) while there is nothing else to look at: recentre.
    final fallbackChanged = old.fallbackCenter != widget.fallbackCenter || old.fallbackBounds != widget.fallbackBounds;
    if (fallbackChanged &&
        widget.fallbackCenter != null &&
        _ready &&
        widget.position == null &&
        widget.pings.isEmpty &&
        (widget.repeaters.isEmpty || widget.fallbackBounds != null)) {
      final b = widget.fallbackBounds;
      if (b != null) {
        _controller.fitCamera(CameraFit.bounds(bounds: b, padding: const EdgeInsets.all(24) + widget.overlayPadding, maxZoom: 12));
      } else {
        _controller.move(widget.fallbackCenter!, 10);
      }
    }
    if (old.highlightKey != widget.highlightKey) {
      _selectedRepeater = widget.highlightKey;
      if (widget.highlightKey != null) _focusRepeater(widget.highlightKey!);
      return;
    }
    final pos = widget.position;
    if (!_follow || !_ready) return; // a map the person moved is never moved by code: pings and fixes just draw
    // The location button was tapped with no position on screen yet (or on an overview): its fix lands at street level.
    if (_locateZoomPending && pos != null && pos != old.position) {
      _locateZoomPending = false;
      if (_controller.camera.zoom < 11) {
        _vc.firstFixZoomDone = true;
        _controller.move(pos, _locateZoom);
        return;
      }
    }
    // First real GPS location after opening on an overview (zoomed out past 12): zoom in to street level, once per session.
    // Pings never change the zoom.
    if (old.position == null && pos != null && !_vc.firstFixZoomDone && _controller.camera.zoom < 12) {
      _vc.firstFixZoomDone = true;
      _vc.followOffset = null;
      _controller.move(pos, 13.6);
      return;
    }
    if (widget.puck?.pose != null) return; // the live puck drives the camera frame by frame (_onPuckFrame)
    if (pos != null) {
      if (pos != old.position) _keepAt(pos);
    } else {
      final l = _latest;
      final ol = old.pings.isEmpty ? null : old.pings.first;
      if (l != null && (ol == null || ol.id != l.id || old.pings.length != widget.pings.length)) _keepAt(LatLng(l.lat, l.lon));
    }
  }

  RepeaterRef? _refFor(String key) {
    _ensureMarkers();
    for (final r in _markerRepeaters) {
      if (r.key == key) return r;
    }
    return null;
  }

  /// "Open the map here" from a preview (map_preview.dart): look at that spot and stop following until Recenter.
  void _onFocusRequest() {
    final r = MainMapFocus.notifier.value;
    if (r == null || !_ready || !mounted || r.target != widget.focusTarget) return;
    MainMapFocus.taken(r);
    _follow = false;
    _controller.move(r.at, r.zoom);
    if (r.hasOverlay) unawaited(_planSource?.applyFocus(r));
    setState(() {});
  }

  /// Siri asked to zoom the main map in or out: one or more levels around the current centre (following stays on).
  void _onZoomRequest() {
    final r = MainMapFocus.zoomRequest.value;
    if (r == null || !_ready || !mounted) return;
    MainMapFocus.zoomRequest.value = null;
    final cam = _controller.camera;
    _controller.move(cam.center, (cam.zoom + r.$1).clamp(3, 18).toDouble());
  }

  /// The plan layer's provider: the host's, else (main map) the shared one.
  PlanOverlayController? get _planSource => widget.planOverlay ?? (widget.takesFocusRequests ? MainMapFocus.overlay : null);

  /// A plan node was tapped: it wins every tap (MapHitKind.planNode).
  void _onPlanNodeTap(PlanOverlayNode n) {
    _hits.submit(MapHitCandidate(MapHitKind.planNode, () => _applyHit(PlanNodeHit(nodeId: n.id, name: n.name, lat: n.at.latitude, lon: n.at.longitude))));
  }

  /// A long-press: on a drawn plan node it is that node, else a pin on bare map.
  void _onLongPress(LatLng point) {
    final src = _planSource;
    final ls = widget.layerState ?? kDefaultLayerState;
    final node = (src != null && ls.isOn(kPlanLayerId)) ? planNodeAt(src.drawnNodes, _controller.camera, point) : null;
    unawaited(AppHaptics.selection());
    MapPrefs.shared.markTipSeen('longpress');
    _applyHit(node != null
        ? PlanNodeHit(nodeId: node.id, name: node.name, lat: node.at.latitude, lon: node.at.longitude)
        : LongPressHit(lat: point.latitude, lon: point.longitude));
  }

  /// No host handler: the plan node sheet (what it is, how far, Navigate, Remove plan from map).
  Future<bool> _planNodeSheet(BuildContext context, PlanNodeHit hit) async {
    final src = _planSource;
    final n = src?.nodeById(hit.nodeId);
    if (src == null || n == null) return false;
    final here = widget.position ?? (_latest == null ? null : LatLng(_latest!.lat, _latest!.lon));
    await showPlanNodeSheet(context, n, here: here, onRemove: src.clear);
    return true;
  }

  /// Frames the repeater together with where we are (stops following until Recenter).
  void _focusRepeater(String key) {
    final r = _refFor(key);
    if (r == null || !_ready) return;
    final here = widget.position ?? (_latest == null ? null : LatLng(_latest!.lat, _latest!.lon));
    final pts = [LatLng(r.lat, r.lon), ?here];
    _follow = false;
    if (pts.length == 1) {
      _controller.move(pts.single, math.max(_controller.camera.zoom, 13));
    } else {
      _controller.fitCamera(
        CameraFit.coordinates(
          coordinates: pts,
          padding: const EdgeInsets.fromLTRB(115, 150, 115, 70) + widget.overlayPadding,
          maxZoom: 15,
        ),
      );
    }
  }

  /// The part of the map widget covered by overlays and the Drive screen's top / bottom clearances (panel): what follow keeps
  /// the puck out of.
  EdgeInsets get _followPad => widget.overlayPadding + EdgeInsets.only(top: widget.topClearance, bottom: widget.bottomClearance);

  /// Where [at] is on the screen under [cam], as an offset from the map widget's centre (screen pixels).
  static ({double dx, double dy}) _screenOffset(MapCamera cam, LatLng at) {
    final d = cam.projectAtZoom(at, cam.zoom) - cam.projectAtZoom(cam.center, cam.zoom);
    final r = cam.rotation * math.pi / 180;
    return (dx: d.dx * math.cos(r) - d.dy * math.sin(r), dy: d.dx * math.sin(r) + d.dy * math.cos(r));
  }

  /// The follow offset to use for [at] this frame: the remembered one (or where [at] is now), kept inside the visible area.
  ({double dx, double dy}) _followOffsetFor(MapCamera cam, LatLng at) {
    final size = cam.nonRotatedSize;
    final pad = _followPad;
    final want = _vc.followOffset ?? _screenOffset(cam, at);
    final a = keepInView(
      dx: want.dx, dy: want.dy, width: size.width, height: size.height, left: pad.left, top: pad.top, right: pad.right, bottom: pad.bottom);
    _vc.followOffset = a;
    return a;
  }

  /// The camera centre that puts [at] at screen offset [a] with zoom [z] and rotation [rot].
  static LatLng _centreFor(MapCamera cam, LatLng at, ({double dx, double dy}) a, double z, double rot) {
    final r = rot * math.pi / 180;
    final rx = a.dx * math.cos(r) + a.dy * math.sin(r);
    final ry = -a.dx * math.sin(r) + a.dy * math.cos(r);
    return cam.unprojectAtZoom(cam.projectAtZoom(at, z) - Offset(rx, ry), z);
  }

  /// Following without a live puck (position or newest ping changed): keep [at] at its place on the screen, same zoom.
  void _keepAt(LatLng at) {
    final cam = _controller.camera;
    final c = _centreFor(cam, at, _followOffsetFor(cam, at), cam.zoom, cam.rotation);
    if ((c.latitude - cam.center.latitude).abs() < 1e-9 && (c.longitude - cam.center.longitude).abs() < 1e-9) return;
    _controller.move(c, cam.zoom);
  }

  /// One display frame of the puck: while following, moves the camera so the arrow keeps its place on the screen (where it
  /// was when follow started, the middle after Recenter), from the SAME pose the arrow is drawn with, in the same frame, so
  /// there is nothing to lag or fight. The zoom is never changed (except the opt-in zoom-by-speed). A finger on the map, or a
  /// map the person moved, is left alone until the Recenter button.
  void _onPuckFrame(LatLng at, double dt) {
    final puck = widget.puck;
    if (puck == null || !_ready) return;
    final tele = widget.telemetry;
    if (tele != null) {
      tele.mode = _fc.following ? 'follow' : 'paused';
      tele.headingUp = _prefs.headingUp;
    }
    if (!_fc.shouldDrive) return;
    final pose = puck.pose;
    if (pose == null) return;
    final cam = _controller.camera;
    var z = cam.zoom;
    if (_prefs.zoomBySpeed) {
      // Fewer zoom bands, landing exactly on each (battery plan A14): the basemap re-rasterises only on a real band change.
      _zoomOffset = easeTowardSnapped(_zoomOffset, speedZoomBand(pose.speedMps), dt, 1.5);
      z = (_userZoom + _zoomOffset).clamp(3.0, 18.0).toDouble();
    } else {
      _zoomOffset = 0;
      _userZoom = z;
    }
    var rot = cam.rotation;
    final mh = puck.mapHeadingDeg;
    if (_prefs.headingUp && mh != null) rot = rot + shortestArc(rot, headingUpRotation(mh));
    final c = _centreFor(cam, at, _followOffsetFor(cam, at), z, rot);
    if (z == cam.zoom && rot == cam.rotation && (c.latitude - cam.center.latitude).abs() < 1e-9 && (c.longitude - cam.center.longitude).abs() < 1e-9) return;
    _controller.moveAndRotate(c, z, rot);
    tele?.drives++;
    tele?.zoom = z;
  }

  LatLng? get _livePosition {
    final p = widget.puck?.pose;
    return p == null ? widget.position : LatLng(p.lat, p.lon);
  }

  /// The Recenter button: follow is on again and the position goes to the middle of the visible area. The zoom stays.
  /// Frames every ping of the drive again (the past drive's "Show whole drive"); follow stays off.
  void _showWholeDrive() {
    if (!_ready || widget.pings.length < 2) return;
    setState(() => _follow = false);
    _controller.fitCamera(CameraFit.coordinates(
      coordinates: [for (final p in widget.pings) LatLng(p.lat, p.lon)],
      padding: const EdgeInsets.all(40) + widget.overlayPadding,
      maxZoom: 15.5,
    ));
  }

  void _recenter() {
    setState(() => _follow = true);
    final target = _livePosition ?? (_latest == null ? null : LatLng(_latest!.lat, _latest!.lon));
    if (!_ready) return;
    final cam = _controller.camera;
    final size = cam.nonRotatedSize;
    final pad = _followPad;
    _vc.followOffset = followAnchor(width: size.width, height: size.height, left: pad.left, top: pad.top, right: pad.right, bottom: pad.bottom);
    if (target == null) return;
    if (widget.puck != null && widget.puck!.pose != null) {
      _onPuckFrame(target, 0.016); // the follower puts it at its place on the screen at once
    } else {
      _keepAt(target);
    }
  }

  /// Zoom a location-button tap brings an overview map in to (the same street level as the first fix of a session).
  static const double _locateZoom = 13.6;
  bool _locateZoomPending = false;

  /// The location button with no drive: follow again, go to the held position now (zooming in from an overview), and ask the
  /// app for a fresh fix; when it lands, [didUpdateWidget] moves the camera to it (still following, zoom kept).
  void _locate() {
    if (_prefs.headingUp) _prefs.headingUp = false;
    _goToMe();
    widget.onLocate?.call();
  }

  void _goToMe() {
    _locateZoomPending = true;
    _recenter();
    final pos = _livePosition;
    if (_ready && pos != null && _controller.camera.zoom < 11) {
      _locateZoomPending = false;
      _controller.move(pos, _locateZoom);
    }
  }

  void _northUp() {
    if (!_ready) return;
    _controller.rotate(0);
    _rotationN.value = 0;
  }

  void _select(String? key) {
    setState(() => _selectedRepeater = key);
    widget.onSelectRepeater?.call(key);
  }

  @override
  void dispose() {
    _status.dispose();
    _tipTimer?.cancel();
    for (final t in _effectTimers) {
      t.cancel();
    }
    _effectTimers.clear();
    MainMapFocus.notifier.removeListener(_onFocusRequest);
    MainMapFocus.zoomRequest.removeListener(_onZoomRequest);
    _hits.dispose();
    _listenedHost?.removeListener(_onPanelHost);
    _ownHost?.dispose();
    _boundsTimer?.cancel();
    _prefs.removeListener(_onPrefs);
    unawaited(_netSub?.cancel());
    _offline.dispose();
    TileFetchGate.debugForceOffline.removeListener(_onForcedOffline);
    _reaskTimer?.cancel();
    _tileProvider?.gate.recoveries.removeListener(_onTilesRecovered);
    _tileProvider?.gate.unreachable.removeListener(_onUnreachable);
    _probeTimer?.cancel();
    _coverageWatched?.removeListener(_coverageOnScreen);
    unawaited(_tileReset.close());
    _tileProvider?.close(); // the map owns the provider; a tile layer's own dispose() does not close it
    _pingScroll.dispose();
    _ownSource?.dispose();
    _ownFeed?.dispose();
    if (_ownsVc) _vc.dispose();
    super.dispose();
  }

  /// Tells the host which part of the world is on screen (after the frame: this can run while the map builds).
  void _reportBounds({bool force = false}) {
    final cb = widget.onBoundsChanged;
    if (cb == null) return;
    // While the camera follows the car this is called every frame: at most ~3 reports a second, and one more after it settles.
    final now = DateTime.now();
    if (!force && now.difference(_lastBounds) < const Duration(milliseconds: 300)) {
      _boundsTimer?.cancel();
      _boundsTimer = Timer(const Duration(milliseconds: 320), () => _reportBounds(force: true));
      return;
    }
    _lastBounds = now;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_ready) return;
      final b = _controller.camera.visibleBounds;
      cb(GeoBounds(b.south, b.west, b.north, b.east));
    });
  }

  // ---------- cell layers: prepared once per data / palette change, painted from a cached picture ----------
  CellLayerData? _netData;
  List<NetworkCell>? _netSrc;
  MeshSonarColors? _netMc;
  Brightness? _netBr;

  CellLayerData _networkData(BuildContext context) {
    final cells = widget.networkCells;
    final mc = MeshSonarColors.of(context);
    final br = Theme.of(context).brightness;
    final cur = _netData;
    if (cur != null && identical(_netSrc, cells) && identical(_netMc, mc) && _netBr == br) return cur;
    final v2 = widget.coverageV2;
    if (v2 != null) {
      // Coverage v2 cells from public-coverage?metric=mean (time travel, filters, offline): the same styles as the tiles.
      final shapes = <CellShape>[
        for (final n in cells)
          if (n.cell != null) CellShape(n.boundary, measuredStyleIndex(n.cell!.band ?? 0, n.cell!.attempts < v2.meta.faintBelow)),
      ];
      final d = CellLayerData(shapes, measuredStyles(CoverageBandColors.of(mc.palette, br)), dotBelowZoom: v2.meta.hexFromZoom.toDouble(), dotPx: 3);
      _netData = d;
      _netSrc = cells;
      _netMc = mc;
      _netBr = br;
      return d;
    }
    final colours = <int, Color>{};
    Color colourOf(NetworkCell n) =>
        colours.putIfAbsent(n.level.index, () => networkLevelColor(context, n.level));
    final d = CellLayerData.build(cells.length, (i) => cells[i].boundary, (i) {
      final n = cells[i];
      final c = colourOf(n);
      // One or two pings are a thin sample: drawn fainter than a cell the network measured properly.
      final (fill, edge) = cellAlphas(n.level, n.cell?.pings ?? kMinCellPings);
      return CellStyle(c.withValues(alpha: fill), c.withValues(alpha: edge), 1);
    });
    _netData = d;
    _netSrc = cells;
    _netMc = mc;
    _netBr = br;
    return d;
  }

  // Redundancy cells as raster data, rebuilt only when the cells, the theme or the definition change.
  CellLayerData? _redData;
  List<RedundancyCell>? _redSrc;
  bool? _redDark;
  String? _redVersion;
  CellLayerData _redundancyData(bool dark) {
    final d = ActiveMapDefinition.current;
    final cur = _redData;
    if (cur != null && identical(_redSrc, widget.redundancyCells) && _redDark == dark && _redVersion == d.version) return cur;
    final hexFrom = widget.coverageV2?.meta.hexFromZoom.toDouble();
    final data = redundancyLayerData(widget.redundancyCells, d, CoverageMap.hexEngine, dark: dark, dotBelowZoom: hexFrom);
    _redData = data;
    _redSrc = widget.redundancyCells;
    _redDark = dark;
    _redVersion = d.version;
    return data;
  }

  /// A tap on an estimated repeater: what it is and how sure the position is (never presented as a real position).
  void _showEstimate(RepeaterEstimate e) {
    if (!mounted) return;
    final name = e.name?.trim().isNotEmpty == true ? e.name!.trim() : 'Repeater ${e.key.substring(0, e.key.length < 4 ? e.key.length : 4)}';
    _showHitPanel(
      title: name,
      status: 'Estimated position',
      child: Builder(
       builder: (ctx) => SingleChildScrollView(
        key: const Key('estimated-sheet'),
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('This ${e.role == 'room' ? 'room server' : 'repeater'} has not shared its position. It is placed from the repeaters around it, so the real spot can be some distance away.', style: Theme.of(ctx).textTheme.bodyMedium),
            const SizedBox(height: 8),
            Text('${e.confidenceText}, from ${e.anchors} ${e.anchors == 1 ? 'neighbor' : 'neighbors'}${e.spreadKm == null ? '' : ' up to ${AppScope.unitsOf(ctx).distance(approx: true, e.spreadKm! * 1000)} apart'}.', key: const Key('estimated-confidence'), style: Theme.of(ctx).textTheme.bodyMedium),
          ],
        ),
       ),
      ),
    );
  }

  CellLayerData? _hexLayerData;
  List<HexCell>? _hexLayerSrc;
  MeshSonarColors? _hexLayerMc;
  PingColorMode? _hexLayerMode;

  /// A repeater the `heard` layer draws: heard this drive, lit by the newest ping or selected. A map with no heard list (the
  /// drive-detail map, which has no roster or network layer) keeps drawing every repeater it was given.
  bool _drawnAsHeard(String key, Set<String> legacyLit) =>
      widget.heard == null || _heardByKey.containsKey(key) || legacyLit.contains(key) || key == _selectedRepeater;

  /// The drive's own hexagons (layer `hexes`, "Your coverage"). Coloured like the Pings layer (Drive plan 7.3 F3): by best SNR in
  /// the By-SNR mode, green when any ping in the hexagon was heard / grey when none was in the Heard mode.
  CellLayerData _hexData(MeshSonarColors mc, PingColorMode mode) {
    final hexes = _ensureHexes();
    final cur = _hexLayerData;
    if (cur != null && identical(_hexLayerSrc, hexes) && identical(_hexLayerMc, mc) && _hexLayerMode == mode) return cur;
    final v2 = widget.coverageV2;
    if (v2 != null) {
      // Coverage v2 "This drive": the measured look (same bands, same faint rule) with a solid outline in the band colour so the
      // drive's own cells stand out on top of everyone's; dots when zoomed out (D11).
      final bands = CoverageBandColors.of(mc.palette, Theme.of(context).brightness);
      final base = measuredStyles(bands);
      final styles = [
        for (var i = 0; i < base.length; i++)
          CellStyle(base[i].fill, i ~/ 2 == 0 ? base[i].border : bands[i ~/ 2], 1.2, null, base[i].dot),
      ];
      final shapes = [
        for (final h in hexes) CellShape(h.boundary, measuredStyleIndex(h.band ?? 0, h.sent < v2.meta.faintBelow)),
      ];
      final d = CellLayerData(shapes, styles, dotBelowZoom: v2.meta.hexFromZoom.toDouble(), dotPx: 3);
      _hexLayerData = d;
      _hexLayerSrc = hexes;
      _hexLayerMc = mc;
      _hexLayerMode = mode;
      return d;
    }
    final d = CellLayerData.build(hexes.length, (i) => hexes[i].boundary, (i) {
      final h = hexes[i];
      final c = hexColor(mc, h, mode);
      return CellStyle(c.withValues(alpha: h.wasHeard ? 0.34 : 0.22), c.withValues(alpha: 0.75), 1.2);
    });
    _hexLayerData = d;
    _hexLayerSrc = hexes;
    _hexLayerMc = mc;
    _hexLayerMode = mode;
    return d;
  }

  /// The app layer slots in the active Map Definition's drawing order. Predicted / Heard / Measured are one slot (`measured`,
  /// drawn in the definition's order inside it); Repeaters and All MeshCore repeaters are one painter, placed at the lower of
  /// the two; Observers and Moving phones one marker layer at the lower of the two.
  List<String> _paintOrder() => coverageMapPaintOrder();

  /// The observers and moving phones, or null when both are off or there are none.
  Widget? _observerPins(MapLayerState layers) {
    final fixed = layers.isOn('observers'), phones = layers.isOn('phones');
    if (!(fixed || phones) || widget.observers.isEmpty) return null;
    return ObserverLayer(observers: widget.observers, regionName: widget.observersRegionName, onHit: _onHit, showFixed: fixed, showMobile: phones);
  }

  /// The "Colour nodes by" tint of a repeater key from the roster's own fields, or null when colour-by is off.
  int? Function(String key)? _tintOf(RepeaterMapSource? source, bool dark) {
    final variable = colourByNow();
    if (variable == 'none' || source == null) return null;
    return (key) {
      final r = source.feed.rosterDetail(key);
      return r == null ? null : nodeTintArgb(variable, rosterTintId(r, variable), dark: dark);
    };
  }

  /// Tests: the camera now.
  @visibleForTesting
  LatLng get debugCenter => _controller.camera.center;
  @visibleForTesting
  bool get debugFollowing => _follow;

  /// Tests: the overlay boxes names and clusters keep out of.
  @visibleForTesting
  List<Rect> debugOverlayRects() => _overlayRects();


  static List<Widget>? _layerWidgets(String slot, Map<String, List<Widget> Function()> build) => build[slot]?.call();

  /// Each layer of a slot fades in when it is switched on (Round 1 N7). Keyed by the layer's own key, so a layer that stays on
  /// keeps its state and never fades again.
  static List<Widget> _fadeIn(String slot, List<Widget>? layers) => [
    for (final (i, w) in (layers ?? const <Widget>[]).indexed) MapFadeIn(key: ValueKey('fade-$slot-${w.key ?? i}'), child: w),
  ];

  // ---- feedback moments (Round 1 N7)
  Set<String>? _seenCells;
  Set<String>? _seenHeard;
  List<NewCellFlash> _flashes = const [];
  List<FirstHeard> _rings = const [];

  /// Short-lived effect timers (cell flash, first-heard ring): cancelled with the map so none fires after it is gone.
  final Set<Timer> _effectTimers = {};

  void _effectTimer(Duration d, VoidCallback done) {
    late final Timer timer;
    timer = Timer(d, () {
      _effectTimers.remove(timer);
      if (mounted) done();
    });
    _effectTimers.add(timer);
  }

  /// A drive cell that was not on the map before flashes once (the first picture of a map does not flash).
  void _noteNewCells() {
    final ls = widget.layerState ?? kDefaultLayerState;
    if (!ls.isOn('hexes') || CoverageMap.hexEngine == null) return;
    final cells = _ensureHexes();
    final ids = {for (final c in cells) c.id};
    final seen = _seenCells;
    _seenCells = ids;
    if (seen == null) return;
    final fresh = [
      for (final c in cells)
        if (!seen.contains(c.id)) NewCellFlash(c.id, [for (final p in c.boundary) LatLng(p.lat, p.lon)]),
    ];
    if (fresh.isEmpty) return;
    _flashes = [..._flashes, ...fresh.take(6)];
    _effectTimer(const Duration(milliseconds: 800), () {
      setState(() => _flashes = [for (final f in _flashes) if (!fresh.any((n) => n.id == f.id)) f]);
    });
  }

  /// A repeater heard for the first time on this drive: a ring at its place and a success tap.
  void _noteFirstHeard() {
    final heard = widget.heard;
    if (heard == null) return;
    final keys = {for (final h in heard) if (h.ref != null) h.ref!.key};
    final seen = _seenHeard;
    _seenHeard = {...?seen, ...keys};
    if (seen == null) return;
    final fresh = [
      for (final h in heard)
        if (h.ref != null && !seen.contains(h.ref!.key)) FirstHeard(h.ref!.key, LatLng(h.ref!.lat, h.ref!.lon)),
    ];
    if (fresh.isEmpty) return;
    firstHeardTap();
    _rings = [..._rings, ...fresh];
    _effectTimer(const Duration(milliseconds: 1300), () {
      setState(() => _rings = [for (final r in _rings) if (!fresh.any((n) => n.key == r.key)) r]);
    });
  }

  @override
  Widget build(BuildContext context) {
    final mc = MeshSonarColors.of(context);
    final t = Theme.of(context);
    // Topo / Satellite are drawn only while the definition in use advertises them; a saved choice an older cached definition does
    // not offer is Chart (M3, contract "Map Definition M3").
    final style = BaseMapStyle.effective(widget.baseStyle, ActiveMapDefinition.current);
    // MAP slice 1: the coverage summary ladder (null on an older definition: build 72 drawing).
    final ladder = ActiveMapDefinition.current.coverageLadder;
    final tiles = widget.showTiles ?? CoverageMap.tilesByDefault;
    final wide = MediaQuery.sizeOf(context).shortestSide >= 600;
    final layerStateNow = widget.layerState ?? kDefaultLayerState;
    final resolved = BaseMapStyle.resolve(
      style,
      appDark: t.brightness == Brightness.dark,
      coverageOn: kCoverageLayerIds.any(layerStateNow.isOn) && (widget.coverageV2 != null || widget.networkCells.isNotEmpty || widget.pings.isNotEmpty),
      labelsAbove: CoverageMap.labelsAbove,
    );
    // The tile request queue holds what this screen can ask for at once (a request beyond it is dropped and its tile stays blank).
    if (tiles && BasemapTuning.enabled) {
      final screen = MediaQuery.sizeOf(context);
      _tiles().gate.ensureRoom(waiting: BasemapTuning.requestsFor(screen), concurrent: BasemapTuning.requestConcurrencyFor(screen));
    }
    _ensureSorted();
    _ensureMarkers();
    final latest = _latestCache;
    final pos = widget.position;
    final heardMode = widget.heard != null;
    final layerState = widget.layerState ?? kDefaultLayerState;
    final showLinks = widget.showLinks && layerState.isOn('links');
    final pingMode = pingColorModeOf(layerState);
    final networkSource = widget.repeaterSource;
    final rosterSource = layerState.isOn(kRosterLayerId) ? _rosterSource() : null;
    final showNetwork = networkSource != null && layerState.isOn(kNetworkLayerId);

    // Legacy links (no heard list): from the newest ping to what it heard.
    final links = (!heardMode && showLinks && latest != null)
        ? linksFor(latest, widget.repeaters)
        : const <PingLink>[];
    final legacyLit = {for (final l in links) l.repeater.key};

    // Heard links: from here to every live heard repeater with a known position.
    final origin = pos ?? (latest == null ? null : LatLng(latest.lat, latest.lon));
    final liveLinks = <HeardView>[
      if (heardMode && showLinks && origin != null)
        for (final h in widget.heard!)
          if (h.live && h.ref != null) h,
    ];
    // The signals along the links of the tapped repeater or cell.
    final signalTags = switch (_currentLinks()) {
      final ls? when _captions || hexResolution >= 9 => linkSignalTags(context, ls),
      _ => const <LinkTagInput>[],
    };

    RepeaterRef? selected;
    if (_selectedRepeater != null) selected = _refFor(_selectedRepeater!);

    _syncPanelHost();
    final inspector = _panel(context);
    final transient = _panelHost.isOpen || inspector != null;
    final panelRoom = _panelInset + mapPanelHeaderHeight(context) + (_panelInset == 0 ? MediaQuery.paddingOf(context).bottom : 0);
    // Names and signals end above the transient panel's header too, half covered by it they could not be read. On a phone on
    // its side the panels take most of the map: there the labels keep half of it.
    // The host's own bar over the map's foot (bottomClearance, the Drive panel) counts the same way.
    final labelFloor = math.max(30.0, math.min(transient ? panelRoom : widget.bottomClearance, MediaQuery.sizeOf(context).height / 2));
    // A map that runs under the status bar: no name stands under the clock or the camera.
    final labelTop = MediaQuery.paddingOf(context).top;
    final NameRoom nameRoom = (
      inset: widget.overlayPadding + EdgeInsets.only(top: labelTop, bottom: labelFloor),
      avoid: (size) => [..._overlayRects(), if (widget.neighborBorders.isNotEmpty) ..._regionNames],
      version: _overlaysPlaced,
    );
    final overlays = MapOverlayHost(
      slotKeys: _slotKeys,
      topClearance: widget.topClearance,
      // The buttons and the credit stay above the transient panel's header.
      bottomClearance: transient ? panelRoom : widget.bottomClearance,
      // The credit stays where it rests; the transient panel covers it (decision 5).
      attributionClearance: widget.creditClearance ?? widget.bottomClearance,
      map: FlutterMap(
          mapController: _controller,
          options: MapOptions(
            initialCenter: _initialCenter,
            initialZoom: _initialZoom,
            initialCameraFit: _initialFit,
            minZoom: 3,
            maxZoom: 18,
            // Where a tile is not drawn yet the map shows the STYLE's background (a Dark map stays dark), not the app theme's.
            backgroundColor: _styleBackground(resolved, tiles) ?? mc.mapBackground,
            interactionOptions: InteractionOptions(
              flags: !widget.interactive
                  ? InteractiveFlag.none
                  : (widget.rotatable ? InteractiveFlag.all : (InteractiveFlag.all & ~InteractiveFlag.rotate)),
            ),
            // A rotation alone (heading-up, the compass) does not call onPositionChanged: the compass follows every rotate event.
            onMapEvent: (e) {
              if (e.camera.rotation != _rotationN.value) _rotationN.value = e.camera.rotation;
            },
            onPointerDown: (_, _) => _fc.pointerDown(),
            onPointerUp: (_, _) => _fc.pointerUp(),
            onPointerCancel: (_, _) => _fc.pointerUp(),
            onMapReady: () {
              _ready = true;
              widget.onMapReady?.call();
              if (widget.takesFocusRequests && MainMapFocus.notifier.value != null) {
                WidgetsBinding.instance.addPostFrameCallback((_) => _onFocusRequest());
              }
              if (widget.takesFocusRequests && MainMapFocus.zoomRequest.value != null) {
                WidgetsBinding.instance.addPostFrameCallback((_) => _onZoomRequest());
              }
              _userZoom = _controller.camera.zoom;
              _headingUpApplied = _prefs.headingUp;
              _reportBounds(force: true);
              WidgetsBinding.instance.addPostFrameCallback((_) => _updateStatus());
              final z = _controller.camera.zoom;
              if (z != _lastZoom) {
                _lastZoom = z;
                widget.onZoomChanged?.call(z); // the host's resolution starts right, not at its res-9 default
              }
              if (z != _zoomNow) {
                final before = hexResolution, captionsBefore = _captions;
                _zoomNow = z;
                WidgetsBinding.instance.addPostFrameCallback((_) => _updateStatus());
                if (before != hexResolution || captionsBefore != _captions) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? setState(() {}) : null);
              }
              if (_selectedRepeater != null && widget.highlightKey == _selectedRepeater) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _focusRepeater(_selectedRepeater!);
                });
              }
            },
            onTap: (_, point) {
              widget.onMapTap?.call(point);
              // A repeater, ping, observer or cluster drawn on top of a cell gets the tap, not the cell under it: the cell is
              // only one candidate, and the resolver picks the winner by priority once the tap has reached every source.
              final ls = widget.layerState ?? kDefaultLayerState;
              if (widget.coverageV2 case final v2?) {
                final h = _coverageHit(v2, ls, point);
                if (h == null) {
                  _hits.tapReachedMap();
                } else {
                  _hits.submit(MapHitCandidate(MapHitKind.cell, () {
                    MapPrefs.shared.markTipSeen('cell');
                    _showCoverageCell(v2, h.h3, h.lat, h.lon);
                  }));
                }
                return;
              }
              final cell = ls.isOn('measured') ? networkCellAt(widget.networkCells, point) : null;
              if (cell == null) {
                _hits.tapReachedMap();
              } else {
                _hits.submit(MapHitCandidate(MapHitKind.cell, () => _showCellLinks(cell)));
              }
            },
            onLongPress: widget.interactive && widget.onLongPress != null ? (_, point) => _onLongPress(point) : null,
            onPositionChanged: (camera, hasGesture) {
              _reportBounds();
              if (camera.zoom != _lastZoom) {
                _lastZoom = camera.zoom;
                widget.onZoomChanged?.call(camera.zoom);
              }
              // The drive's hexagons follow the zoom: a new resolution band redraws them at once (a pinch crosses
              // a band boundary mid-gesture; the cells must not wait for the network fetch).
              if (_zoomNow != camera.zoom) {
                final before = hexResolution, captionsBefore = _captions;
                _zoomNow = camera.zoom;
                WidgetsBinding.instance.addPostFrameCallback((_) => _updateStatus());
                if (before != hexResolution || captionsBefore != _captions) setState(() {});
              }
              // Every rotation is tracked (Round 1 F9): heading-up turns the map at any panel position, not only a gesture.
              _rotationN.value = camera.rotation;
              if (hasGesture) {
                // The person panned, zoomed, pinched or rotated: follow is off and code never moves this camera again
                // until Recenter (no auto-resume, Andy Nov 10 2026).
                final was = _fc.following;
                _follow = false;
                _userZoom = camera.zoom - _zoomOffset;
                if (was) setState(() {});
              }
            },
          ),
          children: [
            ChartGrid(color: mc.mapGrid),
            // Online tiles, kept in the on-device tile cache once seen. Build 77 (Round 1 F2 / N3): what the choice draws is
            // BaseMapStyle.resolve: with coverage on, Road / Light / Dark draw the data-first map, and the names are a second pass
            // ABOVE the coverage ('basemapLabels' in the paint order). Satellite: Esri (our proxy) then NAIP (satellite_layers.dart).
            // A new base map fades in (Round 1 N7).
            if (tiles)
              MapFadeIn(
                key: ValueKey('fade-basemap-${resolved.choice.id}-${resolved.base?.name}'),
                child: Stack(
                  fit: StackFit.expand,
                  children: basemapLayersFor(resolved, ActiveMapDefinition.current, tiles: _tiles(), userAgentPackageName: CoverageMap.userAgentPackageName, reset: _tileReset.stream, wide: wide),
                ),
              ),
            // The definition's layers, in its drawing order (bottom to top: borders, predicted, heard, measured, drive, links,
            // network, live, repeaters, observers, phones). The app's drive extras (ping dots, the position, names) stay on top.
            for (final id in _paintOrder()) ..._fadeIn(id, _layerWidgets(id, {
              // The base map's names, over every coverage layer and under the repeaters (nothing on the OpenFreeMap fallback).
              'basemapLabels': () => [
                if (tiles) ?basemapLabelsLayerFor(resolved, ActiveMapDefinition.current, tiles: _tiles(), reset: _tileReset.stream),
              ],
              'borders': () => [
                if (layerState.isOn('borders') && widget.regionBorders.isNotEmpty)
                  RegionBordersLayer(key: const Key('region-borders-layer'), rings: widget.regionBorders),
                if (widget.neighborBorders.isNotEmpty)
                  RegionBordersLayer(key: const Key('neighbor-borders-layer'), rings: [for (final n in widget.neighborBorders) ...n.rings]),
              ],
              'measured': () => [
            if (widget.coverageV2 case final v2? when v2.drawTiles) ...[
              if (layerState.isOn('predicted') && ladder != null)
                CoverageTilesLayer(
                  key: const Key('coverage-predicted-summary-layer'),
                  layer: CoverageTileLayer.predictedSummary,
                  store: v2.tiles,
                  meta: v2.meta,
                  colors: CoverageBandColors.of(mc.palette, t.brightness),
                  ladder: ladder,
                ),
              if (layerState.isOn('predicted'))
                CoverageTilesLayer(
                  key: const Key('coverage-predicted-layer'),
                  layer: CoverageTileLayer.predicted,
                  store: v2.tiles,
                  meta: v2.meta,
                  colors: CoverageBandColors.of(mc.palette, t.brightness),
                  ladder: ladder,
                ),
              // Heard (no ping): over Predicted, under Measured, so a pinged cell always shows its Measured colour (§8.5).
              if (v2.heard && layerState.isOn(kHeardCellsLayerId))
                CoverageTilesLayer(
                  key: const Key('coverage-heard-layer'),
                  layer: CoverageTileLayer.heard,
                  store: v2.tiles,
                  meta: v2.meta,
                  colors: CoverageBandColors.of(mc.palette, t.brightness),
                  ladder: ladder,
                ),
              if (layerState.isOn('measured') && ladder != null)
                CoverageTilesLayer(
                  key: const Key('coverage-measured-summary-layer'),
                  layer: CoverageTileLayer.measuredSummary,
                  store: v2.tiles,
                  meta: v2.meta,
                  colors: CoverageBandColors.of(mc.palette, t.brightness),
                  ladder: ladder,
                  onStatus: (s) => _setCoverageStatus(CoverageTileLayer.measuredSummary, s),
                ),
              if (layerState.isOn('measured'))
                CoverageTilesLayer(
                  key: const Key('coverage-measured-layer'),
                  layer: CoverageTileLayer.measured,
                  store: v2.tiles,
                  meta: v2.meta,
                  colors: CoverageBandColors.of(mc.palette, t.brightness),
                  faintBelow: v2.meta.faintBelow,
                  ladder: ladder,
                  onStatus: (s) => _setCoverageStatus(CoverageTileLayer.measured, s),
                ),
            ] else if (layerState.isOn('measured') && widget.networkCells.isNotEmpty)
              CellRasterLayer(key: const Key('network-cells-layer'), data: _networkData(context)),
            ],
              'hexes': () => [
            if (layerState.isOn('hexes'))
              KeyedSubtree(
                // The resolution is in the key so a test (and a screenshot) can see which band is on screen.
                key: ValueKey('drive-hexes-res-${widget.coverageV2 != null ? 11 : hexResolution}'),
                child: CellRasterLayer(key: const Key('drive-hexes-layer'), data: _hexData(mc, pingMode)),
              ),
            ],
              'links': () => [
            if (links.isNotEmpty)
              TweenAnimationBuilder<double>(
                key: ValueKey('links-${latest!.id}'),
                tween: Tween(begin: 1, end: 0.28),
                duration: const Duration(seconds: 15),
                curve: Curves.easeIn,
                builder: (context, a, child) => Opacity(opacity: a, child: child),
                child: PolylineLayer(
                  polylines: [
                    for (final l in links)
                      Polyline(
                        points: [LatLng(latest.lat, latest.lon), LatLng(l.repeater.lat, l.repeater.lon)],
                        strokeWidth: 3,
                        // Signal colour at the ping, the neutral link colour at the repeater (Round 1 N4: no amber).
                        gradientColors: [
                          mc.forPing(heard: true, snr: l.snr),
                          mc.linkNeutral.withValues(alpha: 0.75),
                        ],
                      ),
                  ],
                ),
              ),
            if (widget.puck case final puck? when heardMode && showLinks)
              PuckLinksLayer(puck: puck, heard: widget.heard!, fallback: origin)
            else if (liveLinks.isNotEmpty)
              PolylineLayer(
                polylines: [
                  for (final h in liveLinks)
                    Polyline(
                      points: [origin!, LatLng(h.ref!.lat, h.ref!.lon)],
                      strokeWidth: h.phase == HeardPhase.fresh ? 3 : 2,
                      pattern: h.phase == HeardPhase.fresh
                          ? const StrokePattern.solid()
                          : _dashed,
                      gradientColors: h.phase == HeardPhase.fresh
                          ? [mc.forPing(heard: true, snr: h.snrDb), mc.linkNeutral.withValues(alpha: 0.85)]
                          : null,
                      color: h.phase == HeardPhase.fresh ? Colors.transparent : mc.linkNeutral.withValues(alpha: 0.45),
                    ),
                ],
              ),
            if (_currentLinks() case final ls?) ...linkLineLayers(context, ls),
            ],
              kNetworkLayerId: () => [
            if (showNetwork || rosterSource != null || layerState.isOn('heard'))
              ListenableBuilder(
                listenable: Listenable.merge([?rosterSource, ?networkSource]),
                builder: (context, _) => RepeaterPainterLayer(
                  sources: [
                    if (rosterSource != null) (rosterSource, kRosterLayerId),
                    if (showNetwork) (networkSource, kNetworkLayerId),
                  ],
                  badges: _badgesFor(rosterSource, networkSource, layerState.isOn('heard'), latest?.id, legacyLit),
                  selectedKey: _selectedRepeater,
                  onHit: _onHit,
                  onBadgeTap: _onBadgeTap,
                  // "Colour nodes by" on Drive too (build 77 F1): the roster knows status, role and hash size.
                  tintOf: _tintOf(rosterSource ?? networkSource, t.brightness == Brightness.dark),
                  pins: _observerPins(layerState),
                ),
              ),
            // over the repeaters, and off them: the name stands beside a numbered group in the middle of its region
            if (widget.neighborBorders.isNotEmpty) ListenableBuilder(
                listenable: Listenable.merge([?rosterSource, ?networkSource]),
                builder: (context, _) => NeighborNamesLayer(
                  key: const Key('neighbor-names-layer'),
                  neighbors: widget.neighborBorders,
                  inset: widget.overlayPadding + EdgeInsets.only(top: labelTop, bottom: labelFloor),
                  avoid: (size) => _overlayRects(),
                  repeaters: (camera) {
                    final marks = repeaterMarkRects(camera, [
                      if (rosterSource != null) (rosterSource, kRosterLayerId),
                      if (showNetwork) (networkSource, kNetworkLayerId),
                    ]);
                    for (final o in widget.observers) {
                      if (!layerState.isOn(o.mobile ? 'phones' : 'observers') || !observerHasPosition(o)) continue;
                      marks.singles.add(markRectAt(camera.latLngToScreenOffset(LatLng(o.lat!, o.lon!))));
                    }
                    for (final p in widget.namedLayerMarks) {
                      marks.singles.add(Rect.fromCircle(center: camera.latLngToScreenOffset(p), radius: 12));
                    }
                    return marks;
                  },
                  onPlaced: (r) => _regionNames = r,
                ),
              ),
            ],
              'redundancy': () => [
                if (layerState.isOn('redundancy') && widget.redundancyCells.isNotEmpty)
                  CellRasterLayer(key: const Key('redundancy-layer'), data: _redundancyData(t.brightness == Brightness.dark)),
              ],
              'snrlinks': () => [
                if (layerState.isOn('snrlinks') && widget.snrLinks.isNotEmpty)
                  ...snrLinkLayers(
                    widget.snrLinks,
                    ActiveMapDefinition.current,
                    signal: ActiveMapDefinition.current.signal(mc.palette.id, dark: t.brightness == Brightness.dark),
                    dark: t.brightness == Brightness.dark,
                  ),
              ],
              'estimated': () => [
                if (layerState.isOn('estimated') && widget.estimates.isNotEmpty)
                  EstimatedRepeaterLayer(
                    key: const Key('estimated-layer'),
                    estimates: widget.estimates,
                    freshnessOf: widget.estimateFreshness ?? (_) => RepeaterFreshness.stale,
                    definition: ActiveMapDefinition.current,
                    onTap: (e) => _hits.submit(MapHitCandidate(MapHitKind.repeater, () => _showEstimate(e))),
                  ),
              ],
              'observers': () => [
                // With repeaters on the map the observers are drawn by their layer, under the numbered groups.
                if (!(showNetwork || rosterSource != null || layerState.isOn('heard'))) ?_observerPins(layerState),
              ],
            })),
            // Feedback moments (Round 1 N7): a new cell's flash, a first-heard repeater's ring.
            NewCellFlashLayer(flashes: _flashes, color: t.colorScheme.onSurface),
            FirstHeardRingLayer(rings: _rings, color: mc.repeater),
            // Every ping in one paint pass (F12): thousands of pings no longer build thousands of widgets.
            if (layerState.isOn('pings'))
              PingDotsLayer(
                pings: _sorted,
                colorOf: (p) => pingColor(mc, p, pingMode),
                ring: t.colorScheme.surface,
                latestId: latest?.id,
                onTap: (p) => _hits.submit(MapHitCandidate(MapHitKind.ping, () => _showPingLinks(p))),
              ),
            if (widget.puck case final puck?)
              PuckLayer(puck: puck, fallback: pos, onMoved: _onPuckFrame)
            else if (pos != null)
              MarkerLayer(
                markers: [
                  Marker(
                    point: pos,
                    width: 48,
                    height: 48,
                    child: IgnorePointer(
                      child: PositionMarker(
                        key: const Key('map-position'),
                        color: t.colorScheme.primary,
                        ring: t.colorScheme.surface,
                      ),
                    ),
                  ),
                ],
              ),
            if (layerState.isOn(kLabelsLayerId) || (liveLinks.isNotEmpty && _captions) || signalTags.isNotEmpty)
              ListenableBuilder(
                listenable: Listenable.merge([?rosterSource, ?networkSource]),
                builder: (context, _) => RepeaterNameLabels(
                  showNames: layerState.isOn(kLabelsLayerId),
                  fewer: widget.fewerNames,
                  badges: _badgesFor(rosterSource, networkSource, layerState.isOn('heard'), latest?.id, legacyLit),
                  sources: [
                    if (rosterSource != null) (rosterSource, kRosterLayerId),
                    if (showNetwork) (networkSource, kNetworkLayerId),
                  ],
                  selectedKey: _selectedRepeater,
                  selectedDetail: selected == null ? null : _detailFor(selected, origin),
                  origin: origin,
                  puck: pos,
                  // MAP slice 2: names follow the basemap showing (ink and halo), and only Topo and Satellite use a pill.
                  pill: labelToneFor(style, t.brightness).pill,
                  darkMap: labelToneFor(style, t.brightness).dark,
                  linkTags: [
                    ...signalTags,
                    if (_captions)
                      for (final h in liveLinks)
                        LinkTagInput(
                          id: 'link-${h.ref!.key}',
                          a: origin!,
                          b: LatLng(h.ref!.lat, h.ref!.lon),
                          text: AppScope.unitsOf(context).distance(approx: true, haversineM(origin.latitude, origin.longitude, h.ref!.lat, h.ref!.lon)),
                          color: h.phase == HeardPhase.fresh ? mc.repeater : t.colorScheme.outline,
                        ),
                  ],
                  blockers: [
                    for (final o in widget.observers)
                      if (layerState.isOn(o.mobile ? 'phones' : 'observers') && observerHasPosition(o)) LatLng(o.lat!, o.lon!),
                  ],
                  inset: nameRoom.inset,
                  avoid: nameRoom.avoid,
                  avoidVersion: nameRoom.version,
                ),
              ),
            // The host's own layers (the planner's coverage footprint), under the plan layer.
            ...?widget.hitLayers?.call(_onHit, nameRoom),
            ?widget.namedLayer?.call(_onHit, nameRoom, darkMap: labelToneFor(style, t.brightness).dark),
            ...widget.extraLayers,
            // The open plan (registry z 80): on top of everything, so its nodes win every tap.
            if (layerState.isOn(kPlanLayerId))
              if (_planSource case final plan?) ...planLayerWidgets(plan, onTap: _onPlanNodeTap),
            // Drag handles over the plan's nodes, only when the host takes drags (the Drive map has none).
            if (widget.onPlanNodeDrag != null && widget.interactive && layerState.isOn(kPlanLayerId))
              if (_planSource case final plan?)
                _PlanDragHandles(
                  overlay: plan,
                  onTap: _onPlanNodeTap,
                  onHold: (n) => _applyHit(PlanNodeHit(nodeId: n.id, name: n.name, lat: n.at.latitude, lon: n.at.longitude)),
                  onDrag: widget.onPlanNodeDrag!,
                  onDragEnd: widget.onPlanNodeDragEnd,
                ),
          ],
        ),
      banner: widget.banner,
      // New Drive screen: the "Map offline" state is a pill under the region chip (plan 4.12), never a bottom-left note.
      topLeading: _withLegend(
        widget.onLayers != null && !tiles
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ?widget.topLeading,
                const SizedBox(height: Gap.xs),
                MapPill(
                  key: const Key('map-offline'),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.cloud_off_rounded, size: 13, color: mc.textMuted),
                      const SizedBox(width: 4),
                      const Flexible(child: Text('Map offline', maxLines: 1)),
                    ],
                  ),
                ),
              ],
            )
          : widget.topLeading,
      ),
      topTrailing: widget.topTrailing,
      toast: CoverageMap.showTips && widget.onLayers != null && widget.interactive ? _tip(context) : null,
      controls: _controls(context, pos, latest),
      bottom: _bottomColumn(context, tiles, mc, t, style),
      // The credit: always mounted (Drive plan section 8), bottom-right, tapped (i) opens the Credits sheet.
      attribution: KeyedSubtree(key: _creditKey, child: BasemapSourceBuilder(
        controller: _controller,
        builder: (context, source) {
          final credit = _creditText(style, source);
          return networkSource == null
              ? AttributionLine(style: style, text: credit, onInfo: () => _openCredits(context, style, tiles, null))
              : ListenableBuilder(
                  listenable: networkSource,
                  builder: (context, _) {
                    final meshCore = showNetwork && networkSource.globalPoints.length > 0;
                    return AttributionLine(
                      style: style,
                      text: credit,
                      showMeshCore: meshCore,
                      onInfo: () => _openCredits(context, style, tiles, meshCore ? (networkSource.feed.global.attribution ?? 'MeshCore Map') : null),
                    );
                  },
                );
        },
      )),
    );
    return MapPanelHost(controller: _panelHost, bottomInset: _panelInset, panel: inspector, child: overlays);
  }

  /// The background of the vector style drawn now (ours; OpenFreeMap's styles use the same colours); null for Satellite and for
  /// a map that draws no tiles.
  Color? _styleBackground(ResolvedBasemap r, bool tiles) {
    if (!tiles || r.base == null) return null;
    return basemapBackgroundColor(BasemapSource.ours, dark: r.dark, look: r.base ?? BasemapLook.road);
  }

  /// The top-leading slot's content with the legend card under it (the app keeps the lower-left corner free, Drive plan 9.3, so
  /// the card sits under the chips and opens downward), and the map's status pill beside the legend (Round 1 N5).
  Widget? _withLegend(Widget? top) {
    final legend = widget.legend;
    if (legend == null) return top;
    final row = ValueListenableBuilder<MapStatus?>(
      valueListenable: _status,
      builder: (context, st, _) => Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          legend,
          if (st != null) ...[
            const SizedBox(width: Gap.xs),
            MapStatusPill(status: st, onRetry: st == MapStatus.failed ? _retryCoverage : null),
          ],
        ],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [?top, if (top != null) const SizedBox(height: Gap.xs), row],
    );
  }

  // ---- one-time tips (Round 1 N8): tap a cell, tap a repeater, press and hold the map. One at a time, once per device.
  String? _tipShown;
  Timer? _tipTimer;

  /// The first tip this map can teach that was never shown, or null.
  String? _nextTip() {
    final prefs = MapPrefs.shared;
    final ls = widget.layerState ?? kDefaultLayerState;
    final cells = ls.isOn('measured') && (widget.coverageV2 != null || widget.networkCells.isNotEmpty);
    final repeaters = ls.isOn(kRosterLayerId) || ls.isOn(kNetworkLayerId) || widget.hitLayers != null;
    for (final (id, ok) in [('cell', cells), ('repeater', repeaters), ('longpress', widget.onLongPress != null)]) {
      if (ok && !prefs.tipSeen(id)) return id;
    }
    return null;
  }

  void _tipDone(String id) {
    if (_tipShown == id) _tipShown = null;
    _tipTimer?.cancel();
    MapPrefs.shared.markTipSeen(id);
    if (mounted) setState(() {});
  }

  Widget? _tip(BuildContext context) {
    if (!MapPrefs.shared.loaded && MapPrefs.shared.read != null) return null;
    final id = _tipShown ?? _nextTip();
    if (id == null) return null;
    if (_tipShown != id) {
      _tipShown = id;
      // Read once: it goes after a while on its own, and for good.
      _tipTimer?.cancel();
      _tipTimer = Timer(const Duration(seconds: 8), () => _tipDone(id));
    }
    final text = switch (id) {
      'cell' => 'Tap a colored cell to see how it was measured',
      'repeater' => 'Tap a repeater to see its details',
      _ => "Press and hold the map to see what's here",
    };
    return MapTipPill(key: Key('map-tip-$id'), text: text, onClose: () => _tipDone(id));
  }

  // ---- the status pill (Round 1 N5)
  final Map<CoverageTileLayer, CoverageViewStatus> _coverageStatus = {};
  final ValueNotifier<MapStatus?> _status = ValueNotifier(null);

  void _setCoverageStatus(CoverageTileLayer layer, CoverageViewStatus s) {
    if (!mounted || _coverageStatus[layer] == s) return;
    _coverageStatus[layer] = s;
    _updateStatus();
  }

  /// Measured coverage's status (the summary or the cells, whichever this zoom draws), else whether names wait for a zoom.
  void _updateStatus() {
    if (!mounted) return;
    final ls = widget.layerState ?? kDefaultLayerState;
    CoverageViewStatus? cov;
    if (ls.isOn('measured') && widget.coverageV2 != null) {
      for (final l in const [CoverageTileLayer.measured, CoverageTileLayer.measuredSummary]) {
        final s = _coverageStatus[l];
        if (s != null && s != CoverageViewStatus.notAtThisZoom) cov = s;
      }
      // Offline the tile layers leave the map (the saved cells draw), so they cannot say it themselves.
      if (cov != null && widget.coverageV2!.tiles.offline) cov = CoverageViewStatus.failed;
    }
    final z = _zoomNow ?? _initialZoom;
    final names = ls.isOn(kLabelsLayerId) && (ls.isOn(kRosterLayerId) || ls.isOn(kNetworkLayerId)) && z < ActiveMapDefinition.current.labelSpec.minZoom;
    _status.value = mapStatusFor(coverage: cov, namesHiddenByZoom: names);
  }

  /// Asks for the coverage again. The store tells the page (its tiles draw instead of the saved cells) and the layers.
  void _retryCoverage() => widget.coverageV2?.tiles.networkFailures = 0;

  // This map counts as "coverage is on screen" for the store, also while the saved cells draw: it keeps asking for a network.
  CoverageTileStore? _coverageWatched;
  void _watchCoverage() {
    final next = widget.coverageV2?.tiles;
    if (identical(next, _coverageWatched)) return;
    _coverageWatched?.removeListener(_coverageOnScreen);
    _coverageWatched = next?..addListener(_coverageOnScreen);
  }

  void _coverageOnScreen() => _updateStatus();

  /// The credit on the map (decision 5): "© OpenStreetMap" for our tiles and the OpenFreeMap fallback (who draws it, Protomaps or
  /// OpenFreeMap, is named in the credits sheet), Satellite's longer imagery line on Satellite.
  String _creditText(BaseMapStyle style, BasemapSource source) =>
      style.isSatellite ? satelliteCredit(ActiveMapDefinition.current) : kOsmCreditShort;

  void _openCredits(BuildContext context, BaseMapStyle style, bool tiles, String? meshCoreCredit) {
    showMapCredits(
      context,
      style: style,
      sourceState: tiles
          ? SourceChip(stats: _tileStats, gate: _tiles().gate, clock: _now)
          : null,
      colourKey: widget.mapKey,
      imageryCredits: style.isSatellite ? (ActiveMapDefinition.current.satellite?.credits ?? const []) : const [],
      meshCoreCredit: meshCoreCredit,
      openLegend: widget.openLegend == null
          ? null
          : () {
              Navigator.of(context, rootNavigator: true).maybePop();
              widget.openLegend!();
            },
    );
  }

  /// The bottom slot: what the host puts there, then this map's own status (the SIMULATED tag, the offline note). The inspector
  /// is not here: it is the map's transient MapPanel.
  /// Nothing here is a credit; the credit is the [AttributionLine].
  Widget? _bottomColumn(BuildContext context, bool tiles, MeshSonarColors mc, ThemeData t, BaseMapStyle style) {
    final children = <Widget>[
      ?widget.bottom,
      // The map comes from the network: with no connection say so, honestly, instead of leaving a blank or half-drawn map.
      if (tiles)
        ListenableBuilder(
          listenable: Listenable.merge([_offline, _tiles().gate.unreachable]),
          builder: (context, _) => !_offline.value && !_tiles().gate.unreachable.value
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(bottom: Gap.xs),
                  child: MapPill(
                    key: const Key('map-needs-network'),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cloud_off_rounded, size: 13, color: mc.textMuted),
                        const SizedBox(width: 4),
                        Flexible(child: Text('No connection. Only places you have already seen are drawn.', overflow: TextOverflow.ellipsis, maxLines: 2, style: t.textTheme.labelSmall?.copyWith(fontSize: 11))),
                      ],
                    ),
                  ),
                ),
        ),
      // New Drive screen: SIM is a badge in the status capsule and the offline state is a pill at the top; nothing bottom-left.
      if (widget.simulated && widget.onLayers == null) ...[const SimulatedTag(key: Key('map-simulated')), const SizedBox(height: Gap.xs)],
      if (!tiles && widget.onLayers == null)
        MapPill(
          key: const Key('map-offline'),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded, size: 13, color: mc.textMuted),
              const SizedBox(width: 4),
              Flexible(child: Text('Map offline. Pings still record.', overflow: TextOverflow.ellipsis, style: t.textTheme.labelSmall?.copyWith(fontSize: 11))),
            ],
          ),
        ),
    ];
    if (children.isEmpty) return null;
    return Column(
      key: _stackKey,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  /// The round buttons above the attribution: compass (rotatable), heading-up toggle (live puck), recenter (not following).
  Widget? _controls(BuildContext context, LatLng? pos, DrivePing? latest) {
    if (widget.onLayers != null) {
      final havePos = pos != null || latest != null;
      // A past drive's map (framed on its pings, no live position): the button shows the whole drive again (Round 5 D-13).
      final whole = widget.fitToPings && !widget.follow && widget.puck == null && pos == null && widget.pings.length >= 2;
      // No live puck (no drive): heading-up has nothing to turn by, so the button is a plain "show my location" (Dec 13 2026: a tap
      // while following used to flip heading-up and nothing visible happened).
      final locate = !whole && widget.onLocate != null && widget.puck?.pose == null;
      final mode = whole
          ? RecenterMode.showWhole
          : locate
              ? (_follow && havePos ? RecenterMode.locateFollowing : RecenterMode.locate)
              : (!_follow ? RecenterMode.notFollowing : (_prefs.headingUp ? RecenterMode.followingHeadingUp : RecenterMode.followingNorthUp));
      return ValueListenableBuilder<double>(
        key: _buttonsKey,
        valueListenable: _rotationN,
        builder: (context, rot, _) => MapControlColumn(
          onLayers: widget.onLayers!,
          // The compass shows whenever the map is rotated, in any panel position (Round 1 F9); a tap is north up.
          compassVisible: rot.abs() >= 0.5,
          compassRotation: rot,
          onCompass: () {
            if (_prefs.headingUp) _prefs.headingUp = false;
            _northUp();
          },
          recenterVisible: havePos || locate,
          recenterMode: mode,
          locating: locate && widget.locating,
          // Press-and-hold actions ("Meet here") are also a button (Round 1 N8): they act on the middle of the map.
          onMore: widget.interactive && widget.moreButton && widget.onLongPress != null ? () => _onLongPress(_controller.camera.center) : null,
          onRecenter: () {
            switch (mode) {
              case RecenterMode.locate:
              case RecenterMode.locateFollowing:
                _locate();
              case RecenterMode.showWhole:
                _showWholeDrive();
              case RecenterMode.notFollowing:
                _prefs.headingUp = false;
                _recenter();
              case RecenterMode.followingNorthUp:
                _prefs.headingUp = true;
              case RecenterMode.followingHeadingUp:
                _prefs.headingUp = false;
            }
          },
        ),
      );
    }
    final showHeading = widget.puck != null && widget.interactive;
    final showRecenter = !_follow && (pos != null || latest != null);
    if (!widget.rotatable && !showHeading && !showRecenter) return null;
    return Column(
      key: _buttonsKey,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.rotatable) ...[
          ValueListenableBuilder<double>(
            valueListenable: _rotationN,
            builder: (context, rot, _) => MapCompass(rotation: rot, onPressed: _northUp),
          ),
          const SizedBox(height: Gap.s),
        ],
        if (showHeading) ...[
          FloatingActionButton.small(
            key: const Key('map-heading-toggle'),
            heroTag: null,
            tooltip: _prefs.headingUp ? 'Heading up (tap for north up)' : 'North up (tap for heading up)',
            onPressed: () => _prefs.headingUp = !_prefs.headingUp,
            child: Icon(_prefs.headingUp ? Icons.navigation_rounded : Icons.explore_outlined),
          ),
          const SizedBox(height: Gap.s),
        ],
        if (showRecenter)
          FloatingActionButton.small(
            key: const Key('map-recenter'),
            heroTag: null,
            tooltip: 'Recenter and follow',
            onPressed: _recenter,
            child: const Icon(Icons.my_location_rounded),
          ),
      ],
    );
  }

  final GlobalKey _stackKey = GlobalKey(debugLabel: 'map-bottom-stack');
  final GlobalKey _buttonsKey = GlobalKey(debugLabel: 'map-buttons');

  /// The credit pill: names and clusters keep out of its box (Round 1 F3: it was missing from the avoid list).
  final GlobalKey _creditKey = GlobalKey(debugLabel: 'map-credit');
  late final Map<MapSlot, GlobalKey> _slotKeys = {
    MapSlot.banner: GlobalKey(debugLabel: 'slot-banner'),
    MapSlot.topLeading: GlobalKey(debugLabel: 'slot-top-leading'),
    MapSlot.topTrailing: GlobalKey(debugLabel: 'slot-top-trailing'),
  };

  /// Where the neighbors' region names stand (the repeaters' names keep off them).
  List<Rect> _regionNames = const [];

  /// Where the overlays sit, in this map's own coordinates (the bottom stack, the recenter/compass buttons and the
  /// banner / top slots), a little inflated. Read at paint time, so one frame behind a layout change.
  List<Rect> _overlayRects() {
    if (!mounted) return const [];
    try {
      final mapBox = context.findRenderObject();
      if (mapBox is! RenderBox || !mapBox.hasSize) return const [];
      final out = <Rect>[if (widget.hostCard case final card?) card.inflate(4)];
      for (final k in [_stackKey, _buttonsKey, _creditKey, ..._slotKeys.values]) {
        final c = k.currentContext;
        if (c == null || !c.mounted) continue;
        final o = c.findRenderObject();
        if (o is! RenderBox || !o.hasSize || !o.attached) continue;
        // An empty slot has a zero transform: its box is NaN on all sides, and NaN "overlaps" every name on the map.
        final r = MatrixUtils.transformRect(o.getTransformTo(mapBox), Offset.zero & o.size);
        if (r.isFinite) out.add(r.inflate(4));
      }
      // The host's own panels (Live's panel on a tablet, a legend, a node's card): a name half under one is not drawn.
      for (final r in MapPanelScope.maybeRead(context)?.coveredIn(mapBox) ?? const <Rect>[]) {
        if (r.overlaps(Offset.zero & mapBox.size)) out.add(r.inflate(4));
      }
      return out;
    } catch (_) {
      return const []; // a route is being replaced: no overlays this frame
    }
  }

  List<Rect> _overlaysPlaced = const [], _overlaysSeen = const [];

  /// After every frame that is drawn anyway: when a panel or a slot has moved and stands still again, the names are placed
  /// once more around it. The next frame is asked for only to see that it stands still.
  void _watchOverlays() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    _watchOverlays();
    final now = _overlayRects();
    if (listEquals(now, _overlaysPlaced)) {
      _overlaysSeen = now;
      return;
    }
    if (listEquals(now, _overlaysSeen)) {
      setState(() => _overlaysPlaced = now);
    } else {
      _overlaysSeen = now;
      WidgetsBinding.instance.scheduleFrame();
    }
  });

  /// The name for a map label: no directory lookups for the hundreds of markers in view.
  String _plainName(RepeaterRef r) =>
      r.name.isNotEmpty ? r.name : (_heardByKey[r.key]?.label ?? r.key.substring(0, math.min(8, r.key.length)));

  String _nameFor(RepeaterRef r) {
    if (r.name.isNotEmpty) return r.name;
    final l = widget.repeaterLabel;
    return l == null ? r.key.substring(0, math.min(8, r.key.length)) : l(r.key);
  }

  /// "Heard 2 pings ago · +4.5 dB · 2.3 km", or just the distance for a repeater not heard this drive.
  String? _detailFor(RepeaterRef r, LatLng? here) {
    final h = _heardByKey[r.key];
    final parts = <String>[];
    if (h != null) {
      parts.add(h.pingsAgo == 0 ? 'Heard now' : (h.live ? 'Heard ${h.pingsAgo} ping${h.pingsAgo == 1 ? '' : 's'} ago' : 'Heard earlier in this drive'));
      if (h.snrDb != null) parts.add('${formatSnrShort(h.snrDb!)} dB');
    }
    if (here != null) parts.add(AppScope.unitsOf(context).distance(approx: true, haversineM(here.latitude, here.longitude, r.lat, r.lon)));
    return parts.isEmpty ? null : parts.join(' · ');
  }

}

/// Invisible 44 pt handles over the plan's nodes (targets are not draggable): a tap is the node's tap, a long-press picks
/// the node up and moves it under the finger, a long-press let go without moving is the long-press on the node (a
/// [PlanNodeHit]). VoiceOver keeps the plan layer's own marker buttons (the planner offers Move on the map for them).
class _PlanDragHandles extends StatelessWidget {
  final PlanOverlayController overlay;
  final ValueChanged<PlanOverlayNode> onTap, onHold;
  final void Function(String nodeId, LatLng at) onDrag;
  final void Function(String nodeId, LatLng at)? onDragEnd;
  const _PlanDragHandles({required this.overlay, required this.onTap, required this.onHold, required this.onDrag, this.onDragEnd});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: overlay,
        builder: (context, _) {
          final nodes = overlay.plan.nodes;
          if (nodes.isEmpty) return const SizedBox.shrink();
          return MarkerLayer(
            key: const Key('plan-drag-layer'),
            markers: [
              for (final n in nodes)
                Marker(
                  key: ValueKey('plan-drag-marker-${n.id}'),
                  point: n.at,
                  width: 44,
                  height: 44,
                  child: _PlanDragHandle(key: ValueKey('plan-drag-${n.id}'), node: n, onTap: onTap, onHold: onHold, onDrag: onDrag, onDragEnd: onDragEnd),
                ),
            ],
          );
        },
      );
}

class _PlanDragHandle extends StatefulWidget {
  final PlanOverlayNode node;
  final ValueChanged<PlanOverlayNode> onTap, onHold;
  final void Function(String nodeId, LatLng at) onDrag;
  final void Function(String nodeId, LatLng at)? onDragEnd;
  const _PlanDragHandle({super.key, required this.node, required this.onTap, required this.onHold, required this.onDrag, this.onDragEnd});
  @override
  State<_PlanDragHandle> createState() => _PlanDragHandleState();
}

class _PlanDragHandleState extends State<_PlanDragHandle> {
  Offset? _startScreen, _startGlobal;
  LatLng? _last;

  LatLng _at(Offset global) {
    final cam = MapCamera.of(context);
    return cam.screenOffsetToLatLng(_startScreen! + (global - _startGlobal!));
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onTap(widget.node),
          onLongPressStart: (d) {
            _startScreen = MapCamera.of(context).latLngToScreenOffset(widget.node.at);
            _startGlobal = d.globalPosition;
            _last = null;
            unawaited(AppHaptics.selection());
          },
          onLongPressMoveUpdate: (d) {
            if (_startScreen == null) return;
            final at = _at(d.globalPosition);
            _last = at;
            widget.onDrag(widget.node.id, at);
          },
          onLongPressEnd: (d) {
            if (_startScreen == null) return;
            final moved = _last != null;
            final at = moved ? _at(d.globalPosition) : widget.node.at;
            _startScreen = _startGlobal = _last = null;
            if (moved) {
              widget.onDragEnd?.call(widget.node.id, at);
            } else {
              widget.onHold(widget.node);
            }
          },
          onLongPressCancel: () => _startScreen = _startGlobal = _last = null,
          child: const SizedBox.expand(),
        ),
      );
}
