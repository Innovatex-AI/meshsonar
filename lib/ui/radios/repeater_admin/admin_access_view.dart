// Access: who may log in to this repeater (the access list, admin only), and the guest and admin passwords. Passwords are set
// with masked entry and a typed confirmation, are never shown again, and are never logged.
import 'package:flutter/material.dart';

import '../../../radio/repeater_admin.dart';
import '../../../radio/repeater_settings.dart';
import '../../../radio/repeater_wire.dart';
import '../../design/app_surfaces.dart';
import '../../design/tokens.dart';
import 'admin_common.dart';
import 'admin_controller.dart';
import 'admin_settings_view.dart' show SettingRow;
import 'dashboard_widgets.dart';
import 'pull_card.dart';
import 'setting_editor_sheet.dart';

class AdminAccessView extends StatefulWidget {
  final RepeaterAdminController controller;
  const AdminAccessView({super.key, required this.controller});
  @override
  State<AdminAccessView> createState() => _AdminAccessViewState();
}

class _AdminAccessViewState extends State<AdminAccessView> {
  RepeaterAdminController get c => widget.controller;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final acl = c.acl;
        final me = c.session.selfKey?.toLowerCase();
        return AdminPageList(listKey: const Key('admin-access'), children: [
          PullCard(
            controller: c,
            id: 'access',
            title: 'Access list',
            hint: 'The radios that can log in without the password',
            onPull: c.loadAcl,
            rows: [
              if (acl != null && acl.isEmpty) const GroupRow(rowKey: Key('acl-empty'), title: 'Nobody is on the list'),
              for (final e in acl ?? const <AclEntry>[]) _entry(context, e, me),
              if (c.readOnlyPasswordSet case final isSet?)
                GroupRow(rowKey: const Key('set-ro-password'), title: 'Read-only password', value: isSet ? 'On' : 'Off', onTap: _busy ? null : () => _readOnly(context, isSet)),
            ],
            footer: acl == null ? null : 'Changing the password does not remove these radios.',
          ),
          InsetGroup(header: 'Passwords', groupKey: const Key('card-passwords'), rows: [
            GroupRow(rowKey: const Key('set-guest-password'), title: c.isRoom ? 'Set the room password' : 'Set the guest password', onTap: () => showSettingEditor(context, c, c.isRoom ? roomPasswordSetting : settingFor('guest.password')!)),
            GroupRow(rowKey: const Key('set-admin-password'), title: 'Change the admin password', onTap: () => showSettingEditor(context, c, settingFor('password')!)),
            GroupRow(rowKey: const Key('test-password'), title: 'Test a password', onTap: () => _test(context)),
          ]),
          if (c.isRoom) InsetGroup(rows: [SettingRow(controller: c, def: settingFor('allow.read.only')!)]),
        ]);
      },
    );
  }

  Widget _entry(BuildContext context, AclEntry e, String? me) {
    final t = Theme.of(context);
    final mine = me != null && me.startsWith(e.prefixHex);
    final name = c.nameFor(e.prefixHex);
    final full = c.fullKeyForPrefix?.call(e.prefixHex);
    return Semantics(
      container: true,
      label: '${name ?? 'Unknown radio'}, ${e.role.label}${mine ? ', this is your radio' : ''}',
      child: Container(
        key: Key('acl-${e.prefixHex}'),
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.fromLTRB(Gap.l, 4, Gap.s, 4),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(mine ? 'Your radio' : (name ?? 'Unknown radio'), style: t.textTheme.titleSmall),
              Text('${e.role.label} · key ${e.prefixHex.substring(0, 8)}', style: t.textTheme.bodySmall),
            ]),
          ),
          if (!mine && full != null)
            IconButton(
              key: Key('role-${e.prefixHex}'),
              tooltip: 'Change role',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: const Icon(Icons.manage_accounts_outlined),
              onPressed: _busy ? null : () => _role(context, e, full),
            ),
          // A gap between the harmless button and the one that removes someone (build 76).
          if (!mine) const SizedBox(width: Gap.m),
          if (!mine)
            IconButton(
              key: Key('remove-${e.prefixHex}'),
              tooltip: 'Remove from the list',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: Icon(Icons.person_remove_outlined, color: t.colorScheme.error),
              onPressed: _busy ? null : () => _remove(context, e, name),
            ),
        ]),
      ),
    );
  }

  Future<void> _remove(BuildContext context, AclEntry e, String? name) async {
    final ok = await confirmAction(context,
        title: 'Remove ${name ?? 'this radio'}?',
        body: 'It needs the password to log in again.',
        confirmLabel: 'Remove',
        danger: true,
        confirmKey: const Key('remove-confirm'));
    if (!ok || !context.mounted) return;
    await _run(context, () => c.removeAcl(e.prefixHex));
  }

  /// Off: set one. On: change it or turn it off.
  Future<void> _readOnly(BuildContext context, bool isSet) async {
    final def = settingFor('ro.password')!;
    if (!isSet) return showSettingEditor(context, c, def);
    final turnOff = await showAppActionSheet<bool>(
      context,
      title: 'Read-only password',
      actions: const [
        AppAction('Change password', false, key: Key('change-ro-password')),
        AppAction('Turn off read-only logins', true, destructive: true, key: Key('clear-ro-password')),
      ],
    );
    if (turnOff == null || !context.mounted) return;
    if (!turnOff) return showSettingEditor(context, c, def);
    final ok = await confirmAction(context,
        title: 'Turn off read-only logins?', body: def.consequence(null, ''), confirmLabel: 'Turn off', danger: true, confirmKey: const Key('clear-ro-confirm'));
    if (!ok || !context.mounted) return;
    setState(() => _busy = true);
    try {
      final r = await c.apply(await c.plan(def, ''), Confirmation.yes);
      if (!context.mounted) return;
      showSnack(
          context,
          switch (r.outcome) {
            ApplyOutcome.verified => 'Read-only logins are off.',
            ApplyOutcome.rejected => 'The repeater refused: ${r.replyText ?? 'error'}',
            _ => 'Could not check it. Pull the access list again.',
          });
    } on AdminException catch (e) {
      if (context.mounted) showSnack(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _role(BuildContext context, AclEntry e, String full) async {
    final role = await showAppActionSheet<AclRole>(
      context,
      title: 'Change role',
      actions: [for (final r in [AclRole.readOnly, AclRole.readWrite, AclRole.admin]) AppAction(r.label, r, key: Key('pick-${r.name}'))],
    );
    if (role == null || !context.mounted) return;
    var typed = '';
    if (role == AclRole.admin) {
      final ok = await confirmAction(context,
          title: 'Make this radio an admin?',
          body: 'An admin can change every setting and password here, and remove you.',
          confirmLabel: 'Make admin',
          danger: true,
          confirmKey: const Key('role-confirm'));
      if (!ok || !context.mounted) return;
      typed = 'GRANT ADMIN';
    } else {
      final ok = await confirmAction(context,
          title: 'Change to ${role.label}?', body: 'You can change it back later.', confirmLabel: 'Change', confirmKey: const Key('role-confirm'));
      if (!ok || !context.mounted) return;
    }
    await _run(context, () => c.setAclRole(full, role, typed: typed));
  }

  Future<void> _run(BuildContext context, Future<AppliedChange> Function() f) async {
    setState(() => _busy = true);
    try {
      final r = await f();
      if (!context.mounted) return;
      showSnack(
          context,
          switch (r.outcome) {
            ApplyOutcome.verified => 'Saved.',
            ApplyOutcome.unverified => 'Could not verify. Pull the list again.',
            ApplyOutcome.notApplied => 'Not applied: the old entry was kept.',
            ApplyOutcome.rejected => 'The repeater refused: ${r.replyText ?? 'error'}',
            ApplyOutcome.mismatch => 'The list shows something different. Pull it again.',
          });
    } on AdminException catch (e) {
      if (context.mounted) showSnack(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _test(BuildContext context) async {
    final pw = await showAppSheet<String>(
      context,
      detents: const [0.5, 0.92],
      builder: (ctx, scroll) => _TestPasswordBody(controller: scroll),
    );
    if (pw == null || pw.isEmpty || !context.mounted) return;
    final ok = await c.testPassword(pw);
    if (context.mounted) showSnack(context, ok ? 'That password works.' : c.isAdmin ? 'No answer. The password is wrong, or your radio was not heard.' : 'That is the guest password. You are now signed in as Guest.');
  }
}

class _TestPasswordBody extends StatefulWidget {
  final ScrollController controller;
  const _TestPasswordBody({required this.controller});

  @override
  State<_TestPasswordBody> createState() => _TestPasswordBodyState();
}

class _TestPasswordBodyState extends State<_TestPasswordBody> {
  final _ctl = TextEditingController();
  String? _error;

  void _go() => _ctl.text.isEmpty ? setState(() => _error = 'Enter a password.') : Navigator.of(context).pop(_ctl.text);

  @override
  void dispose() {
    _ctl.clear();
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppSheetScaffold(
      controller: widget.controller,
      title: 'Test a password',
      primaryAction: FilledButton(key: const Key('test-password-go'), style: FilledButton.styleFrom(minimumSize: kTarget), onPressed: _go, child: const Text('Test')),
      secondaryAction: TextButton(style: TextButton.styleFrom(minimumSize: kTarget), onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      children: [
        TextField(key: const Key('test-password-field'), controller: _ctl, obscureText: true, autocorrect: false, enableSuggestions: false, maxLength: 15, decoration: InputDecoration(labelText: 'Password to test', errorText: _error), onSubmitted: (_) => _go()),
      ],
    );
  }
}
