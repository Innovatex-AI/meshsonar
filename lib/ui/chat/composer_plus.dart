// The composer's + menu (official MeshCore app: My Contact Info, My Current Position, Share Channel, Share Contact, Share
// Location from Map, Quick Messages), plus the photo button folded into it. This file holds the pickers the menu opens; the
// composer decides which items it offers and puts the result into the field.
//
// What goes into the message is the same text the official app sends, so any MeshCore app can read it:
//   contact / my contact info  meshcore://contact/add?name=..&public_key=..&type=..  (lib/chat/mesh_links.dart)
//   channel                    meshcore://channel/add?name=..&secret=..[&region_scope=..]
//   a spot on the map          "Location: <lat>, <lon>" (5 decimals, about 1 m)
//
// Keys: 'share-contact-sheet', 'share-contact-search', 'share-contact-<first 8 hex>'; 'share-channel-sheet',
// 'share-channel-<slot or id>'; 'map-spot-screen', 'map-spot-crosshair', 'map-spot-share'.
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../chat/models.dart';
import '../design/adaptive_tiles.dart';
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/tokens.dart';
import '../map/map_preview.dart';

/// What a spot picked on the map becomes in the message.
String mapSpotText(LatLng p) => 'Location: ${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}';

/// Contacts the person can share: people, repeaters, rooms and sensors on this radio, never blocked ones; favourites first,
/// then by name.
List<Contact> shareableContacts(List<Contact> all) {
  final list = [for (final c in all) if (!c.blocked) c];
  list.sort((a, b) {
    if (a.favourite != b.favourite) return a.favourite ? -1 : 1;
    return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
  });
  return list;
}

/// Pick one contact to share. Null when cancelled.
Future<Contact?> pickContactToShare(BuildContext context, List<Contact> contacts) {
  return showAppSheet<Contact>(
    context,
    detents: const [0.6, 0.92],
    builder: (context, scroll) => _ContactPicker(contacts: contacts, scroll: scroll),
  );
}

class _ContactPicker extends StatefulWidget {
  final List<Contact> contacts;
  final ScrollController scroll;
  const _ContactPicker({required this.contacts, required this.scroll});
  @override
  State<_ContactPicker> createState() => _ContactPickerState();
}

class _ContactPickerState extends State<_ContactPicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final q = _q.trim().toLowerCase();
    final shown = [for (final x in widget.contacts) if (q.isEmpty || x.displayName.toLowerCase().contains(q)) x];
    return Material(
      key: const Key('share-contact-sheet'),
      color: Colors.transparent,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.m, Layout.screenMargin, Gap.xs),
          child: Text('Share a contact', style: AppType.headline.copyWith(color: c.textPrimary)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.s),
          child: Text('Puts their contact link in the message. Anyone who gets it can add them with one tap.',
              style: AppType.footnote.copyWith(color: c.textMuted)),
        ),
        if (widget.contacts.length > 6)
          Padding(
            padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.s),
            child: CupertinoSearchTextField(
              key: const Key('share-contact-search'),
              placeholder: 'Search contacts',
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
        Expanded(
          child: shown.isEmpty
              ? Center(child: Text(widget.contacts.isEmpty ? 'No contacts yet.' : 'No contact matches.', style: AppType.body.copyWith(color: c.textMuted)))
              : ListView.builder(
                  controller: widget.scroll,
                  itemCount: shown.length,
                  itemBuilder: (context, i) {
                    final x = shown[i];
                    return AppListTile(
                      key: Key('share-contact-${x.publicKey.substring(0, 8)}'),
                      leading: AppSymbolIcon(x.type == ContactType.companion ? AppSymbols.person : AppSymbols.antenna, color: c.textMuted),
                      title: Text(x.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(_typeWord(x.type), style: AppType.footnote.copyWith(color: c.textMuted)),
                      onTap: () => Navigator.of(context).pop(x),
                    );
                  },
                ),
        ),
      ]),
    );
  }

  static String _typeWord(ContactType t) => switch (t) {
        ContactType.companion => 'Person',
        ContactType.repeater => 'Repeater',
        ContactType.room => 'Room',
        _ => 'Sensor',
      };
}

/// Pick one channel to share. Only channels whose secret is on this phone can be shared (Public and hashtag channels have
/// well-known secrets and are shareable too). Null when cancelled.
Future<Channel?> pickChannelToShare(BuildContext context, List<Channel> channels) {
  return showAppActionSheet<Channel>(
    context,
    sheetKey: const Key('share-channel-sheet'),
    title: 'Share a channel',
    message: 'Puts the channel link in the message. Anyone who gets it can join, and read everything sent on it.',
    actions: [
      for (final ch in channels)
        AppAction(ch.name, ch, symbol: ch.kind == ChannelKind.private ? AppSymbols.lock : AppSymbols.numberSign, key: Key('share-channel-${ch.slot ?? ch.id}')),
    ],
  );
}

/// A full-screen map with a crosshair: pan the map under it and tap "Share this spot". Returns the spot, or null.
Future<LatLng?> pickMapSpot(BuildContext context, {LatLng? start, bool tiles = true}) {
  return Navigator.of(context, rootNavigator: true).push<LatLng>(
    MaterialPageRoute(builder: (_) => MapSpotScreen(start: start, tiles: tiles)),
  );
}

class MapSpotScreen extends StatefulWidget {
  final LatLng? start;
  final bool tiles;
  const MapSpotScreen({super.key, this.start, this.tiles = true});
  @override
  State<MapSpotScreen> createState() => _MapSpotScreenState();
}

class _MapSpotScreenState extends State<MapSpotScreen> {
  // The middle of the USA and Canada when the phone has no position yet.
  static const _fallback = LatLng(41.5, -95.0);
  late LatLng _centre = widget.start ?? _fallback;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Scaffold(
      key: const Key('map-spot-screen'),
      appBar: AppBar(title: const Text('Share a spot')),
      body: Stack(children: [
        Positioned.fill(
          child: MapPreview(
            center: _centre,
            zoom: widget.start == null ? 4 : 14,
            interaction: MapPreviewInteraction.edit,
            tiles: widget.tiles,
            onPositionChanged: (cam, _) => _centre = cam.center,
          ),
        ),
        IgnorePointer(
          child: Center(
            child: AppSymbolIcon(AppSymbols.plus, key: const Key('map-spot-crosshair'), size: 36, color: c.accent),
          ),
        ),
        Positioned(
          left: Layout.screenMargin,
          right: Layout.screenMargin,
          bottom: Gap.l + MediaQuery.paddingOf(context).bottom,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.s),
              decoration: BoxDecoration(color: c.surface.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(Corners.card)),
              child: Text('Move the map so the cross is on the spot. It goes in the message as a position anyone can open.',
                  style: AppType.footnote.copyWith(color: c.textPrimary)),
            ),
            const SizedBox(height: Gap.s),
            CupertinoButton.filled(
              key: const Key('map-spot-share'),
              onPressed: () => Navigator.of(context).pop(_centre),
              child: const Text('Share this spot'),
            ),
          ]),
        ),
      ]),
    );
  }
}
