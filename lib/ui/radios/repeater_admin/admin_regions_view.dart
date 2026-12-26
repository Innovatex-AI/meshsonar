// Manage regions, as in the official MeshCore app: every region with whether its flood packets are repeated. Changes work at once and are lost at a
// reboot until the check mark saves them. The list loads when the page opens.
import 'package:flutter/material.dart';

import '../../../radio/repeater_admin.dart';
import '../../design/app_surfaces.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import 'admin_common.dart';
import 'admin_controller.dart';

class ManageRegionsPage extends StatefulWidget {
  final RepeaterAdminController controller;
  const ManageRegionsPage({super.key, required this.controller});

  @override
  State<ManageRegionsPage> createState() => _ManageRegionsPageState();
}

class _ManageRegionsPageState extends State<ManageRegionsPage> {
  RepeaterAdminController get c => widget.controller;

  /// The region being changed; '' while saving.
  String? _busy;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => c.loadRegions());
  }

  Future<void> _change(String name, Future<ActionResult> Function() f, String done) async {
    if (_busy != null) return;
    setState(() => _busy = name);
    await runAndSay(context, f, done: done);
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _flood(RepeaterRegionNode n) => _change(
      n.name, () => c.editRegion(n.floodAllowed ? RegionEdit.denyFlood : RegionEdit.allowFlood, n.name), n.floodAllowed ? 'Flood denied.' : 'Flood allowed.');

  Future<String?> _ask({required String title, required String button, String start = '', bool empty = false}) => showAppSheet<String>(
        context,
        detents: const [0.5, 0.92],
        keyboardAware: true,
        builder: (_, scroll) => _RegionNameSheet(title: title, button: button, start: start, allowEmpty: empty, scroll: scroll),
      );

  Future<void> _menu(String v) async {
    if (v == 'add') {
      final name = await _ask(title: 'Add region', button: 'Add');
      if (name != null && mounted) await _change(name, () => c.editRegion(RegionEdit.put, name), 'Region added.');
    } else {
      final name = await _ask(title: 'Default region', button: 'Save', start: c.regions?.defaultScope ?? '', empty: true);
      if (name != null && mounted) await _change(name, () => c.setDefaultRegion(name), name.isEmpty ? 'No default region.' : 'Default region saved.');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final r = c.regions, colors = AppColors.of(context);
          return AdminPage(
            controller: c,
            title: 'Manage regions',
            column: false,
            actions: [
              if (_busy == '')
                const SizedBox(width: 48, child: AdminBusy())
              else
                AdminIcon(
                    key: const Key('page-save'),
                    symbol: AppSymbols.checkmark,
                    label: 'Save across reboots',
                    color: colors.accent,
                    onTap: r == null || _busy != null ? null : () => _change('', () => c.editRegion(RegionEdit.save), 'Regions saved.')),
              if (r != null)
                AdminMenu(actions: const [
                  AppAction('Add region', 'add', symbol: AppSymbols.plus, key: Key('region-add')),
                  AppAction('Default region', 'default', symbol: AppSymbols.flag, key: Key('region-default')),
                ], onSelected: _menu),
            ],
            body: Column(children: [
              if (c.regionsUnsaved) const AdminBanner('You have unsaved changes. Tap the check mark to keep them after a reboot.', key: Key('regions-unsaved'), kind: BannerKind.warning),
              if (r != null && c.loadingRegions) AdminBanner(c.waitingLine ?? 'Loading the default region', key: const Key('regions-loading')),
              if (r != null && !c.loadingRegions && c.notices['regions'] != null) AdminBanner(c.notices['regions']!.text, key: const Key('regions-problem'), kind: BannerKind.warning),
              Expanded(
                child: r == null
                    ? AdminEmpty(
                        symbol: AppSymbols.arrowTurnDownRight,
                        title: c.loadingRegions ? 'Loading its regions' : 'The regions did not load',
                        text: c.notices['regions']?.text ?? '',
                        busy: c.loadingRegions,
                        waiting: c.waitingLine,
                        button: 'Retry',
                        buttonKey: const Key('regions-retry'),
                        onTap: c.loadRegions)
                    : PageColumn(
                        child: RefreshIndicator(
                          onRefresh: c.loadRegions,
                          child: ListView(key: const Key('admin-regions'), physics: const AlwaysScrollableScrollPhysics(), children: [for (final n in r.nodes) _row(context, r, n)]),
                        ),
                      ),
              ),
            ]),
          );
        },
      );

  Widget _row(BuildContext context, RepeaterRegions r, RepeaterRegionNode n) {
    final colors = AppColors.of(context), all = n.name == '*';
    return Container(
      key: Key('region-${n.name}'),
      constraints: const BoxConstraints(minHeight: 60),
      padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Gap.xs, Gap.xs),
      child: Row(children: [
        AppSymbolIcon(n.floodAllowed ? AppSymbols.checkmarkCircleFill : AppSymbols.xmarkCircleFill, size: 22, color: n.floodAllowed ? colors.ok : colors.danger),
        const SizedBox(width: Gap.m),
        Expanded(
          child: MergeSemantics(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(n.name, style: AppType.body.copyWith(color: colors.textPrimary)),
              if (all) Text('Packets without a region', style: AppType.footnote.copyWith(color: colors.textMuted)),
              Text('${n.floodAllowed ? 'Flood allowed' : 'Flood denied'}${r.defaultScope == n.name ? ' • Default' : ''}', style: AppType.footnote.copyWith(color: colors.textMuted)),
            ]),
          ),
        ),
        if (_busy == n.name)
          const SizedBox(width: 48, child: AdminBusy())
        else
          AdminMenu(
            buttonKey: Key('region-menu-${n.name}'),
            label: 'Options for ${n.name}',
            actions: [
              AppAction(n.floodAllowed ? 'Deny flood' : 'Allow flood', 'flood', symbol: n.floodAllowed ? AppSymbols.xmark : AppSymbols.checkmark, key: Key('flood-${n.name}')),
              if (!all) AppAction('Delete region', 'delete', symbol: AppSymbols.trash, destructive: true, key: Key('delete-${n.name}')),
            ],
            onSelected: (v) => v == 'flood' ? _flood(n) : _change(n.name, () => c.editRegion(RegionEdit.remove, n.name), 'Region deleted.'),
          ),
      ]),
    );
  }
}

class _RegionNameSheet extends StatefulWidget {
  final String title, button, start;
  final bool allowEmpty;
  final ScrollController scroll;
  const _RegionNameSheet({required this.title, required this.button, required this.start, required this.allowEmpty, required this.scroll});

  @override
  State<_RegionNameSheet> createState() => _RegionNameSheetState();
}

class _RegionNameSheetState extends State<_RegionNameSheet> {
  late final _text = TextEditingController(text: widget.start);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() {
    final v = _text.text.trim();
    if (v.isEmpty && !widget.allowEmpty) return;
    Navigator.of(context).pop(v);
  }

  @override
  Widget build(BuildContext context) => AppSheetScaffold(
        controller: widget.scroll,
        title: widget.title,
        primaryAction: AdminButton(key: const Key('sheet-done'), wide: true, label: widget.button, onTap: _done),
        children: [
          AdminField(fieldKey: const Key('sheet-text'), label: 'Region name, such as us-oh', text: _text, autofocus: true, onSubmitted: (_) => _done()),
          if (widget.allowEmpty) Padding(padding: const EdgeInsets.all(Gap.m), child: Text('Its own adverts are sent in this region. Leave it empty for none.', style: AppType.footnote.copyWith(color: AppColors.of(context).textMuted))),
        ],
      );
}
