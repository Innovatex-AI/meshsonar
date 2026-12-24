// The repeater check-up card (Dec 11 2026), first on a repeater's or room's page. Website twin: the Check-up card at the
// top of `/nodes/:key` (meshcore-insights src/components/analyzer/nodes/checkup-card.tsx). Data: `GET /v1/nodes/{key}/checkup`
// (NodePage.checkup): one verdict, the findings worst first, each with what to do. Things that work fold under one row.
import 'package:flutter/material.dart';

import '../../../core/v1/nodes_api.dart' show CheckupFinding, NodeCheckup;
import '../../theme.dart';

/// The verdict's colour: Down = error, Needs a look = warning, Healthy = the good coverage step, Not heard yet = muted.
Color checkupColour(BuildContext context, String verdict) {
  final t = Theme.of(context);
  final mc = MeshSonarColors.of(context);
  return switch (verdict) {
    'down' => t.colorScheme.error,
    'attention' => mc.warning,
    'healthy' => mc.levelGood,
    _ => t.colorScheme.onSurfaceVariant,
  };
}

/// The verdict as a small outlined chip ("Needs a look"), also used in My repeaters rows.
class CheckupChip extends StatelessWidget {
  final NodeCheckup checkup;
  const CheckupChip(this.checkup, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = checkupColour(context, checkup.verdict);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Gap.s, vertical: 2),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        border: Border.all(color: c.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(Corners.chip),
      ),
      child: Text(checkup.word.toUpperCase(),
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: c, fontWeight: FontWeight.w600, letterSpacing: 0.4)),
    );
  }
}

class CheckupCard extends StatefulWidget {
  final NodeCheckup checkup;
  const CheckupCard(this.checkup, {super.key});
  @override
  State<CheckupCard> createState() => _CheckupCardState();
}

class _CheckupCardState extends State<CheckupCard> {
  bool _showOk = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = widget.checkup;
    final tone = checkupColour(context, c.verdict);
    final issues = [for (final f in c.findings) if (f.severity != 'ok') f];
    final ok = [for (final f in c.findings) if (f.severity == 'ok') f];
    return Container(
      key: const Key('node-checkup'),
      margin: const EdgeInsets.only(top: Gap.m),
      padding: const EdgeInsets.fromLTRB(Gap.m, Gap.m, Gap.m, Gap.s),
      decoration: BoxDecoration(
        color: t.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Corners.card),
        border: Border(left: BorderSide(color: tone, width: 3)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Text('Check-up', style: t.textTheme.labelLarge?.copyWith(color: t.colorScheme.onSurfaceVariant))),
        const SizedBox(height: Gap.xs),
        Wrap(spacing: Gap.s, runSpacing: Gap.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
          CheckupChip(c),
          // The headline is often the first finding's own title: said once.
          if (!issues.any((f) => f.title == c.headline)) Text(c.headline, key: const Key('node-checkup-headline'), style: t.textTheme.titleMedium),
        ]),
        if (issues.isNotEmpty) ...[
          const SizedBox(height: Gap.s),
          for (final f in issues) _FindingRow(f),
        ],
        if (ok.isNotEmpty && issues.isEmpty) ...[
          const SizedBox(height: Gap.s),
          for (final f in ok) _FindingRow(f),
        ],
        if (ok.isNotEmpty && issues.isNotEmpty) ...[
          TextButton.icon(
            key: const Key('node-checkup-ok'),
            onPressed: () => setState(() => _showOk = !_showOk),
            icon: Icon(_showOk ? Icons.expand_less : Icons.expand_more, size: 18),
            label: Text('${ok.length} ${ok.length == 1 ? 'thing' : 'things'} working'),
          ),
          if (_showOk) for (final f in ok) _FindingRow(f),
        ],
        Padding(
          padding: const EdgeInsets.only(top: Gap.xs),
          child: Text('From the last 7 days of packets${c.regionName == null ? '' : ' in ${c.regionName}'}.',
              style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
        ),
      ]),
    );
  }
}

class _FindingRow extends StatelessWidget {
  final CheckupFinding f;
  const _FindingRow(this.f);
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final mc = MeshSonarColors.of(context);
    final (icon, colour, word) = switch (f.severity) {
      'bad' => (Icons.cancel_outlined, t.colorScheme.error, 'Problem'),
      'warn' => (Icons.warning_amber_rounded, mc.warning, 'Worth fixing'),
      'ok' => (Icons.check_circle_outline, mc.levelGood, 'Working'),
      _ => (Icons.info_outline, t.colorScheme.onSurfaceVariant, 'Good to know'),
    };
    final muted = t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant);
    return Padding(
      key: Key('node-checkup-${f.code}'),
      padding: const EdgeInsets.only(bottom: Gap.s),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 18, color: colour, semanticLabel: word)),
        const SizedBox(width: Gap.s),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(f.title, style: t.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
            if (f.detail.isNotEmpty) Text(f.detail, style: muted),
            if (f.fix != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text.rich(TextSpan(children: [
                  const TextSpan(text: 'What to do: ', style: TextStyle(fontWeight: FontWeight.w600)),
                  TextSpan(text: f.fix),
                ]), style: t.textTheme.bodyMedium),
              ),
          ]),
        ),
      ]),
    );
  }
}
