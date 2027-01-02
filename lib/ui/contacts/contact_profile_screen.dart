// Contact page: who it is and everything that can be done with them, in one place and without an Edit mode. On top the four
// things people come for (Message or Log in, Favorite, Nickname, Map); then how messages reach them (path, ping, telemetry),
// share, note, notifications, and at the end Block and Delete. Reactive: a path learned, a favorite toggled or a contact
// deleted shows at once.
import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoButton, CupertinoNavigationBar;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/time_format.dart' as tf;
import '../../chat/contact_manager.dart';
import '../../chat/contact_port.dart';
import '../../chat/models.dart';
import '../../radio/caps.dart';
import '../claims/claim_widgets.dart' show ClaimRepeaterAction;
import '../design/app_haptics.dart';
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/app_widgets.dart';
import '../design/tokens.dart';
import '../meshtrack/ask_location_card.dart';
import '../nodes/node_actions.dart' show NodeActionEnv, NodeActionId, nodeActions, runNodeAction;
import '../nodes/node_ref.dart';
import '../repeaters/network_maps.dart' show RepeaterNetworkMaps;
import '../tools/ping_result_sheet.dart';
import 'contact_export.dart' show shareTextFile;
import 'contact_map.dart';
import 'contact_map_focus.dart';
import 'contact_remove.dart';
import 'contact_sheets.dart';
import 'contact_widgets.dart';
import 'contacts_controller.dart';
import 'path_manager_screen.dart';
import 'profile_sheets.dart';
import 'profile_tiles.dart';
import 'radio_caps_of.dart';
import 'profile_widgets.dart';
import 'user_stats_sheet.dart';

typedef ShareText = Future<void> Function(String text, {String? subject});
typedef ShareFile = Future<void> Function(String fileName, String text);
/// The neighbor and paths maps of a repeater or room (network data, no login).
typedef NetworkMapsBuilder = Widget Function(BuildContext context, Contact contact);
typedef ClaimBuilder = Widget Function(BuildContext context, Contact contact);

Future<void> _defaultShare(String text, {String? subject}) async {
  await SharePlus.instance.share(ShareParams(text: text, subject: subject));
}

Widget _defaultClaim(BuildContext context, Contact c) =>
    ClaimRepeaterAction(keyHex: c.publicKey, name: c.displayName, isRoom: c.type == ContactType.room);

Widget _defaultNetworkMaps(BuildContext context, Contact c) =>
    RepeaterNetworkMaps(nodeKey: c.publicKey, name: c.displayName, lat: c.lat, lon: c.lon);

class ContactProfileScreen extends StatefulWidget {
  final ContactsController controller;
  final String publicKey;

  /// Test and offline seams: the mini map, the share sheets and the claim button.
  final ContactMapBuilder mapBuilder;
  final ShareText shareText;
  final ShareFile shareFile;
  final ClaimBuilder claimBuilder;
  final NetworkMapsBuilder networkMaps;

  /// The radio's firmware capabilities (null = baseline). The real app wires this when WP7 exposes it on the session.
  final RadioCaps Function()? radioCaps;

  /// Ask for location seam (tests); null = the app's ([AskLocationEnv.of]).
  final AskLocationEnv? askLocation;

  const ContactProfileScreen({
    super.key,
    required this.controller,
    required this.publicKey,
    this.mapBuilder = defaultContactMap,
    this.shareText = _defaultShare,
    this.shareFile = shareTextFile,
    this.claimBuilder = _defaultClaim,
    this.networkMaps = _defaultNetworkMaps,
    this.radioCaps,
    this.askLocation,
  });

  @override
  State<ContactProfileScreen> createState() => _ContactProfileScreenState();
}

class _ContactProfileScreenState extends State<ContactProfileScreen> {
  bool _popped = false;

  ContactsController get _c => widget.controller;
  ContactManager get _m => _c.manager;

  void _say(String msg, {AppToastKind kind = AppToastKind.info}) {
    if (!mounted) return;
    showAppToast(context, msg, kind: kind);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final c = _c.contact(widget.publicKey);
        if (c == null) return _gone(context);
        return _body(context, c);
      },
    );
  }

  Widget _gone(BuildContext context) {
    if (!_popped) {
      _popped = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && Navigator.of(context).canPop()) Navigator.of(context).pop();
      });
    }
    final col = AppColors.of(context);
    return Scaffold(
      backgroundColor: col.bg,
      appBar: CupertinoNavigationBar(backgroundColor: col.bg, border: null),
      body: Center(
        key: const Key('contact-gone'),
        child: Padding(
          padding: const EdgeInsets.all(Gap.xl),
          child: Text('This contact was deleted.', textAlign: TextAlign.center, style: AppType.body.copyWith(color: col.textMuted)),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ build

  Widget _body(BuildContext context, Contact c) {
    final col = AppColors.of(context);
    final now = _c.nowMs();
    final connected = _m.connected;
    // Rooms need a login before the server takes a post; until it exists there is no button to a conversation that cannot work.
    final canMessage = _c.openConversation != null && (c.type == ContactType.companion || (c.type == ContactType.room && _c.canOpenRooms));
    final canAdmin = _c.openAdmin != null && (c.type == ContactType.repeater || c.type == ContactType.room);
    final tiles = profileTiles(c,
        connected: connected,
        caps: widget.radioCaps?.call() ?? radioCapsOf(context),
        canMessage: canMessage,
        canAdmin: canAdmin);
    final top = topTiles(c, tiles), more = moreTiles(tiles);
    // Each reason once, for the tiles and rows that are off now ("no position" says itself lower on the page).
    final reason = [for (final t in tiles) if (!t.enabled && t.reason != null) t.reason!].firstOrNull;
    final conv = c.type == ContactType.room ? ConvKey.room(c.prefix) : ConvKey.dm(c.prefix);
    final summary = _c.conversationOf(c);
    final muted = summary?.isMutedAt(now) ?? false;
    final loose = !c.onRadio;
    final delivery = c.type == ContactType.companion ? _lastDelivery(conv, now) : null;
    final adv = c.lastAdvertTs;
    // The plan actions (Plan from here, Add to plan, Link to…) as one group, same rule as every other node surface: only
    // with a public position, and Link to… also for a person. Rows, not tiles: the tile row stays at four.
    final planRows = <Widget>[
      for (final a in nodeActions(NodeRef.fromContact(c), NodeActionEnv(radioConnected: connected, hostPing: true)))
        if (a.id == NodeActionId.planFrom || a.id == NodeActionId.addToPlan || a.id == NodeActionId.linkTo)
          ProfileRow(key: a.widgetKey, label: a.label, chevron: true, onTap: () => _nodeAction(c, a.id)),
    ];

    return Scaffold(
      backgroundColor: col.bg,
      appBar: CupertinoNavigationBar(
        backgroundColor: col.bg,
        border: null,
        transitionBetweenRoutes: false,
        automaticallyImplyLeading: false,
        leading: Semantics(
          button: true,
          label: 'Back',
          excludeSemantics: true,
          child: CupertinoButton(
            key: const Key('contact-back'),
            minimumSize: const Size(Hit.minAndroid, Hit.minAndroid),
            padding: const EdgeInsets.only(left: Gap.xs),
            onPressed: () => Navigator.of(context).maybePop(),
            child: AppSymbolIcon(AppSymbols.chevronLeft, size: 22, color: col.accent),
          ),
        ),
        trailing: Semantics(
          button: true,
          label: 'Share contact',
          excludeSemantics: true,
          onTap: () => _share(c),
          child: CupertinoButton(
            key: const Key('contact-share-nav'),
            minimumSize: const Size(Hit.minAndroid, Hit.minAndroid),
            padding: EdgeInsets.zero,
            onPressed: () => _share(c),
            child: AppSymbolIcon(AppSymbols.squareAndArrowUp, size: 22, color: col.accent),
          ),
        ),
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: Layout.sheetMaxWidth + 80),
            child: ListView(
              key: const Key('contact-profile'),
              padding: const EdgeInsets.only(bottom: Gap.xl),
              children: [
                _header(context, c, now),
                ProfileTileGrid(tiles: top, onTap: (t) => _tapTile(c, t)),
                ProfileGroup(
                  rows: [
                    for (final t in more)
                      Opacity(
                        opacity: t.enabled ? 1 : 0.45,
                        child: ProfileRow(
                          key: Key('tile-${t.id.name}'),
                          label: t.label,
                          semanticsLabel: t.enabled ? null : '${t.label}, unavailable. ${t.reason ?? ''}',
                          value: t.id == ProfileTileId.route ? routeCaption(c) : null,
                          chevron: true,
                          onTap: () => _tapTile(c, t),
                          onLongPress: t.hasOptions && t.enabled ? () => _pingOptions(c) : null,
                        ),
                      ),
                    if (c.onRadio && c.type == ContactType.companion)
                      ProfileRow(
                          key: const Key('contact-telemetry-rights'),
                          label: 'May read my telemetry',
                          value: telemetryWords(c),
                          chevron: true,
                          onTap: () => unawaited(showTelemetrySheet(context, _m, c))),
                  ],
                  footer: reason,
                ),
                // First what an owner opens it for: who it hears, and what goes through it.
                if (c.type == ContactType.repeater || c.type == ContactType.room)
                  Padding(padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.l), child: widget.networkMaps(context, c)),
                if (c.type == ContactType.repeater)
                  Padding(padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.l), child: widget.claimBuilder(context, c)),
                if (delivery != null || loose)
                  ProfileGroup(
                    rows: [
                      if (delivery != null) ProfileRow(key: const Key('contact-last-delivery'), label: 'Last delivery', value: delivery),
                      if (loose) ProfileRow(key: const Key('contact-put-on-radio'), label: 'Put on my radio', onTap: () => _putOnRadio(c)),
                    ],
                    footer: loose ? 'Only on this phone now. They can message you once they are on your radio.' : null,
                  ),
                if (planRows.isNotEmpty) ProfileGroup(rows: planRows),
                ProfileGroup(rows: [
                  ProfileRow(
                    key: const Key('contact-key-row'),
                    label: 'Public key',
                    semanticsLabel: 'Public key, ${middleEllipsis(c.publicKey)}. Tap to copy',
                    // The copy glyph says the row does something: before, nothing showed that a tap copies the key.
                    valueWidget: Row(mainAxisSize: MainAxisSize.min, children: [
                      Flexible(
                        child: Text(middleEllipsis(c.publicKey),
                            key: const Key('contact-key'), maxLines: 1, overflow: TextOverflow.fade, softWrap: false, style: monoStyle.copyWith(color: col.textMuted)),
                      ),
                      const SizedBox(width: Gap.s),
                      AppSymbolIcon(AppSymbols.docOnDoc, size: 18, color: col.accent),
                    ]),
                    onTap: () => _copyKey(c),
                  ),
                  _location(context, c, adv, now),
                  _notesRow(c),
                  ProfileRow(key: const Key('contact-share'), label: 'Share or export', chevron: true, onTap: () => _share(c)),
                  if (c.type == ContactType.room && canAdmin)
                    ProfileRow(key: const Key('contact-admin'), label: 'Administer room', chevron: true, onTap: () => _c.openAdmin!(context, c)),
                ]),
                // MeshTrack MT-13: ask a person's radio where it is (people only; see ask_location_card.dart).
                if (c.type == ContactType.companion && !c.blocked) AskLocationCard(contact: c, env: widget.askLocation),
                if (c.type == ContactType.companion || c.type == ContactType.room)
                  ProfileGroup(rows: [
                    AppSwitchTile(
                      switchKey: const Key('contact-mute'),
                      title: 'Mute notifications',
                      value: muted,
                      onChanged: (v) => _c.chat.setNotifyMode(c.radioId, conv, v ? NotifyMode.muted : NotifyMode.all),
                    ),
                  ]),
                ProfileGroup(rows: [
                  ProfileRow(key: const Key('contact-block'), label: c.blocked ? 'Unblock' : 'Block', destructive: !c.blocked, onTap: () => toggleBlocked(context, _c, c)),
                  ProfileRow(key: const Key('contact-remove'), label: 'Delete contact', destructive: true, onTap: () => unawaited(_delete(c))),
                ], footer: c.blocked ? 'You see none of their messages.' : null),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, Contact c, int now) {
    final col = AppColors.of(context);
    final custom = c.customName != null && c.customName!.trim().isNotEmpty && c.customName != c.name;
    final heard = heardText(c.heardAtMs, now);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.l),
      child: Column(children: [
        ContactAvatar(c, size: 88),
        const SizedBox(height: Gap.m),
        Semantics(header: true, child: Text(c.displayName, key: const Key('contact-name'), textAlign: TextAlign.center, style: AppType.title2.copyWith(color: col.textPrimary))),
        if (custom) Text(c.name, key: const Key('contact-real-name'), textAlign: TextAlign.center, style: AppType.footnote.copyWith(color: col.textMuted)),
        const SizedBox(height: 2),
        Text('${contactTypeLabel(c.type)} · ${routeCaption(c)}',
            key: const Key('contact-type-route'), textAlign: TextAlign.center, style: AppType.subhead.copyWith(color: col.textMuted)),
        Text(heard, key: const Key('contact-heard'), textAlign: TextAlign.center, style: AppType.subhead.copyWith(color: col.textMuted)),
        if (c.blocked) Text('Blocked', key: const Key('contact-blocked'), style: AppType.subhead.copyWith(color: col.danger)),
      ]),
    );
  }

  Widget _location(BuildContext context, Contact c, int? adv, int now) {
    final col = AppColors.of(context);
    if (!c.hasPosition) {
      return ProfileRow(key: const Key('contact-no-position'), label: 'Location', value: 'Not in its advert'); // their announcements carry no position (Ask for location may still get one)
    }
    final coords = '${c.lat!.toStringAsFixed(5)}, ${c.lon!.toStringAsFixed(5)}';
    final when = adv == null ? 'their last advert' : 'their last advert, ${_ago(now - adv * 1000)}';
    return Semantics(
      button: true,
      label: 'Location on map. Opens the map at ${c.displayName}. Position from $when',
      onTap: () => _openMap(c),
      onLongPress: () => _copyCoords(coords),
      child: ExcludeSemantics(
        child: GestureDetector(
          key: const Key('contact-location'),
          behavior: HitTestBehavior.opaque,
          onTap: () => _openMap(c),
          onLongPress: () => _copyCoords(coords),
          child: Padding(
            padding: const EdgeInsets.all(Layout.screenMargin),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Location', style: AppType.body.copyWith(color: col.textPrimary)),
              const SizedBox(height: Gap.s),
              IgnorePointer(child: widget.mapBuilder(context, c.lat!, c.lon!)),
              const SizedBox(height: Gap.s),
              // Copy is a button now (it was a hidden long-press; the long-press still works).
              Row(children: [
                Expanded(child: Text(coords, key: const Key('contact-coords'), style: monoStyle.copyWith(color: col.textMuted))),
                CupertinoButton(
                  key: const Key('contact-coords-copy'),
                  padding: const EdgeInsets.only(left: Gap.m),
                  minimumSize: const Size(Hit.min, Hit.min),
                  onPressed: () => _copyCoords(coords),
                  child: Text('Copy', style: AppType.subhead.copyWith(color: col.accent, fontWeight: FontWeight.w600)),
                ),
              ]),
              Text('From $when.', style: AppType.footnote.copyWith(color: col.textMuted)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _notesRow(Contact c) {
    final col = AppColors.of(context);
    return ProfileRow(
      key: const Key('contact-notes'),
      label: 'Notes',
      semanticsLabel: c.notes.isEmpty ? 'Notes, none. Tap to add' : 'Notes, ${c.notes}. Tap to edit',
      chevron: true,
      onTap: () => unawaited(showNoteSheet(context, _m, publicKey: c.publicKey, name: c.displayName)),
      valueWidget: Text(c.notes.isEmpty ? 'Add' : c.notes,
          textAlign: TextAlign.end, maxLines: 4, overflow: TextOverflow.ellipsis, style: AppType.body.copyWith(color: col.textMuted)),
    );
  }

  /// "just now", "5 min ago", "3 h ago", "4 d ago" (the one app time formatter).
  static String _ago(int ms) => tf.relativeDuration(Duration(milliseconds: ms));

  /// "2 min ago · 1.8 s" for the newest message to them that was acknowledged, else null.
  String? _lastDelivery(String conv, int now) {
    ChatMessage? best;
    for (final m in _c.chat.page(conv, limit: 50).messages) {
      if (m.direction == Direction.outgoing && m.state == MessageState.acked && (best == null || m.tsLocalMs > best.tsLocalMs)) best = m;
    }
    if (best == null) return null;
    final ack = best.ackMs;
    final took = ack == null ? '' : ' · ${ack < 950 ? '$ack ms' : '${(ack / 1000).toStringAsFixed(1)} s'}';
    return '${_ago(now - best.tsLocalMs)}$took';
  }

  // ------------------------------------------------------------------ actions

  Future<void> _tapTile(Contact c, ProfileTile t) async {
    if (!t.enabled) {
      _say(t.reason ?? 'Not available right now.');
      return;
    }
    switch (t.id) {
      case ProfileTileId.message:
      case ProfileTileId.openRoom:
        _c.openConversation!(context, c);
      case ProfileTileId.dashboard:
        _c.openAdmin!(context, c);
      case ProfileTileId.route:
        await _route(c);

      case ProfileTileId.ping:
        await showPingSheet(context, contact: c, manager: _m);
      case ProfileTileId.stats:
        await showUserStatsSheet(context, contact: c);
      case ProfileTileId.telemetry:
        await showUserStatsSheet(context, contact: c);
      case ProfileTileId.favourite:
        _m.setFavourite(c.publicKey, !c.favourite);
      case ProfileTileId.nickname:
        await showNicknameSheet(context, _m, publicKey: c.publicKey, name: c.name);
      case ProfileTileId.map:
        _openMap(c);
    }
  }

  /// One of the plan actions of the node actions (ui/nodes/node_actions.dart): Plan from here, Add to plan, Link to….
  Future<void> _nodeAction(Contact c, NodeActionId id) async {
    final node = NodeRef.fromContact(c);
    final a = nodeActions(node, NodeActionEnv(radioConnected: _m.connected, hostPing: true)).where((x) => x.id == id).firstOrNull;
    if (a == null) return;
    await runNodeAction(context, node, a);
  }

  Future<void> _pingOptions(Contact c) =>
      showPingOptions(context, contact: c, manager: _m);

  Future<void> _route(Contact c) => PathManagerScreen.open(context, manager: _m, publicKey: c.publicKey, changes: _c);

  Future<void> _delete(Contact c) async {
    if (!await removeContactFlow(context, _c, c) || !mounted) return;
    _popped = true;
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  Future<void> _copyKey(Contact c) async {
    AppHaptics.selection();
    await Clipboard.setData(ClipboardData(text: c.publicKey));
    _say('Key copied');
  }

  Future<void> _copyCoords(String coords) async {
    AppHaptics.selection();
    await Clipboard.setData(ClipboardData(text: coords));
    _say('Position copied');
  }

  /// C-U3: the map opens AT the contact, with a target there named after them (build 76 only switched to the Drive tab).
  void _openMap(Contact c) => showPersonOnMap(context, publicKey: c.publicKey, name: c.displayName, lat: c.lat, lon: c.lon);

  Future<void> _share(Contact c) {
    final link = _m.linkFor(c);
    return showContactShareSheet(
      context,
      contact: c,
      link: link,
      connected: _m.connected,
      onCopyLink: () async {
        await Clipboard.setData(ClipboardData(text: link));
        _say('Link copied');
      },
      onCopyKey: () => _copyKey(c),
      onShare: () => widget.shareText(link, subject: 'MeshCore contact ${c.displayName}'),
      onNearby: () => _shareNearby(c),
      onExportFile: () => widget.shareFile('${c.displayName.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}.meshcore.txt', link),
    );
  }

  Future<void> _shareNearby(Contact c) async {
    try {
      final ok = await _m.shareToNearbyRadios(c.publicKey);
      _say(ok
          ? 'Sent to radios in direct range.'
          : 'Your radio cannot send this contact. Share the link or QR code instead.');
    } on RadioUnavailable {
      _say('The radio is not connected. Connect it and try again.');
    } catch (_) {
      _say('The radio did not answer. Try again in a moment.');
    }
  }

  Future<void> _putOnRadio(Contact c) async {
    try {
      await _m.ensureOnRadio(c.publicKey);
      _say('${c.displayName} is on the radio now.');
    } on ContactTableFull {
      _say('Your radio\'s contact list is full. Use Clean up in Contacts, then try again.');
    } on RadioUnavailable {
      _say('The radio is not connected. Connect it and try again.');
    } catch (_) {
      _say('The radio did not take it. Try again in a moment.');
    }
  }
}
