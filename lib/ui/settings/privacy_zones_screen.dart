// Settings > Sharing & privacy > Privacy zones: the map editor. Circles where the pings of this driver are hidden from
// every public view (past and future drives); the start and end of each drive are also trimmed by the trim distance.
//
// Behaviour (mirrors the website's /me/privacy editor, meshcore-insights zone-editor.tsx):
//  - A tap on a zone SELECTS it; a tap on empty map selects nothing. A zone is only added from "Add a zone" (one tap on
//    the map = one zone) or "Add where I am", so a tap meant to pick a zone can never drop a second one.
//  - Radius 50-5000 m (slider), at most 10 zones, coordinates rounded to 4 decimals and longitude wrapped before they are
//    saved or sent (lib/core/privacy_zones.dart), a name of up to 40 characters, "Move on map" and Delete with Undo.
//  - Works with no signal and no driver key: every change is saved on the phone at once and sent when it can be
//    (lib/app/privacy_zones_controller.dart). A server without `driverPrivacy` gets a plain message and no editing.
//
// Keys (tests): 'privacy-zones-screen', 'zones-map', 'zone-status', 'zone-add', 'zone-add-here', 'zone-add-banner',
// 'zone-add-cancel', 'zone-tile-<i>', 'zone-editor', 'zone-name', 'zone-radius', 'zone-move', 'zone-here', 'zone-delete',
// 'zone-trim', 'zone-limit', 'zones-unsupported', 'zones-website', 'zones-how' (opens 'zones-explain-full' and
// 'zones-edge-note'), 'zone-retry'.
import '../../core/map_styles.dart' show BaseMapStyle;
import '../map/active_map_definition.dart';
import '../map/basemap_layer.dart' show BasemapLayer;
import '../map/map_preview.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../design/app_surfaces.dart';
import '../../app/app_state.dart';
import '../../app/privacy_zones_controller.dart';
import '../../core/privacy_zones.dart';
import '../../core/units.dart' show Units;
import '../app.dart';
import 'confirm_sheet.dart';
import '../map/coverage_map.dart' show CoverageMap;
import '../map/region_center.dart';
import '../map/tools/drive_key.dart';
import '../map/tools/zone_layer.dart';
import 'privacy_zones_start.dart';
import '../design/adaptive_tiles.dart';

/// The copy that says what a zone does. One place, so the screen, the search entry and the docs agree.
const String privacyZonesExplain = 'Pings inside a zone stay on this phone: they are never uploaded, and the drive log here keeps them. '
    'The start and end of each drive are also trimmed (the trim distance below).';

/// The one line at the top of the screen (build 76). [privacyZonesExplain] and [privacyZonesEdgeNote] are one tap away,
/// under "How zones work".
const String privacyZonesShort = 'Pings inside a zone are never uploaded.';

/// Under "How zones work": what a zone does not hide.
const String privacyZonesEdgeNote = 'A ping just outside a zone shows where its edge is, so draw a zone a little bigger than the place '
    'you want to hide. Packets your phone hears inside a zone are shared with no position. Adding or enlarging a zone also offers '
    'to remove what the server already holds inside it.';

/// The base layer of the zone editor for the reader's saved base map [style] (build 75): Chart (the build 74 map, which follows the
/// theme) is null, so MapPreview draws its default; Light and Dark force their look; Topo draws the topographic palette.
/// Satellite is NOT drawn here: the editor's map is a MapPreview, whose credit line
/// cannot carry the imagery credits Satellite requires, so it keeps the Chart map (the Drive map and the drive detail map draw it).
@visibleForTesting
Widget? zonesBasemap({required BaseMapStyle style, required bool tiles}) {
  if (!tiles) return null;
  final drawn = style.isSatellite ? BaseMapStyle.chart : style;
  if (drawn == BaseMapStyle.chart) return null;
  return BasemapLayer(key: ValueKey('zones-basemap-${drawn.id}'), dark: drawn.darkLook, look: drawn.look);
}

/// The line under the Settings row: how many zones, and whether any wait to be sent.
String privacyZonesSummary(AppState s, Units units) {
  final c = s.privacyZones;
  if (!c.loaded) {
    unawaited(c.load());
    return 'Hide pings near home and other places';
  }
  final n = c.zones.length;
  if (c.support() == ZoneSupport.no) return 'Not supported by this server yet';
  final base = n == 0 ? 'No zones yet. Hide pings near home and other places.' : '$n ${n == 1 ? 'zone' : 'zones'}, trim ${units.distance(c.trimM.toDouble())}';
  return c.pending ? '$base · waiting to be sent' : base;
}

class PrivacyZonesScreen extends StatefulWidget {
  /// Widget tests turn the tiles off (no network, no plugins under `flutter test`).
  final bool? showTiles;

  /// Tests read the camera to place taps on the map.
  @visibleForTesting
  final MapController? mapController;
  const PrivacyZonesScreen({super.key = const Key('privacy-zones-screen'), this.showTiles, this.mapController});

  @override
  State<PrivacyZonesScreen> createState() => _PrivacyZonesScreenState();
}

enum _Mode { select, add, move }

class _PrivacyZonesScreenState extends State<PrivacyZonesScreen> {
  PrivacyZonesController? _c;
  late final MapController _map = widget.mapController ?? MapController();
  final FocusNode _nameFocus = FocusNode();
  final TextEditingController _name = TextEditingController();

  int? _selected;
  _Mode _mode = _Mode.select;
  PrivacyZone? _draft; // the selected zone while its radius or name is being edited (not yet saved)
  ({PrivacyZone zone, int index})? _deleted;
  bool _mapReady = false;
  int? _trimDraft;
  bool _touched = false; // the person moved the map: stop following the best-known start
  String? _framedKey;
  final GlobalKey _editorKey = GlobalKey();
  bool _retrying = false;

  /// The editor card sits under the list of zones: with a few zones it opened below the fold and a tap on a zone looked
  /// like it did nothing. Bring it into view.
  void _showEditor() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _editorKey.currentContext;
      if (!mounted || ctx == null) return;
      unawaited(Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 200), curve: Curves.easeOut));
    });
  }

  Future<void> _retry() async {
    setState(() => _retrying = true);
    final st = await c.sync();
    if (!mounted) return;
    setState(() => _retrying = false);
    if (st != ZoneSyncStatus.synced) _say('Still not sent. Your zones stay saved on this phone.');
  }

  bool get _tiles => widget.showTiles ?? CoverageMap.tilesByDefault;

  @override
  void initState() {
    super.initState();
    _nameFocus.addListener(() {
      if (!_nameFocus.hasFocus) unawaited(_commitDraft());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c == null) {
      final c = AppScope.read(context).privacyZones;
      _c = c;
      c.addListener(_onChanged);
      unawaited(c.load().then((_) => c.sync()));
    }
  }

  void _onChanged() {
    if (!mounted) return;
    final n = _c!.zones.length;
    if (_selected != null && _selected! >= n) _selected = null;
    setState(() {});
    unawaited(_maybeOfferPurge());
  }

  bool _offering = false;

  /// A new or enlarged zone may cover pings the server already holds. Once the zones are saved on the server, count them
  /// (a dry run) and, when there are any, ask before removing them: removing is irreversible.
  Future<void> _maybeOfferPurge() async {
    final c = _c;
    if (_offering || c == null || _draft != null || c.status != ZoneSyncStatus.synced || c.purgeQueue.isEmpty) return;
    _offering = true;
    try {
      final preview = await c.previewPurge();
      if (!mounted || preview == null) return; // not asked now: it stays queued
      if (preview.total == 0) {
        await c.dismissPurge();
        return;
      }
      final parts = [
        if (preview.pings > 0) '${preview.pings} earlier ping${preview.pings == 1 ? '' : 's'}',
        if (preview.positions > 0) '${preview.positions} observer position${preview.positions == 1 ? '' : 's'}',
        if (preview.heard > 0) '${preview.heard} heard-along-the-way record${preview.heard == 1 ? '' : 's'}',
      ];
      final ok = await showConfirmSheet(
        context,
        title: 'Remove earlier uploads inside this zone?',
        body: 'The server holds ${parts.join(', ')} inside this zone. Removing them cannot be undone; your phone keeps '
            'its own copy. If you keep them, they stay hidden from public views.',
        confirmLabel: 'Remove from server',
        cancelLabel: 'Keep them hidden',
        destructive: true,
        sheetKey: const Key('zone-purge-sheet'),
        confirmKey: const Key('zone-purge-confirm'),
        cancelKey: const Key('zone-purge-keep'),
      );
      if (!mounted) return;
      if (!ok) {
        await c.dismissPurge();
        return;
      }
      final r = await c.runPurge();
      if (!mounted) return;
      // Says everything that was removed (it used to count pings only: "0 earlier pings were removed" after removing
      // observer positions).
      final gone = r == null
          ? const <String>[]
          : [
              if (r.pings > 0) '${r.pings} earlier ping${r.pings == 1 ? '' : 's'}',
              if (r.positions > 0) '${r.positions} observer position${r.positions == 1 ? '' : 's'}',
              if (r.heard > 0) '${r.heard} heard-along-the-way record${r.heard == 1 ? '' : 's'}',
            ];
      final msg = r == null
          ? 'Could not remove them just now. They stay hidden, and you will be asked again.'
          : gone.isEmpty
              ? 'Nothing was left on the server inside this zone.'
              : '${gone.join(', ')} inside this zone ${r.total == 1 ? 'was' : 'were'} removed from the server.';
      showAppToast(context, msg);
    } finally {
      _offering = false;
    }
  }

  @override
  void dispose() {
    _c?.removeListener(_onChanged);
    unawaited(_commitDraft());
    _nameFocus.dispose();
    _name.dispose();
    super.dispose();
  }

  PrivacyZonesController get c => _c!;

  /// The zones as drawn: the saved list with the one being edited replaced by its draft.
  List<PrivacyZone> get _zones {
    final z = c.zones;
    final d = _draft, i = _selected;
    if (d == null || i == null || i >= z.length) return z;
    return [...z]..[i] = d;
  }

  bool get _editable => c.support() != ZoneSupport.no;

  Future<void> _commitDraft() async {
    final d = _draft, i = _selected;
    _draft = null;
    final controller = _c;
    if (d == null || i == null || controller == null || i >= controller.zones.length) return;
    final next = [...controller.zones]..[i] = d;
    await controller.setZones(next);
  }

  Future<void> _select(int? i) async {
    if (i != _selected) await _commitDraft();
    if (!mounted) return;
    setState(() {
      _selected = i;
      _mode = _Mode.select;
      _draft = null;
      _name.text = i == null ? '' : (c.zones[i].label ?? '');
    });
    if (i != null && _mapReady) {
      final z = c.zones[i];
      _map.move(LatLng(z.lat, z.lon), math.max(_map.camera.zoom, _zoomFor(z.radiusM, z.lat)));
    }
    if (i != null) _showEditor();
  }

  double _zoomFor(double radiusM, double lat) => zoneZoomFor(radiusM, lat);

  Future<void> _addAt(double lat, double lon) async {
    await _commitDraft();
    if (c.zones.length >= kZoneMax) return;
    final z = PrivacyZone.normalized(lat: lat, lon: lon);
    await c.setZones([...c.zones, z]);
    if (!mounted) return;
    await _select(c.zones.length - 1);
  }

  Future<void> _onMapTap(LatLng p) async {
    if (!_editable) return;
    switch (_mode) {
      case _Mode.add:
        await _addAt(p.latitude, p.longitude);
      case _Mode.move:
        final i = _selected;
        if (i == null) return;
        await _commitDraft();
        await c.setZones([...c.zones]..[i] = c.zones[i].copyWith(lat: p.latitude, lon: wrapLon(p.longitude)));
        if (mounted) setState(() => _mode = _Mode.select);
      case _Mode.select:
        await _select(pickZone(_zones, p.latitude, p.longitude, _map.camera.zoom));
    }
  }

  ({double lat, double lon})? _phone() {
    final f = AppScope.read(context).phoneFix;
    return f == null ? null : (lat: f.fix.lat, lon: f.fix.lon);
  }

  void _say(String text) => showAppToast(context, text);

  Future<void> _addHere() async {
    final p = _phone();
    if (p == null) return _say('No location yet. Tap "Add a zone", then tap the map.');
    await _addAt(p.lat, p.lon);
    if (mounted && _mapReady) _map.move(LatLng(c.zones.last.lat, c.zones.last.lon), _zoomFor(c.zones.last.radiusM, c.zones.last.lat));
  }

  Future<void> _moveHere() async {
    final i = _selected, p = _phone();
    if (i == null) return;
    if (p == null) return _say('No location yet. Use "Move on map" instead.');
    await _commitDraft();
    await c.setZones([...c.zones]..[i] = c.zones[i].copyWith(lat: p.lat, lon: p.lon));
    if (!mounted) return;
    if (_mapReady) _map.move(LatLng(c.zones[i].lat, c.zones[i].lon), _map.camera.zoom);
    _say('The zone is around where you are now.');
  }

  Future<void> _delete() async {
    final i = _selected;
    if (i == null) return;
    await _commitDraft();
    final z = c.zones[i];
    await c.setZones([...c.zones]..removeAt(i));
    if (!mounted) return;
    setState(() {
      _selected = null;
      _draft = null;
      _deleted = (zone: z, index: i);
    });
    showAppToast(
      context,
      'Deleted ${_title(z, i)}',
      duration: const Duration(seconds: 8),
      actionLabel: 'Undo',
      onAction: () => unawaited(_undoDelete()),
    );
  }

  Future<void> _undoDelete() async {
    final d = _deleted;
    if (d == null || c.zones.length >= kZoneMax) return;
    final at = d.index.clamp(0, c.zones.length);
    await c.setZones([...c.zones]..insert(at, d.zone));
    _deleted = null;
    if (mounted) await _select(at);
  }

  static String _title(PrivacyZone z, int i) => z.label ?? 'Zone ${i + 1}';

  // ---------------------------------------------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _c != null) _reframe(s);
    });
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy zones')),
      body: PageColumn(child: SafeArea(
        child: LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= 720;
          final map = _mapBox(context, s, height: wide ? null : math.min(380.0, math.max(200.0, box.maxHeight * 0.36)));
          final panel = _panel(context, s);
          if (wide) {
            return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: map),
              SizedBox(width: math.min(420, box.maxWidth * 0.45), child: ListView(key: const Key('zones-panel'), scrollCacheExtent: const ScrollCacheExtent.pixels(4000), padding: const EdgeInsets.all(Gap.l), children: panel)),
            ]);
          }
          // The map stays pinned on top while the list and the editor scroll under it, so a zone is always in view as it is edited.
          return Column(children: [
            map,
            Expanded(
              child: ListView(
                key: const Key('zones-panel'),
                scrollCacheExtent: const ScrollCacheExtent.pixels(4000), // the panel is short; keep all of it built (focus, semantics and tests)
                padding: const EdgeInsets.all(Gap.l),
                children: panel,
              ),
            ),
          ]);
        }),
      )),
    );
  }

  /// The base map the reader chose (Layers > Basemap, saved on the phone), as far as this editor can draw it.
  BaseMapStyle _style(AppState s) => BaseMapStyle.effective(BaseMapStyle.parse(s.settings.baseMapStyle), ActiveMapDefinition.current);

  Widget _mapBox(BuildContext context, AppState s, {double? height}) {
    final t = Theme.of(context);
    final zones = _zones;
    final start = _startView(s);
    final sel = _selected;
    final map = Semantics(
      container: true,
      label: 'Map of your privacy zones. ${zones.isEmpty ? 'No zones yet.' : '${zones.length} ${zones.length == 1 ? 'zone' : 'zones'}.'} '
          'The list below the map is the way to select and edit a zone with a screen reader.',
      child: MapPreview(
        mapKey: const Key('zones-map'),
        controller: _map,
        center: start.center,
        zoom: start.zoom,
        fit: start.bounds == null ? null : CameraFit.bounds(bounds: start.bounds!, padding: const EdgeInsets.all(40), maxZoom: 16),
        interaction: MapPreviewInteraction.edit,
        tiles: _tiles,
        basemap: zonesBasemap(style: _style(s), tiles: _tiles),
        onMapReady: () {
          _mapReady = true;
          _framedKey = _keyOf(start);
        },
        onPositionChanged: (cam, hasGesture) {
          if (hasGesture) _touched = true;
        },
        onTap: (_, p) => unawaited(_onMapTap(p)),
        overlays: [
          // The zones: the definition's `symbols.tools.zone` (dashed edge, active when selected), else the colours of build 73.
          ZoneLayer(zones: zones, selected: sel, fallback: ZoneFallback.of(t)),
          // The number on each zone is also its tap target for a zone too small to hit on screen (48 px).
          MarkerLayer(markers: [
            for (var i = 0; i < zones.length; i++)
              Marker(
                point: LatLng(zones[i].lat, zones[i].lon),
                width: 48,
                height: 48,
                child: Semantics(
                  button: true,
                  selected: i == sel,
                  label: '${_title(zones[i], i)}, radius ${AppScope.unitsOf(context).distance(zones[i].radiusM)}',
                  child: GestureDetector(
                    key: Key('zone-pin-$i'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => unawaited(_mode == _Mode.select ? _select(i) : _onMapTap(LatLng(zones[i].lat, zones[i].lon))),
                    child: Center(
                      child: ZonePin(index: i, selected: i == sel, fallback: ZoneFallback.of(t)),
                    ),
                  ),
                ),
              ),
          ]),
        ],
      ),
    );
    final bannered = Stack(children: [
      Positioned.fill(child: map),
      if (_mode != _Mode.select) Positioned(left: Gap.s, right: Gap.s, top: Gap.s, child: _modeBanner(context)),
      // The key: what the dashed circle is (words from the definition; nothing when it has no tool style). Away while a tap places a zone:
      // at large text it would cover the spot.
      if (zones.isNotEmpty && _mode == _Mode.select) Positioned(left: Gap.s, bottom: 24, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 220), child: DriveKey(dots: false, zones: zones.length))),
    ]);
    return height == null ? bannered : SizedBox(height: height, child: bannered);
  }

  Widget _modeBanner(BuildContext context) {
    final t = Theme.of(context);
    final text = _mode == _Mode.add ? 'Tap the map where the zone goes.' : 'Tap the map where the zone should move to.';
    // Overlays on the map keep their text at 1.3x at most (the full sentence is read aloud), so it never covers the map.
    final scale = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: scale),
      child: Material(
        key: const Key('zone-add-banner'),
        elevation: 2,
        color: t.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(Corners.chip),
        child: Padding(
          padding: const EdgeInsets.only(left: Gap.m),
          child: Row(children: [
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: Gap.s),
                  child: Text(text, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onPrimaryContainer, fontWeight: FontWeight.w600)),
                ),
              ),
            ),
            IconButton(
              key: const Key('zone-add-cancel'),
              tooltip: 'Cancel',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: () => setState(() => _mode = _Mode.select),
              icon: Icon(Icons.close, color: t.colorScheme.onPrimaryContainer),
            ),
          ]),
        ),
      ),
    );
  }

  /// Where the map opens: all the zones framed, else the phone's last known position, else the viewed region, else a
  /// continental view (see privacy_zones_start.dart). A selected zone wins while it is selected.
  ZoneStart _startView(AppState s) {
    final sel = _selected != null && _selected! < c.zones.length ? c.zones[_selected!] : null;
    if (sel != null) return ZoneStart(ZoneStartKind.zones, LatLng(sel.lat, sel.lon), _zoomFor(sel.radiusM, sel.lat));
    return zoneStart(zones: c.zones, phone: _phone(), region: s.viewingRegion, hub: viewedRegionCenter(s));
  }

  /// The data this view is built from can arrive after the map is first drawn (zones load, the last-known fix is read, the region
  /// index comes in). Until the person touches the map, follow the best answer; after that, never move it under them.
  void _reframe(AppState s) {
    if (!_mapReady || _touched || _mode != _Mode.select) return;
    final st = _startView(s);
    final key = _keyOf(st);
    if (key == _framedKey) return;
    _framedKey = key;
    _fit(st);
  }

  String _keyOf(ZoneStart st) => '${st.kind.name}:${st.center.latitude.toStringAsFixed(4)},${st.center.longitude.toStringAsFixed(4)}:${c.zones.length}';

  void _fit(ZoneStart st) {
    final b = st.bounds;
    if (b != null) {
      _map.fitCamera(CameraFit.bounds(bounds: b, padding: const EdgeInsets.all(40), maxZoom: 16));
    } else {
      _map.move(st.center, st.zoom);
    }
  }

  List<Widget> _panel(BuildContext context, AppState s) {
    final t = Theme.of(context);
    final zones = _zones;
    final full = c.zones.length >= kZoneMax;
    final units = AppScope.unitsOf(context);
    return [
      Text(privacyZonesShort, key: const Key('zones-explain'), style: t.textTheme.bodyMedium),
      const SizedBox(height: Gap.m),
      _statusBanner(context),
      const SizedBox(height: Gap.m),
      if (_editable) ...[
        Wrap(spacing: Gap.s, runSpacing: Gap.s, children: [
          FilledButton.icon(
            key: const Key('zone-add'),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: full ? null : () => setState(() => _mode = _mode == _Mode.add ? _Mode.select : _Mode.add),
            icon: const Icon(Icons.add_location_alt_outlined),
            label: const Text('Add a zone'),
          ),
          OutlinedButton.icon(
            key: const Key('zone-add-here'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: full ? null : _addHere,
            icon: const Icon(Icons.my_location),
            label: const Text('Add where I am'),
          ),
        ]),
        if (full)
          Padding(
            padding: const EdgeInsets.only(top: Gap.s),
            child: Text('$kZoneMax of $kZoneMax zones. Delete one to add another.', key: const Key('zone-limit'), style: t.textTheme.bodySmall),
          ),
        const SizedBox(height: Gap.m),
      ],
      if (zones.isEmpty)
        Text(
          _editable ? 'No zones yet. Tap "Add a zone", then tap the map.' : 'No zones.',
          key: const Key('zones-empty'),
          style: t.textTheme.bodyMedium,
        )
      else
        for (var i = 0; i < zones.length; i++)
          Card(
            margin: const EdgeInsets.only(bottom: Gap.s),
            color: i == _selected ? t.colorScheme.primaryContainer : null,
            child: AppListTile(
              key: Key('zone-tile-$i'),
              minVerticalPadding: Gap.s,
              selected: i == _selected,
              leading: CircleAvatar(radius: 14, child: Text('${i + 1}')),
              title: Text(_title(zones[i], i)),
              // No raw coordinates here (build 76): the number matches the pin on the map above.
              subtitle: Text(_editable ? '${units.distance(zones[i].radiusM)} radius · ${i == _selected ? 'editing below' : 'tap to edit'}' : '${units.distance(zones[i].radiusM)} radius'),
              trailing: _editable ? Icon(i == _selected ? Icons.expand_less : Icons.edit_outlined) : null,
              onTap: () => unawaited(_select(i == _selected ? null : i)),
            ),
          ),
      if (_editable && _selected != null && _selected! < zones.length) KeyedSubtree(key: _editorKey, child: _editor(context, zones[_selected!], _selected!)),
      const SizedBox(height: Gap.l),
      _trim(context),
      const SizedBox(height: Gap.s),
      // The two explanatory paragraphs, one tap away instead of always on the page.
      ExpansionTile(
        key: const Key('zones-how'),
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: Gap.m),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        expandedAlignment: Alignment.centerLeft,
        shape: const Border(),
        collapsedShape: const Border(),
        leading: const Icon(Icons.help_outline),
        title: const Text('How zones work'),
        children: [
          Text(privacyZonesExplain, key: const Key('zones-explain-full'), style: t.textTheme.bodyMedium),
          const SizedBox(height: Gap.s),
          Text(privacyZonesEdgeNote, key: const Key('zones-edge-note'), style: t.textTheme.bodyMedium),
        ],
      ),
      const SizedBox(height: Gap.s),
      OutlinedButton.icon(
        key: const Key('zones-website'),
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
        onPressed: () => unawaited(s.openWebPage('/me/privacy')),
        icon: const Icon(Icons.open_in_new, size: 18),
        label: const Text('Also on the website'),
      ),
    ];
  }

  Widget _editor(BuildContext context, PrivacyZone z, int i) {
    final t = Theme.of(context);
    final units = AppScope.unitsOf(context);
    final r = _draft?.radiusM ?? z.radiusM;
    // Logarithmic: 50 m to 5000 m needs fine steps near the small end. 100 steps, each about 4.7%.
    final pos = math.log(r / kZoneMinRadiusM) / math.log(kZoneMaxRadiusM / kZoneMinRadiusM);
    double radiusAt(double p) {
      final v = kZoneMinRadiusM * math.pow(kZoneMaxRadiusM / kZoneMinRadiusM, p);
      return (v < 500 ? (v / 10).round() * 10 : (v / 50).round() * 50).toDouble().clamp(kZoneMinRadiusM, kZoneMaxRadiusM);
    }

    return Card(
      key: const Key('zone-editor'),
      margin: const EdgeInsets.only(top: Gap.s),
      child: Padding(
        padding: const EdgeInsets.all(Gap.l),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Semantics(header: true, child: Text('Edit ${_title(z, i)}', style: t.textTheme.titleMedium))),
            // Changes save by themselves; Done closes the editor and shows every zone again.
            TextButton(
              key: const Key('zone-done'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => unawaited(_select(null)),
              child: const Text('Done'),
            ),
          ]),
          const SizedBox(height: Gap.s),
          TextField(
            key: const Key('zone-name'),
            controller: _name,
            focusNode: _nameFocus,
            maxLength: kZoneLabelMax,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(labelText: 'Name (optional)', hintText: 'Home'),
            onChanged: (v) => setState(() => _draft = (_draft ?? c.zones[i]).copyWith(label: cleanLabel(v))),
            onSubmitted: (_) => unawaited(_commitDraft()),
          ),
          const SizedBox(height: Gap.s),
          Text('Radius: ${units.distance(r)}', key: const Key('zone-radius-label'), style: t.textTheme.bodyLarge),
          Semantics(
            container: true,
            label: 'Radius',
            child: Slider(
              key: const Key('zone-radius'),
              value: pos.clamp(0.0, 1.0),
              divisions: 100,
              semanticFormatterCallback: (p) => units.distance(radiusAt(p)),
              onChanged: (p) => setState(() => _draft = (_draft ?? c.zones[i]).copyWith(radiusM: radiusAt(p))),
              onChangeEnd: (_) => unawaited(_commitDraft()),
            ),
          ),
          Wrap(spacing: Gap.s, runSpacing: Gap.s, children: [
            OutlinedButton.icon(
              key: const Key('zone-move'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => setState(() => _mode = _mode == _Mode.move ? _Mode.select : _Mode.move),
              icon: const Icon(Icons.open_with),
              label: const Text('Move on map'),
            ),
            OutlinedButton.icon(
              key: const Key('zone-here'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: _moveHere,
              icon: const Icon(Icons.my_location),
              label: const Text('Move to where I am'),
            ),
            OutlinedButton.icon(
              key: const Key('zone-delete'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: t.colorScheme.error),
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete'),
            ),
          ]),
        ]),
      ),
    );
  }

  Widget _trim(BuildContext context) {
    final t = Theme.of(context);
    final units = AppScope.unitsOf(context);
    final v = (_trimDraft ?? c.trimM).toDouble();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text('Trim the start and end of each drive', style: t.textTheme.titleMedium)),
      Text('Hides the first and last ${units.distance(v)} of every drive you upload.',
          key: const Key('zone-trim-label'), style: t.textTheme.bodyMedium),
      Semantics(
        container: true,
        label: 'Trim distance',
        child: Slider(
          key: const Key('zone-trim'),
          value: v.clamp(0, kTrimMaxM.toDouble()),
          min: 0,
          max: kTrimMaxM.toDouble(),
          divisions: kTrimMaxM ~/ 50,
          label: units.distance(v),
          semanticFormatterCallback: (x) => units.distance(x),
          onChanged: _editable ? (x) => setState(() => _trimDraft = x.round()) : null,
          onChangeEnd: _editable
              ? (x) async {
                  final m = x.round();
                  await c.setTrim(m);
                  if (mounted) setState(() => _trimDraft = null);
                }
              : null,
        ),
      ),
    ]);
  }

  Widget _statusBanner(BuildContext context) {
    final t = Theme.of(context);
    final scope = c.state.scope;
    final (IconData icon, String text) = switch (c.status) {
      ZoneSyncStatus.unsupported => (Icons.info_outline, 'This server does not support privacy zones yet. Nothing is hidden by zones until it does.'),
      ZoneSyncStatus.waitingForKey => (Icons.cloud_off_outlined, 'Saved on this phone. They are sent once this phone is set up.'),
      ZoneSyncStatus.offline => (Icons.cloud_off_outlined, 'Saved on this phone. They are sent when the server can be reached.'),
      ZoneSyncStatus.rejected => (Icons.error_outline, c.error ?? 'The server did not accept the zones. Check them and try again.'),
      ZoneSyncStatus.syncing => (Icons.sync, 'Sending…'),
      ZoneSyncStatus.synced => (
          Icons.cloud_done_outlined,
          scope == ZoneScope.account ? 'Saved. Shared with every phone on your account.' : 'Saved. These apply to this phone.',
        ),
      ZoneSyncStatus.idle => (Icons.cloud_outlined, c.zones.isEmpty ? 'Zones you add are saved on this phone and sent to the server.' : 'Saved on this phone.'),
    };
    final bad = c.status == ZoneSyncStatus.rejected;
    return Container(
      key: Key(c.status == ZoneSyncStatus.unsupported ? 'zones-unsupported' : 'zone-status'),
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(
        color: bad ? t.colorScheme.errorContainer : t.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(Corners.chip),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 20, color: bad ? t.colorScheme.onErrorContainer : null),
        const SizedBox(width: Gap.s),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(text, style: t.textTheme.bodyMedium?.copyWith(color: bad ? t.colorScheme.onErrorContainer : null)),
            // Not sent yet: one tap to try now instead of waiting for the app to try again by itself.
            if (c.status == ZoneSyncStatus.offline || c.status == ZoneSyncStatus.rejected)
              TextButton.icon(
                key: const Key('zone-retry'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: EdgeInsets.zero, foregroundColor: bad ? t.colorScheme.onErrorContainer : null),
                onPressed: _retrying ? null : _retry,
                icon: _retrying ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh, size: 20),
                label: Text(_retrying ? 'Sending…' : 'Try again'),
              ),
          ]),
        ),
      ]),
    );
  }
}
