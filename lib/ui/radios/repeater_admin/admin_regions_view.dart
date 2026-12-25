// Regions (flood scopes): the tree, which regions allow flooding, and the default scope. Changes are confirmed, saved and read
// back. Creating regions is not offered: it is done once, on the repeater itself.
import 'package:flutter/material.dart';

import '../../../radio/repeater_admin.dart';
import '../../design/tokens.dart';
import 'admin_common.dart';
import 'admin_controller.dart';
import 'dashboard_widgets.dart';
import 'pull_card.dart';

class AdminRegionsView extends StatefulWidget {
  final RepeaterAdminController controller;
  const AdminRegionsView({super.key, required this.controller});
  @override
  State<AdminRegionsView> createState() => _AdminRegionsViewState();
}

class _AdminRegionsViewState extends State<AdminRegionsView> {
  RepeaterAdminController get c => widget.controller;
  String? _busy;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final r = c.regions;
        return AdminPageList(listKey: const Key('admin-regions'), children: [
          PullCard(
            controller: c,
            id: 'regions',
            title: 'Regions',
            hint: 'The areas it passes messages on for',
            onPull: c.loadRegions,
            rows: [
              if (r != null) ...[
                GroupRow(title: 'Its own announces use', value: r.defaultScope ?? 'No region', valueKey: const Key('v-default-region')),
                if (r.home != null && r.home != '*') GroupRow(title: 'Home region', value: r.home),
                for (final n in r.nodes) _node(context, r, n),
              ],
            ],
            footer: r == null ? null : 'It passes messages on for the regions switched on here.${r.truncated ? ' The list is long, so the repeater sent only names, not which region is inside which.' : ''}',
          ),
        ]);
      },
    );
  }

  Widget _node(BuildContext context, RepeaterRegions r, RepeaterRegionNode n) {
    final t = Theme.of(context);
    final isDefault = r.defaultScope == n.name;
    final canEdit = c.isAdmin && _busy == null;
    return Padding(
      padding: EdgeInsets.only(left: Gap.l + (n.depth.clamp(0, 4)) * 16.0, right: Gap.m),
      child: Container(
        key: Key('region-${n.name}'),
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(vertical: Gap.xs),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(n.name == '*' ? 'Everything' : n.name, style: t.textTheme.titleSmall),
              Text(n.floodAllowed ? 'Passed on' : 'Not passed on', style: t.textTheme.bodySmall),
              if (isDefault) Text('Default', style: t.textTheme.labelMedium?.copyWith(color: t.colorScheme.primary)),
            ]),
          ),
          if (c.isAdmin && n.name != '*' && !isDefault)
            TextButton(key: Key('default-${n.name}'), style: TextButton.styleFrom(minimumSize: kTarget), onPressed: canEdit ? () => _setDefault(context, n.name) : null, child: const Text('Make default')),
          Semantics(
            label: 'Flooding for ${n.name}',
            child: Switch(key: Key('flood-${n.name}'), value: n.floodAllowed, onChanged: canEdit ? (v) => _flood(context, n, v) : null),
          ),
        ]),
      ),
    );
  }

  Future<void> _show(BuildContext context, AppliedChange r) async {
    final msg = switch (r.outcome) {
      ApplyOutcome.verified => 'Saved.',
      ApplyOutcome.unverified => 'Could not verify. Pull the regions again.',
      ApplyOutcome.notApplied => 'Not applied: the repeater kept its old setting.',
      ApplyOutcome.rejected => 'The repeater refused: ${r.replyText ?? 'error'}',
      ApplyOutcome.mismatch => 'The repeater reports something different. Pull the regions again.',
    };
    showSnack(context, msg);
  }

  Future<void> _setDefault(BuildContext context, String name) async {
    final ok = await confirmAction(context,
        title: 'Make $name the default region?',
        body: 'Its own announces will use $name. Only change this if the repeaters around you use it too.',
        confirmLabel: 'Make default',
        confirmKey: const Key('default-confirm'));
    if (!ok || !context.mounted) return;
    setState(() => _busy = name);
    try {
      final r = await c.setDefaultRegion(name);
      if (context.mounted) await _show(context, r);
    } on AdminException catch (e) {
      if (context.mounted) showSnack(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _flood(BuildContext context, RepeaterRegionNode n, bool allow) async {
    String typed = '';
    if (!allow && n.name == '*') {
      final ok = await confirmAction(context,
          title: 'Stop all flooding?',
          body: 'This repeater would pass on nearly nothing, in any region.',
          confirmLabel: 'Stop flooding',
          danger: true,
          confirmKey: const Key('flood-confirm'));
      if (!ok || !context.mounted) return;
      typed = 'DENY ALL';
    } else {
      final ok = await confirmAction(context,
          title: allow ? 'Allow flooding for ${n.name}?' : 'Stop flooding for ${n.name}?',
          body: allow ? 'This repeater will pass on messages for ${n.name}.' : 'This repeater will stop passing on messages for ${n.name}. You can turn it back on.',
          confirmLabel: allow ? 'Allow' : 'Stop',
          danger: !allow,
          confirmKey: const Key('flood-confirm'));
      if (!ok || !context.mounted) return;
    }
    setState(() => _busy = n.name);
    try {
      final r = await c.setRegionFlood(n.name, allow: allow, typed: typed);
      if (context.mounted) await _show(context, r);
    } on AdminException catch (e) {
      if (context.mounted) showSnack(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }
}
