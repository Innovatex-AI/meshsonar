// "In other regions": what a search inside one region also matches in the rest of the network, each node with its region's
// name (website twin: components/analyzer/elsewhere.tsx). The region's own answer never waits for it.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/v1/search_api.dart';
import '../app.dart';
import '../design/adaptive_tiles.dart';

/// A region's name as the region list has it, else its code.
String regionNameOf(BuildContext context, String slug) {
  for (final r in AppScope.maybeOf(context)?.regionIndex ?? const []) {
    if (r.slug == slug) return r.name as String;
  }
  return slug.toUpperCase();
}

class OtherRegionHits extends StatefulWidget {
  /// The region that was searched: its site and its slug.
  final String regionUrl, regionSlug;

  /// The text that was searched (already debounced by the page).
  final String query;

  /// The region itself found nothing: then this says that it is looking, and when no other region has it.
  final bool alone;
  final int max;
  final void Function(SearchHit hit) onOpen;
  final EdgeInsetsGeometry padding;
  const OtherRegionHits({super.key, required this.regionUrl, required this.regionSlug, required this.query, required this.onOpen, this.alone = false, this.max = 5, this.padding = EdgeInsets.zero});

  @override
  State<OtherRegionHits> createState() => _OtherRegionHitsState();
}

class _OtherRegionHitsState extends State<OtherRegionHits> {
  List<SearchHit>? _hits;
  bool _loading = false;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(OtherRegionHits old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query || old.regionUrl != widget.regionUrl) unawaited(_load());
  }

  Future<void> _load() async {
    final gen = ++_gen;
    _hits = null;
    _loading = widget.query.trim().length >= 2 && everyRegionUrl(widget.regionUrl) != null;
    if (!_loading) return;
    final hits = await searchOtherRegions(widget.regionUrl, widget.query, region: widget.regionSlug);
    if (!mounted || gen != _gen) return;
    setState(() {
      _hits = hits;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final hits = _hits ?? const <SearchHit>[];
    if (hits.isEmpty) {
      final word = !widget.alone
          ? null
          : _loading
              ? 'Searching the other regions…'
              : _hits != null
                  ? 'No node in another region matches either.'
                  : null;
      return word == null
          ? const SizedBox.shrink()
          : Padding(padding: const EdgeInsets.all(8), child: Text(word, key: const Key('other-regions-note'), textAlign: TextAlign.center, style: muted));
    }
    return Column(
      key: const Key('other-regions'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: widget.padding.add(const EdgeInsets.only(top: 12, bottom: 4)),
          child: Semantics(header: true, child: Text('In other regions', style: t.textTheme.titleSmall)),
        ),
        for (final h in hits.take(widget.max))
          AppListTile(
            key: ValueKey('other-region-hit-${h.title}'),
            contentPadding: widget.padding,
            leading: const Icon(Icons.cell_tower),
            title: Text(h.title, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text([regionNameOf(context, h.region!), ?h.subtitle].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => widget.onOpen(h),
          ),
      ],
    );
  }
}
