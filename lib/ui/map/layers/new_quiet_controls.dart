// Under the "New and quiet repeaters" switch in the Layers sheet: the time, the two kinds with their counts, and every repeater of
// them by name. A row opens the repeater's page.
//
// Keys: 'nq-time', 'nq-time-<days>', 'nq-new', 'nq-quiet', 'nq-row-<new|quiet>-<key>', 'nq-more', 'nq-no-position'.
import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';

import '../../../core/analyze_model.dart' show formatInt;
import '../../../core/time_format.dart' as tf;
import '../../../core/v1/region_board_api.dart';
import '../../design/map_tokens.dart';
import '../../design/tokens.dart' show Hit;
import '../../network/nodes/node_routes.dart' show openNetworkNode;
import '../../theme.dart';
import 'new_quiet_layer.dart';
import 'new_quiet_model.dart';

class NewQuietControls extends StatefulWidget {
  final NewQuietFeed feed;
  final NewQuietChoice choice;
  final ValueChanged<NewQuietChoice> onChoice;
  const NewQuietControls({super.key, required this.feed, required this.choice, required this.onChoice});

  @override
  State<NewQuietControls> createState() => _NewQuietControlsState();
}

class _NewQuietControlsState extends State<NewQuietControls> {
  static const int _first = 8;
  bool _all = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: widget.feed, builder: (context, _) => _body(context));

  Widget _body(BuildContext context) {
    final t = Theme.of(context);
    final mc = MeshSonarColors.of(context);
    final dark = t.brightness == Brightness.dark;
    final c = widget.choice, feed = widget.feed;
    final fresh = feed.fresh(c.days), quiet = feed.quiet(c.days);
    final loaded = feed.board != null;
    final small = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final rows = <(BoardRow, BoardKind, DateTime?)>[
      if (c.fresh) for (final r in fresh) (r, BoardKind.fresh, r.firstHeardAt),
      if (c.quiet) for (final r in quiet) (r, BoardKind.quiet, r.lastHeardAt),
    ];
    final away = {for (final (r, _, _) in rows) if (r.position == null) r.key}.length;

    Widget kind(Key key, BoardKind k, String word, int n, bool on, VoidCallback onTap) => Semantics(
      toggled: on,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(Hit.min / 2),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: Hit.min),
            padding: const EdgeInsets.symmetric(horizontal: Gap.m),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Hit.min / 2),
              border: Border.all(color: on ? t.colorScheme.onSurfaceVariant : t.colorScheme.outlineVariant),
            ),
            child: Opacity(
              opacity: on ? 1 : 0.55,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                BoardKey(k),
                const SizedBox(width: 6),
                Flexible(child: Text(loaded ? '$word (${formatInt(n)})' : word, style: t.textTheme.labelLarge)),
              ]),
            ),
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.s),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          label: 'New and quiet in the last',
          child: CupertinoSlidingSegmentedControl<int>(
            key: const Key('nq-time'),
            groupValue: c.days,
            children: {
              for (final (days, label) in kNewQuietTimes)
                days: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Gap.s, vertical: 8),
                  child: Text(label, key: Key('nq-time-$days'), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
            },
            onValueChanged: (d) {
              if (d != null) widget.onChoice(c.withDays(d));
            },
          ),
        ),
        const SizedBox(height: Gap.s),
        Wrap(spacing: Gap.s, runSpacing: Gap.s, children: [
          kind(const Key('nq-new'), BoardKind.fresh, 'New', fresh.length, c.fresh, () => widget.onChoice(c.toggleFresh())),
          kind(const Key('nq-quiet'), BoardKind.quiet, 'Quiet', quiet.length, c.quiet, () => widget.onChoice(c.toggleQuiet())),
        ]),
        const SizedBox(height: Gap.s),
        Text('New: first heard in this time. Quiet: went 72 hours without an observer, a path or a drive.', style: small),
        if (feed.board?.datesReady == false) Padding(padding: const EdgeInsets.only(top: Gap.xs), child: Text('Reading the first-heard dates…', style: small)),
        for (final (r, k, at) in _all ? rows : rows.take(_first))
          InkWell(
            key: Key('nq-row-${k == BoardKind.fresh ? 'new' : 'quiet'}-${r.key}'),
            onTap: feed.region == null ? null : () => openNetworkNode(context, baseUrl: feed.region!.baseUrl, regionSlug: feed.region!.slug, nodeKey: r.key, name: r.label),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: Hit.min),
              child: Row(children: [
                BoardKey(k),
                const SizedBox(width: Gap.s),
                Expanded(
                  child: Text(
                    r.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: k == BoardKind.fresh ? MapTokens.boardNew(darkMap: dark) : MapTokens.boardQuiet(darkMap: dark),
                    ),
                  ),
                ),
                const SizedBox(width: Gap.s),
                Text(r.id, style: t.textTheme.bodySmall?.copyWith(fontFamily: 'IBMPlexMono')),
                const SizedBox(width: Gap.s),
                Text('${k == BoardKind.fresh ? 'New' : 'Heard'} ${_inWords(tf.calendarDay(at))}', style: t.textTheme.bodySmall?.copyWith(color: mc.textMuted)),
              ]),
            ),
          ),
        if (!_all && rows.length > _first)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(key: const Key('nq-more'), onPressed: () => setState(() => _all = true), child: Text('Show all ${formatInt(rows.length)}')),
          ),
        if (away > 0)
          Text(
            '${formatInt(away)} of them ${away == 1 ? 'has' : 'have'} no position, so ${away == 1 ? 'it is' : 'they are'} only in this list.',
            key: const Key('nq-no-position'),
            style: small,
          ),
      ]),
    );
  }
}

/// "Today" and "Yesterday" inside a line are lower case; a date stays as it is.
String _inWords(String day) => day == 'Today' || day == 'Yesterday' ? day.toLowerCase() : day;
