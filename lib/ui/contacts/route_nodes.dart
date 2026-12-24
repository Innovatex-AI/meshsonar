// Turns a route (hash hops) into HopChain nodes: repeater names, never hashes. Shared by the Route screen, the ping sheet and Message details.
import 'package:flutter/widgets.dart';

import '../../chat/hop_resolver.dart' as chat;
import '../../chat/models.dart';
import '../../radio/path_tools.dart';
import '../design/hop_chain.dart';
import '../tools/tools_host.dart';
import '../app.dart';
import '../../radio/tools/radio_tools.dart';

/// Nodes "You > hops > [targetName]", each hop by name ([HopResolver]: the radio's repeaters, then the network [roster]). Only a hop nobody can
/// name keeps its Short ID, as the small second line. [snr] has one value per link (hops + 1) when known (a trace).
List<HopNode> routeNodes({
  required String targetName,
  required PathRoute? route,
  Iterable<Contact> repeaters = const [],
  List<chat.RosterNode> roster = const [],
  List<double> snr = const [],
  String youLabel = 'You',
}) {
  final hops = chat.HopResolver(contacts: repeaters, roster: roster).resolveAll(route?.hexHops ?? const <String>[]);
  LinkQuality? q(int i) => i < snr.length ? linkQualityOfSnr(snr[i]) : null;
  final nodes = <HopNode>[HopNode(youLabel, linkToNext: q(0))];
  for (var i = 0; i < hops.length; i++) {
    final h = hops[i];
    final unknown = !h.known && h.candidates.isEmpty;
    nodes.add(HopNode(h.label, detail: unknown ? h.hash.toUpperCase() : null, unknown: unknown, linkToNext: q(i + 1)));
  }
  nodes.add(HopNode(targetName));
  return nodes;
}

/// The radio tools of the connected radio (null when none), looked up the same way the Stats sheet does.
RadioTools? radioToolsOf(BuildContext context) {
  final scope = context.getInheritedWidgetOfExactType<ToolsHostScope>();
  if (scope != null) return scope.host.tools;
  final app = AppScope.maybeOf(context);
  return app == null ? null : AppStateToolsHost.of(app).tools;
}

