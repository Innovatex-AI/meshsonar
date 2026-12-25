// Find route (Andy, 2026-12-24: "they may check from anywhere", "How can it find paths"): which way to a repeater from where the person is now.
// The radio asks who is in range (one zero-hop scan), the website names a way from those to the repeater over links the network has seen, and the
// person taps Use this route. With no known way: one normal MeshCore request to everyone nearby, and the radio learns the route from the answer.
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Theme;

import '../../app/repeater_checks.dart';
import '../../chat/contact_manager.dart';
import '../../chat/models.dart';
import '../../core/v1/nodes_api.dart';
import '../../radio/path_tools.dart';
import '../../radio/tools/radio_tools.dart';
import '../app.dart';
import '../design/app_surfaces.dart';
import '../design/app_type.dart';
import '../design/hop_chain.dart';
import '../design/tokens.dart';
import '../my_repeaters/my_repeaters_common.dart' show repeaterChecksOf;
import 'route_edit_screen.dart' show radioPathHashSize;
import 'route_nodes.dart';

/// What the search needs, so tests can stand in for the radio and the website.
class RouteFinder {
  /// Keys of the repeaters in range now, strongest first.
  final Future<List<String>> Function() nearby;

  /// NodesApi.route.
  final Future<List<PacketNode>?> Function(String key, List<String> from) suggest;

  /// RepeaterChecks.learnRoute; null when this radio cannot.
  final Future<CheckOutcome> Function(String key)? ask;
  final int hashSize;
  const RouteFinder({required this.nearby, required this.suggest, this.ask, this.hashSize = 1});

  static RouteFinder of(BuildContext context, {RadioTools? tools}) {
    final t = tools ?? radioToolsOf(context);
    final base = AppScope.maybeOf(context)?.settings.serverUrl;
    final checks = repeaterChecksOf(context);
    return RouteFinder(
      nearby: () async => t == null ? const [] : [for (final n in await t.discover.scan()) if (n.keyHex.length == 64) n.keyHex.toLowerCase()],
      suggest: (k, from) async => base == null || from.isEmpty ? null : NodesApi(base).route(k, from),
      ask: checks == null || !checks.ready ? null : checks.learnRoute,
      hashSize: radioPathHashSize(context),
    );
  }
}

Future<void> showRouteFindSheet(BuildContext context, {required ContactManager manager, required Contact contact, RouteFinder? finder, RadioTools? tools}) {
  final f = finder ?? RouteFinder.of(context, tools: tools);
  return showAppSheet<void>(context, builder: (_, controller) => _FindSheet(manager: manager, contact: contact, finder: f, controller: controller));
}

enum _Step { listening, found, none, asking, learned, silent, signIn }

class _FindSheet extends StatefulWidget {
  final ContactManager manager;
  final Contact contact;
  final RouteFinder finder;
  final ScrollController controller;
  const _FindSheet({required this.manager, required this.contact, required this.finder, required this.controller});

  @override
  State<_FindSheet> createState() => _FindSheetState();
}

class _FindSheetState extends State<_FindSheet> {
  _Step _step = _Step.listening;
  List<PacketNode> _hops = const [];
  int _heard = 0;
  bool _saving = false;

  String get _name => widget.contact.displayName;

  @override
  void initState() {
    super.initState();
    unawaited(_search());
  }

  Future<void> _search() async {
    setState(() => _step = _Step.listening);
    List<PacketNode>? way;
    var near = const <String>[];
    try {
      near = await widget.finder.nearby();
      way = near.contains(widget.contact.publicKey.toLowerCase()) ? const [] : await widget.finder.suggest(widget.contact.publicKey, near);
    } catch (_) {
      // Offline, or a website without this read: the radio can still ask.
    }
    if (!mounted) return;
    setState(() {
      _heard = near.length;
      _hops = way ?? const [];
      _step = way == null ? _Step.none : _Step.found;
    });
  }

  Future<void> _use() async {
    final n = widget.finder.hashSize;
    setState(() => _saving = true);
    final why = await widget.manager.setRoute(widget.contact.publicKey, PathRoute(n, [for (final h in _hops) decodeHexPrefix(h.key, n)]));
    if (!mounted) return;
    setState(() => _saving = false);
    showAppToast(context, why ?? 'Route saved on your radio', kind: why == null ? AppToastKind.success : AppToastKind.error);
    if (why == null) Navigator.of(context).pop();
  }

  Future<void> _ask() async {
    setState(() => _step = _Step.asking);
    final o = await widget.finder.ask!(widget.contact.publicKey);
    await widget.manager.refreshOne(widget.contact.publicKey);
    if (!mounted) return;
    setState(() => _step = switch (o) { CheckOutcome.answered => _Step.learned, CheckOutcome.signIn => _Step.signIn, _ => _Step.silent });
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final busy = _step == _Step.listening || _step == _Step.asking;
    final canAsk = widget.finder.ask != null;
    final text = switch (_step) {
      _Step.listening => 'Asking which repeaters are in range. Takes about 15 seconds.',
      _Step.found => _hops.isEmpty ? '$_name is in range of your radio.' : 'From the repeaters in range now, over links the network has seen in the last 14 days.',
      _Step.none => _heard == 0 ? 'No repeater in range answered.' : _heard == 1 ? 'One repeater is in range, but no known route leads on to $_name.' : '$_heard repeaters are in range, but no known route leads on to $_name.',
      _Step.asking => 'Asking everyone nearby. $_name answers if the request reaches it.',
      _Step.learned => '$_name answered, and your radio learned the route.',
      _Step.silent => widget.contact.hasPath ? '$_name did not answer. Your saved route is unchanged.' : '$_name did not answer.',
      _Step.signIn => 'Sign in to $_name once with this radio, then it can answer.',
    };
    return AppSheetScaffold(
      controller: widget.controller,
      title: 'Find route',
      children: [
        if (busy) const Padding(padding: EdgeInsets.all(Gap.l), child: Center(child: CupertinoActivityIndicator(radius: 14))),
        if (_step == _Step.found)
          Padding(
            padding: const EdgeInsets.only(bottom: Gap.m),
            child: HopChain(key: const Key('route-found-chain'), nodes: [const HopNode('You'), for (final h in _hops) HopNode(h.label), HopNode(_name)]),
          ),
        Semantics(liveRegion: true, child: Text(text, key: const Key('route-find-text'), textAlign: TextAlign.center, style: AppType.subhead.copyWith(color: c.textMuted))),
        const SizedBox(height: Gap.l),
        if (_step == _Step.found)
          CupertinoButton.filled(key: const Key('route-find-use'), foregroundColor: _saving ? Theme.of(context).colorScheme.onSurfaceVariant : null, onPressed: _saving ? null : _use, child: Text(_saving ? 'Saving…' : 'Use this route')),
        if (_step == _Step.none && canAsk)
          CupertinoButton.filled(key: const Key('route-find-ask'), onPressed: _ask, child: const Text('Ask everyone nearby')),
        if (_step == _Step.found && canAsk)
          CupertinoButton(key: const Key('route-find-ask'), onPressed: _saving ? null : _ask, child: const Text('Ask everyone nearby instead')),
        if (_step == _Step.none || _step == _Step.silent) CupertinoButton(key: const Key('route-find-again'), onPressed: _search, child: const Text('Search again')),
        if (!busy) CupertinoButton(key: const Key('route-find-close'), onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
        const SizedBox(height: Gap.l),
      ],
    );
  }
}
