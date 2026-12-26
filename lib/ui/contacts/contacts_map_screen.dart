// Contacts map (build 92, overhaul plan section 2 "Map of all contacts"): every contact in the book that has advertised a
// position, on one interactive map, with a kind filter (All / People / Repeaters / Rooms). A tap on a pin opens a sheet with
// Message (people and rooms) and Profile; a long press on the map offers "Set my radio's position here" (CMD_SET_ADVERT_LATLON
// through Radio setup, as the official app does). Reached from the map button on the Contacts tab.
//
// Keys: 'contacts-map', 'contacts-map-filter', 'contacts-map-pin-<first 8 hex of key>', 'contacts-map-count',
// 'contacts-map-empty'.
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../chat/models.dart';
import '../../core/time_format.dart' as tf;
import '../design/adaptive_tiles.dart' show largeAccessibilityText;
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/tokens.dart';
import '../map/look_marker.dart' show LookTapTarget;
import '../map/map_preview.dart';
import '../map/node_symbol.dart';
import '../tools/tools_host.dart';
import 'contact_map_names.dart';
import 'contacts_controller.dart';

/// The kind filter on the map.
enum ContactsMapFilter {
  all('All'),
  people('People'),
  repeaters('Repeaters'),
  rooms('Rooms');

  final String label;
  const ContactsMapFilter(this.label);

  bool keeps(Contact c) => switch (this) {
        ContactsMapFilter.all => true,
        ContactsMapFilter.people => c.type == ContactType.companion,
        ContactsMapFilter.repeaters => c.type == ContactType.repeater,
        ContactsMapFilter.rooms => c.type == ContactType.room,
      };
}

/// The symbol role a contact type is drawn with.
String contactMapRole(ContactType t) => switch (t) {
      ContactType.companion => 'companion',
      ContactType.repeater => 'repeater',
      ContactType.room => 'room',
      ContactType.sensor => 'sensor',
    };

/// A position worth drawing: set, inside the world, and not the radio default of 0,0.
bool contactHasMapPosition(Contact c) {
  final lat = c.lat, lon = c.lon;
  if (lat == null || lon == null) return false;
  if (lat.abs() > 90 || lon.abs() > 180) return false;
  return !(lat.abs() < 1e-6 && lon.abs() < 1e-6);
}

/// The contacts that go on the map for [filter]: placed, not blocked, favourites first so they draw on top last.
List<Contact> contactsForMap(Iterable<Contact> all, ContactsMapFilter filter) {
  final out = [for (final c in all) if (!c.blocked && contactHasMapPosition(c) && filter.keeps(c)) c];
  out.sort((a, b) => (a.favourite ? 1 : 0).compareTo(b.favourite ? 1 : 0));
  return out;
}

typedef SetRadioPosition = Future<({bool ok, String message})?> Function(BuildContext context, LatLng at);

/// Default: Radio setup's position write on the connected radio; null when no radio is usable.
Future<({bool ok, String message})?> defaultSetRadioPosition(BuildContext context, LatLng at) async {
  final tools = ToolsHostScope.of(context).tools;
  if (tools == null) return null;
  final r = await tools.setup.setPosition(at.latitude, at.longitude);
  return (ok: r.ok, message: r.message);
}

class ContactsMapScreen extends StatefulWidget {
  final ContactsController controller;

  /// Opens a person's or room's conversation.
  final void Function(BuildContext context, Contact c)? onMessage;

  /// Opens the contact's profile.
  final void Function(BuildContext context, Contact c)? onProfile;

  /// Tests turn map tiles off.
  final bool tiles;
  final SetRadioPosition setRadioPosition;

  const ContactsMapScreen({
    super.key,
    required this.controller,
    this.onMessage,
    this.onProfile,
    this.tiles = true,
    this.setRadioPosition = defaultSetRadioPosition,
  });

  @override
  State<ContactsMapScreen> createState() => _ContactsMapScreenState();
}

class _ContactsMapScreenState extends State<ContactsMapScreen> {
  ContactsMapFilter _filter = ContactsMapFilter.all;
  final MapController _map = MapController();

  List<Contact> _all() {
    final c = widget.controller;
    final id = c.manager.radioId;
    if (id == null) return const [];
    return c.chat.store.contacts.list(id, includeBlocked: false);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final all = _all();
        final placed = all.where(contactHasMapPosition).length;
        final shown = contactsForMap(all, _filter);
        return Scaffold(
          key: const Key('contacts-map'),
          appBar: AppBar(title: const Text('Contacts map')),
          body: SafeArea(
            bottom: false,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.xs),
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.4,
                  child: CupertinoSlidingSegmentedControl<ContactsMapFilter>(
                    key: const Key('contacts-map-filter'),
                    groupValue: _filter,
                    onValueChanged: (f) => setState(() => _filter = f ?? ContactsMapFilter.all),
                    children: {
                      for (final f in ContactsMapFilter.values)
                        f: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: FittedBox(fit: BoxFit.scaleDown, child: Text(f.label, maxLines: 1))),
                    },
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.s),
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 2.0,
                  child: Text(
                    _countText(shown.length, placed, all.length, hint: !largeAccessibilityText(context)),
                    key: const Key('contacts-map-count'),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
              Expanded(child: shown.isEmpty ? _empty(context, all.length, placed) : _mapOf(context, shown)),
            ]),
          ),
        );
      },
    );
  }

  /// The line over the map. [hint] adds "Hold the map…"; at the largest text there is room for the count only (the hold
  /// action is still announced by the map's Semantics hint).
  String _countText(int shown, int placed, int total, {bool hint = true}) {
    if (total == 0) return 'No contacts yet.';
    final what = _filter == ContactsMapFilter.all ? '' : '$shown ${_filter.label.toLowerCase()} on the map. ';
    return '$what$placed of $total contacts share a position.${hint ? ' Hold the map to set your radio\'s position.' : ''}';
  }

  Widget _empty(BuildContext context, int total, int placed) {
    final text = total == 0
        ? 'Contacts you add appear here once they share their position.'
        : placed == 0
            ? 'None of your contacts has shared a position yet. Contacts appear here when they send an advert with a position.'
            : 'No ${_filter.label.toLowerCase()} with a position.';
    return Center(
      key: const Key('contacts-map-empty'),
      child: Padding(
        padding: const EdgeInsets.all(Gap.xl),
        child: Text(text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
      ),
    );
  }

  Widget _mapOf(BuildContext context, List<Contact> shown) {
    final pts = [for (final c in shown) LatLng(c.lat!, c.lon!)];
    final fit = pts.length < 2 ? null : CameraFit.bounds(bounds: LatLngBounds.fromPoints(pts), padding: const EdgeInsets.fromLTRB(48, 48, 76, 48), maxZoom: 14);
    return Semantics(
      label: '${shown.length} contacts on a map',
      hint: 'Press and hold to set your radio\'s position',
      child: MapPreview(
        key: ValueKey('contacts-map-${_filter.name}'),
        controller: _map,
        center: pts.first,
        zoom: 12,
        fit: fit,
        interaction: MapPreviewInteraction.edit,
        tiles: widget.tiles,
        overlays: [
          ContactMapNames(contacts: shown),
          MapLongPressLayer(
            onLongPress: (at) => _longPress(context, at),
            child: MarkerLayer(markers: [
              for (final c in shown)
                Marker(
                  point: LatLng(c.lat!, c.lon!),
                  width: LookTapTarget.box,
                  height: LookTapTarget.box,
                  child: LookTapTarget(
                    key: Key('contacts-map-pin-${c.publicKey.substring(0, 8)}'),
                    role: contactMapRole(c.type),
                    label: c.displayName,
                    onTap: () => _open(context, c),
                    child: SizedBox.square(
                      dimension: 44,
                      child: Stack(alignment: Alignment.center, children: [
                        NodeSymbol(role: contactMapRole(c.type)),
                        if (c.favourite)
                          Positioned(right: 2, top: 2, child: AppSymbolIcon(AppSymbols.starFill, size: 12, color: AppColors.of(context).warning, scaleWithText: false)),
                      ]),
                    ),
                  ),
                ),
            ]),
          ),
        ],
      ),
    );
  }

  Future<void> _open(BuildContext context, Contact c) async {
    final heardMs = c.lastHeardMs ?? (c.lastAdvertTs == null ? null : c.lastAdvertTs! * 1000);
    final heard = heardMs == null ? 'Not heard yet' : 'Heard ${tf.relativeTime(DateTime.fromMillisecondsSinceEpoch(heardMs))}';
    final canMessage = widget.onMessage != null && (c.type == ContactType.companion || c.type == ContactType.room);
    // A repeater or a sensor has one thing to open: no list with one line in it.
    if (!canMessage && widget.onProfile != null) return widget.onProfile!(context, c);
    final pick = await showAppActionSheet<int>(
      context,
      title: c.displayName,
      message: '${c.type.name[0].toUpperCase()}${c.type.name.substring(1)}. $heard.',
      actions: [
        if (canMessage) AppAction(c.type == ContactType.room ? 'Open room' : 'Message', 1, isDefault: true, key: const Key('contacts-map-message')),
        if (widget.onProfile != null) AppAction('Profile', 2, key: const Key('contacts-map-profile')),
      ],
    );
    if (!context.mounted) return;
    if (pick == 1) widget.onMessage?.call(context, c);
    if (pick == 2) widget.onProfile?.call(context, c);
  }

  Future<void> _longPress(BuildContext context, LatLng at) async {
    final ok = await showAppConfirm(
      context,
      title: 'Set your radio\'s position here?',
      message: '${at.latitude.toStringAsFixed(5)}, ${at.longitude.toStringAsFixed(5)}. Your radio sends this position with its adverts.',
      confirmLabel: 'Set position',
      confirmKey: const Key('contacts-map-set-position'),
    );
    if (!ok || !context.mounted) return;
    final r = await widget.setRadioPosition(context, at);
    if (!context.mounted) return;
    if (r == null) {
      showAppToast(context, 'Connect your radio first.', kind: AppToastKind.error);
    } else {
      showAppToast(context, r.message, kind: r.ok ? AppToastKind.success : AppToastKind.error);
    }
  }
}

/// Catches a long press anywhere on the map (flutter_map reports it through its own options, which MapPreview does not
/// expose) while letting taps through to the pins.
class MapLongPressLayer extends StatelessWidget {
  final void Function(LatLng at) onLongPress;
  final Widget child;
  const MapLongPressLayer({super.key, required this.onLongPress, required this.child});

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    return Stack(children: [
      Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onLongPressStart: (d) => onLongPress(camera.offsetToCrs(d.localPosition)),
        ),
      ),
      child,
    ]);
  }
}
