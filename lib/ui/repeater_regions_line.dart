// One "Regions" row for a repeater's detail: the region scopes it carries, as a driver's app last heard them from MeshCore's
// anonymous regions request (Tools > Discover regions and drives both ask; the server keeps the latest answer).
// GET /api/cmh/repeater-regions?key= (lib/core/wardrive_api.dart repeaterRegions), public.
//
// Three states: the region names (and when they were checked), "No region set" in the warning colour when the repeater
// answered only "*", or "Not checked yet". Shows nothing while loading and nothing when the fetch fails.
// Needs an AppScope unless [fetch] is given; without either it renders nothing.
//
// Keys: 'repeater-regions-line', 'repeater-regions-value', 'repeater-regions-note'.
import 'package:flutter/material.dart';

import '../core/time_format.dart' show relativeTime;
import '../core/wardrive_api.dart' show RepeaterRegions;
import 'app.dart' show AppScope;
import 'theme.dart';

class RepeaterRegionsLine extends StatefulWidget {
  /// The repeater's public key, 64 hex.
  final String repeaterKey;

  /// Loads the answer; defaults to the app's server (AppState.repeaterRegions). For tests.
  final Future<RepeaterRegions> Function(String repeaterKey)? fetch;

  /// "Now" for the relative time; defaults to the app's clock. For tests.
  final DateTime Function()? now;

  const RepeaterRegionsLine({super.key, required this.repeaterKey, this.fetch, this.now});

  static const String noRegionNote = 'It is not set to any region. Its owner can add one with "region put <name>", then "region save" (firmware 1.10 or newer).';
  static const String notCheckedNote = 'Drivers\u2019 apps ask repeaters they pass.';

  @override
  State<RepeaterRegionsLine> createState() => _RepeaterRegionsLineState();
}

class _RepeaterRegionsLineState extends State<RepeaterRegionsLine> {
  Future<RepeaterRegions>? _future;
  String? _loadedFor;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void didUpdateWidget(RepeaterRegionsLine old) {
    super.didUpdateWidget(old);
    if (old.repeaterKey != widget.repeaterKey) _load();
  }

  void _load() {
    final key = widget.repeaterKey.trim().toLowerCase();
    if (_loadedFor == key && _future != null) return;
    _loadedFor = key;
    final f = widget.fetch;
    if (f != null) {
      _future = f(key);
    } else if (context.getElementForInheritedWidgetOfExactType<AppScope>() != null) {
      _future = AppScope.read(context).repeaterRegions(key);
    } else {
      _future = null;
    }
  }

  DateTime _now() {
    final n = widget.now;
    if (n != null) return n();
    if (context.getElementForInheritedWidgetOfExactType<AppScope>() != null) return AppScope.read(context).services.clock();
    return DateTime.now();
  }

  @override
  Widget build(BuildContext context) {
    final f = _future;
    if (f == null) return const SizedBox.shrink();
    return FutureBuilder<RepeaterRegions>(
      future: f,
      builder: (context, snap) {
        // Loading or failed: no row at all.
        if (snap.connectionState != ConnectionState.done || snap.hasError || !snap.hasData) return const SizedBox.shrink();
        return _row(context, snap.data!);
      },
    );
  }

  Widget _row(BuildContext context, RepeaterRegions r) {
    final t = Theme.of(context);
    final dim = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final named = r.named;
    final String value;
    TextStyle? valueStyle = t.textTheme.bodyMedium;
    String? note;
    if (r.noRegion) {
      value = 'No region set';
      valueStyle = valueStyle?.copyWith(color: MeshSonarColors.of(context).warning, fontWeight: FontWeight.w600);
      note = RepeaterRegionsLine.noRegionNote;
    } else if (r.regions != null && named.isNotEmpty) {
      value = named.join(', ');
      final at = r.regionsAt;
      note = at == null ? null : 'checked ${relativeTime(at, now: _now())}';
    } else {
      value = 'Not checked yet';
      note = RepeaterRegionsLine.notCheckedNote;
    }
    return Padding(
      key: const Key('repeater-regions-line'),
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 110, child: Text('Regions', style: t.textTheme.labelMedium)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(value, key: const Key('repeater-regions-value'), style: valueStyle),
            if (note != null) Text(note, key: const Key('repeater-regions-note'), style: dim),
          ]),
        ),
      ]),
    );
  }
}
