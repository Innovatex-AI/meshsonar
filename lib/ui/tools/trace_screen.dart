// Trace path: pick a chain of repeaters from the radio's contacts, send CMD_SEND_TRACE_PATH along it and show each hop's
// SNR, the route on a map with distances, and saved traces to compare. The radio answers only when it hears the LAST hop, so
// a path of two or more comes back through the same repeaters unless the person turns that off. A missing hop is silence.
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../core/heard.dart' show haversineM;
import '../../core/time_format.dart' show timeOrShortDateTime;
import '../../core/units.dart' show Units;
import '../../radio/inbound.dart';
import '../../radio/protocol.dart' show AdvType;
import '../../radio/tools/radio_tools.dart';
import '../../radio/tools/tool_frames.dart' show maxTraceHops, traceHashSizeFor, traceHashSizes;
import '../../radio/tools/trace_tool.dart';
import '../app.dart';
import 'contact_ref.dart';
import 'discover_screen.dart';
import '../map/still/path_layer.dart';
import 'tool_kit.dart';
import 'trace_map_picker.dart';
import 'tools_host.dart';
import '../design/app_surfaces.dart';
import '../network/tools/trace_viewer_screen.dart';
import '../design/adaptive_tiles.dart';
import '../design/show_answer.dart';
import '../../radio/path_tools.dart' show meshId, pathHashSizeLabel, unnamedLabel;

class TraceScreen extends StatelessWidget {
  /// Opens pre-filled with this contact (a repeater or room as the last hop, or the hops of its saved route).
  final ContactRef? contact;
  const TraceScreen({super.key, this.contact});

  @override
  Widget build(BuildContext context) => ToolPage(
        id: 'trace',
        title: 'Trace path',
        about: 'Sends one small packet through repeaters you choose. Each one reports how well it heard it.',
        builder: (context, host, tools) => _TraceBody(key: ValueKey(identityHashCode(tools)), host: host, tools: tools, contact: contact),
      );
}

class _TraceBody extends StatefulWidget {
  final ToolsHost host;
  final RadioTools tools;
  final ContactRef? contact;
  const _TraceBody({super.key, required this.host, required this.tools, this.contact});
  @override
  State<_TraceBody> createState() => _TraceBodyState();
}

class _TraceBodyState extends State<_TraceBody> {
  List<RadioContact> _contacts = const [];
  bool _loading = true;
  String? _loadError;
  final List<TraceStop> _hops = [];
  int _hashSize = 2;

  /// Two or more repeaters: come home through the same ones, so the last need not be in this radio's own range.
  bool _comeBack = true;

  /// A route hop no contact matches is known by its hash alone: a 1-byte hash cannot be traced with 2 bytes.
  bool _sizeFits(int size) => _hops.every((h) => h.keyHex.length >= size * 2);

  List<TraceStop> get _path => _comeBack ? thereAndBack(_hops) : List.of(_hops);

  /// A saved (or latest) trace the person opened instead of the newest run.
  TraceResult? _viewed;

  /// What came of the trace, the first thing the result says.
  final _answerKey = GlobalKey();
  final List<String> _compare = [];
  TraceComparison? _comparison;

  TraceTool get _trace => widget.tools.trace;

  @override
  void initState() {
    super.initState();
    _loadContacts();
  }

  /// The button and the pull: says when the list is read, since a list with no changes looks the same.
  Future<void> _refreshContacts() async {
    await _loadContacts();
    if (mounted && _loadError == null) showAppToast(context, 'Contacts are up to date.');
  }

  Future<void> _loadContacts() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    // The list this phone saved last time, at once; the radio's own takes seconds over Bluetooth and then replaces it.
    if (_contacts.isEmpty) {
      final saved = await widget.host.savedContacts();
      if (!mounted) return;
      if (saved.isNotEmpty) {
        setState(() {
          _contacts = saved;
          _loading = false;
          _prefill();
        });
      }
    }
    try {
      final list = await widget.tools.radio.contacts();
      if (!mounted) return;
      setState(() {
        _contacts = list;
        _loading = false;
        _prefill();
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = 'Could not read the contact list from the radio. Check the connection and try again.';
      });
    }
  }

  /// Contact-aware entry: every repeater of the saved route (by name when exactly one contact has that hash, else by the hash
  /// itself: leaving one out would send the trace down a path that does not exist), then the contact itself when it is a
  /// repeater or room.
  void _prefill() {
    final ref = widget.contact;
    if (ref == null || _hops.isNotEmpty) return;
    for (final h in ref.routeHops) {
      final hits = [for (final c in _contacts) if ((c.type == AdvType.repeater || c.type == AdvType.room) && c.publicKeyHex.startsWith(h)) c];
      _hops.add(hits.length == 1 ? TraceStop.fromContact(hits.first) : TraceStop(name: unnamedLabel(h, 'Repeater'), keyHex: h));
    }
    if (_hops.length > maxTraceHops - 1) _hops.removeRange(maxTraceHops - 1, _hops.length);
    if (ref.routeHops.isNotEmpty) _hashSize = traceHashSizeFor(ref.routeHops.first.length ~/ 2);
    if (ref.type == AdvType.repeater || ref.type == AdvType.room) {
      _hops.add(TraceStop(name: ref.name, keyHex: ref.keyHex, type: ref.type, lat: ref.lat, lon: ref.lon));
    }
  }

  List<RadioContact> get _pickable =>
      [for (final c in _contacts) if (c.type == AdvType.repeater || c.type == AdvType.room) c]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  LatLng? get _nextFrom {
    final last = _hops.lastOrNull;
    if (last != null && last.hasPosition) return LatLng(last.lat!, last.lon!);
    final p = context.getInheritedWidgetOfExactType<AppScope>()?.notifier?.phoneFix?.fix;
    return p == null ? null : LatLng(p.lat, p.lon);
  }

  Future<void> _addHop() async {
    final from = _nextFrom;
    final c = await showAppSheet<RadioContact>(
      context,
      detents: const [0.92],
      // Not the hop the path stands at: it cannot be the next one.
      builder: (ctx, sc) => _PickerSheet(contacts: [for (final c in _pickable) if (c.publicKeyHex != _hops.lastOrNull?.keyHex) c], controller: sc, from: from),
    );
    if (c != null && mounted) setState(() => _hops.add(TraceStop.fromContact(c)));
  }

  Future<void> _addFromMap() async {
    final picked = await pickTraceOnMap(context, _pickable, already: [for (final h in _hops) h.name]);
    if (picked == null || !mounted) return;
    setState(() => _hops.addAll(picked.take(maxTraceHops - _hops.length).map(TraceStop.fromContact)));
  }

  Future<void> _run() async {
    setState(() => _viewed = null);
    await _trace.run(
      _path,
      hashSize: _hashSize,
      origin: widget.host.lastPosition,
      known: _contacts,
      tries: 2,
    );
    if (!mounted) return;
    setState(() {});
    showAnswer(this, _answerKey);
  }

  void _toggleCompare(String id) {
    setState(() {
      if (_compare.contains(id)) {
        _compare.remove(id);
      } else {
        if (_compare.length == 2) _compare.removeAt(0);
        _compare.add(id);
      }
      _comparison = null;
    });
  }

  void _doCompare() {
    final items = _trace.store.items;
    TraceResult? find(String id) => items.where((t) => t.id == id).firstOrNull;
    final a = find(_compare.first);
    final last = _trace.last;
    final b = _compare.length == 2 ? find(_compare[1]) : (last != null && last.ok ? last : null);
    if (a == null || b == null) return;
    setState(() => _comparison = compareTraces(a, b));
  }

  @override
  Widget build(BuildContext context) {
    final tools = widget.tools;
    return ToolListener(
      sources: [_trace.changed],
      builder: (context) {
        final t = Theme.of(context);
        final result = _viewed ?? _trace.last;
        final amb = findAmbiguousHops(_hops, _hashSize, _contacts);
        return RefreshIndicator(
          onRefresh: _refreshContacts,
          child: SingleChildScrollView(
            key: const Key('trace-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.xl),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Pick repeaters in order, nearest first. Each one reports how well it heard the packet.', key: const Key('trace-intro'), style: t.textTheme.bodyMedium),
              const ToolHeading('Path'),
              if (_loading)
                const Row(key: Key('trace-loading'), children: [
                  SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                  SizedBox(width: Gap.m),
                  Flexible(child: Text('Reading your radio’s contacts')),
                ])
              else if (_loadError != null) ...[
                NoteCard(_loadError!, kind: NoteKind.problem, title: 'Contacts not read'),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    key: const Key('trace-load-retry'),
                    style: TextButton.styleFrom(minimumSize: const Size(kToolTarget, kToolTarget)),
                    onPressed: _loadContacts,
                    child: const Text('Try again'),
                  ),
                ),
              ] else if (_pickable.isEmpty) ...[
                const NoteCard('Your radio has no repeaters in its contact list yet. Discover nearby nodes finds the ones around you.',
                    key: Key('trace-no-contacts'), title: 'No repeaters yet'),
                Padding(
                  padding: const EdgeInsets.only(top: Gap.s),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      key: const Key('trace-open-discover'),
                      style: FilledButton.styleFrom(minimumSize: const Size(kToolTarget, kToolTarget)),
                      onPressed: () async {
                        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DiscoverScreen()));
                        if (mounted) await _loadContacts();
                      },
                      icon: const Icon(Icons.radar),
                      label: const Text('Open Discover nearby nodes'),
                    ),
                  ),
                ),
              ],
              if (_hops.isEmpty && !_loading && _pickable.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: Gap.s),
                  child: Text('Start with a repeater your radio hears directly.', key: const Key('trace-no-hops'), style: t.textTheme.bodyMedium),
                ),
              for (var i = 0; i < _hops.length; i++) _hopRow(context, i),
              const SizedBox(height: Gap.s),
              Wrap(spacing: Gap.s, runSpacing: Gap.s, children: [
                OutlinedButton.icon(
                  key: const Key('trace-add-hop'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(kToolTarget, kToolTarget)),
                  onPressed: _hops.length >= maxTraceHops || _pickable.isEmpty ? null : _addHop,
                  icon: const Icon(Icons.add),
                  label: Text(_hops.length >= maxTraceHops ? 'Longest path ($maxTraceHops hops)' : 'Add a hop'),
                ),
                OutlinedButton.icon(
                  key: const Key('trace-add-map'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(kToolTarget, kToolTarget)),
                  onPressed: _hops.length >= maxTraceHops || _pickable.isEmpty ? null : _addFromMap,
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('Pick on the map'),
                ),
                if (_hops.isNotEmpty)
                  TextButton.icon(
                    key: const Key('trace-clear-hops'),
                    style: TextButton.styleFrom(minimumSize: const Size(kToolTarget, kToolTarget)),
                    onPressed: () => setState(_hops.clear),
                    icon: const Icon(Icons.clear_all),
                    label: const Text('Clear path'),
                  ),
                TextButton.icon(
                  key: const Key('trace-refresh'),
                  style: TextButton.styleFrom(minimumSize: const Size(kToolTarget, kToolTarget)),
                  onPressed: _loading ? null : _refreshContacts,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh contacts'),
                ),
              ]),
              if (_hops.length > 1)
                AppSwitchListTile(
                  key: const Key('trace-come-back'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Come back the same way'),
                  subtitle: Text(_comeBack
                      ? 'The answer returns through the same repeaters.'
                      : 'Your radio must hear ${_hops.last.name} directly, or nothing comes back.'),
                  value: _comeBack,
                  onChanged: (v) => setState(() => _comeBack = v),
                ),
              const ToolHeading('Path hash size'),
              SegmentedButton<int>(
                key: const Key('trace-hash-size'),
                showSelectedIcon: false,
                style: const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(kToolTarget, kToolTarget))),
                segments: [for (final s in traceHashSizes) ButtonSegment(value: s, enabled: _sizeFits(s), label: Text(pathHashSizeLabel(s)), tooltip: '$s-byte path hashes')],
                selected: {_hashSize},
                onSelectionChanged: (v) => setState(() => _hashSize = v.first),
              ),
              Padding(
                padding: const EdgeInsets.only(top: Gap.s),
                child: Text(
                  _sizeFits(2) ? '2 bytes suits most paths. Repeaters on firmware older than 1.11 need 1 byte.' : 'This path is saved with 1-byte hashes.',
                  style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                ),
              ),
              for (final a in amb)
                Padding(
                  padding: const EdgeInsets.only(top: Gap.s),
                  child: NoteCard(
                    'Hop ${a.index + 1} (${a.stop.name}) shares its ${_hashSize == 1 ? '1-byte' : '$_hashSize-byte'} Short ID with ${a.otherNames.join(', ')}. '
                    '${_hashSize == 1 && _sizeFits(2) ? 'Use 2 bytes to tell them apart.' : 'The answer may come from the other one.'}',
                    key: Key('trace-ambiguous-${a.index}'),
                    kind: NoteKind.info,
                    title: 'Two repeaters, one Short ID',
                  ),
                ),
              const SizedBox(height: Gap.l),
              CooldownButton(
                key: const Key('trace-send'),
                label: 'Send trace',
                icon: Icons.route,
                cooldown: _trace.cooldown,
                busy: _trace.running,
                onPressed: _hops.isEmpty ? null : _run,
              ),
              if (_hops.isEmpty && !_trace.running)
                Padding(
                  padding: const EdgeInsets.only(top: Gap.xs),
                  child: Text('Add a repeater first.', key: const Key('trace-send-why'), style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                ),
              const SizedBox(height: Gap.s),
              AirtimeNote(tools: tools, ms: _trace.estimateAirtimeMs(_hops.isEmpty ? 1 : _path.length, _hashSize), action: 'This trace'),
              const ToolHeading('Result'),
              if (result == null)
                Text('No trace yet.', key: const Key('trace-no-result'), style: t.textTheme.bodyMedium)
              else
                _ResultCard(
                  key: const Key('trace-result'),
                  answerKey: _answerKey,
                  result: result,
                  saved: _trace.store.contains(result.id),
                  onSave: _viewed != null || !result.ok
                      ? null
                      : () async {
                          await _trace.saveLast();
                          if (mounted) setState(() {});
                        },
                ),
              if (result != null && result.hops.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('trace-open-viewer'),
                    style: TextButton.styleFrom(minimumSize: const Size(kToolTarget, kToolTarget)),
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TraceViewerScreen.local(result))),
                    icon: const Icon(Icons.timeline),
                    label: const Text('See it hop by hop'),
                  ),
                ),
              ..._savedSection(context),
            ]),
          ),
        );
      },
    );
  }

  Widget _moveButton(int i, int by) => IconButton(
        key: Key('trace-hop-$i-${by < 0 ? 'up' : 'down'}'),
        tooltip: 'Move hop ${i + 1} ${by < 0 ? 'earlier' : 'later'}',
        constraints: const BoxConstraints(minWidth: kToolTarget, minHeight: kToolTarget),
        onPressed: () => setState(() => _hops.insert(i + by, _hops.removeAt(i))),
        icon: Icon(by < 0 ? Icons.arrow_upward : Icons.arrow_downward),
      );

  Widget _hopRow(BuildContext context, int i) {
    final t = Theme.of(context);
    final h = _hops[i];
    return Semantics(
      container: true,
      label: 'Hop ${i + 1}, ${h.name}${h.hasPosition ? ', position known' : ', position unknown'}',
      child: Padding(
        key: Key('trace-hop-$i'),
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          SizedBox(width: 28, height: 28, child: NumberDot(i + 1)),
          const SizedBox(width: Gap.m),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(h.name, style: t.textTheme.titleSmall),
              if (!h.hasPosition) Text('Position unknown', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
            ]),
          ),
          // Only the moves that are possible: a dead arrow takes the room of the name.
          if (i > 0) _moveButton(i, -1),
          if (i < _hops.length - 1) _moveButton(i, 1),
          IconButton(
            key: Key('trace-hop-$i-remove'),
            tooltip: 'Remove hop ${i + 1}',
            constraints: const BoxConstraints(minWidth: kToolTarget, minHeight: kToolTarget),
            onPressed: () => setState(() => _hops.removeAt(i)),
            icon: const Icon(Icons.close),
          ),
        ]),
      ),
    );
  }

  List<Widget> _savedSection(BuildContext context) {
    final t = Theme.of(context);
    final items = _trace.store.items;
    final last = _trace.last;
    final canCompare = _compare.length == 2 || (_compare.length == 1 && last != null && last.ok && !_compare.contains(last.id));
    return [
      const ToolHeading('Saved traces'),
      if (items.isEmpty)
        Text('Save a trace that worked to compare it with a later one.', key: const Key('trace-no-saved'), style: t.textTheme.bodyMedium)
      else ...[
        for (final s in items) _savedRow(context, s),
        const SizedBox(height: Gap.s),
        FilledButton.icon(
          key: const Key('trace-compare'),
          style: FilledButton.styleFrom(minimumSize: const Size(kToolTarget, kToolTarget)),
          onPressed: canCompare ? _doCompare : null,
          icon: const Icon(Icons.compare_arrows),
          label: Text(_compare.length == 1 ? 'Compare with the latest trace' : 'Compare the two ticked traces'),
        ),
        if (_compare.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: Gap.xs),
            child: Text('Tick two saved traces, or one saved trace to compare with the latest.', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
          ),
      ],
      if (_comparison != null) _ComparisonCard(key: const Key('trace-comparison'), cmp: _comparison!),
    ];
  }

  Widget _savedRow(BuildContext context, TraceResult s) {
    final t = Theme.of(context);
    final units = AppScope.unitsOf(context);
    final chain = '${s.outHops.map((h) => h.stop.name).join(' → ')}${s.cameBackSameWay ? ' and back' : ''}';
    final km = s.totalKm;
    final line = '${s.ok ? 'Worked' : 'No answer'} · ${timeOrShortDateTime(s.at)}${km == null ? '' : ' · ${units.distance(km * 1000)}'}';
    return Semantics(
      container: true,
      label: 'Saved trace. $chain. $line',
      child: Row(key: Key('trace-saved-${s.id}'), children: [
        Checkbox(
          key: Key('trace-saved-${s.id}-tick'),
          value: _compare.contains(s.id),
          onChanged: (_) => _toggleCompare(s.id),
        ),
        Expanded(
          child: InkWell(
            key: Key('trace-saved-${s.id}-open'),
            onTap: () {
              setState(() => _viewed = s);
              showAnswer(this, _answerKey, above: true); // it stands above this list
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kToolTarget),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Gap.xs),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(chain.isEmpty ? 'Empty path' : chain, style: t.textTheme.titleSmall),
                  Text(line, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                ]),
              ),
            ),
          ),
        ),
        IconButton(
          key: Key('trace-saved-${s.id}-delete'),
          tooltip: 'Delete this saved trace',
          constraints: const BoxConstraints(minWidth: kToolTarget, minHeight: kToolTarget),
          onPressed: () async {
            await _trace.store.remove(s.id);
            if (!mounted) return;
            setState(() {
              _compare.remove(s.id);
              _comparison = null;
              if (_viewed?.id == s.id) _viewed = null;
            });
            // One tap deleted it; one tap brings it back.
            if (!context.mounted) return;
            showAppToast(context, 'Saved trace deleted', actionLabel: 'Undo', onAction: () async {
              await _trace.store.save(s);
              if (mounted) setState(() {});
            });
          },
          icon: const Icon(Icons.delete_outline),
        ),
      ]),
    );
  }
}

class _PickerSheet extends StatefulWidget {
  final List<RadioContact> contacts;
  final ScrollController? controller;

  /// Where the packet is before this hop: the last hop, else the phone. The nearest repeaters come first.
  final LatLng? from;
  const _PickerSheet({required this.contacts, this.controller, this.from});

  @override
  State<_PickerSheet> createState() => _PickerSheetState();
}

class _PickerSheetState extends State<_PickerSheet> {
  String _query = '';

  double? _metres(RadioContact c) {
    final from = widget.from;
    return from == null || c.lat == null || c.lon == null ? null : haversineM(from.latitude, from.longitude, c.lat!, c.lon!);
  }

  static String _name(RadioContact c) =>
      c.name.isEmpty ? unnamedLabel(c.publicKeyHex, c.type == AdvType.room ? 'Room server' : 'Repeater') : c.name;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final units = AppScope.unitsOf(context);
    final q = _query.trim().toLowerCase();
    final far = {for (final c in widget.contacts) c: _metres(c)};
    final shown = [
      for (final c in widget.contacts)
        if (q.isEmpty || _name(c).toLowerCase().contains(q) || c.publicKeyHex.toLowerCase().startsWith(q)) c,
    ]..sort((a, b) {
        final x = far[a], y = far[b];
        if (x != null && y != null) return x.compareTo(y);
        if (x != null || y != null) return x == null ? 1 : -1;
        return _name(a).toLowerCase().compareTo(_name(b).toLowerCase());
      });
    return SafeArea(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.s),
          child: Semantics(header: true, child: Text('Choose a repeater', style: t.textTheme.titleMedium)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.s),
          child: TextField(
            key: const Key('trace-picker-search'),
            autocorrect: false,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search by name or ID'),
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        Expanded(
          child: ListView.builder(
            controller: widget.controller,
            key: const Key('trace-picker'),
            padding: const EdgeInsets.only(bottom: Gap.l),
            itemCount: shown.isEmpty ? 1 : shown.length,
            itemBuilder: (context, i) {
              if (shown.isEmpty) return const Padding(padding: EdgeInsets.all(Gap.l), child: Text('No repeater with that name or ID.'));
              final c = shown[i];
              return AppListTile(
                key: Key('trace-pick-${c.publicKeyHex.substring(0, 8)}'),
                minVerticalPadding: Gap.s,
                leading: Icon(c.type == AdvType.room ? Icons.forum_outlined : Icons.cell_tower),
                title: Text(_name(c)),
                subtitle: Text([
                  c.type == AdvType.room ? 'Room server' : 'Repeater',
                  meshId(c.publicKeyHex),
                  if (far[c] != null) units.distance(far[c]!) else if (c.lat == null) 'no position',
                ].join(' · ')),
                onTap: () => Navigator.of(context).pop(c),
              );
            },
          ),
        ),
      ]),
    );
  }
}

class _ResultCard extends StatelessWidget {
  final GlobalKey answerKey;
  final TraceResult result;
  final bool saved;
  final VoidCallback? onSave;
  const _ResultCard({super.key, required this.answerKey, required this.result, required this.saved, required this.onSave});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final units = AppScope.unitsOf(context);
    final mc = MeshSonarColors.of(context);
    final r = result;
    final (NoteKind kind, String title) = switch (r.status) {
      TraceStatus.ok => (NoteKind.good, 'Trace complete'),
      TraceStatus.silent => (NoteKind.info, 'No answer'),
      TraceStatus.refused => (NoteKind.problem, 'The radio refused the trace'),
      TraceStatus.notConnected => (NoteKind.problem, 'No radio'),
      TraceStatus.tooSoon => (NoteKind.info, 'One moment'),
      TraceStatus.invalid => (NoteKind.info, 'Check the path'),
    };
    final note = r.ok
        ? 'Sent ${timeOrShortDateTime(r.at)}${r.elapsed == null ? '' : ', answered in ${(r.elapsed!.inMilliseconds / 1000).toStringAsFixed(1)} s'}. ${r.detail == null ? '' : ' ${r.detail}'}'
        : '${r.detail ?? ''}${r.status == TraceStatus.silent ? ' Try a shorter path.' : ''}';
    // The way back runs through the same repeaters: the map and the distance show the way out once.
    final out = r.outHops;
    final start = (r.originLat != null && r.originLon != null) ? LatLng(r.originLat!, r.originLon!) : null;
    final pins = <MapPin>[
      if (start != null) MapPin(point: start, label: 'Your position', role: 'companion'),
      for (var i = 0; i < out.length; i++)
        if (out[i].stop.hasPosition)
          MapPin(point: LatLng(out[i].stop.lat!, out[i].stop.lon!), label: 'Hop ${i + 1}, ${out[i].stop.name}', n: i + 1),
    ];
    final lines = <MapLine>[];
    LatLng? prev = start;
    for (final h in out) {
      if (!h.stop.hasPosition) continue;
      final p = LatLng(h.stop.lat!, h.stop.lon!);
      if (prev != null) lines.add(MapLine([prev, p], mc.forPing(heard: h.snrDb != null, snr: h.snrDb)));
      prev = p;
    }
    final unplaced = [for (final h in out) if (!h.stop.hasPosition) h.stop.name];
    // MAP slice 5: the ONE path (numbered, named, solid certain / dashed likely). An ambiguous hash is a likely hop.
    final pathSpec = PathSpec(hops: [
      for (var i = 0; i < out.length; i++)
        PathHop(
          n: i + 1,
          name: out[i].stop.name,
          lat: out[i].stop.hasPosition ? out[i].stop.lat : null,
          lon: out[i].stop.hasPosition ? out[i].stop.lon : null,
          certainty: out[i].ambiguous ? PathCertainty.likely : PathCertainty.certain,
        ),
    ]);
    final km = r.totalKm;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      KeyedSubtree(key: answerKey, child: NoteCard(note, kind: kind, title: title)),
      if (r.ok) ...[
        const SizedBox(height: Gap.m),
        for (var i = 0; i < r.hops.length; i++) ...[
          if (i > 0 && i == out.length) Padding(padding: const EdgeInsets.only(top: Gap.s), child: Text('Way back', key: const Key('trace-way-back'), style: t.textTheme.labelLarge?.copyWith(color: t.colorScheme.onSurfaceVariant))),
          _hopResult(context, i, r.hops[i], units),
        ],
        Padding(
          padding: const EdgeInsets.only(top: Gap.s),
          child: Semantics(
            container: true,
            label: 'Heard back at ${fmtSnr(r.finalSnrDb)}',
            excludeSemantics: true,
            child: Row(key: const Key('trace-final'), children: [
              const Icon(Icons.keyboard_return, size: 20),
              const SizedBox(width: Gap.s),
              Expanded(child: Text('Heard back at ${fmtSnr(r.finalSnrDb)}', style: t.textTheme.titleSmall)),
            ]),
          ),
        ),
        if (km != null)
          Padding(
            padding: const EdgeInsets.only(top: Gap.xs),
            child: Text(
              'Distance ${units.distance(km * 1000)}${r.distancePartial ? ' (partial: ${unplaced.join(', ')} ${unplaced.length == 1 ? 'has' : 'have'} no known position)' : ''}',
              key: const Key('trace-total'),
              style: t.textTheme.bodyMedium,
            ),
          ),
        if (km == null && unplaced.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: Gap.xs),
            child: Text('No distance: ${unplaced.join(', ')} ${unplaced.length == 1 ? 'has' : 'have'} no known position.', key: const Key('trace-total'), style: t.textTheme.bodyMedium),
          ),
        const SizedBox(height: Gap.m),
        ToolMap(
          pins: pins,
          lines: lines,
          path: pathSpec,
          pathPins: [if (start != null) pins.first],
          semanticLabel: pins.isEmpty
              ? 'No positions are known for this path, so there is no map.'
              : 'Map of the path: ${out.length} ${out.length == 1 ? 'hop' : 'hops'}${km == null ? '' : ', ${units.distance(km * 1000)} in total'}${unplaced.isEmpty ? '' : '. Not on the map, position unknown: ${unplaced.join(', ')}'}.',
        ),
        const SizedBox(height: Gap.s),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: saved
              ? const Row(mainAxisSize: MainAxisSize.min, key: Key('trace-saved-note'), children: [Icon(Icons.bookmark, size: 20), SizedBox(width: Gap.s), Text('Saved')])
              : OutlinedButton.icon(
                  key: const Key('trace-save'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(kToolTarget, kToolTarget)),
                  onPressed: onSave,
                  icon: const Icon(Icons.bookmark_add_outlined),
                  label: const Text('Save this trace'),
                ),
        ),
      ],
    ]);
  }

  Widget _hopResult(BuildContext context, int i, TraceHopResult h, Units units) {
    final t = Theme.of(context);
    final dist = h.distanceKm == null ? null : units.distance(h.distanceKm! * 1000);
    final text = 'Hop ${i + 1}, ${h.stop.name}. Heard it at ${fmtSnr(h.snrDb)}.'
        '${dist == null ? '' : ' $dist from the previous point.'}${h.ambiguous ? ' Another repeater also fits.' : ''}';
    return Semantics(
      container: true,
      label: text,
      excludeSemantics: true,
      child: Padding(
        key: Key('trace-result-hop-$i'),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 28, height: 28, child: NumberDot(i + 1)),
          const SizedBox(width: Gap.m),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(h.stop.name, style: t.textTheme.titleSmall),
              Text('Heard at ${fmtSnr(h.snrDb)}', style: t.textTheme.bodyMedium),
              if (dist != null) Text('$dist from the previous point', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              if (h.ambiguous)
                Row(children: [
                  Icon(Icons.warning_amber_rounded, size: 18, color: MeshSonarColors.of(context).warning),
                  const SizedBox(width: Gap.xs),
                  const Flexible(child: Text('Another repeater also fits this hop')),
                ]),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _ComparisonCard extends StatelessWidget {
  final TraceComparison cmp;
  const _ComparisonCard({super.key, required this.cmp});

  static String _delta(double? d) {
    if (d == null) return 'no comparison';
    if (d.abs() < 0.5) return 'about the same (${fmtDb(d)})';
    return d > 0 ? 'better by ${fmtDb(d.abs())}' : 'worse by ${fmtDb(d.abs())}';
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final deltas = cmp.deltas;
    final fin = cmp.finalA == null || cmp.finalB == null ? null : cmp.finalB! - cmp.finalA!;
    return Padding(
      padding: const EdgeInsets.only(top: Gap.m),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Comparison: ${timeOrShortDateTime(cmp.a.at)} and ${timeOrShortDateTime(cmp.b.at)}', style: t.textTheme.titleSmall),
        if (!cmp.sameChain)
          const Padding(
            padding: EdgeInsets.only(top: Gap.s),
            child: NoteCard('These two traces went through different repeaters. Only the repeaters in the second trace are compared.', kind: NoteKind.info, title: 'Different chains'),
          ),
        for (var i = 0; i < cmp.rows.length; i++)
          Semantics(
            container: true,
            excludeSemantics: true,
            label: '${cmp.rows[i].name}: first ${fmtSnr(cmp.rows[i].snrA)}, second ${fmtSnr(cmp.rows[i].snrB)}, ${_delta(deltas[i])}',
            child: Padding(
              key: Key('trace-cmp-row-$i'),
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(cmp.rows[i].name, style: t.textTheme.titleSmall),
                Text('First ${fmtSnr(cmp.rows[i].snrA)}'),
                Text('Second ${fmtSnr(cmp.rows[i].snrB)}'),
                Text(_delta(deltas[i]), style: t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        Semantics(
          container: true,
          excludeSemantics: true,
          label: 'Heard back: first ${fmtSnr(cmp.finalA)}, second ${fmtSnr(cmp.finalB)}, ${_delta(fin)}',
          child: Padding(
            key: const Key('trace-cmp-final'),
            padding: const EdgeInsets.only(top: Gap.xs),
            child: Text('Heard back: first ${fmtSnr(cmp.finalA)}, second ${fmtSnr(cmp.finalB)}, ${_delta(fin)}', style: t.textTheme.bodyMedium),
          ),
        ),
      ]),
    );
  }
}
