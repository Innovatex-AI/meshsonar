// Shared bits of the Nodes screens (AZ-3.4): the favourite star, the status dot, a section card, key-value rows, the
// refresh line (UpdatedLine), and plain value formatting (distance through Units, volts, clock offsets).
// The bell (Watch) was removed in build 77 (Round 2 N-U9): it saved a watch that never alerted. Watches already saved
// stay on the phone (lib/core/v1/favourites_store.dart) and are simply not shown.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../../../core/time_format.dart';
import '../../../core/units.dart' show refreshChoices, refreshWord;
import '../../../core/v1/nodes_api.dart';
import '../../app.dart';
import '../../design/app_surfaces.dart' show AppAction, showAppActionSheet, showAppToast;
import '../../drive/drive_clock.dart' show UiForeground;
import '../network_context.dart';
import '../../../radio/path_tools.dart' show unnamedLabel;

/// The line over a list the server sent from its store while it works out a new one: its times never read as current ones.
class RebuildingNote extends StatelessWidget {
  final DateTime since;

  /// Whether the phone still asks for the new list by itself.
  final bool asking;
  const RebuildingNote({super.key, required this.since, required this.asking});

  static String textOf(DateTime since, {required bool asking}) =>
      'Last-heard times as of ${timeOrShortDateTime(since)}. ${asking ? 'Newer ones are being worked out and appear in a few seconds.' : 'Newer ones are not ready yet. Pull down to ask again.'}';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, 0),
      child: Semantics(
        liveRegion: true,
        child: Text(textOf(since, asking: asking), key: const Key('list-rebuilding'), style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
      ),
    );
  }
}

/// The colour of a node or observer status.
Color nodeStatusColor(BuildContext context, String status) {
  final cs = Theme.of(context).colorScheme;
  final m = MeshSonarColors.of(context);
  return switch (status) {
    'active' || 'online' => m.snrStrong,
    // Amber is the warning colour: heard less often than usual, or a report that is late.
    'degraded' || 'stale' => m.warning,
    'silent' || 'offline' => cs.error,
    _ => cs.outline,
  };
}

/// An observer's status in a word. [label] is the server's own wording, used when it sent one.
String observerStatusLabel(String s, {String? label}) =>
    label ??
    switch (s) {
      'online' => 'Online',
      'stale' => 'Quiet',
      'offline' => 'Offline',
      _ => 'Not known yet',
    };

String observerKindLabel(String k) => switch (k) {
      'fixed' => 'MeshSonar observer',
      'phone' => 'Phone observer',
      'outside' => 'Outside feed',
      _ => 'Observer',
    };

/// What an observer is, with what the server adds (Round 2 N-U4): a phone that moves or stays put, and a station
/// MeshSonar itself runs. Each addition shows only when the server sent it.
String observerKindWords(ObserverRow r) {
  if (r.kind == 'phone') {
    return switch (r.phoneKind) { 'mobile' => 'Phone observer, moving', 'fixed' => 'Phone observer, fixed', _ => 'Phone observer' };
  }
  if (r.kind == 'fixed' && r.operatedByMeshsonar == true) return 'MeshSonar observer, run by MeshSonar';
  return observerKindLabel(r.kind);
}

class StatusDot extends StatelessWidget {
  final String status;
  final double size;
  const StatusDot(this.status, {super.key, this.size = 10});
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: nodeStatusColor(context, status), shape: BoxShape.circle),
      );
}

/// "12 km" (or miles) through the Units setting.
String distanceText(BuildContext context, double km) => AppScope.unitsOf(context).distance(km * 1000);

/// "3.71 V".
String voltsText(int mv) => '${(mv / 1000).toStringAsFixed(2)} V';

/// "8 s fast", "14 min slow", "right on time".
String clockText(double s) {
  final a = s.abs();
  if (a < 1) return 'Right on time';
  final side = s > 0 ? 'fast' : 'slow';
  if (a < 90) return '${a.round()} s $side';
  if (a < 5400) return '${(a / 60).round()} min $side';
  if (a < 172800) return '${(a / 3600).floor()} h ${((a % 3600) / 60).floor()} min $side';
  return '${(a / 86400).round()} days $side';
}

/// A 0..1 share as "98%". A share is never over 100%: the server's 24 h figure counts the hour in progress as a 25th
/// hour over a 24 hour base, so it can arrive as 1.04; that is every hour heard, shown as 100%.
String shareText(double v) => '${(v.clamp(0.0, 1.0) * 100).round()}%';

/// A number with at most [dp] decimals and no trailing zeros: 910.525024 -> "910.525", 62.5 -> "62.5", 7.0 -> "7".
String trimNumber(num v, int dp) {
  final s = v.toStringAsFixed(dp);
  return s.contains('.') ? s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '') : s;
}

final RegExp _radioPart = RegExp(r'^\s*(\d+(?:\.\d+)?)\s*(mhz|khz)?\s*$', caseSensitive: false);

/// Radio settings as people read them: "910.525 MHz · BW 62.5 kHz · SF 7 · CR 5". Accepts what observers report: the raw
/// "910.525024,62.5,7,5" (frequency MHz, bandwidth kHz, spreading factor, coding rate) or the already labelled
/// "910.525024 MHz · 62.5 kHz · SF7 · CR5". Anything else is returned as it came.
String radioText(String raw) {
  final parts = raw.split(RegExp(r'\s*[,·]\s*'));
  if (parts.length != 4) return raw;
  final f = _radioPart.firstMatch(parts[0]), bw = _radioPart.firstMatch(parts[1]);
  final sf = int.tryParse(parts[2].replaceFirst(RegExp(r'^\s*SF\s*', caseSensitive: false), '').trim());
  final cr = int.tryParse(parts[3].replaceFirst(RegExp(r'^\s*CR\s*', caseSensitive: false), '').trim());
  if (f == null || bw == null || sf == null || cr == null) return raw;
  return '${trimNumber(double.parse(f.group(1)!), 3)} MHz · BW ${trimNumber(double.parse(bw.group(1)!), 2)} kHz · SF $sf · CR $cr';
}

/// One titled block of a page. Pages build a section only when it has data (a missing section is hidden).
/// A [collapsible] section is one row (title, a one-line [summary], a chevron) that opens with a tap: the long and the
/// rarely read parts of a page start closed, so the page is a few screens and not twenty.
class NodeSection extends StatelessWidget {
  final String title;
  final String? id;
  final List<Widget> children;
  final bool collapsible, initiallyOpen;

  /// What the closed row says under its title (the headline figure, or what the section is in plain words).
  final String? summary;
  final Key? summaryKey;

  /// Opens a [collapsible] section from outside (a link on the page that jumps to it).
  final ExpansibleController? controller;
  const NodeSection(
      {super.key, required this.title, required this.children, this.id, this.collapsible = false, this.initiallyOpen = false, this.summary, this.summaryKey, this.controller});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final head = Semantics(header: true, child: Text(title, style: t.textTheme.titleMedium));
    if (collapsible) {
      return Padding(
        key: id == null ? null : Key('node-section-$id'),
        padding: const EdgeInsets.only(top: Gap.xs),
        child: Theme(
          data: t.copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            key: PageStorageKey('node-${id ?? title}-tile'),
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: Gap.s),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            initiallyExpanded: initiallyOpen,
            controller: controller,
            title: head,
            subtitle: summary == null
                ? null
                : Text(summary!, key: summaryKey, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
            // The tile keeps open or closed under its key; a scrolling table inside would read that as its own position and fail.
            children: [for (final (i, c) in children.indexed) KeyedSubtree(key: PageStorageKey('node-${id ?? title}-$i'), child: c)],
          ),
        ),
      );
    }
    return Padding(
      key: id == null ? null : Key('node-section-$id'),
      padding: const EdgeInsets.only(top: Gap.l),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        head,
        const SizedBox(height: Gap.xs),
        ...children,
      ]),
    );
  }
}

/// A long list inside a section: the first [first] rows, then one "Show all N" button (44 pt) for the rest.
class NodeMoreList extends StatefulWidget {
  final String id;
  final List<Widget> children;
  final int first;
  const NodeMoreList({super.key, required this.id, required this.children, this.first = 5});
  @override
  State<NodeMoreList> createState() => _NodeMoreListState();
}

class _NodeMoreListState extends State<NodeMoreList> {
  bool _all = false;
  @override
  Widget build(BuildContext context) {
    final rows = widget.children;
    final cut = !_all && rows.length > widget.first + 1;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ...(cut ? rows.take(widget.first) : rows),
      if (cut)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: Key('node-more-${widget.id}'),
            style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
            onPressed: () => setState(() => _all = true),
            child: Text('Show all ${rows.length}'),
          ),
        ),
    ]);
  }
}

final RegExp _hexName = RegExp(r'^[0-9a-fA-F]{24,}$');

/// A name people can read: an observer or node that has no name arrives as its 64-character key, which wraps over two
/// lines and says nothing. That becomes "Unnamed 212de2ca…"; a real name is returned as it came.
String readableName(String name) => _hexName.hasMatch(name) ? unnamedLabel(name, 'Unnamed') : name;

/// "d03dac1d…46d3e1": a 64-character key on one line.
String shortKey(String key) => key.length <= 20 ? key : '${key.substring(0, 8)}…${key.substring(key.length - 6)}';

/// The public key on one line with a Copy button (the whole key goes to the clipboard).
class NodeKeyRow extends StatelessWidget {
  final String nodeKey;
  final String label;
  const NodeKeyRow(this.nodeKey, {super.key, this.label = 'Key'});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    void copy() {
      Clipboard.setData(ClipboardData(text: nodeKey));
      showAppToast(context, 'Key copied');
    }

    return InkWell(
      key: const Key('node-key-copy'),
      onTap: copy,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(children: [
          Text('$label  ', style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
          Expanded(
            child: Text(shortKey(nodeKey),
                key: const Key('node-key'), maxLines: 1, overflow: TextOverflow.ellipsis, semanticsLabel: 'Key $nodeKey', style: t.textTheme.bodyMedium),
          ),
          Icon(Icons.copy, size: 18, color: t.colorScheme.primary, semanticLabel: 'Copy the key'),
          const SizedBox(width: Gap.xs),
          Text('Copy', style: t.textTheme.labelLarge?.copyWith(color: t.colorScheme.primary)),
        ]),
      ),
    );
  }
}

/// Clock drift people can read: a small drift in seconds per day; a huge figure (a clock that jumps, or two radios on
/// one key) is said in words, not as "-67263900.0 s per day".
String driftText(double sPerDay) {
  final a = sPerDay.abs();
  if (a >= 3600) return 'Jumps around (not a steady drift)';
  final side = sPerDay >= 0 ? 'fast' : 'slow';
  return a < 0.05 ? 'None measured' : '${a.toStringAsFixed(1)} s per day $side';
}

/// A label and its value; wraps instead of clipping at large text sizes.
class KvRow extends StatelessWidget {
  final String label, value;
  final Key? valueKey;
  const KvRow(this.label, this.value, {super.key, this.valueKey});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final big = MediaQuery.textScalerOf(context).scale(14) > 20;
    final l = Text(label, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant));
    final v = Text(value, key: valueKey, style: t.textTheme.bodyMedium);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: big
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [l, v])
          : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [SizedBox(width: 160, child: l), Expanded(child: v)]),
    );
  }
}

/// The favourite star (stored on this phone).
class FavouriteStar extends StatelessWidget {
  final FavouriteKind kind;
  final String id;
  final String? name, region;
  const FavouriteStar({super.key, required this.kind, required this.id, this.name, this.region});

  @override
  Widget build(BuildContext context) => FavouritesListener(builder: (context, store) {
        final on = store.isFavourite(kind, id);
        return IconButton(
          key: Key('fav-${kind.name}-$id'),
          tooltip: on ? 'Remove from favorites' : 'Add to favorites',
          isSelected: on,
          // The star is a choice, not a warning: the accent, never amber.
          icon: Icon(on ? Icons.star : Icons.star_border, color: on ? Theme.of(context).colorScheme.primary : null),
          onPressed: () => store.toggleFavourite(kind, id, name: name, region: region),
        );
      });
}

/// The one refresh control of every page that reads from the server: "Updated 2 min ago", the time between two reads (1 minute to 1 hour, one
/// choice for the whole app and the website, kept with the account) and a refresh button. Pulling down still works.
///
/// An open page reads again by itself at the chosen time, quietly ([onReturn]; a failure leaves what is there). It never does while the app is in the
/// background, or the page is behind another page or tab: it catches up when it is seen again. Each page adds its own few seconds, so phones do not
/// all ask in the same second. The button rests for [rest] after a press.
class UpdatedLine extends StatefulWidget {
  /// When the list was loaded; null shows nothing.
  final DateTime? at;
  final DateTime Function() clock;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onReturn;

  /// The button: what pulling the page down does.
  final Future<void> Function()? onRefresh;
  static const Duration rest = Duration(seconds: 10);
  const UpdatedLine({super.key, required this.at, this.clock = DateTime.now, this.onReturn, this.onRefresh, this.padding = const EdgeInsets.fromLTRB(Gap.l, 0, Gap.xs, 0)});

  static String textOf(DateTime at, DateTime now) => 'Updated ${relativeTime(at, now: now)}';

  @override
  State<UpdatedLine> createState() => _UpdatedLineState();
}

class _UpdatedLineState extends State<UpdatedLine> {
  Timer? _tick, _resting;
  bool _busy = false, _onTop = true;

  /// The last read this line asked for by itself: one that failed is not asked for again before the chosen time is over.
  DateTime? _asked;
  final Duration _own = Duration(milliseconds: math.Random().nextInt(5000));

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted) return;
      setState(() {}); // the age in the text
      _due();
    });
    UiForeground.ensureObserving();
    UiForeground.notifier.addListener(_due);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final was = _onTop;
    _onTop = TickerMode.valuesOf(context).enabled;
    if (!was) _due(); // back on screen; a page that just opened asks for its own list first
  }

  int get _minutes => AppScope.maybeOf(context)?.settings.refreshMinutes ?? 1;

  void _due() {
    final at = widget.at;
    if (!mounted || at == null || widget.onReturn == null || _busy || !_onTop || !UiForeground.value) return;
    final now = widget.clock(), asked = _asked;
    final last = asked != null && asked.isAfter(at) ? asked : at;
    if (now.difference(last) < Duration(minutes: _minutes) + _own) return;
    _asked = now;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onReturn?.call();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _press() async {
    setState(() => _busy = true);
    _resting = Timer(UpdatedLine.rest, () {
      _resting = null;
      if (mounted) setState(() {});
    });
    try {
      await widget.onRefresh!();
    } catch (_) {
      // the page says so
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    UiForeground.notifier.removeListener(_due);
    _tick?.cancel();
    _resting?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final at = widget.at;
    if (at == null) return const SizedBox.shrink();
    final t = Theme.of(context), app = AppScope.maybeOf(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    return Padding(
      padding: widget.padding,
      child: Row(children: [
        Expanded(child: Text(UpdatedLine.textOf(at, widget.clock()), style: muted)),
        if (app != null && widget.onReturn != null)
          TextButton(
            key: const Key('refresh-every'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: Gap.xs)),
            onPressed: () async {
              final m = await showAppActionSheet<int>(context, title: 'Refresh every', actions: [
                for (final m in refreshChoices) AppAction(refreshWord(m), m, key: Key('refresh-$m'), checked: m == _minutes),
              ]);
              if (m != null) unawaited(app.updateSettings(app.settings.copyWith(refreshMinutes: m)));
            },
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(refreshWord(_minutes), style: muted, semanticsLabel: 'Refresh every ${refreshWord(_minutes)}'),
              Icon(Icons.arrow_drop_down, size: 20, color: t.colorScheme.onSurfaceVariant),
            ]),
          ),
        if (widget.onRefresh != null)
          IconButton(
            key: const Key('refresh-now'),
            tooltip: 'Refresh',
            onPressed: _busy || _resting != null ? null : _press,
            icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh, size: 20),
          ),
      ]),
    );
  }
}

/// A plain link row on a page: "Packets it heard  ›" (at least 44 pt). Find it by `link-<id>`.
class PageLink extends StatelessWidget {
  final String id, label;
  final String? detail;
  final IconData icon;
  final VoidCallback onTap;
  const PageLink({super.key, required this.id, required this.label, required this.onTap, this.detail, this.icon = Icons.chevron_right});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Semantics(
      button: true,
      child: InkWell(
        key: Key('link-$id'),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Gap.xs),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(label, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.primary)),
                  if (detail != null) Text(detail!, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                ]),
              ),
            ),
            Icon(icon, color: t.colorScheme.primary, size: 20),
          ]),
        ),
      ),
    );
  }
}

/// The "Offline - as of" / not-live note at the top of a Nodes screen.
class SourceNote extends StatelessWidget {
  final NetworkReadSource source;
  final String legacyText;
  const SourceNote({super.key, required this.source, required this.legacyText});
  @override
  Widget build(BuildContext context) {
    if (source != NetworkReadSource.legacy) return const SizedBox.shrink();
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.s),
      child: Text(legacyText, key: const Key('nodes-legacy-note'), style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
    );
  }
}
