// Network > Packets > List (AZ-3.2). Website twin: `/packets` (with the same query: `?type=&route=&observer=&node=
// &hash=&channel=&scope=&source=&filter=&window=`), and `/tools/decode` for "Packet decoder".
//
// - Network: `GET /v1/packets` grouped by hash (observer count and best SNR on each row, tap the arrow for the
//   observations), cursor paging with infinite scroll and no row cap, pull to refresh, live updates (newer rows every
//   [PacketListView.pollEvery]) with pause / resume, time-window chips, every filter in a thumb-sized sheet, active
//   filter chips, saved filters, and a share link of the list state.
// - My radio (when a radio is connected): the packets the radio heard this session (the Rx log), decoded on the phone.
// - Server states: `/v1` live; not live (today's `region-packets`, with a banner naming the filters it cannot apply);
//   offline (the stored copy with "Offline - as of", or a plain no-connection view with Retry).
// - Battery: no polling while the list is not on screen (TickerMode), the app is in the background, live is paused,
//   or the battery mode is Saver (pull to refresh still works).
import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/network_request.dart';
import '../../../core/power_profile.dart';
import '../../../core/v1/channels_api.dart' show isNoPacketFeed;
import '../../../core/v1/local_decoder.dart';
import '../../../core/v1/my_radio_packets.dart';
import '../../../core/v1/network_api.dart' show NetworkReadSource;
import '../../../core/v1/nodes_api.dart' show NodeQuery, nodesApiFactory;
import '../../../core/v1/packets_api.dart';
import '../../../radio/tools/rx_log.dart';
import '../../region/region_common.dart' show RegionOfflineAsOf, RegionOfflineEmpty;
import '../../theme.dart';
import '../keep_loaded.dart';
import 'decode_packet_screen.dart';
import 'packet_context.dart';
import 'packet_detail_screen.dart';
import 'packet_filter_sheet.dart';
import 'packet_ui.dart';
import 'who_heard.dart';
import '../../design/adaptive_tiles.dart';
import '../../design/app_surfaces.dart' show showAppToast;

/// The window chips, in order (the contract's list windows without 3h). 30d and 60d need a narrowing filter (contract 3.3).
final List<String> packetWindowChips = [for (final w in packetWindows.keys) if (w != '3h') w];

/// A link's window as this list has it: older links ask for 90 or 400 days, and packets stay 60.
String? _keptWindow(String? w) => w == '90d' || w == '400d' ? '60d' : (packetWindows.containsKey(w) ? w : null);

enum _Load { loading, ready, error }


class PacketListView extends StatefulWidget {
  final String baseUrl;
  final String regionSlug;

  /// The request that opened the list (filters and window from a link); null = defaults.
  final NetworkRequest? request;

  /// Test seams.
  final PacketsApi? api;
  final RxLog? radioLog;
  final DateTime Function()? clock;
  final Duration pollEvery;
  const PacketListView({
    super.key,
    required this.baseUrl,
    required this.regionSlug,
    this.request,
    this.api,
    this.radioLog,
    this.clock,
    this.pollEvery = const Duration(seconds: 15),
  });

  @override
  State<PacketListView> createState() => _PacketListViewState();
}

class _PacketListViewState extends State<PacketListView> with WidgetsBindingObserver {
  late final PacketsApi _api = widget.api ?? packetsApiFactory(widget.baseUrl);
  late PacketFilter _filter = widget.request?.listFilter ?? PacketFilter.none;
  late PacketWindow _window = _windowOf(widget.request);
  final ScrollController _scroll = ScrollController();

  // Network list
  List<PacketListRow> _rows = const [];
  String? _next, _prev;
  bool _legacy = false;
  DateTime? _asOf;
  List<String> _unapplied = const [];
  String? _statusNote;

  /// The server said no packet feed covers this scope (`no_packet_feed`): its sentence, shown as a plain card.
  String? _noFeedReason;
  bool? _nodeTrusted;
  _Load _load = _Load.loading;
  V1Error? _error;
  bool _loadingMore = false, _moreFailed = false;

  /// The server asked for a pause (429 or 503 with a wait): no live polling before this.
  DateTime? _pollNotBefore;
  bool _pollFailed = false;
  int _gen = 0;
  final Map<String, Future<List<PacketObservation>>> _expanded = {};
  FilterCatalogue? _catalogue;

  // Live and visibility
  bool _live = true;
  bool _visible = true;
  bool _foreground = true;
  Timer? _timer;
  bool _inFlight = false;

  // My radio
  bool _mine = false;

  /// A tap on 30d or 60d without a narrowing filter: the line that says why it did nothing.
  bool _longHint = false;
  StreamSubscription<void>? _radioSub;
  List<LocalChannelKey> _keys = const [];

  static PacketWindow _windowOf(NetworkRequest? r) {
    final w = _keptWindow(r?.window);
    if (w != null) return PacketWindow.named(w);
    if (r?.since != null) return PacketWindow.range(r!.since!, r.until);
    return PacketWindow.defaultWindow;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PowerProfile.addListener(_onPower);
    _scroll.addListener(_onScroll);
    unawaited(_reload());
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final k = await packetHashtagKeys(context);
      if (mounted) setState(() => _keys = k);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final v = TickerMode.valuesOf(context).enabled;
    if (v != _visible) {
      _visible = v;
      _sync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    final fg = s == AppLifecycleState.resumed;
    if (fg == _foreground) return;
    _foreground = fg;
    _sync();
  }

  void _onPower() {
    if (mounted) setState(_sync);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    PowerProfile.removeListener(_onPower);
    _timer?.cancel();
    _radioSub?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  bool get _saver => PowerProfile.current.mode == BatteryMode.saver;

  /// Polling runs only while it can be seen and is wanted.
  bool get _polling => _live && _visible && _foreground && !_saver && !_mine;

  void _sync() {
    _timer?.cancel();
    _timer = null;
    if (_polling) _timer = Timer.periodic(widget.pollEvery, (_) => unawaited(_poll()));
    final log = _logCache;
    final wantRadio = _mine && _live && _visible && _foreground && log != null;
    if (wantRadio && _radioSub == null) {
      _radioSub = log.changed.listen((_) {
        if (mounted) setState(() {});
      });
    } else if (!wantRadio && _radioSub != null) {
      unawaited(_radioSub!.cancel());
      _radioSub = null;
    }
  }

  RxLog? get _radioLog => widget.radioLog ?? packetRadioTools(context)?.rxLog;

  /// The radio log seen at the last build (null = no radio connected).
  RxLog? _logCache;

  // ------------------------------------------------------------------ network list

  Future<void> _reload() async {
    final gen = ++_gen;
    setState(() {
      _load = _rows.isEmpty ? _Load.loading : _load;
      _error = null;
      _moreFailed = false;
    });
    try {
      final p = await _api.list(_filter, _window);
      if (!mounted || gen != _gen) return;
      setState(() {
        _apply(p, replace: true);
        _load = _Load.ready;
      });
      _fillIfShort();
    } on V1Error catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _error = e;
        if (_rows.isEmpty) _load = _Load.error;
      });
      if (_rows.isNotEmpty) showAppToast(context, refreshFailedText(e));
    } finally {
      if (mounted && gen == _gen) _sync();
    }
  }

  void _apply(PacketListPage p, {bool replace = false, bool newer = false}) {
    if (replace) {
      _rows = p.rows;
      _next = p.next;
      _prev = p.prev;
      _expanded.clear();
    } else if (newer) {
      final seen = {for (final r in p.rows) r.hash};
      _rows = [...p.rows, ..._rows.where((r) => !seen.contains(r.hash))]..sort((a, b) => b.firstSeen.compareTo(a.firstSeen));
      if (p.prev != null) _prev = p.prev;
    } else {
      final seen = {for (final r in _rows) r.hash};
      _rows = [..._rows, ...p.rows.where((r) => !seen.contains(r.hash))];
      _next = p.next;
    }
    _legacy = p.source == NetworkReadSource.legacy;
    _asOf = p.offlineAsOf;
    _unapplied = p.unapplied;
    _nodeTrusted = p.nodeListTrusted;
    final st = p.status;
    _noFeedReason = _rows.isEmpty && isNoPacketFeed(st) ? st!.reason : null;
    _statusNote = _noFeedReason == null && st != null && st.state.name != 'ready' ? (plainServerText(st.reason) ?? stillCountingText) : null;
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _next == null || _load != _Load.ready) return;
    final gen = _gen;
    setState(() {
      _loadingMore = true;
      _moreFailed = false;
    });
    try {
      final p = await _api.list(_filter, _window, cursor: _next, legacyCursor: _legacy);
      if (!mounted || gen != _gen) return;
      setState(() => _apply(p));
    } on V1Error {
      // Not tried again by scrolling (that would ask over and over): the button at the end of the list does it.
      if (mounted && gen == _gen) setState(() => _moreFailed = true);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
      if (mounted && gen == _gen && !_moreFailed) _fillIfShort();
    }
  }

  /// Infinite scroll also when a page does not fill the screen (no scroll event would ever come).
  void _fillIfShort() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _next == null || _loadingMore) return;
      if (_scroll.position.maxScrollExtent <= 0) unawaited(_loadMore());
    });
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.extentAfter < 600 && !_moreFailed) unawaited(_loadMore());
  }

  /// Live catch-up: newer rows from `page.prev` on `/v1`, the first page again on the fallback.
  Future<void> _poll() async {
    if (_inFlight || !_polling || _load != _Load.ready) return;
    final wait = _pollNotBefore;
    if (wait != null && DateTime.now().isBefore(wait)) return;
    _inFlight = true;
    final gen = _gen;
    try {
      final p = !_legacy && _prev != null ? await _api.list(_filter, _window, cursor: _prev) : await _api.list(_filter, _window);
      if (!mounted || gen != _gen) return;
      setState(() {
        _apply(p, newer: true);
        _pollFailed = false;
      });
    } on V1Error catch (e) {
      if (e.retryAfter != null) _pollNotBefore = DateTime.now().add(Duration(seconds: e.retryAfter!.clamp(1, 600)));
      if (mounted && gen == _gen) setState(() => _pollFailed = true);
    } finally {
      _inFlight = false;
    }
  }

  void _setFilter(PacketFilter f, {PacketWindow? window}) {
    var w = window ?? _window;
    if (w.long && !f.narrows) w = const PacketWindow.named('7d');
    setState(() {
      _filter = f;
      _window = w;
      _rows = const [];
      _load = _Load.loading;
    });
    unawaited(_reload());
  }

  Future<List<(String, String)>> _findNode(String text) async {
    final api = nodesApiFactory(widget.baseUrl);
    try {
      final p = await api.nodes(NodeQuery(q: text));
      return [for (final n in p.rows) if ((n.name ?? '').trim().isNotEmpty) (n.key, n.name!.trim())];
    } finally {
      api.close();
    }
  }

  /// The region's observers are read once; what is typed is then matched on the phone, names that start with it first.
  List<(String, String)>? _observers;
  Future<List<(String, String)>> _findObserver(String text) async {
    final q = text.toLowerCase();
    var all = _observers;
    if (all == null) {
      final api = nodesApiFactory(widget.baseUrl);
      try {
        all = _observers = [for (final o in (await api.observers()).rows) (o.id, o.name)]..sort((a, b) => a.$2.toLowerCase().compareTo(b.$2.toLowerCase()));
      } finally {
        api.close();
      }
    }
    final hits = [for (final o in all) if (o.$2.toLowerCase().contains(q)) o];
    return [...hits.where((o) => o.$2.toLowerCase().startsWith(q)), ...hits.where((o) => !o.$2.toLowerCase().startsWith(q))];
  }

  Future<void> _openSheet() async {
    final cat = _catalogue ??= await _api.filterFields();
    if (!mounted) return;
    final r = await showPacketFilterSheet(context, filter: _filter, catalogue: cat, store: savedPacketFilterStore(context), window: _window.name, findNode: _findNode, findObserver: _findObserver);
    if (r == null || !mounted) return;
    _setFilter(r.filter, window: switch (_keptWindow(r.window)) { final w? => PacketWindow.named(w), _ => null });
  }

  /// "24h" as words: "24 hours".
  static String _windowWords(String? w) {
    final m = w == null ? null : RegExp(r'^(\d+)([mhd])$').firstMatch(w);
    if (m == null) return w ?? 'window';
    final n = int.parse(m.group(1)!);
    final unit = switch (m.group(2)) { 'm' => 'minute', 'h' => 'hour', _ => 'day' };
    return '$n $unit${n == 1 ? '' : 's'}';
  }

  /// The next longer window this filter may use (30 and 60 days need a narrowing filter); null at the end.
  String? _longerWindow() {
    final i = packetWindowChips.indexOf(_window.name ?? '');
    if (i < 0 || i + 1 >= packetWindowChips.length) return null;
    final next = packetWindowChips[i + 1];
    return (next == '30d' || next == '60d') && !_filter.narrows ? null : next;
  }

  NetworkRequest get _shareRequest => NetworkRequest.packetList(_filter, region: widget.regionSlug, window: _window.name, since: _window.since, until: _window.until);

  Future<void> _share() async {
    final link = _shareRequest.toWebUri().toString();
    if (packetShareOverride != null) return packetShareOverride!(link);
    await SharePlus.instance.share(ShareParams(text: link, subject: 'MeshSonar packets'));
  }

  void _openDecode() => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => DecodePacketScreen(baseUrl: widget.baseUrl, regionSlug: widget.regionSlug, api: widget.api)));

  void _openRow(String hash) => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => NetworkPacketScreen(baseUrl: widget.baseUrl, regionSlug: widget.regionSlug, hash: hash, api: widget.api, radioLog: widget.radioLog, clock: widget.clock)));

  void _setMine(bool v) {
    if (v == _mine) return;
    setState(() => _mine = v);
    if (v) packetRadioTools(context)?.startListening();
    _sync();
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final log = _logCache = _radioLog;
    if (log == null && _mine) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _mine = false);
      });
    }
    return Column(
      key: const Key('packet-list-view'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (log != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.l, 0),
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
              child: CupertinoSlidingSegmentedControl<bool>(
                key: const Key('packets-source-switch'),
                groupValue: _mine,
                thumbColor: t.colorScheme.surfaceContainerHighest,
                backgroundColor: t.colorScheme.onSurface.withValues(alpha: 0.10),
                children: const {
                  false: SizedBox(height: 44, child: Center(child: Text('Network', key: Key('packets-source-network')))),
                  true: SizedBox(height: 44, child: Center(child: Text('My radio', key: Key('packets-source-mine')))),
                },
                onValueChanged: (v) => _setMine(v ?? false),
              ),
            ),
          ),
        _toolbar(context),
        if (!_mine) ...[
          _windowChips(context),
          if (_longHint && !_filter.narrows)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.l),
              child: Row(key: const Key('packets-long-hint'), children: [
                const Expanded(child: Text('30 and 60 days need a filter first: pick a node, observer or channel.')),
                TextButton(key: const Key('packets-long-hint-filters'), onPressed: _openSheet, child: const Text('Filters')),
              ]),
            ),
          if (_filter.chips.isNotEmpty) _activeChips(context),
        ],
        Expanded(child: _mine && log != null ? _myRadio(context, log) : _network(context)),
      ],
    );
  }

  Widget _toolbar(BuildContext context) {
    final t = Theme.of(context);
    final n = _filter.chips.length;
    // One row, always: the three actions on the left (they scroll sideways if a label grows), Share at the right end.
    // At the largest text they wrap instead: the third was out of sight behind Share.
    final large = largeAccessibilityText(context);
    Widget lay(List<Widget> actions) => large ? Wrap(children: actions) : SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: actions));
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.s, Gap.xs, Gap.s, 0),
      child: Row(key: const Key('packets-toolbar'), children: [
        Expanded(
          child: lay([
            if (!_mine)
              TextButton.icon(
                key: const Key('packets-filters'),
                onPressed: _openSheet,
                icon: const Icon(Icons.tune),
                label: Text(n == 0 ? 'Filters' : 'Filters ($n)'),
              ),
            TextButton.icon(
              key: const Key('packets-live-toggle'),
              onPressed: () {
                setState(() => _live = !_live);
                _sync();
                if (_live && !_mine) unawaited(_poll());
              },
              icon: Icon(_live ? Icons.pause_circle_outline : Icons.play_circle_outline),
              label: Text(_live ? (_mine || !_saver ? 'Live' : 'Live (paused in Saver)') : 'Paused'),
              style: TextButton.styleFrom(foregroundColor: _live ? t.colorScheme.primary : t.colorScheme.onSurfaceVariant),
            ),
            Tooltip(
              message: 'Packet decoder',
              child: TextButton.icon(key: const Key('packets-decode'), onPressed: _openDecode, icon: const Icon(Icons.data_object), label: const Text('Decode')),
            ),
          ]),
        ),
        if (!_mine) IconButton(key: const Key('packets-share'), tooltip: 'Share this list', onPressed: _share, icon: const Icon(Icons.ios_share)),
      ]),
    );
  }

  Widget _windowChips(BuildContext context) => SizedBox(
        // Grows with the text size: a chip's label is one line.
        height: max(48, MediaQuery.textScalerOf(context).scale(14) * 1.5 + 24),
        child: SingleChildScrollView(
          key: const Key('packets-windows'),
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: Gap.l),
          child: Row(children: [
            for (final w in packetWindowChips)
              Padding(
                padding: const EdgeInsets.only(right: Gap.s),
                child: ChoiceChip(
                  key: Key('packets-window-$w'),
                  label: Text(w),
                  selected: _window.name == w,
                  // 30 and 60 days need a filter first: a tap says so in words (a greyed chip that does nothing explains nothing).
                  onSelected: (w == '30d' || w == '60d') && !_filter.narrows
                      ? (_) => setState(() => _longHint = true)
                      : (_) {
                          _longHint = false;
                          _setFilter(_filter, window: PacketWindow.named(w));
                        },
                ),
              ),
          ]),
        ),
      );

  Widget _activeChips(BuildContext context) => SizedBox(
        // Grows with the text size: a chip's label is one line.
        height: max(48, MediaQuery.textScalerOf(context).scale(14) * 1.5 + 24),
        child: SingleChildScrollView(
          key: const Key('packets-active-filters'),
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: Gap.l),
          child: Row(children: [
            for (final c in _filter.chips)
              Padding(
                padding: const EdgeInsets.only(right: Gap.s),
                child: InputChip(
                  key: ValueKey('packets-chip-${c.id}'),
                  label: Text(c.label),
                  onPressed: _openSheet,
                  onDeleted: () => _setFilter(_filter.without(c.id)),
                  deleteButtonTooltipMessage: 'Remove ${c.label}',
                ),
              ),
          ]),
        ),
      );

  Widget _network(BuildContext context) {
    final now = (widget.clock ?? DateTime.now)().toUtc();
    if (_load == _Load.loading) {
      return ListView(physics: const AlwaysScrollableScrollPhysics(), children: const [
        SizedBox(height: 80),
        Center(child: CircularProgressIndicator(key: Key('packets-loading'))),
        SizedBox(height: Gap.m),
        Center(child: Text('Loading packets…')),
      ]);
    }
    if (_load == _Load.error) {
      final e = _error!;
      return RefreshIndicator(
        onRefresh: _reload,
        child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.all(Gap.l), children: [
          if (e.offline)
            RegionOfflineEmpty(what: 'packets', onRetry: _reload)
          else ...[
            PacketNote(e.code == 'bad_filter' ? 'The server did not accept the filter: ${e.message}' : 'Packets did not load. ${e.message}',
                key: const Key('packets-error'), icon: Icons.cloud_off),
            // Full width, thumb height; with filters on, the other way out is to drop them.
            SizedBox(width: double.infinity, child: FilledButton(key: const Key('packets-retry'), onPressed: _reload, child: const Text('Try again'))),
            if (!_filter.isEmpty)
              SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: TextButton(key: const Key('packets-error-clear'), onPressed: () => _setFilter(const PacketFilter()), child: const Text('Clear the filters'))),
          ],
        ]),
      );
    }
    final head = <Widget>[
      if (_asOf != null) Padding(padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.l, 0), child: RegionOfflineAsOf(asOf: _asOf!, onRetry: _reload)),
      if (_legacy && _unapplied.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.l),
          child: PacketNote(
            'These filters do not work for this region yet: ${_unapplied.join(', ')}.',
            key: const Key('packets-unapplied'),
            icon: Icons.filter_alt_off,
          ),
        ),
      if (_statusNote != null) Padding(padding: const EdgeInsets.symmetric(horizontal: Gap.l), child: PacketNote(_statusNote!, key: const Key('packets-status'))),
      if (_nodeTrusted == false)
        const Padding(
            padding: EdgeInsets.symmetric(horizontal: Gap.l),
            child: PacketNote('The node list here is not complete, so some repeater names may be wrong.', icon: Icons.rule)),
      if (_pollFailed && _asOf == null)
        const Padding(padding: EdgeInsets.symmetric(horizontal: Gap.l), child: PacketNote('Reconnecting… showing the last packets.', icon: Icons.sync_problem)),
      if (_live && _saver) const Padding(padding: EdgeInsets.symmetric(horizontal: Gap.l), child: PacketNote('Live updates pause in Saver mode. Pull down to refresh.', icon: Icons.battery_saver)),
    ];
    final footer = _next != null
        ? Padding(
            padding: const EdgeInsets.all(Gap.l),
            child: Center(
              child: _loadingMore
                  ? const CircularProgressIndicator(key: Key('packets-loading-more'))
                  : TextButton(key: const Key('packets-more'), onPressed: _loadMore, child: Text(_moreFailed ? 'Older packets did not load. Try again' : 'Load older packets', textAlign: TextAlign.center)),
            ),
          )
        : Padding(
            padding: const EdgeInsets.all(Gap.l),
            child: Center(child: Text(_rows.isEmpty ? '' : 'No older packets in this window.', style: Theme.of(context).textTheme.bodySmall)),
          );
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView.builder(
        key: const Key('packets-list'),
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: head.length + (_rows.isEmpty ? 1 : _rows.length) + 1,
        itemBuilder: (c, i) {
          if (i < head.length) return head[i];
          i -= head.length;
          if (_rows.isEmpty) {
            if (i == 0) {
              if (_noFeedReason != null && !_mine) return NoPacketFeedCard(regionName: widget.regionSlug, reason: _noFeedReason);
              final longer = _longerWindow();
              return Padding(
                key: const Key('packets-empty'),
                padding: const EdgeInsets.all(Gap.xl),
                child: Column(children: [
                  Text(
                    '${_filter.isEmpty ? 'No packets' : 'No packets match these filters'} ${_window.name == null ? 'in that time' : 'in the last ${_windowWords(_window.name)}'}.',
                    textAlign: TextAlign.center,
                  ),
                  // The way forward, as buttons: drop the filters, or look further back.
                  if (!_filter.isEmpty)
                    TextButton(key: const Key('packets-empty-clear'), onPressed: () => _setFilter(const PacketFilter()), child: const Text('Clear the filters')),
                  if (longer != null)
                    TextButton(
                        key: const Key('packets-empty-longer'),
                        onPressed: () => _setFilter(_filter, window: PacketWindow.named(longer)),
                        child: Text('Look back ${_windowWords(longer)}')),
                ]),
              );
            }
            return footer;
          }
          if (i == _rows.length) return footer;
          final r = _rows[i];
          return _PacketRowTile(
            key: ValueKey('packet-row-${r.hash}'),
            row: r,
            now: now,
            expanded: _expanded[r.hash],
            onTap: () => _openRow(r.hash),
            onReplay: (o) => replayCopyOnLiveMap(context, hash: r.hash, observationId: o.id, regionSlug: widget.regionSlug, at: o.at ?? r.firstSeen),
            onExpand: () => setState(() {
              if (_expanded.containsKey(r.hash)) {
                _expanded.remove(r.hash);
              } else {
                _expanded[r.hash] = _api.observationsForRow(r.hash);
              }
            }),
          );
        },
      ),
    );
  }

  // ------------------------------------------------------------------ my radio

  Widget _myRadio(BuildContext context, RxLog log) {
    final t = Theme.of(context);
    final now = (widget.clock ?? DateTime.now)().toUtc();
    final items = myRadioPackets(log, hashtagKeys: _keys);
    final notes = <Widget>[
      PacketNote(
        'What your radio heard since the app opened, the last ${log.capacity}. Nothing here leaves this phone.',
        key: const Key('myradio-note'),
        icon: Icons.settings_input_antenna,
      ),
      if (log.missedWhilePaused > 0)
        PacketNote('${log.missedWhilePaused} packets arrived while the Rx log was paused and were not kept.', icon: Icons.pause),
      if (!_live) const PacketNote('Paused: new packets are kept but the list is not redrawn.', icon: Icons.pause_circle_outline),
    ];
    return ListView.builder(
      key: const Key('myradio-list'),
      padding: const EdgeInsets.symmetric(horizontal: Gap.l),
      itemCount: notes.length + (items.isEmpty ? 1 : items.length),
      itemBuilder: (c, i) {
        if (i < notes.length) return notes[i];
        i -= notes.length;
        if (items.isEmpty) {
          return const Padding(
            key: Key('myradio-empty'),
            padding: EdgeInsets.all(Gap.xl),
            child: Text('Nothing heard yet. Packets show up here as your radio hears them.', textAlign: TextAlign.center),
          );
        }
        final p = items[i];
        final d = p.detail;
        final title = d == null ? 'Not a valid packet' : (d.origin?.name != null ? '${packetTypeLabel(d.typeName)}: ${d.origin!.name}' : (d.channel != null
                    ? (d.channel!.isPrivate && packetTypeLabel(d.typeName).startsWith('Group ')
                        ? '${packetTypeLabel(d.typeName)} on a private channel'
                        : '${packetTypeLabel(d.typeName)} on ${d.channel!.label}')
                    : packetTypeLabel(d.typeName)));
        final sub = d == null
            ? (p.problem ?? '')
            : dotJoin([packetRouteLabel(d.route), '${d.hops} hop${d.hops == 1 ? '' : 's'}', '${d.size} bytes', d.hash.substring(0, 8)]);
        final age = ageText(p.entry.at.toUtc(), now);
        final large = largeAccessibilityText(context); // the two short lines on the right do not fit a row's end: they go under
        return AppListTile(
          key: ValueKey('myradio-row-${p.entry.seq}'),
          contentPadding: EdgeInsets.zero,
          minTileHeight: 56,
          title: Text(title, maxLines: large ? 4 : 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(large ? dotJoin([sub, age, if (p.entry.snrDb != null) snrText(p.entry.snrDb)]) : sub, maxLines: large ? 5 : 2, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall),
          trailing: large ? null : Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(age, style: t.textTheme.labelMedium),
            if (p.entry.snrDb != null) Text(snrText(p.entry.snrDb), style: t.textTheme.labelSmall?.copyWith(color: snrColor(context, p.entry.snrDb!))),
          ]),
          onTap: d == null
              ? null
              : () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => NetworkPacketScreen(baseUrl: widget.baseUrl, regionSlug: widget.regionSlug, hash: d.hash, local: d, api: widget.api, radioLog: log, clock: widget.clock))),
        );
      },
    );
  }
}

class _PacketRowTile extends StatelessWidget {
  final PacketListRow row;
  final DateTime now;
  final Future<List<PacketObservation>>? expanded;
  final VoidCallback onTap, onExpand;

  /// "Replay on map" on one copy in the inline "Heard by".
  final void Function(PacketObservation copy)? onReplay;
  const _PacketRowTile({super.key, required this.row, required this.now, required this.expanded, required this.onTap, required this.onExpand, this.onReplay});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final obs = row.observerCount;
    // What happened first, in plain words; the route kind (Flood / Direct) last.
    final sub = dotJoin([
      '${row.hops} hop${row.hops == 1 ? '' : 's'}',
      'heard by $obs observer${obs == 1 ? '' : 's'}',
      if (row.observationCount != null && row.observationCount! > obs) timesText(row.observationCount!),
      packetRouteLabel(row.route),
    ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.xs, Gap.s),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(row.title, maxLines: largeAccessibilityText(context) ? 4 : 2, overflow: TextOverflow.ellipsis, style: t.textTheme.bodyLarge),
                Text(sub, style: muted),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(ageText(row.firstSeen, now), style: t.textTheme.labelMedium),
              if (row.bestSnr != null)
                Text(snrText(row.bestSnr), key: ValueKey('packet-row-snr-${row.hash}'), style: t.textTheme.labelSmall?.copyWith(color: snrColor(context, row.bestSnr!))),
            ]),
            IconButton(
              key: Key('packet-row-expand-${row.hash}'),
              tooltip: expanded == null ? 'Show who heard it' : 'Hide who heard it',
              icon: Icon(expanded == null ? Icons.hearing : Icons.expand_less),
              onPressed: onExpand,
            ),
          ]),
        ),
      ),
      if (expanded != null)
        FutureBuilder<List<PacketObservation>>(
          future: expanded,
          builder: (c, s) {
            if (s.connectionState != ConnectionState.done) {
              return const Padding(padding: EdgeInsets.all(Gap.s), child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))));
            }
            if (s.hasError) {
              return Padding(
                  padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.s), child: Text('Who heard it did not load. Tap the row for the full packet.', style: muted));
            }
            final list = s.data ?? const [];
            return Padding(
              key: ValueKey('packet-row-obs-${row.hash}'),
              padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.l, Gap.s),
              // The same grouping as the packet page: one row per observer, its copies one tap away.
              child: WhoHeard(
                hash: row.hash,
                observations: list,
                origin: row.origin,
                observationCount: row.observationCount,
                observerCount: row.observerCount > 0 ? row.observerCount : null,
                compact: true,
                onReplay: onReplay,
              ),
            );
          },
        ),
      const Divider(height: 1),
    ]);
  }
}
