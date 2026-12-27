// Opens the one node, packet or observer a link names (docs/LINKS.md), over the page the person is on, so Back returns there.
import 'package:flutter/material.dart';

import '../../core/network_request.dart';
import '../../core/v1/search_api.dart';
import '../app.dart' show AppScope;
import '../my_repeaters/my_repeaters_common.dart' show hubUrlOf;
import 'nodes/node_routes.dart';
import 'packets/packet_detail_screen.dart' show NetworkPacketScreen;

/// The id [r] is about when it names one thing with a page of its own; null for a list, a map, a channel or a tool.
String? targetIdOf(NetworkRequest r) => switch (r.section) {
      NetworkSection.nodes => r.nodeKey,
      NetworkSection.observers => r.observerId,
      NetworkSection.packets => r.toWebUri().path == '/packets' ? null : r.packetHash,
      _ => null,
    };

/// Opens the page of what [r] names. A link with no region is looked up in every region, so the thing opens wherever it lives.
/// Returns false when [r] names no single thing.
Future<bool> openLinkTarget(BuildContext context, NetworkRequest r) async {
  final id = targetIdOf(r);
  if (id == null) return false;
  final s = AppScope.read(context);
  final slug = r.region ?? await _regionOf(hubUrlOf(context), id) ?? s.viewingRegion?.slug;
  if (!context.mounted) return true;
  final known = s.regionIndex.where((e) => e.slug == slug).firstOrNull;
  final base = known?.url ?? (slug == null ? hubUrlOf(context) : 'https://$slug.$networkApexHost');
  final name = slug ?? '';
  if (r.section == NetworkSection.nodes) {
    openNetworkNode(context, baseUrl: base, regionSlug: name, nodeKey: id);
  } else if (r.section == NetworkSection.observers) {
    openNetworkObserver(context, baseUrl: base, regionSlug: name, observerId: id);
  } else {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NetworkPacketScreen(baseUrl: base, regionSlug: name, hash: id)));
  }
  return true;
}

Future<String?> _regionOf(String hub, String id) async {
  final api = searchApiFactory(hub);
  try {
    final read = await api.search(id, perKind: 3).timeout(const Duration(seconds: 4));
    for (final h in read.hits) {
      final q = h.request;
      if (h.region != null && q != null && targetIdOf(q) == id) return h.region;
    }
  } catch (_) {
    // No answer: the viewed region is tried.
  } finally {
    api.close();
  }
  return null;
}
