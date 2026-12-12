// Analytics > "My Messages" (Dec 12 2026): "Did my message get out?". Website twin: /analytics/my-messages
// (meshcore-insights src/components/analyzer/analytics/my-messages/my-messages-tab.tsx). Data: `GET /v1/messages/by-sender`
// (region hosts only): every Public or hashtag message sent under a name, with how many listeners heard it, how many
// repeaters passed it on, a flag when it did not travel, and a verdict with what to do.
//
// The name starts as the connected radio's own name (else the radio of the latest drive), so most people only tap
// Check. It loads when asked, never by polling. A message tap opens the packet.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/time_format.dart';
import '../../../core/v1/channels_api.dart';
import '../../app.dart';
import '../../region/region_common.dart' show RegionOfflineEmpty, groupInt;
import '../packets/packet_detail_screen.dart' show openNetworkPacket;
import '../packets/packet_ui.dart' show dotJoin;

/// The name typed last in this app run, so leaving and coming back keeps it.
String? _lastName;
String _lastWindow = '7d';

/// The name to start with: the one typed earlier, else the connected radio's, else the radio of the latest drive.
String myMessagesStartName(BuildContext context) {
  if ((_lastName ?? '').isNotEmpty) return _lastName!;
  final s = AppScope.maybeOf(context);
  final own = s?.selfInfo?.name;
  if ((own ?? '').trim().isNotEmpty) return own!.trim();
  for (final x in s?.sessions ?? const []) {
    final n = x.session.companion.name;
    if ((n ?? '').trim().isNotEmpty) return n!.trim();
  }
  return '';
}

class MyMessagesPanel extends StatefulWidget {
  final String baseUrl, regionSlug;

  /// Test seam: the name to start with (null = [myMessagesStartName]).
  final String? initialName;
  const MyMessagesPanel({super.key, required this.baseUrl, required this.regionSlug, this.initialName});

  @override
  State<MyMessagesPanel> createState() => _MyMessagesPanelState();
}

enum _Load { idle, loading, ready, notLive, offline, failed }

class _MyMessagesPanelState extends State<MyMessagesPanel> {
  late final TextEditingController _name = TextEditingController();
  String _window = _lastWindow;
  _Load _state = _Load.idle;
  SenderReach? _reach;
  String? _error;
  int _gen = 0;
  bool _seeded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_seeded) return;
    _seeded = true;
    _name.text = widget.initialName ?? myMessagesStartName(context);
    if (_name.text.trim().isNotEmpty) unawaited(_load());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    _lastName = name;
    _lastWindow = _window;
    final g = ++_gen;
    setState(() => _state = _Load.loading);
    final api = channelsApiFactory(widget.baseUrl);
    try {
      final r = await api.bySender(name, window: _window);
      if (!mounted || g != _gen) return;
      setState(() {
        _reach = r;
        _state = _Load.ready;
      });
    } on V1NotLive {
      if (mounted && g == _gen) setState(() => _state = _Load.notLive);
    } on V1Error catch (e) {
      if (!mounted || g != _gen) return;
      setState(() {
        _state = e.offline ? _Load.offline : _Load.failed;
        _error = e.message;
      });
    } catch (_) {
      if (mounted && g == _gen) setState(() => _state = _Load.failed);
    } finally {
      api.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: const Key('my-messages'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.xl),
        children: [
          Text('Did my message get out?', style: t.textTheme.titleMedium),
          const SizedBox(height: Gap.xs),
          Text('Your radio name as it shows on channels. We look up what you sent on Public and hashtag channels and how far each message got.',
              style: muted),
          const SizedBox(height: Gap.s),
          Row(children: [
            Expanded(
              child: TextField(
                key: const Key('my-messages-name'),
                controller: _name,
                textInputAction: TextInputAction.search,
                autocorrect: false,
                maxLength: 64,
                decoration: const InputDecoration(labelText: 'Radio name', counterText: '', isDense: true),
                onSubmitted: (_) => _load(),
              ),
            ),
            const SizedBox(width: Gap.s),
            FilledButton(key: const Key('my-messages-check'), onPressed: _load, child: const Text('Check')),
          ]),
          const SizedBox(height: Gap.s),
          SegmentedButton<String>(
            key: const Key('my-messages-window'),
            showSelectedIcon: false,
            segments: [for (final (w, label) in senderReachWindows) ButtonSegment(value: w, label: Text(label))],
            selected: {_window},
            onSelectionChanged: (v) {
              setState(() => _window = v.first);
              unawaited(_load());
            },
          ),
          const SizedBox(height: Gap.m),
          ..._result(context, muted),
        ],
      ),
    );
  }

  List<Widget> _result(BuildContext context, TextStyle? muted) {
    final t = Theme.of(context);
    switch (_state) {
      case _Load.idle:
        return [
          Text('How it works', style: t.textTheme.titleSmall),
          const SizedBox(height: Gap.xs),
          Text('Every MeshSonar listener that hears a channel message records it. A message heard by several listeners after '
              'a repeater passed it on got out. One heard only next to you, with no repeater, did not travel. '
              'Private channels and direct messages are encrypted, so they cannot be checked.', style: muted),
        ];
      case _Load.loading:
        return const [Center(child: Padding(padding: EdgeInsets.all(Gap.l), child: CircularProgressIndicator(key: Key('my-messages-loading'))))];
      case _Load.offline:
        return [RegionOfflineEmpty(what: 'your messages', onRetry: _load)];
      case _Load.notLive:
      case _Load.failed:
        return [
          Text(_state == _Load.notLive ? 'This check is not available for this region yet.' : (_error ?? 'Your messages did not load.'),
              key: const Key('my-messages-error')),
          const SizedBox(height: Gap.s),
          Align(alignment: Alignment.centerLeft, child: OutlinedButton(key: const Key('my-messages-retry'), onPressed: _load, child: const Text('Try again'))),
        ];
      case _Load.ready:
        break;
    }
    final r = _reach!;
    String n1(double? v) => v == null ? '–' : (v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1));
    return [
      _Verdict(reach: r),
      if (r.messages.isNotEmpty) ...[
        const SizedBox(height: Gap.m),
        Wrap(spacing: Gap.s, runSpacing: Gap.s, children: [
          _Figure(id: 'messages', label: 'Messages', value: groupInt(r.messages.length)),
          _Figure(id: 'heard', label: r.typicalN >= 30 ? 'Listeners each (typical ${n1(r.typicalHeardBy)})' : 'Listeners each', value: n1(r.heardByMedian)),
          _Figure(id: 'hops', label: r.typicalN >= 30 ? 'Repeaters passed (typical ${n1(r.typicalHops)})' : 'Repeaters passed', value: n1(r.hopsMedian)),
          _Figure(id: 'not-repeated', label: 'Not repeated', value: groupInt(r.notRepeated)),
        ]),
        const SizedBox(height: Gap.m),
        Text('Newest first. Tap one to see who heard it.', style: muted),
        for (final (m, f) in r.messages)
          _MessageTile(
            message: m,
            flag: f,
            onTap: () => openNetworkPacket(context, baseUrl: widget.baseUrl, regionSlug: widget.regionSlug, hash: m.packetHash),
          ),
      ],
    ];
  }
}

Color _flagColour(BuildContext context, ReachFlag f) {
  final mc = MeshSonarColors.of(context);
  return switch (f) {
    ReachFlag.notRepeated => Theme.of(context).colorScheme.error,
    ReachFlag.fewListeners || ReachFlag.belowTypical => mc.warning,
    ReachFlag.ok => mc.levelGood,
  };
}

Color _verdictColour(BuildContext context, String v) {
  final t = Theme.of(context);
  final mc = MeshSonarColors.of(context);
  return switch (v) {
    'getting_out' => mc.levelGood,
    'patchy' => mc.warning,
    'not_reaching' => t.colorScheme.error,
    _ => t.colorScheme.onSurfaceVariant,
  };
}

class _Verdict extends StatelessWidget {
  final SenderReach reach;
  const _Verdict({required this.reach});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = _verdictColour(context, reach.verdict);
    return Container(
      key: Key('my-messages-verdict-${reach.verdict}'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: t.colorScheme.surface,
        borderRadius: BorderRadius.circular(Corners.card),
        border: Border.all(color: t.colorScheme.outlineVariant),
      ),
      child: IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(width: 3, color: c),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.m, Gap.m),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(reach.headline, key: const Key('my-messages-headline'), style: t.textTheme.titleSmall),
                const SizedBox(height: Gap.xs),
                for (final a in reach.advice)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('•  ', style: t.textTheme.bodyMedium),
                      Expanded(child: Text(a, style: t.textTheme.bodyMedium)),
                    ]),
                  ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  final String id, label, value;
  const _Figure({required this.id, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(minWidth: 100),
      padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.s),
      decoration: BoxDecoration(color: t.colorScheme.surface, borderRadius: BorderRadius.circular(Corners.card), border: Border.all(color: t.colorScheme.outlineVariant)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(value, key: Key('my-messages-figure-$id'), style: numberStyle(context, size: 24)),
        Text(label, style: t.textTheme.labelMedium),
      ]),
    );
  }
}

class _MessageTile extends StatelessWidget {
  final ChannelMessage message;
  final ReachFlag flag;
  final VoidCallback onTap;
  const _MessageTile({required this.message, required this.flag, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final c = _flagColour(context, flag);
    final (word, why) = reachFlagWords[flag]!;
    final m = message;
    final line = dotJoin([
      m.channelName ?? 'Channel',
      relativeTime(m.firstSeen),
      '${m.heardBy} ${m.heardBy == 1 ? 'listener' : 'listeners'}',
      m.hops == 0 ? 'no repeater' : '${m.hops} ${m.hops == 1 ? 'repeater' : 'repeaters'}',
    ]);
    return InkWell(
      key: Key('my-messages-row-${m.id}'),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: Gap.s),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: t.colorScheme.outlineVariant))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(width: 3, height: 40, margin: const EdgeInsets.only(right: Gap.s, top: 2), color: flag == ReachFlag.ok ? Colors.transparent : c),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(m.text ?? '(text hidden)', maxLines: 2, overflow: TextOverflow.ellipsis, style: t.textTheme.bodyMedium),
              Text(line, style: muted),
              if (flag != ReachFlag.ok)
                Tooltip(
                  message: why,
                  child: Text(word, key: Key('my-messages-flag-${m.id}'), style: t.textTheme.labelSmall?.copyWith(color: c, fontWeight: FontWeight.w600)),
                ),
            ]),
          ),
          const Icon(Icons.chevron_right),
        ]),
      ),
    );
  }
}
