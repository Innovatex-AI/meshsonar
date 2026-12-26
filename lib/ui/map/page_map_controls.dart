// The buttons of every full map that is not the main map (neighbors, paths, My repeaters, Contacts, the trace picker, a message's path,
// the position picker, privacy zones): Layers, and under it "Show my location", bottom right, exactly as on the main map
// (overlays/map_controls.dart). MapPreview adds them to each map that can be moved ([MapPreviewInteraction.edit]).
//
// The layer choices are one set for all these maps ([kPageMapLayerPage]); the map style is the person's one choice for the whole app.
//
// Keys: 'map-control-column', 'drive-map-layers', 'map-recenter' (the main map's), 'page-map-me'.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../app/app_state.dart';
import '../app.dart' show AppScope;
import 'layers/app_repeater_feed.dart' show AppStateRepeaterFeed;
import 'layers/layers_model.dart';
import 'layers/layers_sheet.dart' show showGeneratedLayersSheet;
import 'layers/map_layer.dart';
import 'layers/registry.dart' show kHeardCellsLayerId;
import 'layers/repeater_map_source.dart';
import 'live_puck.dart' show YouAreHere;
import 'overlays/map_controls.dart';

/// The page id the layer choices of these maps are kept under (core/map_prefs.dart).
const String kPageMapLayerPage = 'maps';

/// What these maps can draw of the shared layers; a page draws its own pins and lines on top.
const Set<String> kPageMapLayerIds = {'predicted', kHeardCellsLayerId, 'measured', 'borders'};

const double _kEdge = 12, _kBottom = 28;

/// The part of a map that its buttons cover, so that names are placed beside it; null on a map without them.
class MapControlsRoom extends InheritedWidget {
  /// Buttons above Layers.
  final int more;
  const MapControlsRoom({super.key, this.more = 0, required super.child});

  static Rect? of(BuildContext context, Size map) {
    final r = context.dependOnInheritedWidgetOfExactType<MapControlsRoom>();
    if (r == null) return null;
    final h = (2 + r.more) * (kControlButton + kControlGap);
    return Rect.fromLTRB(map.width - _kEdge - kControlButton - 4, map.height - _kBottom - h, map.width, map.height);
  }

  @override
  bool updateShouldNotify(MapControlsRoom old) => old.more != more;
}

class PageMapControls extends StatefulWidget {
  /// The map with [layers] added on top of its own.
  final Widget Function(MapController controller, List<Widget> layers) builder;
  final MapController? controller;

  /// The coverage layers this map draws until the person chooses.
  final Set<String> defaults;

  /// Buttons above Layers (the position picker's zoom).
  final List<Widget> more;

  /// The zoom the location button brings a map in to when it shows a wider area than [minZoom].
  final double minZoom, zoom;

  /// The location button moved the map here.
  final void Function(LatLng at)? onLocated;
  const PageMapControls({
    super.key,
    required this.builder,
    this.controller,
    this.defaults = const {},
    this.more = const [],
    this.minZoom = 11,
    this.zoom = 13.6,
    this.onLocated,
  });

  @override
  State<PageMapControls> createState() => _PageMapControlsState();
}

class _PageMapControlsState extends State<PageMapControls> {
  /// How long after a tap a better position still moves the map.
  static const Duration _followFor = Duration(seconds: 30);

  MapController? _own;
  MapController get _map => widget.controller ?? (_own ??= MapController());

  AppState? _state;
  AppStateRepeaterFeed? _feed;
  RepeaterMapSource? _source;
  _PageMapModel? _layers;

  /// The location button was tapped at [_askedAt]; the map follows until the person moves it away from [_centre].
  DateTime? _askedAt;
  LatLng? _centre, _shown;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppScope.maybeOf(context);
    if (identical(s, _state)) return;
    _drop();
    _state = s?..addListener(_onState);
  }

  void _drop() {
    _state?.removeListener(_onState);
    _layers?.dispose();
    _source?.dispose();
    _feed?.dispose();
    _layers = null;
    _source = null;
    _feed = null;
  }

  @override
  void dispose() {
    _drop();
    _own?.dispose();
    super.dispose();
  }

  void _openLayers() {
    final s = _state!;
    final feed = _feed ??= AppStateRepeaterFeed(s);
    final source = _source ??= RepeaterMapSource(feed, clock: s.services.clock);
    final model = _layers ??= _PageMapModel(state: s, repeaterSource: source, repeaterFeed: feed, defaults: () => MapLayerState(on: widget.defaults));
    unawaited(showGeneratedLayersSheet(context, model));
  }

  LatLng? get _here => switch (_state?.phoneFix) { final f? => LatLng(f.fix.lat, f.fix.lon), null => null };

  bool get _following {
    final at = _askedAt, s = _state;
    if (at == null || s == null) return false;
    if (s.services.clock().difference(at) > _followFor) return false;
    // Moved by hand (or by the page) since: the map is the person's again.
    final c = _map.camera.center, was = _centre;
    return was != null && (c.latitude - was.latitude).abs() < 1e-7 && (c.longitude - was.longitude).abs() < 1e-7;
  }

  void _locate() {
    final s = _state!;
    _askedAt = s.services.clock();
    _centre = _map.camera.center;
    _shown = null;
    if (_here case final at?) _goTo(at);
    setState(() {});
    unawaited(s.locateNow());
  }

  void _goTo(LatLng at) {
    _shown = at;
    _map.move(at, _map.camera.zoom < widget.minZoom ? widget.zoom : _map.camera.zoom);
    _centre = _map.camera.center;
    widget.onLocated?.call(at);
  }

  void _onState() {
    if (!mounted) return;
    final at = _here;
    if (at != null && at != _shown && _following) _goTo(at);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = _state, here = _here;
    return Stack(children: [
      Positioned.fill(
        child: MapControlsRoom(
          more: widget.more.length,
          child: widget.builder(_map, [
            if (here != null) YouAreHere(key: const Key('page-map-me'), at: here),
          ]),
        ),
      ),
      if (s != null || widget.more.isNotEmpty)
        Positioned(
          right: _kEdge,
          bottom: _kBottom,
          // A map too low for the whole column (a phone on its side) shows it smaller, never cut.
          top: _kEdge,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.bottomRight,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (final b in widget.more) Padding(padding: const EdgeInsets.only(bottom: kControlGap), child: b),
              if (s != null) MapLayerLocationButtons(onLayers: _openLayers, onLocate: _locate, locating: _askedAt != null && s.locating),
            ]),
          ),
        ),
    ]);
  }
}

class _PageMapModel extends PageLayersModel {
  _PageMapModel({required super.state, required super.repeaterSource, required super.repeaterFeed, required super.defaults}) : super(pageId: kPageMapLayerPage, drawn: kPageMapLayerIds);

  @override
  LayerStatus statusOf(String id) =>
      kPageMapLayerIds.contains(id) ? super.statusOf(id) : const LayerStatus(LayerAvailability.unsupported, detail: 'This map has its own pins and lines.');
}
