// The Neighbors card: the repeaters this one hears directly, with SNR, how long ago, and a name when the phone knows that key.
// Newest / Strongest only sorts what is already on the phone. "Discover neighbors" (admin) asks the repeater to look for them, as
// the official MeshCore app's Discover button does; the answers come with the next Pull.
import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';

import '../../../core/hop_words.dart';
import '../../../core/signal_scale.dart';
import '../../../radio/repeater_admin.dart';
import '../../../radio/repeater_wire.dart';
import '../../design/app_surfaces.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import '../../my_repeaters/my_repeaters_common.dart' show favouriteRegionOf, hubUrlOf;
import '../../network/nodes/node_routes.dart' show openNetworkNode;
import '../../repeaters/neighbour_map.dart' as map;
import 'admin_common.dart';
import 'admin_controller.dart';
import 'dashboard_widgets.dart';
import 'pull_card.dart';

class AdminNeighboursCard extends StatelessWidget {
  final RepeaterAdminController controller;
  const AdminNeighboursCard({super.key, required this.controller});

  RepeaterAdminController get c => controller;

  @override
  Widget build(BuildContext context) {
    final list = c.sortedNeighbours;
    return PullCard(
      controller: c,
      id: 'neighbours',
      title: list == null || list.isEmpty ? 'Neighbors' : 'Neighbors (${list.length})',
      hint: 'The repeaters it hears directly',
      onPull: c.loadNeighbours,
      rows: [
        if (list != null && list.isEmpty) const GroupRow(rowKey: Key('neighbours-empty'), title: 'It hears no other repeater directly.'),
        if (list != null && list.any((n) => _onMap(n).point != null)) Padding(padding: const EdgeInsets.all(Gap.s), child: _map(context, list)),
        if (list != null && list.length > 1)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.s),
            child: SizedBox(
              width: double.infinity,
              child: CupertinoSlidingSegmentedControl<bool>(
                key: const Key('neighbour-order'),
                groupValue: c.neighboursByStrength,
                children: const {false: Text('Newest'), true: Text('Strongest')},
                onValueChanged: (v) {
                  if (v != null) c.setNeighbourOrder(byStrength: v);
                },
              ),
            ),
          ),
        for (final n in list ?? const <RepeaterNeighbour>[]) _row(context, n),
        if (c.isAdmin && list != null) GroupRow(rowKey: const Key('discover-neighbours'), title: 'Discover neighbors', action: true, onTap: () => _discover(context)),
      ],
    );
  }

  KnownPlace? _place(String prefix) => c.placeForPrefix?.call(prefix);

  map.RepeaterNeighbour _onMap(RepeaterNeighbour n) {
    final p = _place(n.prefixHex);
    return map.RepeaterNeighbour(key: p?.key, name: c.nameFor(n.prefixHex) ?? unknownHop, lat: p?.lat, lon: p?.lon, snrDb: n.snrDb, heardAgo: Duration(seconds: n.secondsAgo));
  }

  Widget _map(BuildContext context, List<RepeaterNeighbour> list) {
    final own = c.position ?? _place(c.session.keyHex);
    return map.NeighbourMap(
      name: c.snapshot?.identity.name ?? c.title,
      lat: own?.lat,
      lon: own?.lon,
      neighbours: [for (final n in list) _onMap(n)],
      onOpen: (n) => _open(context, n.key!),
    );
  }

  void _open(BuildContext context, String key) =>
      openNetworkNode(context, baseUrl: hubUrlOf(context), regionSlug: favouriteRegionOf(context, key) ?? 'hub', nodeKey: key);

  Future<void> _more(BuildContext context, RepeaterNeighbour n) async {
    final key = _place(n.prefixHex)?.key;
    final pick = await showAppActionSheet<String>(context, title: c.nameFor(n.prefixHex) ?? unknownHop, actions: [
      if (key != null) const AppAction('Open its page', 'open', key: Key('neighbour-page')),
      if (c.isAdmin) const AppAction('Remove from this list', 'remove', destructive: true, key: Key('neighbour-remove')),
    ]);
    if (!context.mounted || pick == null) return;
    if (pick == 'open') return _open(context, key!);
    try {
      final r = await c.removeNeighbour(n);
      if (!context.mounted) return;
      showSnack(context, switch (r) { ConsoleRefused(:final reason) => reason, _ => 'Removed. It comes back when it is heard again.' });
    } on AdminException catch (e) {
      if (context.mounted) showSnack(context, e.message);
    }
  }

  Widget _row(BuildContext context, RepeaterNeighbour n) {
    final canTap = c.isAdmin || _place(n.prefixHex)?.key != null;
    final colors = AppColors.of(context);
    final name = c.nameFor(n.prefixHex);
    final word = signalWord(n.snrDb).toLowerCase();
    final snrColor = switch (signalTone(n.snrDb)) { SignalTone.good => colors.accent, SignalTone.fair => colors.textPrimary, SignalTone.weak => colors.danger };
    return Semantics(
      key: Key('neighbour-${n.prefixHex}'),
      container: true,
      label: '${name ?? unknownHop}, signal ${n.snrDb.toStringAsFixed(1)} decibels, $word, heard ${agoText(n.secondsAgo)}',
      excludeSemantics: true,
      button: canTap,
      onTap: canTap ? () => _more(context, n) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: canTap ? () => _more(context, n) : null,
        child: Container(
          constraints: const BoxConstraints(minHeight: Hit.min),
          padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.s),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name ?? unknownHop, style: AppType.body.copyWith(color: colors.textPrimary)),
                Text('${name == null ? '${n.prefixHex.toUpperCase()} · ' : ''}heard ${agoText(n.secondsAgo)}', style: AppType.footnote.copyWith(color: colors.textMuted)),
              ]),
            ),
            const SizedBox(width: Gap.s),
            Text('${n.snrDb >= 0 ? '+' : ''}${n.snrDb.toStringAsFixed(1)} dB', style: AppType.num(17).copyWith(color: snrColor)),
          ]),
        ),
      ),
    );
  }

  Future<void> _discover(BuildContext context) async {
    final ok = await confirmAction(context,
        title: 'Discover neighbors?', body: 'The repeater asks who is nearby and listens for about a minute.', confirmLabel: 'Discover', confirmKey: const Key('discover-confirm'));
    if (!ok || !context.mounted) return;
    try {
      final r = await c.discoverNeighbours();
      if (context.mounted) showSnack(context, r.ok ? 'Listening. Pull Neighbors again in a minute.' : r.message);
    } on AdminException catch (e) {
      if (context.mounted) showSnack(context, e.message);
    }
  }
}
