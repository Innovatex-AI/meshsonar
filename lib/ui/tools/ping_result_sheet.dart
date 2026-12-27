// Ping and trace results (chat plan 4.8). A person is pinged with a route discovery (CMD 52: fresh route out and back plus the
// round trip, floods); a repeater, room or sensor with a trace along the saved route (CMD 36, signal at every hop). The sheet
// shows sending (with the wait), the result, or "no reply" in words, and writes every outcome to `ping_results` and the
// contact's last ping. Uses showAppSheet at detent 0.45.
import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';

import '../../chat/contact_manager.dart';
import '../../chat/models.dart';
import '../../radio/path_tools.dart';
import '../../radio/tools/ping_tool.dart';
import '../../radio/tools/radio_tools.dart';
import '../../radio/tools/trace_tool.dart' show TraceStop;
import '../contacts/contact_widgets.dart' show contactTypeLabel;
import '../contacts/route_nodes.dart';
import '../design/app_surfaces.dart';
import '../design/app_type.dart';
import '../design/hop_chain.dart';
import '../design/tokens.dart';
import '../chat/hop_names.dart';
import '../../core/signal_scale.dart';


/// "1.8 s" / "420 ms".
String formatRtt(int ms) => ms < 950 ? '$ms ms' : '${(ms / 1000).toStringAsFixed(1)} s';

/// The headline of a result: "Reply in 1.8 s" or the failure in words.
String pingHeadline(PingResult r) => switch (r.status) {
      PingStatus.ok => r.rttMs == null ? 'Reply received' : 'Reply in ${formatRtt(r.rttMs!)}',
      PingStatus.noReply => 'No reply${r.waitedMs == null ? '' : ' after ${(r.waitedMs! / 1000).round()} s'}',
      PingStatus.unsupported => 'Not supported',
      PingStatus.notConnected => 'Radio not connected',
      PingStatus.tooSoon => 'Wait a moment',
      PingStatus.refused => 'The radio said no',
      PingStatus.invalid => 'Nothing to send',
    };

/// The sentence under the headline for a failure. [type]: a room or sensor answers a ping only when its owner has it repeat
/// messages (MeshCore's `disable_fwd`, on by default for both), so silence from one proves little.
String pingFailureBody(PingResult r, {ContactType? type}) => switch (r.status) {
      PingStatus.noReply when r.kind != PingMethod.discovery && (type == ContactType.room || type == ContactType.sensor) =>
        'Out of range, or it does not answer pings: a ${type == ContactType.room ? 'room' : 'sensor'} answers only when it also repeats messages.',
      // A repeater, room or sensor answers this search only for somebody who is logged in to it (real iPhone, 12-26).
      PingStatus.noReply when r.kind == PingMethod.discovery && (type == ContactType.repeater || type == ContactType.room || type == ContactType.sensor) =>
        'Out of range, or you are not logged in to it: a ${contactTypeLabel(type!).toLowerCase()} answers a wider search only from people who are logged in.',
      // MeshCore companions answer a path search only for people their owner shares telemetry with (off by default).
      PingStatus.noReply when r.kind == PingMethod.discovery =>
        'Out of range, or their radio does not answer pings: it does so only for people it shares telemetry with. Messages can still get through.',
      PingStatus.noReply => 'Not heard. Out of range, path out of date, or the radio is busy.',
      PingStatus.unsupported => 'This radio\'s firmware cannot search for a path. Update the radio\'s firmware to use Ping.',
      PingStatus.notConnected => 'Your radio is not connected. Connect it from the Chats or Map tab, then ping again.',
      PingStatus.tooSoon => r.detail ?? 'A ping just ran. Try again in a few seconds.',
      PingStatus.refused => r.detail ?? 'The radio did not take the request.',
      PingStatus.invalid => r.detail ?? 'There is nothing to send.',
      PingStatus.ok => '',
    };

/// What the sheet gives back: the route to adopt when the person tapped "Use this route".
class PingSheetOutcome {
  final PathRoute? useRoute;
  const PingSheetOutcome(this.useRoute);
}

/// Pings [contact]. Returns the route picked with "Use this route".
Future<PingSheetOutcome?> showPingSheet(
  BuildContext context, {
  required Contact contact,
  required ContactManager manager,
  RadioTools? tools,
  bool directOnly = false,
  int hashSize = 1,
  Future<void> Function(PathRoute route)? onUseRoute,
}) async {
  final t = tools ?? radioToolsOf(context);
  if (!context.mounted) return null;
  return showAppSheet<PingSheetOutcome>(
    context,
    detents: const [0.45, 0.92],
    builder: (ctx, controller) => PingResultBody(
      controller: controller,
      contact: contact,
      manager: manager,
      tools: t,
      directOnly: directOnly,
      hashSize: hashSize,
      onUseRoute: onUseRoute,
    ),
  );
}

/// Long press on the Ping tile: Ping, Direct only (the node's own radio range, no repeater in between), and Direct only with
/// 2-byte path hashes. A ping is a trace, and a trace carries 1 or 2 byte path hashes (the official MeshCore app's rule:
/// a 3-byte route is traced with 2 bytes), so there is no 3-byte choice. Each choice runs the ping sheet with those parameters.
Future<PingSheetOutcome?> showPingOptions(
  BuildContext context, {
  required Contact contact,
  required ContactManager manager,
  RadioTools? tools,
  Future<void> Function(PathRoute route)? onUseRoute,
}) async {
  final pick = await showAppActionSheet<(bool, int)>(
    context,
    title: 'Ping ${contact.displayName}',
    message: 'Direct only skips every repeater. 2-byte path hashes tell nearby repeaters apart more reliably.',
    sheetKey: const Key('ping-options'),
    actions: const [
      AppAction('Ping', (false, 1), key: Key('ping-opt-normal')),
      AppAction('Direct only', (true, 1), key: Key('ping-opt-direct')),
      AppAction('Direct only, 2-byte path hash', (true, 2), key: Key('ping-opt-direct-2')),
    ],
  );
  if (pick == null || !context.mounted) return null;
  return showPingSheet(context,
      contact: contact, manager: manager, tools: tools, directOnly: pick.$1, hashSize: pick.$2, onUseRoute: onUseRoute);
}

class PingResultBody extends StatefulWidget {
  final ScrollController controller;
  final Contact contact;
  final ContactManager manager;
  final RadioTools? tools;
  final bool directOnly;
  final int hashSize;
  final Future<void> Function(PathRoute route)? onUseRoute;
  const PingResultBody({
    super.key,
    required this.controller,
    required this.contact,
    required this.manager,
    required this.tools,
    this.directOnly = false,
    this.hashSize = 1,
    this.onUseRoute,
  });
  @override
  State<PingResultBody> createState() => _PingResultBodyState();
}

class _PingResultBodyState extends State<PingResultBody> {
  PingResult? _result;
  bool _running = false;
  int _waitSeconds = 0;
  Timer? _tick;
  bool _forceDiscovery = false;

  Contact get _c => widget.manager.store.contacts.get(widget.manager.radioId ?? '', widget.contact.publicKey) ?? widget.contact;
  bool get _person => widget.contact.type == ContactType.companion;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _run({bool discovery = false}) async {
    final tools = widget.tools;
    if (_running) return;
    _forceDiscovery = discovery;
    setState(() {
      _running = true;
      _result = null;
      _waitSeconds = 0;
    });
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _waitSeconds++);
    });
    final PingResult r;
    if (tools == null || !widget.manager.connected) {
      r = PingResult(kind: PingMethod.discovery, status: PingStatus.notConnected, at: DateTime.now());
    } else if (_person || discovery) {
      r = await tools.ping.discover(_c.publicKey);
    } else {
      final route = decodePath(_c.outPathLen, _c.outPath ?? const []);
      final known = [
        for (final k in widget.manager.store.contacts.list(widget.manager.radioId ?? '')) k
      ];
      r = await tools.ping.trace(
        keyHex: _c.publicKey,
        name: _c.displayName,
        route: route,
        directOnly: widget.directOnly,
        hashSize: widget.hashSize,
        known: [for (final k in known) if (k.type == ContactType.repeater || k.type == ContactType.room) TraceStopOf.of(k)],
      );
    }
    _tick?.cancel();
    if (!mounted) return;
    _record(r);
    setState(() {
      _running = false;
      _result = r;
    });
  }

  void _record(PingResult r) {
    if (r.status == PingStatus.tooSoon || r.status == PingStatus.notConnected || r.status == PingStatus.unsupported) return;
    widget.manager.recordPing(
      _c.publicKey,
      kind: switch (r.kind) { PingMethod.discovery => 'discovery', PingMethod.trace => 'trace', PingMethod.zeroHop => 'zerohop' },
      ok: r.ok,
      rttMs: r.rttMs,
      hops: r.repeaters,
      snr: r.hopSnrDb,
      out: r.outRoute?.text,
      back: r.backRoute?.text,
      failReason: r.failReason,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final r = _result;
    final repeaters = widget.manager.store.contacts.list(widget.manager.radioId ?? '');
    final route = r?.outRoute;
    final children = <Widget>[];
    if (_running) {
      children.addAll([
        const SizedBox(height: Gap.l),
        const Center(child: CupertinoActivityIndicator(radius: 14)),
        const SizedBox(height: Gap.m),
        Text('Pinging ${_c.displayName}…', key: const Key('ping-sending'), textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.headline.copyWith(color: c.textPrimary)),
        // What the wait is for, so a long one does not read as a hang.
        Text(_person || _forceDiscovery ? 'Looking for a path and waiting for the reply.' : 'Waiting for each repeater on the path to answer.',
            textAlign: TextAlign.center, style: AppType.subhead.copyWith(color: c.textMuted)),
        const SizedBox(height: Gap.xs),
        Text('$_waitSeconds s so far', key: const Key('ping-waited'), textAlign: TextAlign.center, style: AppType.footnote.copyWith(color: c.textMuted)),
      ]);
    } else if (r != null) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: Gap.s, bottom: Gap.m),
        child: Column(children: [
          Semantics(
            liveRegion: true,
            child: Text(pingHeadline(r), key: const Key('ping-headline'), textAlign: TextAlign.center, style: AppType.num(28).copyWith(color: r.ok ? c.textPrimary : c.warning)),
          ),
          if (!r.ok) Padding(padding: const EdgeInsets.only(top: Gap.xs), child: Text(pingFailureBody(r, type: _c.type), key: const Key('ping-failure'), textAlign: TextAlign.center, style: AppType.subhead.copyWith(color: c.textMuted))),
        ]),
      ));
      if (r.ok) {
        final out = routeNodes(targetName: _c.displayName, route: route ?? decodePath(_c.outPathLen, _c.outPath ?? const []), repeaters: repeaters, roster: rosterOf(context), snr: r.hopSnrDb);
        children.add(Padding(
          padding: const EdgeInsets.only(bottom: Gap.m),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Path out', style: AppType.footnote.copyWith(color: c.textMuted)),
            const SizedBox(height: Gap.xs),
            HopChain(key: const Key('ping-route-out'), nodes: out, semanticsLabel: describeHopChain(out, prefix: 'Path out')),
            if (r.backRoute != null && r.kind == PingMethod.discovery) ...[
              const SizedBox(height: Gap.m),
              Text('Path back', style: AppType.footnote.copyWith(color: c.textMuted)),
              const SizedBox(height: Gap.xs),
              Builder(builder: (_) {
                final back = routeNodes(targetName: _c.displayName, route: r.backRoute, repeaters: repeaters, roster: rosterOf(context), youLabel: _c.displayName);
                final rev = [for (var i = 0; i < back.length; i++) back[i]];
                return HopChain(key: const Key('ping-route-back'), nodes: [rev.first, ...rev.sublist(1, rev.length - 1), const HopNode('You')], semanticsLabel: describeHopChain([rev.first, ...rev.sublist(1, rev.length - 1), const HopNode('You')], prefix: 'Path back'));
              }),
            ],
            if (r.hopSnrDb.isNotEmpty) ...[
              const SizedBox(height: Gap.m),
              // The verdict in a word first; the numbers stay for those who read them.
              Text('Weakest link: ${_signalWord(r.hopSnrDb.reduce((a, b) => a < b ? a : b))}', key: const Key('ping-signal-word'), style: AppType.subhead.copyWith(color: c.textPrimary)),
              Text('Signal at each repeater: ${r.hopSnrDb.map((s) => '${s >= 0 ? '+' : ''}${s.toStringAsFixed(1)}').join('  ')} dB',
                  key: const Key('ping-snr'), style: AppType.subhead.copyWith(color: c.textMuted)),
            ],
          ]),
        ));
      }
    }
    final canUse = r != null && r.ok && r.kind == PingMethod.discovery && r.outRoute != null && !r.outRoute!.isEmpty && widget.onUseRoute != null;
    // One filled button for the thing to do next (use the route, search wider, else ping again); the rest are plain.
    // Stacked full width: every one is a thumb-sized target at the bottom of the sheet.
    final canWiden = r != null && !r.ok && r.status == PingStatus.noReply && !(_person || _forceDiscovery) && widget.manager.connected;
    final canAgain = r != null && r.status != PingStatus.unsupported && r.status != PingStatus.notConnected;
    final buttons = <Widget>[
      if (canUse) _btn('ping-use-route', 'Use this path', () async {
            final nav = Navigator.of(context);
            await widget.onUseRoute!(r.outRoute!);
            if (mounted) nav.pop(PingSheetOutcome(r.outRoute));
          }, primary: true),
      if (canWiden) _btn('ping-search-wider', 'Search wider', () => _run(discovery: true), primary: true),
      if (canWiden)
        Padding(
          padding: const EdgeInsets.only(bottom: Gap.xs),
          child: Text('Looks for a new path through any repeater.', textAlign: TextAlign.center, style: AppType.footnote.copyWith(color: c.textMuted)),
        ),
      if (canAgain) _btn('ping-again', 'Ping again', () => _run(discovery: _forceDiscovery), primary: !canUse && !canWiden),
      _btn('ping-close', 'Close', () => Navigator.of(context).pop()),
    ];
    return AppSheetScaffold(
      controller: widget.controller,
      title: 'Ping ${_c.displayName}',
      children: [
        Text(contactTypeLabel(_c.type), textAlign: TextAlign.center, style: AppType.footnote.copyWith(color: c.textMuted)),
        ...children,
        const SizedBox(height: Gap.s),
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: buttons),
        const SizedBox(height: Gap.l),
      ],
    );
  }

  /// "Strong", "Good", "Fair" or "Weak", by the same levels the coverage map uses.
  static String _signalWord(double snr) => signalWord(snr).toLowerCase();

  Widget _btn(String key, String label, VoidCallback onTap, {bool primary = false}) {
    final c = AppColors.of(context);
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        key: Key(key),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ExcludeSemantics(
          child: Container(
            constraints: const BoxConstraints(minHeight: Hit.minAndroid, minWidth: Hit.minAndroid),
            margin: primary ? const EdgeInsets.symmetric(vertical: Gap.xs) : EdgeInsets.zero,
            decoration: primary ? BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(Corners.chip)) : null,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.s),
            child: Text(label, textAlign: TextAlign.center, style: AppType.body.copyWith(color: primary ? c.onAccent : c.accent, fontWeight: primary ? FontWeight.w600 : null)),
          ),
        ),
      ),
    );
  }
}

/// TraceStop from a chat contact (name, key, position).
// ignore: avoid_classes_with_only_static_members
class TraceStopOf {
  static TraceStop of(Contact k) => TraceStop(name: k.displayName, keyHex: k.publicKey, lat: k.lat, lon: k.lon);
}
