// Set route: pick the repeaters a message goes through, by name, first repeater first (Andy, 2026-12-24: "visually build paths based on the
// node names", "Think like dns"). What the official MeshCore app's Set path does, without typing hashes. Save writes that route to the radio and
// nothing else; the radio still replaces it when it learns another, as in the official app.
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' show Distance, LatLng;

import '../../chat/contact_manager.dart';
import '../../chat/models.dart';
import '../../core/v1/nodes_api.dart';
import '../../radio/path_tools.dart';
import '../app.dart';
import '../design/app_haptics.dart';
import '../design/app_surfaces.dart';
import '../design/app_type.dart';
import '../design/hop_chain.dart';
import '../design/tokens.dart';
import '../tools/tools_host.dart';
import 'profile_widgets.dart';

/// A repeater the picker offers.
class RouteStop {
  final String key;
  final String name;
  final double? lat, lon;
  const RouteStop({required this.key, required this.name, this.lat, this.lon});

  /// Kilometres from [o]; null when either has no position.
  double? kmFrom(RouteStop? o) => o?.lat == null || o?.lon == null || lat == null || lon == null
      ? null
      : const Distance()(LatLng(o!.lat!, o.lon!), LatLng(lat!, lon!)) / 1000;
}

/// The repeaters and rooms of the radio, then the network list; each key once, unnamed ones left out.
List<RouteStop> routeStops(Iterable<Contact> contacts, Iterable<({String key, String name, double lat, double lon})> roster) {
  final out = <String, RouteStop>{};
  final pos = {for (final r in roster) r.key.toLowerCase(): r};
  for (final c in contacts) {
    if (c.type != ContactType.repeater && c.type != ContactType.room) continue;
    final k = c.publicKey.toLowerCase();
    out[k] = RouteStop(key: k, name: c.displayName, lat: c.lat ?? pos[k]?.lat, lon: c.lon ?? pos[k]?.lon);
  }
  for (final r in roster) {
    final k = r.key.toLowerCase();
    if (r.name.trim().isNotEmpty && k.length == 64) out.putIfAbsent(k, () => RouteStop(key: k, name: r.name.trim(), lat: r.lat, lon: r.lon));
  }
  return out.values.toList();
}

/// The picker's order after [last]: the repeaters it is known to hear first ([linked], best first), then the nearest, then by name.
List<RouteStop> orderStops(List<RouteStop> all, {RouteStop? last, List<String> linked = const [], Set<String> taken = const {}, String search = ''}) {
  final q = search.trim().toLowerCase();
  final rank = {for (var i = 0; i < linked.length; i++) linked[i].toLowerCase(): i};
  final km = {for (final s in all) s.key: s.kmFrom(last)};
  return [
    for (final s in all)
      if (!taken.contains(s.key) && (q.isEmpty || s.name.toLowerCase().contains(q))) s,
  ]..sort((a, b) {
      final l = (rank[a.key] ?? 1 << 20).compareTo(rank[b.key] ?? 1 << 20);
      if (l != 0) return l;
      final d = (km[a.key] ?? double.infinity).compareTo(km[b.key] ?? double.infinity);
      return d != 0 ? d : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
}

class RouteEditScreen extends StatefulWidget {
  final ContactManager manager;
  final Contact contact;
  final List<RouteStop> stops;

  /// Where the person is, for the first repeater's order.
  final RouteStop? here;

  /// Bytes per hop: the radio's own path hash size.
  final int hashSize;

  /// The repeaters [key] hears, best first; empty when unknown.
  final Future<List<String>> Function(String key) neighbours;
  const RouteEditScreen({super.key, required this.manager, required this.contact, required this.stops, this.here, this.hashSize = 1, required this.neighbours});

  /// True when a route was saved.
  static Future<bool> open(BuildContext context, {required ContactManager manager, required Contact contact}) async {
    final app = AppScope.maybeOf(context);
    final p = context.getInheritedWidgetOfExactType<ToolsHostScope>()?.host.lastPosition ?? (app == null ? null : AppStateToolsHost.of(app).lastPosition);
    final base = app?.settings.serverUrl;
    final ok = await Navigator.of(context).push(MaterialPageRoute<bool>(
        builder: (_) => RouteEditScreen(
              manager: manager,
              contact: contact,
              stops: routeStops(manager.store.contacts.list(manager.radioId ?? ''), [for (final r in app?.knownRepeaters ?? const []) (key: r.key, name: r.name, lat: r.lat, lon: r.lon)]),
              here: p == null ? null : RouteStop(key: '', name: 'You', lat: p.lat, lon: p.lon),
              hashSize: radioPathHashSize(context),
              neighbours: base == null ? (_) async => const [] : (k) => NodesApi(base).neighbourKeys(k),
            )));
    return ok ?? false;
  }

  @override
  State<RouteEditScreen> createState() => _RouteEditScreenState();
}

/// The connected radio's path hash size, 1 to 3 bytes; 1 when it does not say.
int radioPathHashSize(BuildContext context) {
  final m = AppScope.maybeOf(context)?.radioSession?.companionDetails?.pathHashMode;
  return m == null || m < 0 || m > 2 ? 1 : m + 1;
}

class _RouteEditScreenState extends State<RouteEditScreen> {
  late final List<RouteStop> _hops = _current();
  final _search = TextEditingController();
  final Map<String, List<String>> _linked = {};
  bool _saving = false;
  static const int _shown = 40;

  /// The saved route, when every hop of it is one known repeater; else empty (the person picks it anew).
  List<RouteStop> _current() {
    final out = <RouteStop>[];
    for (final h in widget.contact.routeIds) {
      final fits = [for (final s in widget.stops) if (s.key.startsWith(h.toLowerCase())) s];
      if (fits.length != 1) return [];
      out.add(fits.single);
    }
    return out;
  }

  @override
  void initState() {
    super.initState();
    _loadLinks();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadLinks() async {
    final k = _hops.lastOrNull?.key;
    if (k == null || _linked.containsKey(k)) return;
    _linked[k] = const [];
    try {
      final l = await widget.neighbours(k);
      if (mounted) setState(() => _linked[k] = l);
    } catch (_) {
      // Offline: the nearest come first instead.
    }
  }

  void _change(VoidCallback f) {
    setState(f);
    _loadLinks();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final route = PathRoute(widget.hashSize, [for (final s in _hops) decodeHexPrefix(s.key, widget.hashSize)]);
    final why = await widget.manager.setRoute(widget.contact.publicKey, route);
    if (!mounted) return;
    setState(() => _saving = false);
    if (why != null) {
      showAppToast(context, why, kind: AppToastKind.error);
      return;
    }
    AppHaptics.success();
    showAppToast(context, 'Path saved on your radio', kind: AppToastKind.success);
    Navigator.of(context).pop(true);
  }

  /// Picked repeaters the radio cannot tell from another one it could reach.
  String? get _twins {
    final known = [for (final s in widget.stops) PathCandidate(s.key, s.name)];
    final hit = findHashCollisions([for (final s in _hops) PathCandidate(s.key, s.name)], known, widget.hashSize).firstOrNull;
    if (hit == null) return null;
    final mine = _hops.firstWhere((s) => s.key.startsWith(hit.hash)).name;
    final other = hit.nodes.firstWhere((n) => n.name != mine, orElse: () => hit.nodes.last).name;
    return '$mine and $other look the same to your radio. The path still works when only one of them is in range.';
  }

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final last = _hops.lastOrNull;
    final linked = last == null ? const <String>[] : _linked[last.key] ?? const <String>[];
    final target = widget.contact.publicKey.toLowerCase();
    final full = _hops.length >= maxHopsFor(widget.hashSize);
    final list = full ? const <RouteStop>[] : orderStops(widget.stops, last: last ?? widget.here, linked: linked, taken: {target, for (final h in _hops) h.key}, search: _search.text);
    final twins = _twins;
    final name = widget.contact.displayName;
    return Scaffold(
      backgroundColor: col.bg,
      appBar: CupertinoNavigationBar(
        backgroundColor: col.bg,
        border: null,
        middle: const Text('Set path'),
        trailing: CupertinoButton(
          key: const Key('route-edit-save'),
          padding: EdgeInsets.zero,
          onPressed: _saving || !widget.manager.connected ? null : _save,
          child: _saving ? const CupertinoActivityIndicator() : const Text('Save'),
        ),
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(padding: const EdgeInsets.only(bottom: Gap.xl), children: [
              ProfileGroup(
                rows: [
                  Padding(
                    padding: const EdgeInsets.all(Layout.screenMargin),
                    child: HopChain(key: const Key('route-edit-chain'), nodes: [const HopNode('You'), for (final s in _hops) HopNode(s.name), HopNode(name)]),
                  ),
                  if (_hops.isNotEmpty)
                    ProfileRow(
                      key: const Key('route-edit-remove-last'),
                      label: 'Remove ${last!.name}',
                      destructive: true,
                      onTap: () => _change(_hops.removeLast),
                    ),
                ],
                footer: !widget.manager.connected
                    ? 'Connect your radio to save.'
                    : twins ?? (_hops.isEmpty ? 'With no repeater picked, Save sends straight to $name.' : null),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.m),
                child: CupertinoSearchTextField(
                  key: const Key('route-edit-search'),
                  controller: _search,
                  placeholder: _hops.isEmpty ? 'First repeater' : 'Next repeater after ${last!.name}',
                  style: AppType.body.copyWith(color: col.textPrimary),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin + Gap.l),
                  child: Text(full ? 'That is the longest path a radio can hold.' : 'No repeater by that name.', style: AppType.footnote.copyWith(color: col.textMuted)),
                )
              else
                ProfileGroup(rows: [
                  for (final s in list.take(_shown))
                    ProfileRow(
                      key: Key('route-stop-${s.key}'),
                      // Two repeaters with one name: the short ID tells them apart.
                      label: list.any((o) => o.key != s.key && o.name == s.name) ? '${s.name} (${meshId(s.key)})' : s.name,
                      value: linked.contains(s.key) ? 'Hears ${last!.name}' : _distance(context, s, last ?? widget.here),
                      onTap: () => _change(() {
                        _hops.add(s);
                        _search.clear();
                        AppHaptics.selection();
                      }),
                    ),
                ], footer: list.length > _shown ? '${list.length - _shown} more. Search by name to find them.' : null),
            ]),
          ),
        ),
      ),
    );
  }

  String? _distance(BuildContext context, RouteStop s, RouteStop? from) {
    final km = s.kmFrom(from);
    return km == null ? null : AppScope.unitsOf(context).distance(km * 1000);
  }
}
