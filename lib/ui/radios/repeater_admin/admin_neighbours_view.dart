// Neighbours: the repeaters this one hears directly, with SNR, how long ago, and a name when the phone's radio knows that key.
// Read once from the binary neighbour list when the page opens (GET_NEIGHBOURS) and again only on a refresh; Newest / Strongest
// only re-sorts what is already on the phone. "Look for neighbours" (admin) asks the repeater to send its own zero-hop discover,
// as the official MeshCore app's Discover button does; it is never sent by itself.
import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator, CupertinoSlidingSegmentedControl, CupertinoSliverRefreshControl;
import 'package:flutter/material.dart';

import '../../../radio/repeater_admin.dart';
import '../../../radio/repeater_wire.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import 'admin_common.dart';
import 'admin_controller.dart';
import 'dashboard_widgets.dart';

class AdminNeighboursView extends StatefulWidget {
  final RepeaterAdminController controller;
  const AdminNeighboursView({super.key, required this.controller});
  @override
  State<AdminNeighboursView> createState() => _AdminNeighboursViewState();
}

class _AdminNeighboursViewState extends State<AdminNeighboursView> {
  RepeaterAdminController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && c.neighbours == null) c.loadNeighbours();
    });
  }

  static String _snrWord(double snr) => snr >= 5 ? 'strong' : (snr >= 0 ? 'good' : (snr >= -5 ? 'fair' : 'weak'));

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final colors = AppColors.of(context);
        final list = c.sortedNeighbours;
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: CustomScrollView(
              key: const Key('admin-neighbours'),
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
              slivers: [
                CupertinoSliverRefreshControl(onRefresh: c.loadNeighbours),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.xl),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate([
                      if (c.notices['neighbours'] != null) NoticeBanner(c.notices['neighbours']!, bannerKey: const Key('neighbours-notice')),
                      SizedBox(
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
                      if (c.loadingNeighbours && list == null)
                        const Padding(padding: EdgeInsets.all(Gap.xl), child: Center(child: CupertinoActivityIndicator(key: Key('neighbours-loading'))))
                      else if (list != null && list.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(Gap.l),
                          child: Text('No neighbours. This repeater does not hear any other repeater right now.',
                              key: const Key('neighbours-empty'), style: AppType.body.copyWith(color: colors.textMuted)),
                        )
                      else if (list != null)
                        InsetGroup(
                          header: '${list.length} neighbour${list.length == 1 ? '' : 's'}',
                          footer: 'Repeaters it hears directly. Pull down to read the list again.',
                          rows: [for (final n in list) _row(context, n)],
                        ),
                      if (c.isAdmin)
                        InsetGroup(
                          footer: 'Asks the repeater to send one zero-hop discover. It fills its list for about a minute; then pull down.',
                          rows: [GroupRow(rowKey: const Key('discover-neighbours'), title: 'Look for neighbours', action: true, onTap: () => _discover(context))],
                        ),
                    ]),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _row(BuildContext context, RepeaterNeighbour n) {
    final colors = AppColors.of(context);
    final name = c.nameFor(n.prefixHex);
    final word = _snrWord(n.snrDb);
    final snrColor = n.snrDb >= 5 ? colors.accent : (n.snrDb >= -5 ? colors.textPrimary : colors.danger);
    return Semantics(
      key: Key('neighbour-${n.prefixHex}'),
      container: true,
      label: '${name ?? 'Unknown repeater ${n.prefixHex}'}, signal ${n.snrDb.toStringAsFixed(1)} decibels, $word, heard ${agoText(n.secondsAgo)}',
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: Hit.min),
        padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.s),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name ?? n.prefixHex, style: AppType.body.copyWith(color: colors.textPrimary, fontFamily: name == null ? AppType.mono.fontFamily : null)),
              Text('${name == null ? '' : '${n.prefixHex} · '}heard ${agoText(n.secondsAgo)}', style: AppType.footnote.copyWith(color: colors.textMuted)),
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
        title: 'Look for neighbours?',
        body: 'The repeater sends one zero-hop discover and listens for about a minute. Then pull down to read the list.',
        confirmLabel: 'Look',
        confirmKey: const Key('discover-confirm'));
    if (!ok || !context.mounted) return;
    try {
      final r = await c.discoverNeighbours();
      if (context.mounted) showSnack(context, r.ok ? 'Looking. Read the list again in a minute.' : r.message);
    } on AdminException catch (e) {
      if (context.mounted) showSnack(context, e.message);
    }
  }
}
