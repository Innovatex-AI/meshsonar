// One thing the repeater can be asked for, with its own Pull button: a title, what is in it (or when it was pulled), the button,
// and below that what came back. Nothing is asked of the repeater until Pull is tapped, as with the round arrow in the official
// MeshCore app. Several can be tapped one after another: the first is on the air, the others say they wait.
import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';

import '../../../core/time_format.dart' as tf;
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import 'admin_controller.dart';

class PullCard extends StatelessWidget {
  final RepeaterAdminController controller;

  /// The pull this card shows ([RepeaterAdminController.pulledAt], `notices` and the waiting state go by it).
  final String id;
  final String title;

  /// What Pull brings, shown until the first pull.
  final String hint;
  final Future<void> Function() onPull;

  /// What came back. Empty before the first pull.
  final List<Widget> rows;
  final String? footer;
  const PullCard({super.key, required this.controller, required this.id, required this.title, required this.hint, required this.onPull, this.rows = const [], this.footer});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final colors = AppColors.of(context);
    final at = c.pulledAt[id];
    final error = c.notices[id];
    final (String line, Color color) = c.isPulling(id)
        ? (c.waitingLine ?? 'Waiting for an answer…', colors.textMuted)
        : c.isWaiting(id)
            ? ('Next in line', colors.textMuted)
            : error != null
                ? (error.text, colors.danger)
                : at != null
                    ? ('Pulled ${tf.relativeTime(at, now: c.now())}', colors.textMuted)
                    : (hint, colors.textMuted);
    return Padding(
      padding: const EdgeInsets.only(top: Gap.m),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          key: Key('card-$id'),
          decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(10)),
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.s, Gap.s),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Semantics(header: true, child: Text(title, style: AppType.body.copyWith(fontWeight: FontWeight.w600, color: colors.textPrimary))),
                    Semantics(liveRegion: error != null, child: Text(line, key: Key('pull-line-$id'), style: AppType.footnote.copyWith(color: color))),
                  ]),
                ),
                const SizedBox(width: Gap.s),
                PullButton(buttonKey: Key('pull-$id'), what: title, busy: c.isPending(id), onTap: onPull, onCancel: () => c.cancelPull(id)),
              ]),
            ),
            for (final r in rows) ...[
              Container(height: 0.5, margin: const EdgeInsets.only(left: Gap.l), color: colors.outline.withValues(alpha: 0.35)),
              r,
            ],
          ]),
        ),
        if (footer != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.l, 0),
            child: Text(footer!, style: AppType.footnote.copyWith(color: colors.textMuted)),
          ),
      ]),
    );
  }
}

/// "Pull", or "Cancel" while the answer is awaited. The same button for a whole section and for one setting.
class PullButton extends StatelessWidget {
  final Key buttonKey;

  /// What it pulls, for screen readers ("Pull Radio").
  final String what;
  final bool busy;
  final VoidCallback onTap, onCancel;
  const PullButton({super.key, required this.buttonKey, required this.what, required this.busy, required this.onTap, required this.onCancel});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final min = Hit.of(context);
    return Semantics(
      container: true,
      button: true,
      label: '${busy ? 'Cancel' : 'Pull'} $what',
      excludeSemantics: true,
      onTap: busy ? onCancel : onTap,
      child: CupertinoButton(
        key: buttonKey,
        minimumSize: Size(min, min),
        padding: EdgeInsets.zero,
        onPressed: busy ? onCancel : onTap,
        child: Container(
          constraints: const BoxConstraints(minWidth: 76, minHeight: 34),
          padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: 6),
          decoration: BoxDecoration(color: busy ? colors.textMuted.withValues(alpha: 0.14) : colors.accent.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(17)),
          child: busy
              ? Center(widthFactor: 1, heightFactor: 1, child: Text('Cancel', style: AppType.subhead.copyWith(fontWeight: FontWeight.w600, color: colors.textPrimary)))
              : Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
                  AppSymbolIcon(AppSymbols.arrowDown, size: 14, color: colors.accent),
                  const SizedBox(width: 4),
                  Text('Pull', style: AppType.subhead.copyWith(fontWeight: FontWeight.w600, color: colors.accent)),
                ]),
        ),
      ),
    );
  }
}
