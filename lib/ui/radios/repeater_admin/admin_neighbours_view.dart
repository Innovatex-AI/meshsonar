// The Neighbors card: the repeaters this one hears directly, with SNR, how long ago, and a name when the phone knows that key.
// Newest / Strongest only sorts what is already on the phone. "Discover neighbors" (admin) asks the repeater to look for them, as
// the official MeshCore app's Discover button does; the answers come with the next Pull.
import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';

import '../../../core/hop_words.dart';
import '../../../core/signal_scale.dart';
import '../../../radio/repeater_admin.dart';
import '../../../radio/repeater_wire.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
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

  Widget _row(BuildContext context, RepeaterNeighbour n) {
    final colors = AppColors.of(context);
    final name = c.nameFor(n.prefixHex);
    final word = signalWord(n.snrDb).toLowerCase();
    final snrColor = switch (signalTone(n.snrDb)) { SignalTone.good => colors.accent, SignalTone.fair => colors.textPrimary, SignalTone.weak => colors.danger };
    return Semantics(
      key: Key('neighbour-${n.prefixHex}'),
      container: true,
      label: '${name ?? unknownHop}, signal ${n.snrDb.toStringAsFixed(1)} decibels, $word, heard ${agoText(n.secondsAgo)}',
      excludeSemantics: true,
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
