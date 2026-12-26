// Repeater Login, as in the official MeshCore app: a password (or none, for a guest), and a button that says the path the login takes. A long
// press on the button offers the other ways to send it.
import 'package:flutter/cupertino.dart' show CupertinoTextField;
import 'package:flutter/material.dart';

import '../../../radio/login_outcome.dart';
import '../../design/app_haptics.dart';
import '../../design/app_surfaces.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import 'admin_common.dart';
import 'admin_controller.dart';
import 'admin_tool_pages.dart' show NetworkMapsPage;

enum LoginWay { current, direct, flood }

class RepeaterLoginView extends StatefulWidget {
  final RepeaterAdminController controller;

  /// "Direct", "2 hops", or null when the radio has no path and the login floods.
  final String? path;

  /// Set the radio's path to this repeater to direct, or forget it. Null = this radio cannot.
  final Future<String?> Function()? goDirect;
  final Future<void> Function()? forgetPath;

  /// After a login.
  final VoidCallback onDone;
  const RepeaterLoginView({super.key, required this.controller, required this.path, this.goDirect, this.forgetPath, required this.onDone});

  @override
  State<RepeaterLoginView> createState() => _RepeaterLoginViewState();
}

class _RepeaterLoginViewState extends State<RepeaterLoginView> {
  final _pw = TextEditingController();
  bool _show = false;

  /// Why the last try failed.
  String? _why;

  RepeaterAdminController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await c.checkVault();
    if (!c.rememberOn) return;
    final saved = await c.savedPassword();
    if (mounted && saved != null && _pw.text.isEmpty) _pw.text = saved;
  }

  @override
  void dispose() {
    _pw.dispose();
    super.dispose();
  }

  Future<void> _logIn([LoginWay way = LoginWay.current]) async {
    if (c.stage == AdminStage.connecting) return c.cancelLogin();
    FocusManager.instance.primaryFocus?.unfocus();
    if (way == LoginWay.direct) {
      final why = await widget.goDirect!();
      if (!mounted) return;
      if (why != null) return showAppToast(context, why, kind: AppToastKind.error);
    } else if (way == LoginWay.flood) {
      await widget.forgetPath!();
      if (!mounted) return;
    }
    final pw = _pw.text;
    setState(() => _why = null);
    final ok = await c.login(pw, once: way != LoginWay.current);
    if (ok) widget.onDone();
    if (!mounted) return;
    if (ok) {
      AppHaptics.success();
      return;
    }
    final o = c.loginOutcome;
    if (o == null || o.kind == LoginKind.cancelled) return;
    AppHaptics.error();
    setState(() => _why = _failed(o, pw.isEmpty));
  }

  String _failed(LoginOutcome o, bool blank) => switch (o.kind) {
        LoginKind.noReply || LoginKind.wrongPassword => blank
            ? 'Failed to log in without a password. It may not let guests in, or it is out of reach.'
            : 'Failed to log in. The password may be wrong, or the ${c.kind} is out of reach.',
        LoginKind.notConnected => RepeaterAdminController.radioLost,
        _ => c.loginError ?? 'Failed to log in.',
      };

  Future<void> _ways() async {
    if (c.stage == AdminStage.connecting) return;
    AppHaptics.selection();
    final way = await showAppActionSheet<LoginWay>(context, title: 'Log in', actions: [
      const AppAction('Along the current path', LoginWay.current, key: Key('login-way-current')),
      if (widget.goDirect != null) const AppAction('Direct, no repeaters between', LoginWay.direct, key: Key('login-way-direct')),
      if (widget.forgetPath != null) const AppAction('Flood, through all repeaters', LoginWay.flood, key: Key('login-way-flood')),
    ]);
    if (way != null && mounted) await _logIn(way);
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final busy = c.stage == AdminStage.connecting;
    final way = widget.path == null ? 'Flood' : widget.path!.split(' · ').first;
    // Why the last login failed or ended. It stays until the next try: a login can take most of a minute, so a message that fades is missed.
    final why = busy ? null : _why ?? ((c.loginOutcome?.ok ?? true) ? c.loginError : null);
    final connect = c.radioDown && !busy ? c.connectRadio : null;
    final back = why == RepeaterAdminController.radioLost && !c.radioDown;
    final lost = connect != null ? 'Your radio disconnected.' : (back ? null : why);
    return Center(
      child: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(Gap.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(key: const Key('repeater-login'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            AppSymbolIcon(AppSymbols.lockFill, size: 48, color: colors.textPrimary, scaleWithText: false),
            const SizedBox(height: Gap.m),
            Text('Authentication required', textAlign: TextAlign.center, style: AppType.headline.copyWith(color: colors.textPrimary)),
            Text(lost ?? (back ? 'Your radio is back. Log in again.' : 'Please log in to manage this ${c.kind}.'),
                key: const Key('login-text'), textAlign: TextAlign.center, style: AppType.subhead.copyWith(color: lost == null ? colors.textMuted : colors.danger)),
            const SizedBox(height: Gap.l),
            Container(
              decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(10)),
              clipBehavior: Clip.antiAlias,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Padding(padding: const EdgeInsets.only(left: Gap.m), child: AppSymbolIcon(AppSymbols.lock, size: 20, color: colors.textMuted)),
                  Expanded(
                    child: CupertinoTextField(
                      key: const Key('login-password'),
                      controller: _pw,
                      readOnly: busy, // not disabled: that paints a box of its own
                      placeholder: 'Password',
                      placeholderStyle: AppType.body.copyWith(color: colors.textMuted),
                      obscureText: !_show,
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.go,
                      onSubmitted: (_) => _logIn(),
                      decoration: null,
                      padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.l),
                      style: AppType.body.copyWith(color: colors.textPrimary),
                    ),
                  ),
                  AdminIcon(key: const Key('login-eye'), symbol: _show ? AppSymbols.eyeSlash : AppSymbols.eye, label: _show ? 'Hide password' : 'Show password', onTap: () => setState(() => _show = !_show)),
                ]),
                if (c.rememberOffered) ...[
                  Container(height: 0.5, color: colors.outline),
                  Semantics(
                    checked: c.rememberOn,
                    label: 'Remember password',
                    excludeSemantics: true,
                    onTap: () => c.setRemember(!c.rememberOn),
                    child: GestureDetector(
                      key: const Key('login-remember'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => c.setRemember(!c.rememberOn),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 48),
                        padding: const EdgeInsets.symmetric(horizontal: Gap.m),
                        child: Row(children: [
                          AppSymbolIcon(c.rememberOn ? AppSymbols.checkmarkSquare : AppSymbols.square, size: 22, color: c.rememberOn ? colors.accent : colors.textMuted),
                          const SizedBox(width: Gap.m),
                          Expanded(child: Text('Remember password', style: AppType.body.copyWith(color: colors.textPrimary))),
                        ]),
                      ),
                    ),
                  ),
                ],
              ]),
            ),
            const SizedBox(height: Gap.m),
            if (connect != null)
              AdminButton(key: const Key('login-connect'), wide: true, label: 'Connect your radio', onTap: () => connect(context))
            else
              GestureDetector(
                onLongPress: _ways,
                child: AdminButton(key: const Key('login-go'), wide: true, busy: busy, label: 'Log in • $way', onTap: _logIn),
              ),
            if (busy)
              TextLink(key: const Key('login-cancel'), text: '${c.waitingLine ?? 'Waiting for an answer…'}  Cancel', onTap: c.cancelLogin)
            else ...[
              const SizedBox(height: Gap.m),
              Text('Some owners let guests see a ${c.kind} without a password.', textAlign: TextAlign.center, style: AppType.footnote.copyWith(color: colors.textMuted)),
              if (!c.isRoom) ...[
                const SizedBox(height: Gap.xl),
                ToolRow(
                    key: const Key('login-maps'),
                    symbol: AppSymbols.map,
                    title: 'Neighbors and paths maps',
                    detail: 'No login needed.',
                    onTap: () => openAdminPage<void>(context, NetworkMapsPage(controller: c))),
              ],
            ],
          ]),
        ),
      ),
    );
  }
}

/// A line of text that is a button.
class TextLink extends StatelessWidget {
  final String text;
  final VoidCallback onTap;
  const TextLink({super.key, required this.text, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: text,
        excludeSemantics: true,
        onTap: onTap,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            alignment: Alignment.center,
            child: Text(text, textAlign: TextAlign.center, style: AppType.footnote.copyWith(color: AppColors.of(context).accent)),
          ),
        ),
      );
}
