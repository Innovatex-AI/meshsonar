// The parts every page with paths shares (the website's components/map/paths-view.tsx): the row of path buttons over the map, the map
// (paths_layer.dart), the line that says what was picked or tapped, the key, what stands out, the filter, and the list. "All paths" is first;
// a path is picked with its button, its row in the list or its number on the map, and a second tap brings all of them back.
//
// Keys: 'paths-pick', 'paths-all', 'path-chip-<n>', 'paths-caption', 'path-key', 'paths-facts', 'paths-filter', 'paths-filter-clear',
// 'paths-filter-by|length|through|order', 'path-row-<i>', 'paths-map-screen'.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/hop_words.dart';
import '../../../core/path_model.dart';
import '../../app.dart' show AppScope;
import '../../pick_field.dart';
import '../../repeaters/map_parts.dart' show RepeaterMapFrame;
import '../../theme.dart';
import '../look_marker.dart';
import '../map_preview.dart';
import 'path_layer.dart' show activePathStyle;
import 'path_map.dart' show stillMapTiles;
import 'paths_layer.dart';

export '../../../core/path_model.dart';
export 'paths_layer.dart';

bool _dark(BuildContext context) => Theme.of(context).brightness == Brightness.dark;

/// A path's number in its color: the same mark as on its line on the map.
class PathDot extends StatelessWidget {
  final int n, slot;
  const PathDot(this.n, {super.key, required this.slot});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: HopBadge(n, radius: 11, dark: _dark(context), ink: pathInk(slot, dark: _dark(context))));
}

/// "Path 3, 4 hops: Scooter, Ridge, …" for a screen reader.
String pathSpoken(PathItem p) => 'Path ${p.n}, ${hopsText(p.hops.length)}${p.hops.isEmpty ? '' : ': ${p.names.join(', ')}'}';

/// "heard by A, B", or "".
String heardWords(PathItem p) => p.heardBy.isEmpty ? '' : 'heard by ${p.heardBy.map((o) => o.name).toSet().join(', ')}';

/// Over the map: all paths, or one. The colored ones, and the picked one when it has no color of its own; the list has every path.
class PathPicker extends StatefulWidget {
  final PathsController paths;
  const PathPicker({super.key, required this.paths});

  @override
  State<PathPicker> createState() => _PathPickerState();
}

class _PathPickerState extends State<PathPicker> {
  final Map<int, GlobalKey> _at = {};
  int? _last;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.paths,
        builder: (context, _) {
          final s = widget.paths;
          if (s.shown.length < 2) return const SizedBox.shrink();
          final first = [for (final p in s.shown) if (s.slots.containsKey(p.n)) p], one = s.one;
          final list = one == null || first.contains(one) ? first : [...first, one];
          if (one?.n != _last) {
            _last = one?.n;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              final c = _at[_last]?.currentContext, row = c?.findRenderObject(), at = c == null ? null : Scrollable.maybeOf(c)?.position;
              if (row == null || at == null) return;
              // Clear of the faded edge, so its number reads fully.
              final to = RenderAbstractViewport.of(row).getOffsetToReveal(row, 0).offset - _fadePx;
              at.animateTo(to.clamp(at.minScrollExtent, at.maxScrollExtent), duration: const Duration(milliseconds: 200), curve: Curves.ease);
            });
          }
          // "All paths" stays where it is; the paths scroll beside it.
          final every = _chip(context, key: const Key('paths-all'), on: one == null, label: 'All paths', onTap: () => s.pick(null), child: const Text('All paths'));
          final large = MediaQuery.textScalerOf(context).scale(10) > 15; // no room for both: it scrolls with them
          return Row(key: const Key('paths-pick'), children: [
            if (!large) ...[every, const SizedBox(width: 6)],
            Expanded(
              child: _FadeEdges(
                  child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  if (large) ...[every, const SizedBox(width: 6)],
                  for (final p in list)
                    Padding(
                      key: _at[p.n] ??= GlobalKey(),
                      padding: const EdgeInsets.only(right: 6),
                      child: _chip(context, key: Key('path-chip-${p.n}'), on: one?.n == p.n, label: pathSpoken(p), onTap: () => s.pick(p.n), child: _path(context, p)),
                    ),
                ]),
              )),
            ),
          ]);
        },
      );

  Widget _path(BuildContext context, PathItem p) {
    final t = Theme.of(context), muted = t.colorScheme.onSurfaceVariant, straight = widget.paths.straight(p), names = [for (final n in p.names) n.startsWith('Likely ') ? n.substring(7) : n];
    Widget name(String s) => ConstrainedBox(constraints: BoxConstraints(maxWidth: straight ? 190 : 118), child: Text(s, maxLines: 1, overflow: TextOverflow.ellipsis));
    return Row(mainAxisSize: MainAxisSize.min, children: [
      PathDot(p.n, slot: widget.paths.slotOf(p.n)),
      const SizedBox(width: 8),
      Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          name(names.isEmpty ? (p.ahead ? 'No repeater left ahead' : 'Straight from the sender') : straight ? 'Straight to this repeater' : names.first),
          if (names.length > 1) ...[Text(names.length > 2 ? ' › … › ' : ' › ', style: TextStyle(color: muted)), name(names.last)],
        ]),
        Text(hopsText(p.hops.length), style: t.textTheme.bodySmall?.copyWith(color: muted)),
      ]),
    ]);
  }

  Widget _chip(BuildContext context, {required Key key, required bool on, required String label, required VoidCallback onTap, required Widget child}) {
    final t = Theme.of(context), cs = t.colorScheme;
    return Semantics(
      button: true,
      selected: on,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: on ? cs.surfaceContainerHighest : cs.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24), side: BorderSide(color: on ? cs.onSurface : cs.outlineVariant, width: on ? 1.5 : 1)),
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(24),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: DefaultTextStyle.merge(style: t.textTheme.bodyMedium?.copyWith(fontWeight: on ? FontWeight.w700 : FontWeight.w500, color: cs.onSurface), child: Center(widthFactor: 1, child: child)),
            ),
          ),
        ),
      ),
    );
  }
}

/// How wide the row of path buttons fades at an edge with more behind it.
const double _fadePx = 36;

/// A row that scrolls sideways fades where there is more of it.
class _FadeEdges extends StatefulWidget {
  final Widget child;
  const _FadeEdges({required this.child});

  @override
  State<_FadeEdges> createState() => _FadeEdgesState();
}

class _FadeEdgesState extends State<_FadeEdges> {
  bool _before = false, _after = false;

  bool _see(ScrollMetrics m) {
    final before = m.extentBefore > 1, after = m.extentAfter > 1;
    if (before != _before || after != _after) {
      setState(() {
        _before = before;
        _after = after;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) => _see(n.metrics),
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (n) => _see(n.metrics),
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (r) {
              // Only its opacity counts.
              final full = Theme.of(context).colorScheme.surface, none = full.withValues(alpha: 0), edge = _fadePx / math.max(r.width, 2 * _fadePx);
              return LinearGradient(
                colors: [_before ? none : full, full, full, _after ? none : full],
                stops: [0, edge, 1 - edge, 1],
              ).createShader(r);
            },
            child: widget.child,
          ),
        ),
      );
}

/// The map alone: it follows [paths] and frames what is drawn.
class PathsMap extends StatefulWidget {
  final PathsController paths;

  /// For a screen reader: "Paths this packet took".
  final String label;
  final bool full;
  final bool? tiles;
  final Key? mapKey;
  const PathsMap({super.key, required this.paths, required this.label, this.full = false, this.tiles, this.mapKey});

  @override
  State<PathsMap> createState() => _PathsMapState();
}

class _PathsMapState extends State<PathsMap> {
  final MapController _map = MapController();
  bool _ready = false;
  late List<LatLng> _framed = widget.paths.framed;

  @override
  void initState() {
    super.initState();
    widget.paths.addListener(_changed);
  }

  @override
  void didUpdateWidget(PathsMap old) {
    super.didUpdateWidget(old);
    if (identical(old.paths, widget.paths)) return;
    old.paths.removeListener(_changed);
    widget.paths.addListener(_changed);
    _changed();
  }

  @override
  void dispose() {
    widget.paths.removeListener(_changed);
    _map.dispose();
    super.dispose();
  }

  void _changed() {
    final pts = widget.paths.framed;
    if (pts.length == _framed.length && Iterable<int>.generate(pts.length).every((i) => pts[i] == _framed[i])) return;
    _framed = pts;
    if (pts.isEmpty || !_ready) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _framed.isNotEmpty) _map.fitCamera(_fit());
    });
  }

  CameraFit _fit() => CameraFit.bounds(
        bounds: LatLngBounds.fromPoints(_framed),
        // Room for a pin above its point and for the names, and at the right for the map's buttons, which no pin may stand under.
        padding: const EdgeInsets.fromLTRB(52, 60, 80, 40),
        maxZoom: 13,
      );

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        label: 'Map. ${widget.label}: ${widget.paths.one == null ? '${widget.paths.shown.length} paths' : pathSpoken(widget.paths.one!)}',
        // The full map's buttons stay readable.
        excludeSemantics: !widget.full,
        child: MapPreview(
          mapKey: widget.mapKey,
          controller: _map,
          center: _framed.firstOrNull,
          fit: _framed.isEmpty ? null : _fit(),
          interaction: widget.full ? MapPreviewInteraction.edit : MapPreviewInteraction.zoom,
          tiles: stillMapTiles(widget.tiles),
          onMapReady: () => _ready = true,
          overlays: [PathsLayer(paths: widget.paths)],
        ),
      );
}

/// Under the map: the picked path in full, or the repeater that was tapped and the paths it is on.
class PathCaption extends StatelessWidget {
  final PathsController paths;

  /// True where the picked path is already said in full below.
  final bool onlyAsked;
  const PathCaption({super.key, required this.paths, this.onlyAsked = false});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: paths,
        builder: (context, _) {
          final t = Theme.of(context), muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
          final asked = paths.asked, one = paths.one;
          Widget box(Widget child) => Padding(key: const Key('paths-caption'), padding: const EdgeInsets.only(top: Gap.s), child: Semantics(liveRegion: true, child: child));
          if (asked != null) {
            final over = paths.pathsOver(asked);
            return box(Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(asked.key != null && asked.key == paths.self ? '${asked.name}, this repeater' : (asked.n == 0 ? 'Sent by ${asked.name}' : asked.name), style: t.textTheme.titleSmall),
              if (paths.shown.length > 1) ...[
                Text(over.length == paths.shown.length ? 'on every path' : 'on ${over.length == 1 ? 'path' : 'paths'}', semanticsLabel: 'on ${over.map((p) => 'path ${p.n}').join(', ')}', style: muted),
                if (over.length < paths.shown.length)
                  for (final p in over)
                    InkResponse(key: Key('path-over-${p.n}'), radius: 22, onTap: () => paths.pick(p.n), child: PathDot(p.n, slot: paths.slotOf(p.n))),
              ],
            ]));
          }
          if (onlyAsked || one == null || paths.items.length < 2) return const SizedBox.shrink();
          final heard = heardWords(one);
          return box(Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            PathDot(one.n, slot: paths.slotOf(one.n)),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                PathNames(one, self: paths.self),
                Text([if (pathWords(one.names).likely) 'Likely route', hopsText(one.hops.length), if (heard.isNotEmpty) heard].join(' · '), style: muted),
              ]),
            ),
          ]));
        },
      );
}

/// A path by its repeaters, in order: "Scooter › Ridge". The page's own repeater is bold. [short]: a hop that matches many repeaters is
/// counted instead of listed, and a path of nothing else says so in one line.
class PathNames extends StatelessWidget {
  final PathItem p;
  final String? self;
  final bool short;
  const PathNames(this.p, {super.key, this.self, this.short = false});

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    if (p.hops.isEmpty) return Text(noHopsText(ahead: p.ahead), style: style);
    if (self != null && p.hops.length == 1 && p.hops.single.key == self) return Text('Straight to this repeater', style: style);
    final w = pathWords(p.names);
    if (short && w.unclear) {
      return Text(p.hops.length == 1 ? 'Repeater not certain: its short ID matches several' : 'Repeaters not certain: short IDs match several', style: style);
    }
    String say(String name) => short && hopMatches(name) > 2 ? 'one of ${hopMatches(name)} repeaters' : name;
    return Text.rich(
      TextSpan(children: [
        for (final (i, h) in p.hops.indexed) ...[
          if (i > 0) const TextSpan(text: ' › '),
          TextSpan(text: say(w.names[i]), style: self != null && h.key == self ? const TextStyle(fontWeight: FontWeight.w700) : null),
        ],
      ]),
      style: style,
    );
  }
}

/// What the lines and marks mean, only what is in the picture.
class PathsKey extends StatelessWidget {
  final PathsController paths;
  const PathsKey({super.key, required this.paths});

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: paths, builder: (context, _) => _key(context));

  Widget _key(BuildContext context) {
    final t = Theme.of(context), dark = _dark(context), m = multiPathStyle(), one = paths.one;
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    Widget item(Widget mark, String text) => Row(mainAxisSize: MainAxisSize.min, children: [ExcludeSemantics(child: mark), const SizedBox(width: 6), Flexible(child: Text(text, style: muted))]);
    Widget bar(Color c, double h) => Container(width: 26, height: h, color: c);
    final legs = sideBySide([for (final p in paths.drawn) ...p.legs(paths.slotOf(p.n))], sharedFrom: m.sharedFrom), dashed = [for (final l in legs) if (l.dashed) l.slot];
    final gray = one != null ? 0 : [for (final p in paths.shown) if (paths.onMap(p.n) && paths.slotOf(p.n) < 0) p].length;
    final gaps = paths.drawn.fold<int>(0, (n, p) => n + p.unplaced.length);
    final self = [for (final p in paths.drawn) for (final h in p.placed) if (paths.self != null && h.key == paths.self) h.name].firstOrNull;
    final dot = Color(m.stop(dark: dark));
    return Padding(
      padding: const EdgeInsets.only(top: Gap.s),
      child: Wrap(key: const Key('path-key'), spacing: 14, runSpacing: 6, children: [
        if (one == null)
          item(Column(mainAxisSize: MainAxisSize.min, children: [for (var i = 0; i < 3; i++) bar(Color(m.line(i, dark: dark)), 3)]), legs.isEmpty ? 'One color and number for each path' : 'One color for each path, with its number on the line')
        else if (one.placed.isNotEmpty)
          item(HopBadge(1, radius: 9, dark: dark, ink: pathInk(paths.slotOf(one.n), dark: dark), ring: true), 'Repeaters, numbered in order'),
        if (one == null && legs.any((l) => l.many.isNotEmpty)) item(bar(Color(m.line(-1, dark: dark)), m.sharedWidthPx), 'Many paths share this link'),
        if (gray > 0) item(bar(Color(m.line(-1, dark: dark)), 1.5), '$gray more in thin gray: pick one in the list'),
        if (dashed.isNotEmpty)
          item(
              Row(mainAxisSize: MainAxisSize.min, children: [
                for (var i = 0; i < 3; i++) Container(width: 7, height: 3, margin: const EdgeInsets.only(right: 3), color: Color(m.line(dashed.reduce(math.max), dark: dark))),
              ]),
              'Likely: a dashed line'),
        if (one == null && self != null)
          item(
              Container(
                width: 18,
                height: 18,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: dot, width: 1.5)),
                child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: dot)),
              ),
              '$self, this repeater'),
        if (legs.any((l) => l.last)) item(_observer(dark), activePathStyle()?.observerLabel ?? 'Observer that heard it'),
        if (gaps > 0)
          Text(
            one == null ? 'Lines stop where a position is not known.' : '$gaps of ${one.hops.length} hops ${gaps == 1 ? 'has' : 'have'} no position: listed, not drawn.',
            key: const Key('path-key-unplaced'),
            style: muted,
          ),
      ]),
    );
  }

  static Widget _observer(bool dark) => SizedBox(width: 18, height: 24, child: FittedBox(child: SizedBox(width: 40, height: 60, child: Align(alignment: const Alignment(0, .9), child: SizedBox(width: 1, height: 1, child: LookMarker(role: 'observer', plain: true, dark: dark))))));
}

/// What stands out over the paths shown. [packets] = the paths through a repeater, counted in packets; else one packet's.
class PathFactsList extends StatelessWidget {
  final PathsController paths;
  final bool packets;

  /// A page's own facts about the paths shown.
  final List<(String, String)> Function(List<PathItem> shown)? more;
  const PathFactsList({super.key, required this.paths, this.packets = false, this.more});

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: paths, builder: (context, _) => _facts(context));

  Widget _facts(BuildContext context) {
    final s = paths.shown;
    if (s.length < 2) return const SizedBox.shrink();
    final f = PathFacts.of(s, self: paths.self), total = s.fold<int>(0, (n, p) => n + p.count), t = Theme.of(context);
    final most = s.reduce((a, b) => b.count > a.count ? b : a), longest = f.longest;
    String? km(PathItem p) {
      final legs = [for (final l in p.legs()) if (!l.last) l];
      if (legs.length != p.hops.length - (p.from?.placed ?? false ? 0 : 1) || legs.isEmpty || p.unplaced.isNotEmpty) return null;
      const d = Distance();
      return AppScope.unitsOf(context).distance(legs.fold<double>(0, (n, l) => n + d(LatLng(l.aLat, l.aLon), LatLng(l.bLat, l.bLon))));
    }

    final rows = <(String, String)>[
      if (packets && total > 0) ('Most used', 'Path ${most.n}, ${(most.count / total * 100).round()}% of these packets'),
      if (f.top != null) ('On most paths', '${f.top!.name}, ${f.top!.paths} of ${s.length}'),
      if (longest != null && longest.hops.isNotEmpty) ('Longest', ['Path ${longest.n}', hopsText(longest.hops.length), ?km(longest)].join(', ')),
      if (f.weakest != null) ('Weakest signal', 'Path ${f.weakest!.n}, ${f.weakest!.snr.toStringAsFixed(1)} dB at ${f.weakest!.name}'),
      ...?more?.call(s),
    ];
    return Padding(
      key: const Key('paths-facts'),
      padding: const EdgeInsets.only(top: Gap.m),
      child: LayoutBuilder(
        builder: (context, box) {
          final two = box.maxWidth >= 340 && MediaQuery.textScalerOf(context).scale(10) < 14;
          return Wrap(spacing: Gap.m, runSpacing: Gap.s, children: [
            for (final (k, v) in rows)
              SizedBox(
                width: two ? (box.maxWidth - Gap.m) / 2 - 0.5 : box.maxWidth,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(k, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                  Text(v, style: t.textTheme.bodyMedium),
                ]),
              ),
          ]);
        },
      ),
    );
  }
}

/// For people who want more: which paths to show and in what order. Closed until asked for, and only with enough paths to need it.
class PathFilters extends StatefulWidget {
  final PathsController paths;
  final bool packets;
  const PathFilters({super.key, required this.paths, this.packets = false});

  @override
  State<PathFilters> createState() => _PathFiltersState();
}

class _PathFiltersState extends State<PathFilters> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.paths,
        builder: (context, _) {
          final s = widget.paths, f = s.filter;
          if (s.items.length < 4) return const SizedBox.shrink();
          final by = {for (final p in s.items) for (final o in p.heardBy) o.name}.toList()..sort();
          final over = pathRepeaters(s.items, self: s.self);
          final lengths = {for (final p in s.items) for (final l in PathLength.values) if (l.fits(p.hops.length)) l};
          void set({String? heardBy, String? through, PathLength? length, PathOrder? order}) =>
              s.filter = PathFilter(heardBy: heardBy, through: through, length: length, order: order ?? f.order);
          Widget field(Widget w) => Padding(padding: const EdgeInsets.only(top: Gap.s), child: w);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: Gap.s, children: [
              TextButton.icon(
                key: const Key('paths-filter'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: Gap.xs)),
                icon: Icon(_open ? Icons.expand_less : Icons.tune, size: 18),
                label: const Text('Filter paths'),
                onPressed: () => setState(() => _open = !_open),
              ),
              if (f.narrows) ...[
                Text('${s.shown.length} of ${s.items.length} paths', style: Theme.of(context).textTheme.bodySmall),
                TextButton(key: const Key('paths-filter-clear'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => set(), child: const Text('Clear')),
              ],
            ]),
            if (_open) ...[
              if (by.length > 1)
                field(PickField<String?>(
                  key: const Key('paths-filter-by'),
                  dense: true,
                  label: 'Heard by',
                  value: f.heardBy,
                  options: [const PickOption(null, 'Any observer'), for (final n in by) PickOption(n, n)],
                  onChanged: (v) => set(heardBy: v, through: f.through, length: f.length),
                )),
              if (lengths.length > 1)
                field(PickField<PathLength?>(
                  key: const Key('paths-filter-length'),
                  dense: true,
                  label: 'Hops',
                  value: f.length,
                  options: [const PickOption(null, 'Any'), for (final l in PathLength.values) if (lengths.contains(l)) PickOption(l, l.label)],
                  onChanged: (v) => set(heardBy: f.heardBy, through: f.through, length: v),
                )),
              if (over.length > 1)
                field(PickField<String?>(
                  key: const Key('paths-filter-through'),
                  dense: true,
                  label: 'Through',
                  value: f.through,
                  options: [const PickOption(null, 'Any repeater'), for (final r in over.take(40)) PickOption(r.key, '${r.name} (${r.paths})')],
                  onChanged: (v) => set(heardBy: f.heardBy, through: v, length: f.length),
                )),
              field(PickField<PathOrder>(
                key: const Key('paths-filter-order'),
                dense: true,
                label: 'Order',
                value: f.order,
                options: [
                  PickOption(PathOrder.listed, widget.packets ? 'Most used first' : 'As numbered'),
                  if (widget.packets) const PickOption(PathOrder.latest, 'Latest first'),
                  const PickOption(PathOrder.longest, 'Longest first'),
                ],
                onChanged: (v) => set(heardBy: f.heardBy, through: f.through, length: f.length, order: v),
              )),
              const SizedBox(height: Gap.s),
            ],
          ]);
        },
      );
}

/// One path in a list: its number in its color, its repeaters by name, and [detail]. A tap shows it alone.
class PathRow extends StatelessWidget {
  final PathsController paths;
  final PathItem p;
  final String detail;
  const PathRow({super.key, required this.paths, required this.p, required this.detail});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), cs = t.colorScheme, several = paths.items.length > 1, on = several && paths.one?.n == p.n && paths.shown.length > 1;
    return Semantics(
      button: several,
      selected: on,
      child: Material(
        color: on ? cs.surfaceContainerHighest : Colors.transparent,
        borderRadius: BorderRadius.circular(Corners.small),
        child: InkWell(
          borderRadius: BorderRadius.circular(Corners.small),
          onTap: several ? () => paths.pick(p.n) : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.s, vertical: 7),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (several) ...[PathDot(p.n, slot: paths.slotOf(p.n)), const SizedBox(width: Gap.s)],
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    PathNames(p, self: paths.self, short: several && !on),
                    Text([if (pathWords(p.names).likely) 'Likely route', detail].join(' · '), style: t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The map in a page: the path buttons, the map with its full-screen button, what was picked, and the key.
class PathsMapSection extends StatelessWidget {
  final PathsController paths;
  final String title;
  final bool? tiles;

  /// The keys of the map's frame, its full-screen button and the full-screen page.
  final String id;
  const PathsMapSection({super.key, required this.paths, required this.title, required this.id, this.tiles});

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        PathPicker(paths: paths),
        const SizedBox(height: Gap.s),
        RepeaterMapFrame(
          key: Key(id),
          buttonKey: Key('$id-full'),
          map: PathsMap(paths: paths, label: title, tiles: tiles),
          onFullScreen: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PathsMapScreen(key: Key('$id-screen'), paths: paths, title: title, tiles: tiles))),
        ),
        PathCaption(paths: paths),
        PathsKey(paths: paths),
      ]);
}

/// The same map over the whole screen. What is picked here stays picked on the page.
class PathsMapScreen extends StatelessWidget {
  final PathsController paths;
  final String title;
  final bool? tiles;
  const PathsMapScreen({super.key, required this.paths, required this.title, this.tiles});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)),
        body: SafeArea(
          top: false,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(padding: const EdgeInsets.fromLTRB(Gap.m, Gap.xs, Gap.m, Gap.s), child: PathPicker(paths: paths)),
            Expanded(child: PathsMap(paths: paths, label: title, full: true, tiles: tiles)),
            PathsFoot(children: [PathCaption(paths: paths), PathsKey(paths: paths)]),
          ]),
        ),
      );
}

/// Under a full-screen map: as high as it needs, never more than a third of the screen.
class PathsFoot extends StatelessWidget {
  final List<Widget> children;
  const PathsFoot({super.key, required this.children});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .34),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Gap.m, 0, Gap.m, Gap.s),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children),
        ),
      );
}
