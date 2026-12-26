// Neighbors, as in the official MeshCore app: the repeaters this one hears directly, on a map with the signal of each link, and as a list. It loads
// when the page opens; Order only sorts what is already here.
import 'package:flutter/material.dart';

import '../../../core/hop_words.dart';
import '../../../core/signal_scale.dart';
import '../../../radio/repeater_admin.dart';
import '../../../radio/repeater_wire.dart';
import '../../design/app_surfaces.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import '../../my_repeaters/my_repeaters_common.dart' show favouriteRegionOf, hubUrlOf;
import '../../network/nodes/node_routes.dart' show openNetworkNode;
import '../../repeaters/neighbour_map.dart' as map;
import 'admin_common.dart';
import 'admin_controller.dart';

class NeighborsPage extends StatefulWidget {
  final RepeaterAdminController controller;
  const NeighborsPage({super.key, required this.controller});

  @override
  State<NeighborsPage> createState() => _NeighborsPageState();
}

class _NeighborsPageState extends State<NeighborsPage> {
  RepeaterAdminController get c => widget.controller;
  int _view = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => c.loadNeighbours());
  }

  KnownPlace? _place(String prefix) => c.placeForPrefix?.call(prefix);

  Future<void> _order() async {
    final o = await showAppActionSheet<NeighbourOrder>(context,
        title: 'Order', actions: [for (final o in NeighbourOrder.values) AppAction(o.label, o, checked: o == c.neighbourOrder, key: Key('order-${o.name}'))]);
    if (o != null) c.setNeighbourOrder(o);
  }

  Future<void> _menu(String v) async {
    if (v == 'discover') {
      await runAndSay(context, c.discoverNeighbours, done: 'It is asking who is nearby. Refresh in a minute.');
      return;
    }
    final n = c.neighbours?.length ?? 0;
    final ok = await confirmAction(context,
        title: 'Remove all neighbors?', body: 'This sends one command for each, $n in all. They come back when they are heard again.', confirmLabel: 'Remove', danger: true, confirmKey: const Key('remove-all-confirm'));
    if (!ok || !mounted) return;
    await runAndSay(context, () async {
      final done = await c.removeAllNeighbours();
      return ActionResult(done == n, done == n ? 'All neighbors removed.' : '$done of $n removed. It stopped answering.');
    });
  }

  Future<void> _remove(RepeaterNeighbour n) => runAndSay(context, () async {
        final r = await c.removeNeighbour(n);
        return r is ConsoleRefused ? ActionResult(false, r.reason) : const ActionResult(true, 'Neighbor removed. It comes back when it is heard again.');
      });

  void _open(String key) => openNetworkNode(context, baseUrl: hubUrlOf(context), regionSlug: favouriteRegionOf(context, key) ?? 'hub', nodeKey: key);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final list = c.sortedNeighbours, failed = c.notices['neighbours'];
          return AdminPage(
            controller: c,
            title: 'Neighbors',
            saysWaiting: list == null,
            column: false,
            actions: [
              AdminIcon(key: const Key('neighbour-order'), symbol: AppSymbols.lineDecrease, label: 'Order', onTap: _order),
              RefreshIcon(controller: c, id: 'neighbours', what: 'neighbors', onRefresh: c.loadNeighbours),
              if (c.isAdmin)
                AdminMenu(actions: [
                  const AppAction('Discover neighbors', 'discover', symbol: AppSymbols.antenna, key: Key('neighbours-discover')),
                  if (list != null && list.isNotEmpty) const AppAction('Remove all neighbors', 'remove', symbol: AppSymbols.trash, destructive: true, key: Key('neighbours-remove-all')),
                ], onSelected: _menu),
            ],
            bottomBar: AdminTabs(index: _view, onPick: (i) => setState(() => _view = i), tabs: const [('map', 'Map', AppSymbols.map), ('list', 'List', AppSymbols.listBullet)]),
            body: Column(children: [
              if (failed != null && list != null)
                AdminBanner(failed.text, kind: BannerKind.warning)
              else if (list != null)
                AdminBanner('${list.length} ${list.length == 1 ? 'neighbor' : 'neighbors'}', key: const Key('neighbours-count')),
              Expanded(
                child: list == null
                    ? AdminEmpty(
                        symbol: AppSymbols.antenna,
                        title: c.loadingNeighbours ? 'Loading its neighbors' : 'The neighbors did not load',
                        text: failed?.text ?? '',
                        busy: c.loadingNeighbours,
                        waiting: c.waitingLine,
                        button: 'Retry',
                        buttonKey: const Key('neighbours-retry'),
                        onTap: c.loadNeighbours)
                    : list.isEmpty
                        ? const AdminEmpty(symbol: AppSymbols.antenna, title: 'No neighbors yet', text: 'It has not heard another repeater since its last restart.')
                        : _view == 0
                            ? _map(list)
                            : PageColumn(
                                child: ListView(key: const Key('neighbours-list'), children: [for (final n in list) _row(context, n)]),
                              ),
              ),
            ]),
          );
        },
      );

  Widget _map(List<RepeaterNeighbour> list) {
    final own = c.position ?? _place(c.session.keyHex);
    final ends = [
      for (final n in list)
        if (_place(n.prefixHex) case final p)
          map.RepeaterNeighbour(key: p?.key, name: c.nameFor(n.prefixHex) ?? unknownHop, lat: p?.lat, lon: p?.lon, snrDb: n.snrDb, heardAgo: Duration(seconds: n.secondsAgo)),
    ];
    if (ends.every((e) => e.point == null)) {
      return const AdminEmpty(symbol: AppSymbols.map, title: 'Nothing to put on the map', text: 'None of its neighbors has a known position. The list shows them all.');
    }
    return map.NeighbourMap(name: c.name, lat: own?.lat, lon: own?.lon, neighbours: ends, fill: true, onOpen: (n) => _open(n.key!));
  }

  Widget _row(BuildContext context, RepeaterNeighbour n) {
    final colors = AppColors.of(context), key = _place(n.prefixHex)?.key;
    final name = c.nameFor(n.prefixHex) ?? unknownHop;
    final tone = switch (signalTone(n.snrDb)) { SignalTone.good => colors.ok, SignalTone.fair => colors.warning, SignalTone.weak => colors.danger };
    final db = '${n.snrDb} dB';
    return Container(
      key: Key('neighbour-${n.prefixHex}'),
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Gap.xs, Gap.xs),
      child: Row(children: [
        AppSymbolIcon(AppSymbols.antenna, size: 26, color: colors.textMuted),
        const SizedBox(width: Gap.m),
        Expanded(
          child: Semantics(
            label: '$name, heard ${agoText(n.secondsAgo)}, signal ${n.snrDb} decibels, ${signalWord(n.snrDb).toLowerCase()}',
            excludeSemantics: true,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: AppType.body.copyWith(color: colors.textPrimary)),
              Text(n.prefixHex, style: AppType.footnote.copyWith(color: colors.textMuted)),
              Text('Heard ${agoText(n.secondsAgo)}', style: AppType.footnote.copyWith(color: colors.textMuted)),
            ]),
          ),
        ),
        ExcludeSemantics(child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.6, child: Text(db, style: AppType.num(15).copyWith(color: tone)))),
        if (key != null || c.isAdmin)
          AdminMenu(
            buttonKey: Key('neighbour-menu-${n.prefixHex}'),
            label: 'Options for $name',
            actions: [
              if (key != null) AppAction('Open its page', 'open', symbol: AppSymbols.infoCircle, key: Key('neighbour-open-${n.prefixHex}')),
              if (c.isAdmin) AppAction('Remove neighbor', 'remove', symbol: AppSymbols.trash, destructive: true, key: Key('neighbour-remove-${n.prefixHex}')),
            ],
            onSelected: (v) => v == 'open' ? _open(key!) : _remove(n),
          ),
      ]),
    );
  }
}
