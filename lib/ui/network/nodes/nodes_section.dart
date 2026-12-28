// Network > Nodes (AZ-3.4). Website twins: `/nodes` (the directory, every role) and `/observers`. The Network tab's
// section strip hosts NodeDirectoryView and the observers list directly (the old Nodes | Observers switch is gone).
//
// - Nodes: every role (repeater, room, companion, sensor) from `GET /v1/nodes`, with role, status and last-heard filter
//   chips, a search field (name or key prefix), a "My nodes" chip (starred nodes plus claimed radios), favourites first,
//   cursor paging with infinite scroll, pull to refresh. Tap a row for the node page.
// - Observers: `GET /v1/observers`, favourites first, with kind and status; tap for the observer page.
// - Server states: `/v1` live; not live (today's region roster or observer list, filtered on the phone, with a note);
//   offline (the stored copy with "Offline - as of", or a no-connection view with Retry).
// No polling: the lists load when shown and on pull to refresh (battery rules). Only while the server says it is working
//   out a new list does the page ask again, every 4 seconds for at most 90.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/time_format.dart';
import '../../../core/v1/nodes_api.dart';
import '../../../core/v1/search_api.dart' show SearchHit, everyRegionUrl;
import '../../region/region_common.dart' show RegionOfflineAsOf, RegionOfflineEmpty, groupInt;
import '../../theme.dart';
import '../network_context.dart';
import '../../design/app_surfaces.dart' show showAppToast;
import '../keep_loaded.dart';
import '../other_regions.dart';
import '../packets/packet_ui.dart' show dotJoin, plainServerText, stillCountingText;
import 'node_routes.dart';
import 'node_ui.dart';
import 'observers_directory.dart';
import '../../design/adaptive_tiles.dart';

export 'observers_directory.dart';

/// The observers list lives in observers_directory.dart (its own Network section since build 71); the old name stays
/// for callers that still use it.
typedef ObserverListView = ObserversDirectoryView;

class NodeDirectoryView extends StatefulWidget {
  final String baseUrl, regionSlug;
  final NodeQuery initial;

  /// Test seam for "Updated X ago".
  final DateTime Function() clock;
  const NodeDirectoryView({super.key, required this.baseUrl, required this.regionSlug, this.initial = NodeQuery.all, this.clock = DateTime.now});
  @override
  State<NodeDirectoryView> createState() => _NodeDirectoryViewState();
}

enum _Load { loading, ready, error }

class _NodeDirectoryViewState extends State<NodeDirectoryView> {
  late NodeQuery _q = widget.initial;
  bool _mine = false;
  _Load _state = _Load.loading;
  V1Error? _error;
  final List<NodeRow> _rows = [];
  String? _next;
  bool _legacy = false, _loadingMore = false, _moreFailed = false;
  DateTime? _asOf;

  /// When the first page of the list on screen was loaded (for "Updated X ago").
  DateTime? _loadedAt;
  String? _statusNote;
  Map<String, int> _roleCounts = const {}, _statusCounts = const {};
  int _gen = 0;
  Timer? _debounce, _again;

  /// When the old stored list on screen was made, while the server works out a new one; [_asking] while the phone still asks for that.
  DateTime? _rebuilding;
  bool _asking = false;
  final _search = TextEditingController();
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 600 && !_moreFailed) unawaited(_loadMore());
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _again?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// [again]: nobody asked for it (the server sent an old stored list, or the page was old on return); it changes nothing when it fails.
  Future<void> _load({bool again = false}) async {
    _again?.cancel();
    final gen = ++_gen;
    setState(() {
      _state = _rows.isEmpty ? _Load.loading : _state;
      _error = null;
    });
    final api = nodesApiFactory(widget.baseUrl);
    try {
      final p = await api.nodes(_q);
      if (!mounted || gen != _gen) return;
      setState(() {
        _rows
          ..clear()
          ..addAll(p.rows);
        _next = p.next;
        _legacy = p.source == NetworkReadSource.legacy;
        _asOf = p.offlineAsOf;
        _loadedAt = widget.clock().toUtc().subtract(p.age);
        _roleCounts = p.roleCounts;
        _statusCounts = p.statusCounts;
        final st = p.status;
        _rebuilding = p.rebuildingSince;
        _asking = _rebuilding != null;
        // The server's own words for this state carry a raw time; the page says it itself.
        _statusNote = st != null && st.state.name != 'ready' && _rebuilding == null ? (plainServerText(st.reason) ?? stillCountingText) : null;
        _moreFailed = false;
        _state = _Load.ready;
      });
      if (_mine) unawaited(_loadAllForMine());
      if (_asking) {
        _askRebuilt(gen, (rebuildingAskFor.inSeconds / staleListAgain.inSeconds).floor());
      } else if (!again && p.age >= staleListAge) {
        _again = Timer(staleListAgain, () {
          // Someone who already scrolled into the next pages keeps them.
          if (mounted && gen == _gen && _rows.length == p.rows.length) unawaited(_load(again: true));
        });
      }
    } on V1Error catch (e) {
      if (!mounted || gen != _gen) return;
      // A failed refresh leaves the list that is there and says so.
      if (_rows.isNotEmpty) {
        setState(() => _state = _Load.ready);
        if (again) return;
        return showAppToast(context, refreshFailedText(e));
      }
      setState(() {
        _error = e;
        _state = _Load.error;
      });
    } finally {
      api.close();
    }
  }

  /// Asks for the new list the server is working out. The rows on screen stay until it is there; then as many are read as were loaded, so
  /// someone who scrolled into later pages keeps their place.
  void _askRebuilt(int gen, int left) {
    _again?.cancel();
    if (left <= 0) {
      setState(() => _asking = false);
      return;
    }
    _again = Timer(staleListAgain, () async {
      if (!mounted || gen != _gen) return;
      final api = nodesApiFactory(widget.baseUrl);
      NodeListPage? first;
      final rows = <NodeRow>[];
      String? next;
      try {
        first = await api.nodes(_q);
        rows.addAll(first.rows);
        next = first.next;
        while (first.rebuildingSince == null && next != null && rows.length < _rows.length && mounted && gen == _gen) {
          final p = await api.nodes(_q, cursor: next);
          rows.addAll(p.rows);
          next = p.next;
        }
      } catch (_) {
        first = null; // asked again
      } finally {
        api.close();
      }
      if (!mounted || gen != _gen) return;
      final p = first;
      if (p == null || p.rebuildingSince != null || p.offlineAsOf != null) return _askRebuilt(gen, left - 1);
      _gen++; // a later page of the old list that is still on its way is not added to the new one
      setState(() {
        _rows
          ..clear()
          ..addAll(rows);
        _next = next;
        _loadedAt = widget.clock().toUtc().subtract(p.age);
        _roleCounts = p.roleCounts;
        _statusCounts = p.statusCounts;
        final st = p.status;
        _statusNote = st != null && st.state.name != 'ready' ? (plainServerText(st.reason) ?? stillCountingText) : null;
        _rebuilding = null;
        _asking = false;
      });
      if (_mine) unawaited(_loadAllForMine());
    });
  }

  /// Someone who scrolled down the list keeps their place in it.
  void _onReturn() {
    if (!_scroll.hasClients || _scroll.offset < 100) unawaited(_load(again: true));
  }

  Future<void> _loadMore() async {
    if (_next == null || _loadingMore || _legacy) return;
    setState(() {
      _loadingMore = true;
      _moreFailed = false;
    });
    final gen = _gen;
    final api = nodesApiFactory(widget.baseUrl);
    try {
      final p = await api.nodes(_q, cursor: _next);
      if (!mounted || gen != _gen) return;
      setState(() {
        _rows.addAll(p.rows);
        _next = p.next;
      });
    } catch (_) {
      // Not tried again by scrolling (that would ask over and over): the button at the end of the list does it.
      if (mounted && gen == _gen) setState(() => _moreFailed = true);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
      api.close();
    }
  }

  /// "My nodes" is picked out on the phone, so it needs the whole list: a node of yours can be on any page.
  Future<void> _loadAllForMine() async {
    final gen = _gen;
    while (mounted && _mine && gen == _gen && _next != null && !_legacy && !_moreFailed) {
      await _loadMore();
      if (_loadingMore) await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  /// The node's page on its own region's site; Back returns to this list.
  void _openElsewhere(SearchHit h) {
    final key = h.request?.nodeKey;
    final base = everyRegionUrl(widget.baseUrl);
    if (key == null || base == null) return;
    openNetworkNode(context, baseUrl: base.replaceFirst('://', '://${h.region}.'), regionSlug: h.region!, nodeKey: key, name: h.title);
  }

  Widget _footer(BuildContext context) => _next == null || _legacy
      ? const SizedBox(height: Gap.xl)
      : Padding(
          padding: const EdgeInsets.all(Gap.l),
          child: Center(
            child: _moreFailed
                ? TextButton(
                    key: const Key('nodes-more-retry'),
                    onPressed: () => unawaited(_mine ? _retryMine() : _loadMore()),
                    child: const Text('The rest did not load. Try again', textAlign: TextAlign.center),
                  )
                : _loadingMore
                    ? const CircularProgressIndicator(key: Key('nodes-loading-more'))
                    : TextButton(key: const Key('nodes-more'), onPressed: _loadMore, child: const Text('Show more')),
          ),
        );

  Future<void> _retryMine() {
    _moreFailed = false;
    return _loadAllForMine();
  }

  void _set(NodeQuery q) {
    if (q == _q) return;
    _q = q;
    _rows.clear();
    _next = null;
    unawaited(_load());
  }

  void _onSearch(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => _set(_q.copyWith(q: v)));
  }

  bool get _filtered => _mine || _q.roles.isNotEmpty || _q.statuses.isNotEmpty || _q.lastHeard != null;

  /// Back to every node: the chips off (the search text stays).
  void _clearFilters() {
    setState(() => _mine = false);
    _set(_q.copyWith(roles: const {}, statuses: const {}, clearLastHeard: true));
  }

  void _clearSearch() {
    _debounce?.cancel();
    _search.clear();
    setState(() {});
    _set(_q.copyWith(q: ''));
  }

  Widget _chip(String label, bool on, VoidCallback tap, {Key? key}) => Padding(
        padding: const EdgeInsets.only(right: Gap.s),
        child: FilterChip(key: key, label: Text(label), selected: on, onSelected: (_) => tap()),
      );

  Widget _filters(BuildContext context) {
    String count(Map<String, int> m, String k) => m[k] == null ? '' : ' ${m[k]}';
    Set<String> toggle(Set<String> s, String v) => s.contains(v) ? ({...s}..remove(v)) : {...s, v};
    return SingleChildScrollView(
      key: const Key('nodes-filters'),
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: Gap.l),
      child: Row(children: [
        if (_filtered)
          Padding(
            padding: const EdgeInsets.only(right: Gap.s),
            child: ActionChip(key: const Key('nodes-clear-filters'), avatar: const Icon(Icons.close, size: 18), label: const Text('Clear'), onPressed: _clearFilters),
          ),
        _chip('My nodes', _mine, () {
          setState(() => _mine = !_mine);
          if (_mine) unawaited(_loadAllForMine());
        }, key: const Key('nodes-mine')),
        for (final r in nodeRoles)
          _chip('${nodeRoleLabel(r)}${count(_roleCounts, r)}', _q.roles.contains(r), () => _set(_q.copyWith(roles: toggle(_q.roles, r))), key: Key('nodes-role-$r')),
        for (final s in const ['active', 'degraded', 'silent'])
          _chip('${nodeStatusLabel(s)}${count(_statusCounts, s)}', _q.statuses.contains(s), () => _set(_q.copyWith(statuses: toggle(_q.statuses, s))),
              key: Key('nodes-status-$s')),
        for (final w in const ['1h', '24h', '7d'])
          _chip(const {'1h': 'Heard last hour', '24h': 'Heard today', '7d': 'Heard this week'}[w]!, _q.lastHeard == w, () => _set(_q.lastHeard == w ? _q.copyWith(clearLastHeard: true) : _q.copyWith(lastHeard: w)),
              key: Key('nodes-heard-$w')),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return FavouritesListener(builder: (context, store) {
      final mine = myNodesOf(context);
      var rows = _mine ? _rows.where((r) => mine.hasKey(r.key)).toList() : _rows;
      rows = favouritesFirst(rows, (r) => store.isFavourite(FavouriteKind.node, r.key));
      final header = <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.l, Gap.s),
          child: TextField(
            key: const Key('nodes-search'),
            controller: _search,
            onChanged: (v) {
              setState(() {}); // the clear button shows with the first letter
              _onSearch(v);
            },
            textInputAction: TextInputAction.search,
            autocorrect: false,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: 'Search nodes by name or ID',
              isDense: true,
              suffixIcon: _search.text.isEmpty ? null : IconButton(key: const Key('nodes-search-clear'), tooltip: 'Clear the search', icon: const Icon(Icons.close), onPressed: _clearSearch),
            ),
          ),
        ),
        _filters(context),
        // An offline copy says its own age below; a fresh list says when it was loaded.
        if (_asOf == null && _state == _Load.ready) KeyedSubtree(key: const Key('nodes-updated'), child: UpdatedLine(at: _loadedAt, clock: widget.clock, onReturn: _onReturn, onRefresh: _load)),
        if (_asOf != null) Padding(padding: const EdgeInsets.symmetric(horizontal: Gap.l), child: RegionOfflineAsOf(asOf: _asOf!, onRetry: _load)),
        if (_rebuilding != null && _state == _Load.ready) RebuildingNote(since: _rebuilding!, asking: _asking),
        if (_legacy || _statusNote != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, 0),
            child: Text(
              [
                if (_legacy) 'Status and clock figures are not available for this region yet.',
                ?_statusNote,
              ].join(' '),
              key: const Key('nodes-legacy-note'),
              style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
            ),
          ),
      ];
      Widget body;
      if (_state == _Load.loading && _rows.isEmpty) {
        body = Padding(
            key: const Key('nodes-loading'),
            padding: const EdgeInsets.all(Gap.xl),
            child: Column(children: [
              const CircularProgressIndicator(),
              const SizedBox(height: Gap.m),
              Text('Loading the nodes of this region…', style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
            ]));
      } else if (_state == _Load.error && _rows.isEmpty) {
        body = _error?.offline == true
            ? RegionOfflineEmpty(what: 'the node list', onRetry: _load)
            : Padding(
                padding: const EdgeInsets.all(Gap.xl),
                child: Column(children: [
                  Text(_error?.message ?? 'The node list did not load.', key: const Key('nodes-error'), textAlign: TextAlign.center),
                  const SizedBox(height: Gap.m),
                  FilledButton(key: const Key('nodes-retry'), onPressed: _load, child: const Text('Try again')),
                ]),
              );
      } else if (rows.isEmpty && _mine && _next != null && !_legacy) {
        body = const SizedBox(height: Gap.l); // still looking; the end of the list shows it
      } else if (rows.isEmpty) {
        body = Padding(
          padding: const EdgeInsets.all(Gap.xl),
          child: Column(children: [
            Text(
                _mine
                    ? 'None of your nodes is here. Open a node and tap the star to add it.'
                    : _search.text.isNotEmpty
                        ? 'No node here matches "${_search.text}".'
                        : _filtered
                            ? 'No node matches these filters.'
                            : 'No nodes heard in this region yet.',
                key: const Key('nodes-empty'),
                textAlign: TextAlign.center),
            if (_filtered || _search.text.isNotEmpty) ...[
              const SizedBox(height: Gap.m),
              OutlinedButton(
                key: const Key('nodes-empty-clear'),
                onPressed: () {
                  if (_search.text.isNotEmpty) _clearSearch();
                  if (_filtered) _clearFilters();
                },
                child: const Text('Show every node'),
              ),
            ],
          ]),
        );
      } else {
        body = const SizedBox.shrink();
      }
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView.builder(
          key: const Key('nodes-list'),
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          itemCount: header.length + 1 + rows.length + 2,
          itemBuilder: (context, i) {
            if (i < header.length) return header[i];
            i -= header.length;
            if (i == 0) return body;
            i -= 1;
            if (i < rows.length) {
              final r = rows[i];
              return _NodeTile(
                row: r,
                fav: store.isFavourite(FavouriteKind.node, r.key),
                onTap: () => openNetworkNode(context, baseUrl: widget.baseUrl, regionSlug: widget.regionSlug, nodeKey: r.key),
              );
            }
            if (i == rows.length) return _footer(context);
            // A search says which other region has the name; under the list, so the rows of this one do not move.
            return (_q.q ?? '').trim().length < 2 || _mine || _state != _Load.ready
                ? const SizedBox.shrink()
                : OtherRegionHits(
                    regionUrl: widget.baseUrl,
                    regionSlug: widget.regionSlug,
                    query: _q.q!,
                    alone: rows.isEmpty,
                    padding: const EdgeInsets.symmetric(horizontal: Gap.l),
                    onOpen: _openElsewhere,
                  );
          },
        ),
      );
    });
  }
}

class _NodeTile extends StatelessWidget {
  final NodeRow row;
  final bool fav;
  final VoidCallback onTap;
  const _NodeTile({required this.row, required this.fav, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    // One line that is kept whole (a separator never starts a line), and the relays on their own short line under
    // it, so a row is the same height whether or not the node relayed anything (Round 2 N-V5).
    final bits = dotJoin([
      nodeRoleLabel(row.role),
      nodeStatusLabel(row.status, label: row.statusLabel),
      row.lastHeardAt == null ? 'never heard' : 'heard ${relativeTime(row.lastHeardAt)}',
    ]);
    final large = largeAccessibilityText(context); // the whole name, and the Short ID under it
    final relayed = row.relayed24h != null && row.relayed24h! > 0 ? 'relayed ${groupInt(row.relayed24h!)} in 24 h' : null;
    return AppListTile(
      key: Key('node-row-${row.key}'),
      onTap: onTap,
      leading: Padding(padding: const EdgeInsets.only(top: 6), child: StatusDot(row.status)),
      minTileHeight: 76,
      title: Row(children: [
        Flexible(child: Text(nameToWrap(context, readableName(row.label)), maxLines: large ? 3 : 1, overflow: TextOverflow.ellipsis)),
        // A favourite is a choice, not a warning: the accent, never amber.
        if (fav) ...[const SizedBox(width: Gap.xs), Icon(Icons.star, size: 16, color: t.colorScheme.primary, semanticLabel: 'Favorite')],
      ]),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(bits, key: Key('node-row-line-${row.key}'), maxLines: large ? 4 : 2, overflow: TextOverflow.ellipsis, style: muted),
        if (relayed != null) Text(relayed, key: Key('node-row-relayed-${row.key}'), maxLines: large ? 2 : 1, style: muted),
        if (large) Text('Short ID ${row.prefix}', style: muted),
      ]),
      // The short ID stays (radio people read it), small; the chevron says a tap opens the node.
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (!large) Text(row.prefix, style: t.textTheme.labelSmall?.copyWith(color: t.colorScheme.onSurfaceVariant), semanticsLabel: 'ID ${row.prefix}'),
        const Icon(Icons.chevron_right),
      ]),
    );
  }
}
