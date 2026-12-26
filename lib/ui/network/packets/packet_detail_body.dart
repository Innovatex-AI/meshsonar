// The body of a packet detail (AZ-3.2), the same for every source (the network's `/v1` detail, today's region read,
// the phone's own radio, a pasted packet): summary header, the decoded message (Public and hashtag only), decoded
// fields by type, the resolved path with per-hop confidence said honestly, "show on map", the observations table, the
// byte inspector, and the source attribution. Screens wrap it (packet_detail_screen.dart, decode_packet_screen.dart).
// Small screen order (build 71): the first screen answers what, when, who heard it and how far: header facts, the
// message, then "Who heard it" grouped by observer (who_heard.dart; the first [packetObserversShown] observers, the
// rest behind "Show all"; each copy shows its whole route and "Replay on map"). The long parts (every
// hop of every path, the byte inspector, "More about this packet" with the decoded fields and the sources) sit behind tappable headers, closed until asked for ([expandSections] opens
// them from the start, for "Packet decoder" where the bytes are the point).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/time_format.dart' as tf;
import '../../../core/v1/packets_api.dart';
import '../../app.dart' show AppScope;
import '../../design/app_surfaces.dart' show showAppToast;
import '../../map/layers/repeater_map_source.dart' show kRosterLayerId;
import '../../map/main_map_focus.dart';
import '../../../core/v1/packet_paths.dart';
import '../../map/still/path_layer.dart' show activePathStyle;
import '../../map/still/paths_view.dart';
import '../../map/still/still_nodes.dart' show stillRepeatersOf;
import '../nodes/node_ui.dart' show NodeMoreList;
import '../../region/region_common.dart' show RegionOfflineAsOf;
import '../../shell/shell_controller.dart' show ShellController;
import '../../theme.dart';
import 'byte_inspector.dart';
import 'packet_ui.dart';
import 'who_heard.dart';
import '../../../radio/path_tools.dart' show pathHashSizeLabel;
import '../../chat/hop_names.dart' show hopNamesOf;

export 'who_heard.dart' show packetObserversShown;

/// Extra lines a screen adds about other sources of the same packet.
class PacketCrossSource {
  /// "Your radio heard this too": the radio's SNR / RSSI and when (null = it did not hear it, or no radio).
  final ({double? snr, double? rssi, DateTime at})? radio;

  /// "Also heard by the network: N observers" (null = unknown or not on the server).
  final int? networkObservers;

  /// Opens the network's copy (shown with [networkObservers]).
  final VoidCallback? onOpenNetwork;
  const PacketCrossSource({this.radio, this.networkObservers, this.onOpenNetwork});
}

/// Candidates listed under a hop several nodes share.
const int packetHopCandidatesShown = 3;

/// A long section of the packet page behind a tappable header (at least 48 pt), closed until asked for.
/// Keys: `packet-fold-<id>` on the header tile.
class PacketFold extends StatelessWidget {
  final String id, title;
  final String? subtitle;
  final bool initiallyExpanded;
  final List<Widget> children;
  const PacketFold({super.key, required this.id, required this.title, this.subtitle, this.initiallyExpanded = false, required this.children});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: Gap.s),
      child: Theme(
        data: t.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: Key('packet-fold-$id'),
          initiallyExpanded: initiallyExpanded,
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          title: Semantics(header: true, child: Text(title, style: t.textTheme.titleMedium)),
          subtitle: subtitle == null ? null : Text(subtitle!, key: Key('packet-fold-$id-summary'), style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
          children: children,
        ),
      ),
    );
  }
}

/// What the packet page links out to (Round 2 N-U1, N-U3). Every one is optional: a null callback hides its link
/// (a pasted packet or one from the phone's own radio has no network copy to replay or look up).
class PacketLinks {
  /// "Replay on map" on one copy: Network > Live draws and plays that one reception.
  final void Function(PacketObservation copy)? onReplay;

  /// "Work out the likely route" under a copy with an unnamed or shared hop: Path inspector with its hops and observer.
  final void Function(PacketObservation copy)? onInspectRoute;

  /// "See who shares 5e" on a shared-ID hop: the Prefix Tool with that ID.
  final void Function(String prefix)? onSharedId;

  /// "Open in Trace viewer" under Trace hops (a TRACE packet).
  final VoidCallback? onTraceViewer;

  /// "Who passes this on" beside the region tag: Scope audit for that tag.
  final void Function(PacketScope scope)? onScopeAudit;

  /// Every copy of one observer (the copies past the 50 the detail inlines).
  final Future<List<PacketObservation>> Function(String observerId)? fetchObserver;
  const PacketLinks({this.onReplay, this.onInspectRoute, this.onSharedId, this.onTraceViewer, this.onScopeAudit, this.fetchObserver});
}

class PacketDetailBody extends StatelessWidget {
  final PacketDetail d;
  final Map<String, V1Source> sources;
  final PacketCrossSource cross;

  /// Bytes from another source when [d] has none (today's region read + the radio heard it).
  final PacketDetail? bytesFrom;
  final bool? nodeListTrusted;
  final String? nodeListReason;
  final VoidCallback? onLoadMoreObservations;
  final bool loadingMore;
  final VoidCallback? onRetry;

  final DateTime Function() clock;

  /// Draws this packet's path on the live map (Network > Map, AZ-3.3); null for a packet the network has no copy of
  /// (the phone's own radio, a pasted packet), which opens the map around its named hops instead.
  final VoidCallback? onShowOnMap;

  /// The region this packet was read from; with it the route map draws that region's loaded repeaters behind the path (when the
  /// app is viewing the same region). Null (a pasted or radio packet) = none.
  final String? regionSlug;

  /// The public places of the region's observers by id: the last leg of a path runs on to them. Empty until they are loaded.
  final Map<String, Place> observerPlaces;

  /// Start with Paths and Bytes open (the decode tool, and tests that read them).
  final bool expandSections;

  /// The tools and the Live replay this page links to.
  final PacketLinks links;
  const PacketDetailBody({
    this.links = const PacketLinks(),
    this.onShowOnMap,
    this.regionSlug,
    this.observerPlaces = const {},
    this.expandSections = false,
    super.key,
    required this.d,
    this.sources = const {},
    this.cross = const PacketCrossSource(),
    this.bytesFrom,
    this.nodeListTrusted,
    this.nodeListReason,
    this.onLoadMoreObservations,
    this.loadingMore = false,
    this.onRetry,
    this.clock = DateTime.now,
  });

  @override
  Widget build(BuildContext context) {
    final inspect = d.hasBytes ? d : (bytesFrom?.hasBytes == true ? bytesFrom : null);
    final fields = d.decoded.isNotEmpty ? d : (bytesFrom ?? d);
    return ListView(
      key: const Key('packet-detail-body'),
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.xl * 2),
      children: [
        if (d.offlineAsOf != null) RegionOfflineAsOf(asOf: d.offlineAsOf!, onRetry: onRetry),
        _header(context),
        if (cross.radio != null)
          PacketNote(
            'Your radio heard this too: ${snrText(cross.radio!.snr)}${cross.radio!.rssi == null ? '' : ', ${cross.radio!.rssi!.round()} dBm'}, at ${tf.timeOfDay(cross.radio!.at, seconds: true)}.',
            key: const Key('packet-radio-heard'),
            icon: Icons.settings_input_antenna,
          ),
        if (cross.networkObservers != null)
          Container(
            key: const Key('packet-network-heard'),
            child: PacketNote(
              'Also heard by the network: ${cross.networkObservers} observer${cross.networkObservers == 1 ? '' : 's'}.',
              icon: Icons.hub_outlined,
            ),
          ),
        if (cross.networkObservers != null && cross.onOpenNetwork != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(key: const Key('packet-open-network'), onPressed: cross.onOpenNetwork, child: const Text('See who else heard it')),
          ),
        if (d.anomaly != null) PacketNote(d.anomaly!, icon: Icons.warning_amber_rounded),
        for (final m in d.missing) PacketNote(m, key: ValueKey('packet-missing-$m')),
        if (d.message != null) _message(context, d.message!),
        if (_showsWhoHeard) _observations(context),
        if (d.paths.isNotEmpty || d.type == 9) _paths(context),
        _more(context, fields),
        PacketFold(
          id: 'bytes',
          title: 'Raw bytes',
          subtitle: inspect?.raw == null ? 'Not sent by this source' : '${inspect!.raw!.length ~/ 2} bytes, every field named',
          initiallyExpanded: expandSections,
          children: [
            if (inspect != null) ...[
              if (inspect != d) const PacketNote('These bytes are from your radio.', key: Key('packet-bytes-from-radio')),
              if (inspect.source == PacketSource.v1 && !inspect.rawVerified)
                const PacketNote('The server could not confirm these bytes against the packet hash.', icon: Icons.warning_amber_rounded),
              ByteInspector(key: ValueKey('inspector-${inspect.hash}'), raw: inspect.raw!, ranges: inspect.bytes),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('packet-copy-hex-inline'),
                  icon: const Icon(Icons.copy, size: 18),
                  label: const Text('Copy the packet as hex'),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: inspect.raw!));
                    showAppToast(context, 'Packet hex copied');
                  },
                ),
              ),
            ] else
              const PacketNote('No bytes to show for this packet from this source.', key: Key('packet-no-bytes')),
          ],
        ),
      ],
    );
  }

  bool get _showsWhoHeard => d.observations.isNotEmpty || d.observationsExpired || d.observationCount > 0;

  Widget _header(BuildContext context) {
    final t = Theme.of(context);
    final now = clock().toUtc();
    // What people look for first stays in view; the rest is one tap away ([_more]). The title names a group's channel and the
    // "Who heard it" heading counts the observers, so neither is said again here.
    final facts = <(String, String)>[
      if (d.firstSeen != null) ('Heard', '${tf.relativeTime(d.firstSeen, now: now)} · ${tf.shortDateTime(d.firstSeen, seconds: true)}'),
      ('Hops', d.type == 9 ? '${(d.decodedFields['hopsCompleted'] ?? d.hops)} completed' : (d.paths.any((p) => p.direction == 'remaining') ? '${d.hops} still ahead' : d.hops == 0 ? '0, heard straight from its sender' : '${d.hops}')),
      if (!_showsWhoHeard && (d.source == PacketSource.v1 || d.source == PacketSource.legacy)) ('Heard by', '${d.observerCount} observer${d.observerCount == 1 ? '' : 's'}'),
      if (d.localSnr != null) ('Signal here', snrText(d.localSnr)),
      if (d.channel != null && !_titleNamesChannel) ('Channel', d.channel!.label),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(_title(), key: const Key('packet-detail-title'), style: t.textTheme.titleLarge),
      const SizedBox(height: Gap.xs),
      // One row: the packet's ID, small, with a labelled Copy (44 pt).
      Row(children: [
        Text('ID ', style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
        Expanded(
            child: SelectableText(d.hash,
                key: const Key('packet-detail-hash'), maxLines: 1, style: t.textTheme.bodyMedium?.copyWith(fontFamily: 'Menlo', fontFamilyFallback: const ['Courier', 'monospace']))),
        TextButton.icon(
          key: const Key('packet-copy-hash'),
          style: TextButton.styleFrom(minimumSize: const Size(44, 44), padding: const EdgeInsets.symmetric(horizontal: Gap.s)),
          icon: const Icon(Icons.copy, size: 18),
          label: const Text('Copy', semanticsLabel: 'Copy the packet ID'),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: d.hash));
            showAppToast(context, 'Packet ID copied');
          },
        ),
      ]),
      for (final f in facts) _fact(context, f),
    ]);
  }

  Widget _fact(BuildContext context, (String, String) f) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 120, child: Text(f.$1, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant))),
        Expanded(child: Text(f.$2, style: t.textTheme.bodyMedium)),
      ]),
    );
  }

  /// "More about this packet": size, route kind, hop code size, scope, the decoded fields and the sources, one fold.
  Widget _more(BuildContext context, PacketDetail fields) {
    final used = [for (final s in d.src) ?sources[s]];
    final srcNames = [for (final s in d.src) sources[s]?.name ?? s];
    final sourceText = switch (d.source) {
      PacketSource.myRadio => 'Your radio',
      PacketSource.pasted => 'Pasted, decoded on this phone',
      PacketSource.serverDecode => 'Pasted, decoded by the MeshSonar server',
      _ => srcNames.isEmpty ? 'MeshSonar' : srcNames.join(', '),
    };
    final more = <(String, String)>[
      ('Kind', packetTypeLabel(d.typeName)),
      ('Sent as', packetRouteLabel(d.route)),
      if (d.size != null) ('Size', '${d.size} bytes'),
      if (d.hashSize != null && d.hashSize! > 0) ('Path hash size', '${d.hashSize} byte${d.hashSize == 1 ? '' : 's'}'),
      // Named with their credit at the end when they are known.
      if (used.length < d.src.length || used.isEmpty) ('Source', sourceText),
      if (d.scope != null) ('Region tag', d.scope!.label),
      // The one-byte channel ID tells two private channels apart and nothing else: it lives here, not in the title.
      if (_channelId != null) ('Channel ID', _channelId!),
      if (_groupMac != null) ('MAC', _groupMac!),
    ];
    return PacketFold(
      id: 'facts',
      title: 'More about this packet',
      subtitle: [packetTypeLabel(d.typeName), packetRouteLabel(d.route), if (d.size != null) '${d.size} bytes'].join(' · '),
      initiallyExpanded: expandSections,
      children: [
        for (final f in more) KeyedSubtree(key: ValueKey('packet-more-${f.$1}'), child: _fact(context, f)),
        if (d.scope != null && links.onScopeAudit != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('packet-scope-audit'),
              style: TextButton.styleFrom(minimumSize: const Size(44, 44), padding: const EdgeInsets.symmetric(horizontal: Gap.s)),
              icon: const Icon(Icons.hub_outlined, size: 18),
              label: const Text('Who passes this on'),
              onPressed: () => links.onScopeAudit!(d.scope!),
            ),
          ),
        if (fields.decoded.isNotEmpty) ...[
          const PacketSectionTitle('Decoded'),
          ..._decodedRows(context, fields),
        ],
        if (used.isNotEmpty) _attribution(context, used),
      ],
    );
  }

  /// The one-byte ID of the packet's channel: the private channel's own, else the decoded field.
  String? get _channelId {
    final own = d.channel?.privateId;
    if (own != null) return own;
    final f = (d.decoded.isNotEmpty ? d : (bytesFrom ?? d)).decodedFields;
    final v = (d.decodedKind ?? bytesFrom?.decodedKind) == 'group' ? f['channelHash'] : null;
    return v is String && v.isNotEmpty ? v : null;
  }

  String? get _groupMac {
    final src = d.decoded.isNotEmpty ? d : (bytesFrom ?? d);
    final v = src.decodedKind == 'group' ? src.decodedFields['mac'] : null;
    return v is String && v.isNotEmpty ? v : null;
  }

  /// The title says "on Public" / "on a private channel" (a group packet with no named sender).
  bool get _titleNamesChannel => d.origin?.name == null && d.channel != null && (d.typeName == 'GRP_TXT' || d.typeName == 'GRP_DATA');

  String _title() {
    final t = packetTypeLabel(d.typeName);
    if (d.origin?.name != null) return '$t: ${d.origin!.name}';
    final group = d.typeName == 'GRP_TXT' || d.typeName == 'GRP_DATA';
    if (d.channel != null && group && d.channel!.isPrivate) return '$t on a private channel';
    if (d.channel != null && group) return '$t on ${d.channel!.label}';
    return t;
  }

  Widget _message(BuildContext context, PacketMessage m) {
    final t = Theme.of(context);
    return Container(
      key: const Key('packet-message'),
      margin: const EdgeInsets.only(top: Gap.m),
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(color: t.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(Corners.card)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (!_titleNamesChannel) Text(m.channel.label, style: t.textTheme.labelLarge?.copyWith(color: t.colorScheme.primary)),
        if (m.sender != null) Text('Says it is ${m.sender}', style: t.textTheme.labelMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
        const SizedBox(height: Gap.xs),
        Text(m.hidden || m.text == null ? 'This message is hidden.' : m.text!, style: t.textTheme.bodyLarge),
        const SizedBox(height: Gap.xs),
        Text('Anyone can write any name: the sender is not verified.', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
      ]),
    );
  }

  List<Widget> _decodedRows(BuildContext context, PacketDetail src) {
    final f = src.decodedFields;
    String? s(String k) => f[k] is String && (f[k] as String).isNotEmpty ? f[k] as String : null;
    String names(Object? v) => [if (v is List) for (final n in v) if (n is Map) (n['name'] ?? n['key'] ?? '').toString()].where((e) => e.isNotEmpty).join(', ');
    final rows = <(String, String)>[];
    switch (src.decodedKind) {
      case 'advert':
        final sig = f['signature'] is Map ? f['signature'] as Map : const {};
        final pos = f['position'] is Map ? f['position'] as Map : null;
        rows.addAll([
          if (s('name') != null) ('Name', s('name')!),
          ('Role', s('role') ?? 'unknown'),
          if (s('publicKey') != null) ('Public key', s('publicKey')!),
          ('Position', pos == null ? 'not in the advert' : '${pos['lat']}, ${pos['lon']}'),
          if (s('timestamp') != null) ('Advert time', tf.shortDateTime(DateTime.tryParse(s('timestamp')!), seconds: true, ifNull: 'unknown')),
          ('Signature', sig['checked'] == true ? (sig['valid'] == true ? 'Valid' : 'Not valid') : 'Not checked on the phone'),
          if (f['clockSkewS'] is num) ('Clock', '${(f['clockSkewS'] as num).round()} s ${(f['clockSkewS'] as num) >= 0 ? 'ahead' : 'behind'}'),
          if (f['battery'] is num) ('Battery', '${f['battery']} mV'),
          if (f['temperatureC'] is num) ('Temperature', AppScope.unitsOf(context).temperature((f['temperatureC'] as num).toDouble())),
        ]);
      case 'group':
        final pt = f['plaintext'] is Map ? f['plaintext'] as Map : null;
        rows.addAll([
          ('Status', byteValueText(s('decodeStatus'))),
          if (s('keySource') != null) ('Key', switch (s('keySource')) { 'builtin_public' => 'The Public channel key', 'hashtag_list' => 'Hashtag channel key (from its name)', _ => s('keySource')! }),
          // The channel ID and MAC are under "More about this packet" (Round 2 N-U5).
          if (pt != null && pt['timestamp'] is String)
            ('Sent (sender clock)', tf.shortDateTime(DateTime.tryParse(pt['timestamp'] as String), seconds: true, ifNull: 'unknown')),
          if (pt != null && pt['data'] is String) ('Data', pt['data'] as String),
          if (s('note') != null) ('Note', s('note')!),
        ]);
      case 'direct':
        rows.addAll([
          ('To (Short ID)', '${s('destHash') ?? '?'}${names(f['destCandidates']).isEmpty ? '' : ' (could be ${names(f['destCandidates'])})'}'),
          ('From (Short ID)', '${s('srcHash') ?? '?'}${names(f['srcCandidates']).isEmpty ? '' : ' (could be ${names(f['srcCandidates'])})'}'),
          if (s('mac') != null) ('MAC', s('mac')!),
          ('Content', 'Encrypted end to end'),
          if (s('note') != null) ('Note', s('note')!),
        ]);
      case 'anonReq':
        final sender = f['sender'] is Map ? (f['sender'] as Map)['name'] : null;
        rows.addAll([
          ('To (Short ID)', s('destHash') ?? '?'),
          ('Sender key', s('senderKey') ?? '?'),
          if (sender is String) ('Sender', sender),
          ('Content', 'Encrypted end to end'),
        ]);
      case 'ack':
        rows.add(('Checksum', s('crc') ?? 'cut short'));
      case 'trace':
        final snr = [if (f['snr'] is List) for (final v in f['snr'] as List) if (v is num) v.toDouble()];
        rows.addAll([
          ('Tag', s('tag') ?? '?'),
          ('Auth code', '${f['authCode'] ?? '?'}'),
          ('Trace hash size', f['hashSize'] is int ? pathHashSizeLabel(f['hashSize'] as int) : '?'),
          ('Repeaters asked', hopNamesOf(context, [if (f['targets'] is List) ...(f['targets'] as List).map((e) => '$e')]).join(' › ')),
          ('Hops completed', '${f['hopsCompleted'] ?? snr.length}'),
          if (snr.isNotEmpty) ('SNR per hop', snr.map(snrText).join(', ')),
        ]);
      case 'control':
        rows.addAll([for (final e in f.entries) if (e.value != null) (e.key, byteValueText(e.value))]);
      case 'multipart':
        rows.addAll([('Remaining', '${f['remaining'] ?? '?'}'), ('Inner type', '${f['innerType'] ?? '?'}')]);
      default:
        rows.addAll([for (final e in f.entries) if (e.value != null) (e.key, byteValueText(e.value))]);
    }
    return [for (final r in rows) KeyedSubtree(key: ValueKey('decoded-${r.$1}'), child: _fact(context, r))];
  }

  Widget _paths(BuildContext context) {
    final t = Theme.of(context);
    final positions = <LatLng>[
      for (final p in d.paths)
        for (final h in p.hops)
          if (h.position != null) LatLng(h.position!.lat, h.position!.lon)
    ];
    final longest = d.paths.fold<int>(0, (m, p) => p.hops.length > m ? p.hops.length : m);
    final named = d.paths.fold<int>(0, (m, p) => m + p.hops.where((h) => h.confidence == HopConfidence.unique || h.confidence == HopConfidence.likely).length);
    final total = d.paths.fold<int>(0, (m, p) => m + p.hops.length);
    final drawn = d.paths.isNotEmpty && activePathStyle() != null;
    final nodes = <String, Place>{for (final n in stillRepeatersOf(context, regionSlug: regionSlug) ?? const []) n.key: (lat: n.lat, lon: n.lon)};
    // No repeater on any path: what is left to show is the line from a known sender to who heard it, if there is one.
    final none = total == 0, map = !none || packetItemsOf(d, observerPlaces, nodes).any((p) => p.legs().isNotEmpty);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (d.paths.isNotEmpty && !(none && d.type == 9))
        PacketPathsView(
          key: ValueKey('packet-paths-${d.hash}'),
          d: d,
          places: observerPlaces,
          nodes: nodes,
        ),
      if (none && (d.type == 9 || d.paths.isEmpty)) const SizedBox(height: Gap.s), // off the line under the last observer
      if (none && d.type == 9)
        const PacketNote('Heard before a repeater passed it on.', key: Key('packet-no-hops'))
      else if (none && d.paths.isEmpty)
        PacketNote('${noHopsText(ahead: false)}.', key: const Key('packet-no-hops')),
      if (!none) PacketFold(
        id: 'paths',
        title: d.type == 9 ? 'Trace hops' : 'Every hop',
        subtitle: d.paths.isEmpty
            ? 'No hops'
            : '${d.paths.length > 1 ? 'Up to $longest' : '$longest'} ${longest == 1 ? 'hop' : 'hops'} · $named of $total named',
        initiallyExpanded: expandSections,
        children: [
          if (nodeListTrusted == false)
            PacketNote(plainServerText(nodeListReason) ?? 'The node list is not complete here, so no hop is named with more than "likely".', icon: Icons.rule),
          for (final p in d.paths) _path(context, p),
        ],
      ),
      if (d.type == 9 && links.onTraceViewer != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('packet-open-trace-viewer'),
            style: TextButton.styleFrom(minimumSize: const Size(44, 44), padding: const EdgeInsets.symmetric(horizontal: Gap.s)),
            icon: const Icon(Icons.timeline, size: 18),
            label: const Text('Open in Trace viewer'),
            onPressed: links.onTraceViewer,
          ),
        ),
      const SizedBox(height: Gap.s),
      if (!map) const SizedBox.shrink()
      else if (onShowOnMap != null)
        OutlinedButton.icon(
          key: const Key('packet-show-on-map'),
          icon: const Icon(Icons.route),
          label: Text(d.paths.length > 1 ? 'Show the paths on the live map' : 'Show the path on the live map'),
          onPressed: onShowOnMap,
        )
      else if (positions.isNotEmpty)
        OutlinedButton.icon(
          key: const Key('packet-show-on-map'),
          icon: const Icon(Icons.map_outlined),
          label: const Text('Show this area on the map'),
          onPressed: () {
            final c = LatLng(positions.map((e) => e.latitude).reduce((a, b) => a + b) / positions.length,
                positions.map((e) => e.longitude).reduce((a, b) => a + b) / positions.length);
            MainMapFocus.request(c, 11, showLayers: const {kRosterLayerId});
            final shell = ShellController.of(context);
            Navigator.of(context).popUntil((r) => r.isFirst);
            shell?.openDrive();
          },
        ),
      // The small map above carries its own key.
      if (map && (onShowOnMap == null || !drawn)) Text(
        onShowOnMap != null ? 'Solid: known for sure. Dashed: likely.' : 'The network has no copy of this packet, so its path cannot be drawn.',
        key: const Key('packet-map-note'),
        style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
      ),
    ]);
  }

  Widget _path(BuildContext context, PacketPath p) {
    final t = Theme.of(context);
    final heardBy = [for (final o in d.observations) if (o.pathId == p.id) o.observer.name];
    return Container(
      key: ValueKey('packet-path-${p.id}'),
      margin: const EdgeInsets.only(bottom: Gap.s),
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(border: Border.all(color: t.colorScheme.outlineVariant), borderRadius: BorderRadius.circular(Corners.chip)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (d.paths.length > 1) Text('Path ${d.paths.indexOf(p) + 1}', style: t.textTheme.titleSmall),
        Text(
          p.hops.isEmpty ? noHopsText(ahead: p.direction == 'remaining') : p.direction == 'remaining' ? 'Path still ahead' : 'Hops traveled, first repeater first',
          style: t.textTheme.labelMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
        ),
        if (heardBy.isNotEmpty) Text('Heard this way by ${heardBy.toSet().join(', ')}', style: t.textTheme.labelMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
        for (final h in p.hops) _hop(context, p, h),
      ]),
    );
  }

  Widget _hop(BuildContext context, PacketPath p, PacketHop h) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    String score(double? s) => s == null ? '' : ' (${(s.clamp(0.0, 1.0) * 100).round()}% likely)';
    final line = switch (h.confidence) {
      HopConfidence.unique => 'The only repeater that fits',
      HopConfidence.likely => 'The best match${score(h.score)}',
      HopConfidence.ambiguous => '${h.candidatesTotal > 0 ? h.candidatesTotal : 'Several'} repeaters fit; none is clearly the one',
      HopConfidence.unknown =>
        h.evidence.contains('not_resolved_on_phone') ? 'Not matched on the phone' : (h.evidence.contains('outside_region') ? 'Outside this region' : 'No known repeater fits (Short ID ${h.prefix.toUpperCase()})'),
      HopConfidence.other => 'Not known to this app version',
    };
    final shown = h.confidence == HopConfidence.ambiguous ? h.candidates : const <HopCandidate>[];
    return Semantics(
      container: true,
      label: 'Hop ${h.index + 1}, ${h.words}, ${HopConfidenceBadge.label(h.confidence)}: $line${h.snrDb == null ? '' : ', SNR ${snrText(h.snrDb)}'}',
      child: ExcludeSemantics(
        child: Padding(
          key: ValueKey('packet-hop-${p.id}-${h.index}'),
          padding: const EdgeInsets.only(top: Gap.s),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: Gap.s, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text('${h.index + 1}', style: t.textTheme.labelLarge),
              Text(h.words, style: t.textTheme.bodyMedium),
              HopConfidenceBadge(h.confidence),
              if (h.snrDb != null) Text(snrText(h.snrDb), style: t.textTheme.labelMedium?.copyWith(color: snrColor(context, h.snrDb!))),
            ]),
            Text(line, style: t.textTheme.bodyMedium),
            for (final c in shown.take(packetHopCandidatesShown))
              Padding(
                padding: const EdgeInsets.only(left: Gap.m, top: 2),
                child: Text(
                  '${c.node.label}${c.score == null ? '' : ', ${(c.score!.clamp(0.0, 1.0) * 100).round()}% likely'}${c.distanceKm == null ? '' : ', ${AppScope.unitsOf(context).distance(c.distanceKm! * 1000)} away'}',
                  style: muted,
                ),
              ),
            if (h.confidence == HopConfidence.ambiguous && h.candidatesTotal > shown.take(packetHopCandidatesShown).length)
              Padding(padding: const EdgeInsets.only(left: Gap.m), child: Text('and ${h.candidatesTotal - shown.take(packetHopCandidatesShown).length} more', style: muted)),
          ]),
        ),
      ),
    );
  }

  Widget _observations(BuildContext context) => WhoHeard(
        key: ValueKey('who-heard-${d.hash}'),
        hash: d.hash,
        observations: d.observations,
        paths: d.paths,
        origin: d.origin,
        observationCount: d.observationCount,
        observerCount: d.observerCount,
        expired: d.observationsExpired,
        moreOnServer: d.observationsNext != null,
        onLoadMore: onLoadMoreObservations,
        loadingMore: loadingMore,
        fetchObserver: links.fetchObserver,
        onReplay: links.onReplay,
        onInspectRoute: links.onInspectRoute,
        onSharedId: links.onSharedId,
      );

  Widget _attribution(BuildContext context, List<V1Source> used) {
    final t = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const PacketSectionTitle('Sources'),
      for (final s in used) Text('${s.name}: ${s.attribution.isEmpty ? s.url : s.attribution}', style: t.textTheme.bodySmall),
    ]);
  }
}

/// "Paths this packet took": each in its own color on one map, or one alone, and the same paths as a list with who heard them
/// (map/still/paths_view.dart). Without the definition's `symbols.path` there is the list alone.
class PacketPathsView extends StatefulWidget {
  final PacketDetail d;
  final Map<String, Place> places, nodes;
  const PacketPathsView({super.key, required this.d, this.places = const {}, this.nodes = const {}});

  @override
  State<PacketPathsView> createState() => _PacketPathsViewState();
}

class _PacketPathsViewState extends State<PacketPathsView> {
  late final PathsController _paths = PathsController(_items());

  List<PathItem> _items() => packetItemsOf(widget.d, widget.places, widget.nodes);

  @override
  void didUpdateWidget(PacketPathsView old) {
    super.didUpdateWidget(old);
    if (identical(old.d, widget.d) && identical(old.places, widget.places) && old.nodes.length == widget.nodes.length) return;
    // After this frame: the parts that listen are being built now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _paths.items = _items();
    });
  }

  @override
  void dispose() {
    _paths.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final many = _paths.items.length > 1, title = widget.d.type == 9 ? 'Path of this trace' : (many ? 'Paths this packet took' : 'Path this packet took');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PacketSectionTitle(many ? '$title (${_paths.items.length})' : title),
      if (activePathStyle() != null)
        ListenableBuilder(
          listenable: _paths,
          builder: (context, _) => _paths.anyOnMap
              ? PathsMapSection(paths: _paths, title: title, id: 'packet-path-map')
              : _paths.items.every((p) => p.hops.isEmpty)
              ? const SizedBox.shrink()
              : const PacketNote('No repeater on it has a known position, so there is nothing to draw.', key: Key('packet-paths-none')),
        ),
      PathFactsList(paths: _paths),
      PathFilters(paths: _paths),
      const SizedBox(height: Gap.xs),
      ListenableBuilder(
        listenable: _paths,
        builder: (context, _) => NodeMoreList(id: 'packet-paths', children: [
          for (final (i, p) in _paths.shown.indexed)
            PathRow(
              key: Key('path-row-$i'),
              paths: _paths,
              p: p,
              detail: [
                if (p.hops.isNotEmpty) p.ahead ? '${hopsText(p.hops.length)} still ahead' : hopsText(p.hops.length),
                if (_paths.anyOnMap && !_paths.onMap(p.n)) 'no line to draw',
                if (p.heardBy.isNotEmpty) heardWords(p),
              ].join(' · '),
            ),
        ]),
      ),
    ]);
  }
}

/// The paths of [d] as the shared model's items.
List<PathItem> packetItemsOf(PacketDetail d, Map<String, Place> places, Map<String, Place> nodes) {
  // Where the sender said it is, in the advert itself.
  final a = d.decoded['advert'], at = a is Map ? a['position'] : null;
  final Place? said = at is Map && at['lat'] is num && at['lon'] is num ? (lat: (at['lat'] as num).toDouble(), lon: (at['lon'] as num).toDouble()) : null;
  return packetPathItems(
    d.paths,
    [for (final o in d.observations) (id: o.id, observer: o.observer, pathId: o.pathId, snr: o.snr)],
    origin: d.origin,
    observerPlace: (id) => observerPlaceOf(places, id),
    nodePlace: (key) => (key == d.origin?.key.toLowerCase() ? said : null) ?? nodes[key],
  );
}

/// Observer ids come as a key or as `source:key`.
Place? observerPlaceOf(Map<String, Place> places, String id) => places[id] ?? places[id.split(':').last.toLowerCase()];
