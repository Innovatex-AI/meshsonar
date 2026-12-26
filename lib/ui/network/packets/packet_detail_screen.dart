// Packet detail (AZ-3.2), opened from the Packets list, from My radio, from "Packet decoder" and from a
// `…/packets/<hash>` link. Website twin: `/packets/:hash` (analyzer-api-contract.md route table).
//
// States: loading; ready from `/v1` (every field, bytes, inspector); ready from today's region read while `/v1` is not
// live (who heard it and the paths, no bytes: the screen says so, and uses the radio's bytes when the connected radio
// heard the same hash); offline with the stored copy ("Offline - as of"); offline with nothing stored; not found.
// A My radio packet opens with its local decode at once and asks the network in the background for
// "Also heard by the network: N observers".
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/network_request.dart';
import '../../../core/v1/local_decoder.dart';
import '../../../core/v1/my_radio_packets.dart';
import '../../../core/v1/nodes_api.dart' show nodesApiFactory;
import '../../../core/v1/packet_paths.dart' show Place;
import '../../../core/v1/packets_api.dart';
import '../../../radio/tools/rx_log.dart';
import '../../design/app_surfaces.dart' show PageColumn, showAppToast;
import '../../design/state_views.dart';
import '../../design/app_symbols.dart';
import '../../region/region_common.dart' show RegionOfflineEmpty;
import '../../shell/shell_controller.dart' show ShellController;
import 'packet_context.dart';
import '../analytics/site_page_view.dart';
import '../tools/path_inspector_screen.dart';
import '../tools/prefix_tool_screen.dart';
import '../tools/tools_section.dart' show sitePathOfTool;
import '../keep_loaded.dart' show refreshFailedText;
import '../tools/trace_viewer_screen.dart';
import 'packet_detail_body.dart';

/// Test seam for the share sheet.
Future<void> Function(String text)? packetShareOverride;

Future<void> openNetworkPacket(BuildContext context, {required String baseUrl, String? regionSlug, required String hash, PacketDetail? local}) =>
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => NetworkPacketScreen(baseUrl: baseUrl, regionSlug: regionSlug, hash: hash, local: local)));

class NetworkPacketScreen extends StatefulWidget {
  final String baseUrl;
  final String? regionSlug;
  final String hash;

  /// A packet decoded on the phone (My radio, pasted): shown at once; the network is asked about it in the background.
  final PacketDetail? local;

  /// Test seams.
  final PacketsApi? api;
  final RxLog? radioLog;
  final DateTime Function()? clock;

  /// Start with the Paths and Bytes sections open (they are closed on a phone until tapped).
  final bool expandSections;
  const NetworkPacketScreen(
      {super.key, required this.baseUrl, this.regionSlug, required this.hash, this.local, this.api, this.radioLog, this.clock, this.expandSections = false});

  @override
  State<NetworkPacketScreen> createState() => _NetworkPacketScreenState();
}

class _NetworkPacketScreenState extends State<NetworkPacketScreen> {
  late final PacketsApi _api = widget.api ?? packetsApiFactory(widget.baseUrl);
  PacketDetailRead? _read;
  V1Error? _error;
  bool _loading = true;
  bool _loadingMore = false;
  List<LocalChannelKey> _keys = const [];
  List<MyRadioPacket> _radio = const [];
  Map<String, Place> _places = const {};

  bool get _localFirst => widget.local != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    if (!mounted) return;
    _keys = await packetHashtagKeys(context);
    if (!mounted) return;
    final log = widget.radioLog ?? packetRadioTools(context)?.rxLog;
    setState(() => _radio = radioHeard(log, widget.hash, hashtagKeys: _keys));
    await _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await _api.detail(widget.hash);
      if (!mounted) return;
      setState(() {
        _read = r;
        _loading = false;
      });
      if (!_localFirst && _places.isEmpty && r.detail.paths.isNotEmpty) unawaited(_loadPlaces());
    } on V1Error catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
      // A failed refresh leaves the packet that is there and says so.
      if (_read != null) showAppToast(context, refreshFailedText(e));
    }
  }

  /// Where the observers are, for the last leg of each path. Without them the paths end at their last repeater.
  Future<void> _loadPlaces() async {
    final api = nodesApiFactory(widget.baseUrl);
    try {
      final rows = (await api.observers()).rows;
      if (!mounted) return;
      setState(() => _places = {
            for (final o in rows)
              if (o.position != null) o.id.split(':').last.toLowerCase(): (lat: o.position!.lat, lon: o.position!.lon),
          });
    } catch (_) {
      // The list still says who heard each path.
    } finally {
      api.close();
    }
  }

  Future<void> _more() async {
    final r = _read;
    if (r == null || r.detail.observationsNext == null) return;
    setState(() => _loadingMore = true);
    try {
      final page = await _api.observations(widget.hash, cursor: r.detail.observationsNext);
      if (!mounted) return;
      final seen = {for (final o in r.detail.observations) o.id};
      setState(() {
        _read = PacketDetailRead(
          r.detail.copyWith(observations: [...r.detail.observations, ...page.rows.where((o) => !seen.contains(o.id))], observationsNext: page.next, clearNext: page.next == null),
          sources: r.sources,
          nodeListTrusted: r.nodeListTrusted,
          nodeListReason: r.nodeListReason,
        );
      });
    } catch (_) {
      if (mounted) showAppToast(context, 'More observers did not load. Try again in a moment.');
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  /// Every time one observer heard this packet (the detail inlines the first 50 receptions of all observers only).
  Future<List<PacketObservation>> _copiesOf(String observerId) async => (await _api.observations(widget.hash, observer: observerId)).rows;

  void _push(Widget page, String name) => Navigator.of(context).push(MaterialPageRoute<void>(settings: RouteSettings(name: name), builder: (_) => page));

  /// The page's links to the tools that answer its questions (Round 2 N-U3) and to the Live replay (N-U1).
  PacketLinks _links(PacketDetail d) => PacketLinks(
        fetchObserver: _copiesOf,
        onReplay: (o) => replayCopyOnLiveMap(context, hash: d.hash, observationId: o.id, regionSlug: widget.regionSlug, at: o.at ?? d.firstSeen),
        onInspectRoute: (o) => _push(
            PathInspectorScreen(baseUrl: widget.baseUrl, regionSlug: widget.regionSlug, initialHops: o.path.join(' '), initialObserver: o.observer.id), '/tools/path'),
        onSharedId: (prefix) => _push(PrefixToolScreen(baseUrl: widget.baseUrl, regionSlug: widget.regionSlug, initialPrefix: prefix), '/tools/prefix'),
        onTraceViewer: d.type == 9 ? () => _push(TraceViewerScreen(baseUrl: widget.baseUrl, regionSlug: widget.regionSlug, initialHash: d.hash), '/tools/trace') : null,
        onScopeAudit: (scope) => _push(SitePageView(baseUrl: widget.baseUrl, path: sitePathOfTool('scope-audit', scopeAuditArg(scope)), title: 'Region check'), '/tools/scope-audit'),
      );

  NetworkRequest get _request => NetworkRequest.packet(widget.hash, region: widget.regionSlug);

  Future<void> _share() async {
    final link = _request.toWebUri().toString();
    if (packetShareOverride != null) return packetShareOverride!(link);
    await SharePlus.instance.share(ShareParams(text: link, subject: 'MeshSonar packet ${widget.hash}'));
  }

  String? get _raw => widget.local?.raw ?? (_read?.detail.raw) ?? (_radio.isEmpty ? null : _radio.first.detail?.raw);

  @override
  Widget build(BuildContext context) {
    final raw = _raw;
    return Scaffold(
      key: const Key('network-packet-screen'),
      appBar: AppBar(
        title: Text(widget.local?.source == PacketSource.myRadio ? 'Packet (your radio)' : 'Packet'),
        actions: [
          if (raw != null)
            IconButton(
              key: const Key('packet-copy-hex'),
              tooltip: 'Copy the packet as hex',
              icon: const Icon(Icons.copy_all_outlined),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: raw));
                showAppToast(context, 'Packet hex copied');
              },
            ),
          IconButton(key: const Key('packet-share'), tooltip: 'Share a link to this packet', icon: const Icon(Icons.ios_share), onPressed: _share),
        ],
      ),
      body: PageColumn(child: _body(context)),
    );
  }

  Widget _body(BuildContext context) {
    final clock = widget.clock ?? DateTime.now;
    final heardByRadio = _radio.isEmpty
        ? null
        : (snr: _radio.first.entry.snrDb, rssi: _radio.first.entry.rssiDbm, at: _radio.first.entry.at);
    if (_localFirst) {
      final net = _read;
      return PacketDetailBody(
        expandSections: widget.expandSections,
        d: widget.local!,
        clock: clock,
        cross: PacketCrossSource(
          networkObservers: net?.detail.observerCount,
          onOpenNetwork: net == null
              ? null
              : () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => NetworkPacketScreen(baseUrl: widget.baseUrl, regionSlug: widget.regionSlug, hash: widget.hash, api: widget.api, radioLog: widget.radioLog, clock: widget.clock))),
        ),
      );
    }
    if (_loading && _read == null) return const AppLoadingView(key: Key('packet-loading'), label: 'Loading the packet');
    final e = _error;
    if (_read == null && e != null) {
      // The radio heard it: show the radio's copy rather than an empty error.
      final mine = _radio.isEmpty ? null : _radio.first.detail;
      if (mine != null) {
        return PacketDetailBody(
        expandSections: widget.expandSections,
          d: mine.copyWith(missing: [
            e.notFound ? 'The network has no record of this packet; this is what your radio heard.' : 'The network copy did not load; this is what your radio heard.',
            ...mine.missing,
          ]),
          clock: clock,
          onRetry: _load,
        );
      }
      if (e.offline) return ListView(children: [RegionOfflineEmpty(what: 'this packet', onRetry: _load)]);
      if (e.notFound) {
        return AppEmptyView(
            key: const Key('packet-not-found'),
            symbol: AppSymbols.globe,
            title: 'Packet not found',
            message: 'Nobody reporting to this server heard this packet, or it is older than 90 days.',
            actionLabel: 'Go back',
            onAction: () => Navigator.of(context).maybePop());
      }
      return AppErrorView(key: const Key('packet-error'), title: 'The packet did not load', message: e.message, onRetry: _load);
    }
    final r = _read!;
    return RefreshIndicator(
      onRefresh: _load,
      child: PacketDetailBody(
        expandSections: widget.expandSections,
        d: r.detail,
        sources: r.sources,
        nodeListTrusted: r.nodeListTrusted,
        nodeListReason: r.nodeListReason,
        bytesFrom: r.detail.hasBytes || _radio.isEmpty ? null : _radio.first.detail,
        cross: PacketCrossSource(radio: heardByRadio),
        links: _links(r.detail),
        onLoadMoreObservations: _more,
        loadingMore: _loadingMore,
        onRetry: _load,
        clock: clock,
        regionSlug: widget.regionSlug,
        observerPlaces: _places,
        onShowOnMap: () => showPacketOnLiveMap(context, hash: r.detail.hash, regionSlug: widget.regionSlug, at: r.detail.firstSeen),
      ),
    );
  }
}

/// Opens Network > Map drawing the path of packet [hash] (AZ-3.3), closing the pages above the tab.
void showPacketOnLiveMap(BuildContext context, {required String hash, String? regionSlug, DateTime? at}) {
  final shell = ShellController.of(context);
  if (shell == null) return;
  Navigator.of(context).popUntil((r) => r.isFirst);
  shell.openNetwork(NetworkRequest.mapPacket(hash, region: regionSlug, at: at));
}

/// Set by the Live map (W2-A's `openLiveReplay`) at start-up: opens Network > Live with only reception
/// [observationId] of [packetHash] drawn and played from the sender through each hop to its observer. While it is
/// null, [replayCopyOnLiveMap] opens Live through the ordinary request, which carries the same observation id.
void Function(BuildContext context, {required String packetHash, required String observationId})? liveReplayOpener;

/// "Replay on map" on one copy of a packet (Round 2 N-U1).
void replayCopyOnLiveMap(BuildContext context, {required String hash, required String observationId, String? regionSlug, DateTime? at}) {
  final open = liveReplayOpener;
  if (open != null) return open(context, packetHash: hash, observationId: observationId);
  final shell = ShellController.of(context);
  if (shell == null) return;
  Navigator.of(context).popUntil((r) => r.isFirst);
  shell.openNetwork(NetworkRequest.mapPacket(hash, region: regionSlug, at: at, observation: observationId));
}

final RegExp _scopeTag = RegExp(r'^#[a-z0-9-]{1,32}$');

/// The Scope audit page's `scope=` for a region tag, as the site reads it (`#cmh`); null when the tag has no name the
/// site would accept (the page then opens on every tag).
String? scopeAuditArg(PacketScope scope) {
  final n = (scope.name ?? '').trim().toLowerCase();
  return _scopeTag.hasMatch(n) ? 'scope=${Uri.encodeQueryComponent(n)}' : null;
}
