// How other screens open a node or observer page of the Network tab (AZ-3.4).
import 'package:flutter/material.dart';

import '../../../core/v1/packet_models.dart' show RegionRef;
import '../../../core/v1/search_api.dart' show everyRegionUrl;
import 'node_screen.dart';
import 'observer_screen.dart';

/// The site and region a row from next door opens in: its own region's, or [baseUrl] and [regionSlug] when it names none.
({String baseUrl, String regionSlug}) homeOf(RegionRef? r, {required String baseUrl, required String regionSlug}) {
  final base = r == null ? null : everyRegionUrl(baseUrl);
  return base == null ? (baseUrl: baseUrl, regionSlug: regionSlug) : (baseUrl: base.replaceFirst('://', '://${r!.slug}.'), regionSlug: r.slug);
}

/// Opens the node page for [nodeKey] (64 hex) on the region host [baseUrl]. [name] is its title until the page is there.
void openNetworkNode(BuildContext context, {required String baseUrl, required String regionSlug, required String nodeKey, String? name}) {
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NetworkNodeScreen(baseUrl: baseUrl, regionSlug: regionSlug, nodeKey: nodeKey.toLowerCase(), name: name)));
}

/// Opens the observer page for [observerId] (a 64-hex key, or `<sourceId>:<id>` for an outside observer).
void openNetworkObserver(BuildContext context, {required String baseUrl, required String regionSlug, required String observerId}) {
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NetworkObserverScreen(baseUrl: baseUrl, regionSlug: regionSlug, observerId: observerId)));
}
