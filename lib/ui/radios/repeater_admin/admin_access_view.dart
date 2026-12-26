// Access control, as in the official MeshCore app: the radios that may send requests and log in without a password, the role of each, and a
// button that adds one of your contacts. The list loads when the page opens.
import 'package:flutter/material.dart';

import '../../../radio/repeater_admin.dart';
import '../../../radio/repeater_wire.dart';
import '../../contacts/profile_widgets.dart' show middleEllipsis;
import '../../design/app_surfaces.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import 'admin_common.dart';
import 'admin_controller.dart';

/// The roles a radio can be given.
const List<AclRole> _roles = [AclRole.readOnly, AclRole.readWrite, AclRole.admin];

ActionResult _said(AppliedChange r, String done) => switch (r.outcome) {
      ApplyOutcome.verified => ActionResult(true, done),
      ApplyOutcome.rejected => ActionResult(false, 'The repeater refused it: ${r.replyText ?? 'error'}'),
      ApplyOutcome.notApplied => const ActionResult(false, 'No answer, and nothing changed. Try again.'),
      _ => const ActionResult(false, 'It did not confirm the change. Refresh to see the list it has.'),
    };

class AccessControlPage extends StatefulWidget {
  final RepeaterAdminController controller;
  const AccessControlPage({super.key, required this.controller});

  @override
  State<AccessControlPage> createState() => _AccessControlPageState();
}

class _AccessControlPageState extends State<AccessControlPage> {
  RepeaterAdminController get c => widget.controller;
  String? _busy;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => c.loadAcl());
  }

  Future<void> _edit(AclEntry e, String name) async {
    final full = c.fullKeyForPrefix?.call(e.prefixHex);
    if (full == null) return showAppToast(context, 'Add this radio to your contacts first, then change its access.', kind: AppToastKind.error);
    await openAdminPage<void>(context, UserAccessPage(controller: c, keyHex: full, name: name, role: e.role));
  }

  Future<void> _revoke(AclEntry e, String name) async {
    setState(() => _busy = e.prefixHex);
    await runAndSay(context, () async => _said(await c.setAclRole(e.prefixHex, AclRole.guest), '$name no longer has access.'));
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _add() async {
    final p = await openAdminPage<({String key, String name})>(context, SelectContactPage(controller: c));
    if (p != null && mounted) await openAdminPage<void>(context, UserAccessPage(controller: c, keyHex: p.key, name: p.name));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final acl = c.acl, me = c.session.selfKey?.toLowerCase();
          return AdminPage(
            controller: c,
            title: 'Access control',
            saysWaiting: acl == null,
            column: false,
            actions: [RefreshIcon(controller: c, id: 'access', what: 'the list', onRefresh: c.loadAcl)],
            floating: FloatingActionButton(key: const Key('access-add'), tooltip: 'Add user', backgroundColor: AppColors.of(context).accent, foregroundColor: AppColors.of(context).onAccent, onPressed: _add, child: const AppSymbolIcon(AppSymbols.plus, scaleWithText: false)),
            body: Column(children: [
              const AdminBanner('People on this list can log in without a password.'),
              Expanded(
                child: acl == null
                    ? AdminEmpty(
                        symbol: AppSymbols.shield,
                        title: c.loadingAcl ? 'Loading the list' : 'The list did not load',
                        text: c.notices['access']?.text ?? '',
                        busy: c.loadingAcl,
                        waiting: c.waitingLine,
                        button: 'Retry',
                        buttonKey: const Key('access-retry'),
                        onTap: c.loadAcl)
                    : acl.isEmpty
                        ? const AdminEmpty(symbol: AppSymbols.shield, title: 'Nobody is on the list', text: 'Add a user with the plus button.')
                        : PageColumn(
                            child: ListView(key: const Key('admin-access'), padding: const EdgeInsets.only(bottom: 88), children: [for (final e in acl) _entry(context, e, me)]),
                          ),
              ),
            ]),
          );
        },
      );

  Widget _entry(BuildContext context, AclEntry e, String? me) {
    final colors = AppColors.of(context);
    final mine = me != null && me.startsWith(e.prefixHex);
    final name = mine ? 'Your radio' : (c.nameFor(e.prefixHex) ?? 'Unknown radio');
    return Container(
      key: Key('acl-${e.prefixHex}'),
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Gap.xs, Gap.xs),
      child: Row(children: [
        AppSymbolIcon(AppSymbols.person, size: 26, color: colors.textMuted),
        const SizedBox(width: Gap.m),
        Expanded(
          child: MergeSemantics(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: AppType.body.copyWith(color: colors.textPrimary)),
              Text(e.prefixHex, style: AppType.footnote.copyWith(color: colors.textMuted)),
              Text('Access: ${e.role.label}', style: AppType.footnote.copyWith(color: colors.textMuted)),
            ]),
          ),
        ),
        if (_busy == e.prefixHex)
          const SizedBox(width: 48, child: AdminBusy())
        // Your own radio would lock itself out.
        else if (!mine)
          AdminMenu(
            buttonKey: Key('acl-menu-${e.prefixHex}'),
            label: 'Options for $name',
            actions: [
              AppAction('Edit', 'edit', symbol: AppSymbols.squareAndPencil, key: Key('acl-edit-${e.prefixHex}')),
              AppAction('Revoke access', 'revoke', symbol: AppSymbols.trash, destructive: true, key: Key('acl-revoke-${e.prefixHex}')),
            ],
            onSelected: (v) => v == 'edit' ? _edit(e, name) : _revoke(e, name),
          ),
      ]),
    );
  }
}

/// The role of one radio; the check mark saves it.
class UserAccessPage extends StatefulWidget {
  final RepeaterAdminController controller;
  final String keyHex, name;

  /// The role it has now; null = it is not on the list yet.
  final AclRole? role;
  const UserAccessPage({super.key, required this.controller, required this.keyHex, required this.name, this.role});

  @override
  State<UserAccessPage> createState() => _UserAccessPageState();
}

class _UserAccessPageState extends State<UserAccessPage> {
  late AclRole _role = _roles.contains(widget.role) ? widget.role! : AclRole.readOnly;
  bool _saving = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    final ok = await runAndSay(context, () async => _said(await widget.controller.setAclRole(widget.keyHex, _role), 'Saved.'));
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return AdminPage(
      controller: widget.controller,
      title: widget.role == null ? 'Add user' : 'Edit user',
      actions: [_saving ? const SizedBox(width: 48, child: AdminBusy()) : AdminIcon(key: const Key('page-save'), symbol: AppSymbols.checkmark, label: 'Save', color: colors.accent, onTap: _save)],
      body: ListView(padding: const EdgeInsets.all(Layout.screenMargin), children: [
        Text(widget.name, style: AppType.headline.copyWith(color: colors.textPrimary)),
        Text(middleEllipsis(widget.keyHex), style: AppType.footnote.copyWith(color: colors.textMuted)),
        const SizedBox(height: Gap.l),
        Semantics(header: true, child: Text('Access level', style: AppType.headline.copyWith(color: colors.textPrimary))),
        for (final r in _roles)
          Semantics(
            inMutuallyExclusiveGroup: true,
            checked: r == _role,
            label: r.label,
            excludeSemantics: true,
            onTap: () => setState(() => _role = r),
            child: GestureDetector(
              key: Key('role-${r.name}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _role = r),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(children: [
                  AppSymbolIcon(r == _role ? AppSymbols.checkmarkCircleFill : AppSymbols.circle, size: 22, color: r == _role ? colors.accent : colors.textMuted),
                  const SizedBox(width: Gap.m),
                  Expanded(child: Text(r.label, style: AppType.body.copyWith(color: colors.textPrimary))),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}

/// The people on your radio, with a search.
class SelectContactPage extends StatefulWidget {
  final RepeaterAdminController controller;
  const SelectContactPage({super.key, required this.controller});

  @override
  State<SelectContactPage> createState() => _SelectContactPageState();
}

class _SelectContactPageState extends State<SelectContactPage> {
  final _find = TextEditingController();

  @override
  void initState() {
    super.initState();
    _find.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context), q = _find.text.trim().toLowerCase();
    final all = widget.controller.people;
    final list = [for (final p in all) if (q.isEmpty || p.name.toLowerCase().contains(q) || p.key.startsWith(q)) p];
    return AdminPage(
      controller: widget.controller,
      title: 'Select contact',
      body: Column(children: [
        AdminField(fieldKey: const Key('contact-search'), label: 'Search ${all.length} contacts', text: _find, symbol: AppSymbols.magnifyingglass, search: true),
        Expanded(
          child: list.isEmpty
              ? AdminEmpty(symbol: AppSymbols.person2, title: 'No contacts', text: all.isEmpty ? 'Add the person to your contacts first.' : 'Nobody matches your search.')
              : ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (context, i) => Semantics(
                    button: true,
                    label: list[i].name,
                    excludeSemantics: true,
                    onTap: () => Navigator.of(context).pop(list[i]),
                    child: GestureDetector(
                      key: Key('contact-${list[i].key.substring(0, 8)}'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => Navigator.of(context).pop(list[i]),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 56),
                        padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.xs),
                        child: Row(children: [
                          AppSymbolIcon(AppSymbols.person, size: 24, color: colors.textMuted),
                          const SizedBox(width: Gap.m),
                          Expanded(
                            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(list[i].name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body.copyWith(color: colors.textPrimary)),
                              Text(middleEllipsis(list[i].key), style: AppType.footnote.copyWith(color: colors.textMuted)),
                            ]),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
        ),
      ]),
    );
  }
}
