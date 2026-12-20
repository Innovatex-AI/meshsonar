// Pieces of the repeater admin page: inset-grouped lists and their rows, number and time wording. Cupertino-style, no Material
// list widgets.
import 'package:flutter/material.dart';

import '../../../core/time_format.dart' as tf;
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';

/// Number with thousands separators: 8214 -> "8,214".
String groupedInt(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// "Updated just now" / "Updated 3 min ago" (lib/core/time_format.dart relativeTime).
String updatedText(DateTime? at, DateTime now) => at == null ? 'Not updated yet' : 'Updated ${tf.relativeTime(at, now: now)}';

/// The big number's uptime: "12 d", "5 h", "7 min".
String shortUptime(int secs) {
  final d = secs ~/ 86400, h = secs ~/ 3600, m = secs ~/ 60;
  if (d > 0) return '$d d';
  if (h > 0) return '$h h';
  if (m > 0) return '$m min';
  return '$secs s';
}

/// An inset-grouped section: small caps header above, rounded block of rows, optional footer below.
class InsetGroup extends StatelessWidget {
  final String? header;
  final String? footer;
  final List<Widget> rows;
  final Key? groupKey;
  const InsetGroup({super.key, this.header, this.footer, required this.rows, this.groupKey});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: Gap.l),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (header != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.xs),
            child: Semantics(header: true, child: Text(header!.toUpperCase(), style: AppType.footnote.copyWith(color: c.textMuted))),
          ),
        Container(
          key: groupKey,
          decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(10)),
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) Container(height: 0.5, margin: const EdgeInsets.only(left: Gap.l), color: c.outline.withValues(alpha: 0.35)),
              rows[i],
            ],
          ]),
        ),
        if (footer != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.l, 0),
            child: Text(footer!, key: const Key('group-footer'), style: (t.bodySmall ?? AppType.footnote).copyWith(color: c.textMuted)),
          ),
      ]),
    );
  }
}

/// One row of an [InsetGroup]: title left, value right (stacks when the text is large), chevron when [onTap] is set.
class GroupRow extends StatelessWidget {
  final String title;
  final String? value;
  final VoidCallback? onTap;
  final Key? rowKey;
  final Key? valueKey;

  /// An action row (Announce, Sync clock, Reboot): the title in [actionColor] (the accent when null), no chevron.
  final bool action;
  final Color? actionColor;
  const GroupRow({super.key, required this.title, this.value, this.onTap, this.rowKey, this.valueKey, this.action = false, this.actionColor});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final big = MediaQuery.textScalerOf(context).scale(17) > 17 * 1.5;
    final titleColor = !action ? c.textPrimary : (onTap == null ? c.textMuted : (actionColor ?? c.accent));
    final titleW = Text(title, style: AppType.body.copyWith(color: titleColor));
    final valueW = value == null
        ? null
        : Text(value!, key: valueKey, style: AppType.num(17, weight: FontWeight.w400).copyWith(color: c.textMuted), textAlign: big ? TextAlign.start : TextAlign.end);
    final chevron = onTap == null || action ? null : AppSymbolIcon(AppSymbols.chevronRight, size: 14, color: c.textMuted);
    final body = Container(
      constraints: const BoxConstraints(minHeight: Hit.min),
      padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.s),
      child: big
          ? Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [titleW, ?valueW])),
              if (chevron != null) Padding(padding: const EdgeInsets.only(left: Gap.s), child: chevron),
            ])
          // iOS settings row: the title takes the room it needs, the value sits at the right edge (it used to start
          // mid-row and push titles onto two lines).
          : LayoutBuilder(
              builder: (context, box) => Row(children: [
                if (valueW == null) Expanded(child: titleW) else ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth * 0.55), child: titleW),
                if (valueW != null) ...[const SizedBox(width: Gap.m), Expanded(child: valueW)],
                if (chevron != null) Padding(padding: const EdgeInsets.only(left: Gap.s), child: chevron),
              ]),
            ),
    );
    return Semantics(
      key: rowKey,
      container: true,
      button: onTap != null,
      label: value == null ? title : '$title: $value',
      excludeSemantics: true,
      onTap: onTap,
      child: onTap == null ? body : GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: body),
    );
  }
}
