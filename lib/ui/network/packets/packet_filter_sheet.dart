// The Packets filter sheet (AZ-3.2), built for a thumb: tall sheet, big chips, Apply / Clear pinned at the bottom.
// Every `/v1/packets` filter (type, route, observer, node or prefix, hash, channel, scope, hops, SNR, source ours /
// outside), the filter-language text field with suggestions from `GET /v1/filters/fields` (or the built-in copy) and
// the mistake shown under it with its position, and saved filters stored on the device.
// Website twin: the filter box of `/packets`.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/v1/packets_api.dart';
import '../../../core/v1/saved_packet_filters.dart';
import '../../../core/v1/seen_names.dart';
import '../../design/adaptive_tiles.dart' show largeAccessibilityText;
import '../../design/app_surfaces.dart' show showAppSheet;
import '../../design/app_type.dart';
import '../../theme.dart';
import '../../../radio/path_tools.dart' show unnamedLabel;
import '../../settings/settings_kit.dart' show segmentLabel;

/// Finds nodes or observers by a part of their name: (id, name), best first.
typedef NameSearch = Future<List<(String id, String name)>> Function(String text);

/// What the sheet hands back: the filter and, when a saved filter carried one, its window.
typedef PacketFilterResult = ({PacketFilter filter, String? window});

Future<PacketFilterResult?> showPacketFilterSheet(
  BuildContext context, {
  required PacketFilter filter,
  required FilterCatalogue catalogue,
  required SavedPacketFilterStore store,
  String? window,
  NameSearch? findNode,
  NameSearch? findObserver,
}) =>
    showAppSheet<PacketFilterResult>(
      context,
      detents: const [0.92],
      builder: (_, controller) => PacketFilterSheet(filter: filter, catalogue: catalogue, store: store, window: window, controller: controller, findNode: findNode, findObserver: findObserver),
    );

class PacketFilterSheet extends StatefulWidget {
  final PacketFilter filter;
  final FilterCatalogue catalogue;
  final SavedPacketFilterStore store;
  final String? window;

  /// The sheet's scroll controller (so a drag on the list scrolls it before it moves the sheet).
  final ScrollController? controller;
  /// The search behind the Node and Observer fields; null = only an exact key is taken.
  final NameSearch? findNode, findObserver;
  const PacketFilterSheet(
      {super.key, required this.filter, required this.catalogue, required this.store, this.window, this.controller, this.findNode, this.findObserver});

  @override
  State<PacketFilterSheet> createState() => _PacketFilterSheetState();
}

class _PacketFilterSheetState extends State<PacketFilterSheet> {
  late PacketFilter _f = widget.filter;
  late final TextEditingController _text = TextEditingController(text: widget.filter.text);
  final TextEditingController _node = TextEditingController();
  final TextEditingController _observer = TextEditingController();
  late final TextEditingController _hash = TextEditingController(text: widget.filter.hash ?? '');
  List<(String, String)> _nodesFound = const [], _observersFound = const [];
  Timer? _searching;
  int _searchGen = 0;
  final TextEditingController _channel = TextEditingController();
  final TextEditingController _saveName = TextEditingController();
  String? _saveError;
  late final TextEditingController _scope = TextEditingController(text: widget.filter.scope ?? '');
  String? _nodeError, _observerError, _hashError, _channelError, _scopeError;
  List<SavedPacketFilter> _saved = const [];

  /// The less-used filters (route, signal, node, observer, hash, scope, the filter language) sit behind "More filters";
  /// open from the start when one of them is already set.
  late bool _more = _advancedSet(widget.filter);

  /// The kinds people look for first; the others are under "More filters".
  static const _commonTypes = {'ADVERT', 'GRP_TXT', 'TXT_MSG', 'TRACE'};

  static bool _advancedSet(PacketFilter f) =>
      f.types.any((e) => !_commonTypes.contains(e)) ||
      f.routes.isNotEmpty ||
      f.snrMin != null ||
      f.snrMax != null ||
      f.nodes.isNotEmpty ||
      f.prefix != null ||
      f.observers.isNotEmpty ||
      (f.hash ?? '').isNotEmpty ||
      (f.scope ?? '').isNotEmpty ||
      f.text.trim().isNotEmpty;

  /// Something typed in an "add" field but not added yet is added now (build 76: Apply used to drop it silently).
  /// False when what was typed is not valid; the field then shows why.
  bool _addPending() {
    if (_node.text.trim().isNotEmpty) _addNode();
    if (_observer.text.trim().isNotEmpty) _addObserver();
    if (_channel.text.trim().isNotEmpty) _addChannel();
    return _nodeError == null && _observerError == null && _channelError == null;
  }

  static const _hopsTop = 16.0;
  static const _snrLow = -20.0, _snrHigh = 15.0;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
    widget.store.load().then((v) {
      if (mounted) setState(() => _saved = v);
    });
  }

  @override
  void dispose() {
    _searching?.cancel();
    for (final c in [_text, _node, _observer, _hash, _channel, _scope, _saveName]) {
      c.dispose();
    }
    super.dispose();
  }

  FilterError? get _textError => filterError(_text.text, catalogue: widget.catalogue);

  /// The sheet's state as a filter, or null when a field has a mistake.
  PacketFilter? _collect() {
    final h = _hash.text.trim().toLowerCase();
    final s = _scope.text.trim();
    setState(() {
      _hashError = h.isEmpty || RegExp(r'^[0-9a-f]{8,16}$').hasMatch(h) ? null : 'A packet ID is 8 to 16 letters and digits, 0 to 9 and a to f.';
      _scopeError = s.isEmpty || RegExp(r'^(#[^\s,]{1,31}|unscoped|unmatched)$').hasMatch(s) ? null : 'Write the region as #name.';
    });
    if (_hashError != null || _scopeError != null || _textError != null) return null;
    return _f.copyWith(hash: h.isEmpty ? null : h, clearHash: h.isEmpty, scope: s.isEmpty ? null : s, clearScope: s.isEmpty, text: _text.text.trim());
  }

  static const _suggested = 4;

  /// While a name is typed: the best matches, as chips under the field.
  void _search(String text, {required bool node}) {
    _searching?.cancel();
    final gen = ++_searchGen;
    final find = node ? widget.findNode : widget.findObserver;
    void show(List<(String, String)> found) => setState(() => node ? _nodesFound = found : _observersFound = found);
    if (find == null || text.trim().length < 2) return show(const []);
    _searching = Timer(const Duration(milliseconds: 300), () async {
      List<(String, String)> found;
      try {
        found = await find(text.trim());
      } catch (_) {
        found = const []; // no connection: a full key still works
      }
      if (mounted && gen == _searchGen) show(found);
    });
  }

  void _pick((String, String) e, {required bool node}) {
    _searchGen++;
    SeenNames.put(e.$1, e.$2);
    setState(() {
      if (node) {
        _f = _f.copyWith(nodes: {..._f.nodes, e.$1}.take(20).toList());
        _nodeError = null;
        _nodesFound = const [];
        _node.clear();
      } else {
        _f = _f.copyWith(observers: {..._f.observers, e.$1}.take(20).toList());
        _observerError = null;
        _observersFound = const [];
        _observer.clear();
      }
    });
  }

  /// The one the typed name can only mean: the same name, or the only match.
  static (String, String)? _meant(List<(String, String)> found, String typed) {
    final same = [for (final e in found) if (e.$2.toLowerCase() == typed.toLowerCase()) e];
    return same.length == 1 ? same.single : (found.length == 1 ? found.single : null);
  }

  Widget _matches(List<(String, String)> found, {required bool node}) => Wrap(spacing: Gap.s, children: [
        for (final e in found.take(_suggested))
          ActionChip(key: Key('filter-found-${e.$1}'), avatar: const Icon(Icons.add, size: 18), label: Text(e.$2), onPressed: () => _pick(e, node: node)),
      ]);

  void _addNode() {
    final meant = _meant(_nodesFound, _node.text.trim());
    if (meant != null) return _pick(meant, node: true);
    final v = _node.text.trim().toLowerCase();
    setState(() {
      if (RegExp(r'^[0-9a-f]{64}$').hasMatch(v)) {
        _f = _f.copyWith(nodes: {..._f.nodes, v}.take(20).toList());
        _nodeError = null;
        _node.clear();
      } else if (RegExp(r'^([0-9a-f]{2}){1,3}$').hasMatch(v)) {
        _f = _f.copyWith(prefix: v);
        _nodeError = null;
        _node.clear();
      } else {
        _nodeError = widget.findNode == null ? 'Write a full node key (64 characters) or a Short ID (2, 4 or 6 characters).' : 'Pick a name from the list, or write a full key or a Short ID (2, 4 or 6 characters).';
      }
    });
  }

  void _addObserver() {
    final meant = _meant(_observersFound, _observer.text.trim());
    if (meant != null) return _pick(meant, node: false);
    final v = _observer.text.trim();
    setState(() {
      if (RegExp(r'^([0-9a-fA-F]{64}|[A-Za-z0-9_-]+:[A-Za-z0-9_.:-]{1,140})$').hasMatch(v)) {
        final id = RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(v) ? v.toLowerCase() : v;
        _f = _f.copyWith(observers: {..._f.observers, id}.take(20).toList());
        _observerError = null;
        _observer.clear();
      } else {
        _observerError = widget.findObserver == null ? 'Write a full observer key (64 characters).' : 'Pick a name from the list, or write a full observer key.';
      }
    });
  }

  void _addChannel() {
    var v = _channel.text.trim();
    if (v.startsWith('#')) v = 'tag:${v.substring(1)}';
    if (v.toLowerCase() == 'public') v = 'public';
    setState(() {
      if (RegExp(r'^(public|tag:[^\s/,]{1,64}|enc:[0-9a-f]{2})$').hasMatch(v)) {
        _f = _f.copyWith(channels: {..._f.channels, v});
        _channelError = null;
        _channel.clear();
      } else {
        _channelError = 'Write a #hashtag. For a private channel, enc: and its 2-character ID.';
      }
    });
  }

  void _insertSuggestion(String word, String partial) {
    final sel = _text.selection;
    final cursor = sel.isValid ? sel.baseOffset : _text.text.length;
    final before = _text.text.substring(0, cursor - partial.length);
    final after = _text.text.substring(cursor);
    final ins = '$word ';
    _text.value = TextEditingValue(text: '$before$ins$after', selection: TextSelection.collapsed(offset: before.length + ins.length));
  }

  Future<void> _save() async {
    final f = _collect();
    final name = _saveName.text.trim();
    if (f == null) return;
    if (name.isEmpty) {
      setState(() => _saveError = 'Give the filter a name.');
      return;
    }
    await widget.store.save(SavedPacketFilter(name, f, window: widget.window));
    if (!mounted) return;
    setState(() {
      _saved = widget.store.items;
      _saveError = null;
      _saveName.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final err = _textError;
    final sel = _text.selection;
    final sug = filterSuggestions(_text.text, sel.isValid ? sel.baseOffset : _text.text.length, catalogue: widget.catalogue);
    final hops = RangeValues((_f.hopsMin ?? 0).toDouble(), (_f.hopsMax ?? _hopsTop).toDouble().clamp(0, _hopsTop));
    final snr = RangeValues((_f.snrMin ?? _snrLow).clamp(_snrLow, _snrHigh), (_f.snrMax ?? _snrHigh).clamp(_snrLow, _snrHigh));
    Widget chips(List<Widget> c) => Wrap(spacing: Gap.s, runSpacing: Gap.s, children: c);
    Widget type(String e) => FilterChip(
          key: Key('filter-type-$e'),
          label: Text(packetTypeLabel(e)),
          selected: _f.types.contains(e),
          onSelected: (v) => setState(() => _f = _f.copyWith(types: v ? {..._f.types, e} : ({..._f.types}..remove(e)))),
        );
    return Column(
      key: const Key('packet-filter-sheet'),
      children: [
        Expanded(
          child: ListView(
            controller: widget.controller,
            padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.l),
            children: [
              Text('Filter packets', style: t.textTheme.titleLarge),
              if (_saved.isNotEmpty) ...[
                _title(context, 'Saved filters'),
                chips([
                  for (final s in _saved)
                    InputChip(
                      key: ValueKey('saved-filter-${s.name}'),
                      label: Text(s.name),
                      onPressed: () => Navigator.pop(context, (filter: s.filter, window: s.window)),
                      onDeleted: () async {
                        await widget.store.remove(s.name);
                        if (mounted) setState(() => _saved = widget.store.items);
                      },
                      deleteButtonTooltipMessage: 'Delete ${s.name}',
                    ),
                ]),
              ],
              _title(context, 'Kind of packet'),
              chips([
                for (final e in packetTypeWireNames.values)
                  if (_commonTypes.contains(e)) type(e),
              ]),
              _title(context, 'Channel'),
              chips([
                FilterChip(
                  key: const Key('filter-channel-public'),
                  label: const Text('Public'),
                  selected: _f.channels.contains('public'),
                  onSelected: (v) => setState(() => _f = _f.copyWith(channels: v ? {..._f.channels, 'public'} : ({..._f.channels}..remove('public')))),
                ),
                for (final c in _f.channels.where((c) => c != 'public'))
                  InputChip(label: Text(c.startsWith('tag:') ? '#${c.substring(4)}' : c), onDeleted: () => setState(() => _f = _f.copyWith(channels: {..._f.channels}..remove(c)))),
              ]),
              const SizedBox(height: Gap.s),
              _entry(context, _channel, 'filter-channel', '#hashtag', _channelError, _addChannel),
              _title(context, 'Heard by'),
              SegmentedButton<PacketSourceFilter>(
                key: const Key('filter-source'),
                segments: [
                  ButtonSegment(value: PacketSourceFilter.all, label: segmentLabel('Everyone')),
                  ButtonSegment(value: PacketSourceFilter.ours, label: segmentLabel('MeshSonar')),
                  ButtonSegment(value: PacketSourceFilter.outside, label: segmentLabel('Others')),
                ],
                selected: {_f.source},
                onSelectionChanged: (v) => setState(() => _f = _f.copyWith(source: v.first)),
              ),
              _title(context, 'Hops'),
              RangeSlider(
                key: const Key('filter-hops'),
                values: hops,
                min: 0,
                max: _hopsTop,
                divisions: _hopsTop.toInt(),
                labels: RangeLabels('${hops.start.round()}', hops.end >= _hopsTop ? 'any' : '${hops.end.round()}'),
                onChanged: (v) => setState(() => _f = _f.copyWith(
                      hopsMin: v.start <= 0 ? null : v.start.round(),
                      clearHopsMin: v.start <= 0,
                      hopsMax: v.end >= _hopsTop ? null : v.end.round(),
                      clearHopsMax: v.end >= _hopsTop,
                    )),
              ),
              Text(_f.hopsMin == null && _f.hopsMax == null ? 'Any number of hops' : 'From ${_f.hopsMin ?? 0} to ${_f.hopsMax ?? 'any'} hops', style: t.textTheme.bodySmall),
              const SizedBox(height: Gap.m),
              // One 48 pt row: the filters most people never need stay out of the way until asked for.
              Semantics(
                button: true,
                child: InkWell(
                  key: const Key('filter-more'),
                  onTap: () => setState(() => _more = !_more),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                          Text('More filters', style: t.textTheme.titleSmall),
                          Text('Other kinds, route, signal, node, observer, packet ID, region', style: t.textTheme.bodySmall),
                        ]),
                      ),
                      Icon(_more ? Icons.expand_less : Icons.expand_more),
                    ]),
                  ),
                ),
              ),
              if (_more) ...[
              _title(context, 'Other kinds of packet'),
              chips([
                for (final e in packetTypeWireNames.values)
                  if (!_commonTypes.contains(e)) type(e),
              ]),
              _title(context, 'How it was sent'),
              chips([
                for (final r in packetRouteWireNames)
                  FilterChip(
                    key: Key('filter-route-$r'),
                    label: Text(packetRouteLabel(r)),
                    selected: _f.routes.contains(r),
                    onSelected: (v) => setState(() => _f = _f.copyWith(routes: v ? {..._f.routes, r} : ({..._f.routes}..remove(r)))),
                  ),
              ]),
              _title(context, 'Best signal (SNR)'),
              RangeSlider(
                key: const Key('filter-snr'),
                values: snr,
                min: _snrLow,
                max: _snrHigh,
                divisions: (_snrHigh - _snrLow).toInt(),
                labels: RangeLabels('${snr.start.round()} dB', '${snr.end.round()} dB'),
                onChanged: (v) => setState(() => _f = _f.copyWith(
                      snrMin: v.start <= _snrLow ? null : v.start.roundToDouble(),
                      clearSnrMin: v.start <= _snrLow,
                      snrMax: v.end >= _snrHigh ? null : v.end.roundToDouble(),
                      clearSnrMax: v.end >= _snrHigh,
                    )),
              ),
              Text(_f.snrMin == null && _f.snrMax == null ? 'Any signal strength' : 'From ${_f.snrMin?.round() ?? 'any'} to ${_f.snrMax?.round() ?? 'any'} dB', style: t.textTheme.bodySmall),
              _title(context, 'Node'),
              _entry(context, _node, 'filter-node', 'Name, key or Short ID', _nodeError, _addNode, onChanged: (v) => _search(v, node: true)),
              _matches(_nodesFound, node: true),
              chips([
                for (final n in _f.nodes)
                  InputChip(label: Text(SeenNames.of(n) ?? unnamedLabel(n, 'Node')), onDeleted: () => setState(() => _f = _f.copyWith(nodes: [..._f.nodes]..remove(n)))),
                if (_f.prefix != null) InputChip(label: Text('Hop ${_f.prefix}'), onDeleted: () => setState(() => _f = _f.copyWith(clearPrefix: true))),
              ]),
              _title(context, 'Observer'),
              _entry(context, _observer, 'filter-observer', 'Name or key', _observerError, _addObserver, onChanged: (v) => _search(v, node: false)),
              _matches(_observersFound, node: false),
              chips([
                for (final o in _f.observers)
                  InputChip(label: Text(SeenNames.of(o) ?? (o.length > 14 ? '${o.substring(0, 10)}…' : o)), onDeleted: () => setState(() => _f = _f.copyWith(observers: [..._f.observers]..remove(o)))),
              ]),
              _title(context, 'Packet ID'),
              TextField(
                key: const Key('filter-hash'),
                controller: _hash,
                style: AppType.mono.copyWith(fontSize: 16),
                decoration: InputDecoration(hintText: '8 to 16 characters', errorText: _hashError, border: const OutlineInputBorder()),
              ),
              _title(context, 'Region'),
              chips([
                for (final (v, label) in const [('unscoped', 'No region'), ('unmatched', 'Unknown region')])
                  FilterChip(
                    key: Key('filter-scope-$v'),
                    label: Text(label),
                    selected: _scope.text.trim() == v,
                    onSelected: (on) => setState(() => _scope.text = on ? v : ''),
                  ),
              ]),
              const SizedBox(height: Gap.s),
              TextField(
                key: const Key('filter-scope'),
                controller: _scope,
                decoration: InputDecoration(hintText: '#name', errorText: _scopeError, border: const OutlineInputBorder()),
              ),
              _title(context, 'Write your own filter'),
              TextField(
                key: const Key('filter-text'),
                controller: _text,
                minLines: 1,
                maxLines: 4,
                maxLength: widget.catalogue.maxLength,
                autocorrect: false,
                enableSuggestions: false,
                style: AppType.mono.copyWith(fontSize: 16),
                decoration: InputDecoration(
                  hintText: widget.catalogue.examples.isEmpty ? 'type = ADVERT and hops >= 2' : widget.catalogue.examples.first,
                  errorText: err == null ? null : '${err.toString()} (at character ${err.at + 1})',
                  errorMaxLines: 3,
                  border: const OutlineInputBorder(),
                ),
              ),
              if (sug.words.isNotEmpty)
                SizedBox(
                  height: 48,
                  child: ListView(
                    key: const Key('filter-suggestions'),
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final w in sug.words.take(12))
                        Padding(
                          padding: const EdgeInsets.only(right: Gap.s),
                          child: ActionChip(key: ValueKey('filter-suggest-$w'), label: Text(w), onPressed: () => _insertSuggestion(w, sug.partial)),
                        ),
                    ],
                  ),
                ),
              for (final ex in widget.catalogue.examples.take(3))
                TextButton(
                  style: TextButton.styleFrom(alignment: Alignment.centerLeft),
                  onPressed: () => _text.text = ex,
                  child: Text(ex, style: AppType.mono.copyWith(fontSize: 14)),
                ),
              ],
              // Nothing picked yet: nothing to save.
              if (_more || !_f.isEmpty) ...[
              _title(context, 'Save this filter on the phone'),
              _entry(context, _saveName, 'filter-save-name', 'Name, e.g. Traces near me', _saveError, () => unawaited(_save()), icon: Icons.bookmark_add_outlined, tip: 'Save'),
              ],
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.s),
            // Two thumb-sized buttons across the sheet: the main one is wide and says what it does. At the largest text they
            // stand under each other, the main one first.
            child: Builder(builder: (context) {
              final clear = OutlinedButton(
                key: const Key('filter-clear'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
                onPressed: () => Navigator.pop(context, (filter: PacketFilter.none, window: null)),
                child: const Text('Clear all'),
              );
              final show = FilledButton(
                key: const Key('filter-apply'),
                style: FilledButton.styleFrom(minimumSize: const Size(64, 48)),
                onPressed: () {
                  final pending = _addPending();
                  final f = _collect();
                  if (!pending || f == null) {
                    // The mistake may be in the folded part: open it so the message under the field shows.
                    setState(() => _more = true);
                    return;
                  }
                  Navigator.pop(context, (filter: f, window: null));
                },
                child: const Text('Show packets'),
              );
              return largeAccessibilityText(context)
                  ? Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [show, const SizedBox(height: Gap.xs), clear])
                  : Row(children: [clear, const SizedBox(width: Gap.s), Expanded(child: show)]);
            }),
          ),
        ),
      ],
    );
  }

  Widget _title(BuildContext context, String s) => Padding(
        padding: const EdgeInsets.only(top: Gap.l, bottom: Gap.s),
        child: Semantics(header: true, child: Text(s, style: Theme.of(context).textTheme.titleSmall)),
      );

  Widget _entry(BuildContext context, TextEditingController c, String key, String hint, String? error, VoidCallback onAdd,
          {IconData icon = Icons.add_circle_outline, String tip = 'Add', ValueChanged<String>? onChanged}) =>
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextField(
              key: Key(key),
              controller: c,
              autocorrect: false,
              onChanged: onChanged,
              onSubmitted: (_) => onAdd(),
              decoration: InputDecoration(hintText: hint, errorText: error, errorMaxLines: 2, border: const OutlineInputBorder()),
            ),
          ),
          IconButton(key: Key('$key-add'), tooltip: tip, icon: Icon(icon), onPressed: onAdd),
        ],
      );
}
