// Settings > Account, first row (Dec 20 2026 rebuild, Andy: "the entire user/device/key/radio sections need audited fixed
// and rebuilt. they are confusing to user and hard to setup and manage. needs to be simple, user friendly and just work").
//
// One card says where this phone stands, in words a driver uses, and offers the one thing to do next:
//   * Setting up: the app makes this phone's upload key by itself (ensureKey). Nothing to type or copy.
//   * Ready: "Drives upload as KE4BFI" and whether the phone is linked to a website account.
//   * Not linked: "Link to my account" asks for an email, puts it on this phone (driver-email), then opens
//     meshsonar.com/me/devices?link=<this phone's id>. Signed in there with the same email, the website links the phone by
//     itself. Back in the app the card checks again and says "Linked".
// The key itself (show, copy, use a different one, remove) and the server are on Settings > Account > Advanced.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../core/api.dart' show DriverKeyStatus;
import '../../core/driver_account.dart' show DriverDevices;
import '../app.dart';
import '../design/app_surfaces.dart' show showAppToast, AppToastKind;
import '../widgets.dart';
import 'account_section.dart' show KeyStatusBadge;

/// The website's name as people know it: "meshsonar.com" for any MeshSonar host (cmh.meshsonar.com, api.meshsonar.com),
/// else the server's own host (a test or self-hosted server).
String websiteName(AppState s) {
  final host = Uri.tryParse(s.webPage('/'))?.host ?? '';
  if (host.isEmpty) return 'the website';
  return host == 'meshsonar.com' || host.endsWith('.meshsonar.com') ? 'meshsonar.com' : host;
}

/// Where this phone stands with its website account. Null = not known yet (no key, offline, older server).
class AccountLinkState {
  final bool linked;
  final String driverId;
  const AccountLinkState({required this.linked, required this.driverId});
}

/// The phone's link state, read from `driver-devices`; null when there is no key or the server could not say.
Future<AccountLinkState?> readAccountLink(AppState s) async {
  if (!s.hasKey) return null;
  try {
    final DriverDevices d = await s.loadDriverDevices();
    return AccountLinkState(linked: d.linked, driverId: d.driver.id);
  } catch (_) {
    return null;
  }
}

String accountStatusLine(AppState s) {
  final st = s.settings;
  if (!s.hasKey) return s.keyBusy ? 'Setting up this phone…' : 'Not set up to upload yet';
  return switch (st.keyStatus) {
    DriverKeyStatus.approved => st.display == null ? 'Ready: drives upload by themselves' : 'Ready: drives upload as ${st.display}',
    DriverKeyStatus.pending => 'Waiting for the server to confirm this phone. You can drive now; drives upload when it does.',
    DriverKeyStatus.rejected || DriverKeyStatus.revoked =>
      'This phone was removed from uploading. Open Advanced to set it up again.',
    _ => 'The server does not know this phone. Open Advanced to set it up again.',
  };
}

class AccountCard extends StatefulWidget {
  const AccountCard({super.key});
  @override
  State<AccountCard> createState() => _AccountCardState();
}

class _AccountCardState extends State<AccountCard> with WidgetsBindingObserver {
  AccountLinkState? _link;
  bool _checking = false;
  String? _lastKey;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppScope.of(context);
    if (!s.hasKey && !s.keyBusy) unawaited(s.ensureKey()); // the phone sets itself up; no button needed
    if (s.settings.driverKey != _lastKey) {
      _lastKey = s.settings.driverKey;
      unawaited(_check());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Coming back from the website after signing in: check again, so the card turns to "Linked" with no tap.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<void> _check() async {
    final s = AppScope.read(context);
    if (!s.hasKey || _checking) return;
    setState(() => _checking = true);
    final r = await readAccountLink(s);
    if (!mounted) return;
    setState(() {
      _checking = false;
      if (r != null) _link = r;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    final st = s.settings;
    final muted = t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final linked = _link?.linked == true;
    return Padding(
      key: const Key('account-card'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 4, children: [
          Text('This ${deviceWordOf(context)}', style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          if (s.hasKey) KeyStatusBadge(status: st.keyStatus),
        ]),
        const SizedBox(height: 6),
        Row(children: [
          if (!s.hasKey && s.keyBusy) ...[
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 8),
          ],
          Expanded(child: Text(accountStatusLine(s), key: const Key('account-status'), style: t.textTheme.bodyMedium)),
        ]),
        if (!s.hasKey && !s.keyBusy) ...[
          const SizedBox(height: 8),
          if (s.keyError != null) ErrorBanner(s.keyError!),
          FilledButton.icon(
            key: const Key('account-setup'),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => s.requestKey(name: AppState.autoKeyName),
            icon: const Icon(Icons.refresh),
            label: const Text('Set up this phone now'),
          ),
        ],
        if (s.hasKey) ...[
          const SizedBox(height: 14),
          Divider(height: 1, color: t.colorScheme.outlineVariant.withValues(alpha: 0.5)),
          const SizedBox(height: 12),
          Text('MeshSonar account', style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          if (linked) ...[
            Row(children: [
              Icon(Icons.check_circle, size: 18, color: MeshSonarColors.of(context).snrStrong),
              const SizedBox(width: 6),
              Expanded(child: Text('Linked. This phone’s drives show on the website.', key: const Key('account-linked'), style: t.textTheme.bodyMedium)),
            ]),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('account-open-web'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => s.openWebPage('/me/devices'),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text('My phones on ${websiteName(s)}'),
            ),
          ] else ...[
            Text('Optional. Link this phone to see and manage its drives on ${websiteName(s)}.', key: const Key('account-not-linked'), style: muted),
            const SizedBox(height: 10),
            FilledButton.icon(
              key: const Key('account-link'),
              style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: _checking && _link == null
                  ? null
                  : () async {
                      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LinkAccountScreen(driverId: _link?.driverId)));
                      if (mounted) unawaited(_check());
                    },
              icon: const Icon(Icons.link),
              label: const Text('Link to my account'),
            ),
          ],
        ],
      ]),
    );
  }
}

/// "Link to my account": one email field. Saves the email on this phone, then opens the website's My phones page, which
/// links the phone by itself once the person is signed in with that email. Checks again when the person comes back.
class LinkAccountScreen extends StatefulWidget {
  final String? driverId;
  const LinkAccountScreen({super.key, this.driverId});
  @override
  State<LinkAccountScreen> createState() => _LinkAccountScreenState();
}

class _LinkAccountScreenState extends State<LinkAccountScreen> with WidgetsBindingObserver {
  final _email = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _busy = false;
  bool _sent = false;
  bool _linked = false;
  String? _error;
  String? _driverId;

  @override
  void initState() {
    super.initState();
    _driverId = widget.driverId;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _email.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _sent && !_linked) unawaited(_recheck());
  }

  Future<void> _recheck() async {
    final r = await readAccountLink(AppScope.read(context));
    if (!mounted || r == null) return;
    setState(() => _linked = r.linked);
    if (r.linked) showAppToast(context, 'Linked to your account', kind: AppToastKind.success);
  }

  Future<void> _go() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    final s = AppScope.read(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    final problem = await s.linkEmail(_email.text);
    if (!mounted) return;
    if (problem != null) {
      setState(() {
        _busy = false;
        _error = problem;
      });
      return;
    }
    _driverId ??= (await readAccountLink(s))?.driverId;
    if (!mounted) return;
    final id = _driverId;
    await s.openWebPage(id == null ? '/me/devices' : '/me/devices?link=${Uri.encodeQueryComponent(id)}');
    if (mounted) {
      setState(() {
        _busy = false;
        _sent = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    final muted = t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(title: const Text('Link to my account')),
      body: SafeArea(
        child: SingleChildScrollView(
          key: const Key('link-account-page'),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: _linked
                  ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Icon(Icons.check_circle, size: 48, color: MeshSonarColors.of(context).snrStrong),
                      const SizedBox(height: 12),
                      Text('Linked', textAlign: TextAlign.center, style: t.textTheme.headlineSmall),
                      const SizedBox(height: 8),
                      Text('This phone and its drives now show under My phones on ${websiteName(s)}.', textAlign: TextAlign.center, style: muted),
                      const SizedBox(height: 20),
                      FilledButton(
                        key: const Key('link-done'),
                        style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                        onPressed: () => Navigator.of(context).maybePop(),
                        child: const Text('Done'),
                      ),
                    ])
                  : Form(
                      key: _form,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text('Two steps', style: t.textTheme.titleMedium),
                        const SizedBox(height: 8),
                        _Step(n: 1, text: 'Enter the email you use on ${websiteName(s)}. MeshSonar notes it on this phone so the website can find it.'),
                        _Step(n: 2, text: 'MeshSonar opens ${websiteName(s)}. Sign in with the same email (no account yet? the sign-in page makes one). The phone links by itself.'),
                        const SizedBox(height: 16),
                        TextFormField(
                          key: const Key('link-email'),
                          controller: _email,
                          enabled: !_busy,
                          decoration: const InputDecoration(labelText: 'Email'),
                          keyboardType: TextInputType.emailAddress,
                          autocorrect: false,
                          enableSuggestions: false,
                          autofillHints: const [AutofillHints.email],
                          textInputAction: TextInputAction.go,
                          onFieldSubmitted: (_) => _busy ? null : _go(),
                          validator: (v) {
                            final e = (v ?? '').trim();
                            if (e.isEmpty) return 'Enter the email you sign in with';
                            if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) return 'That doesn\'t look like an email';
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        if (_error != null) ErrorBanner(_error!, key: const Key('link-error')),
                        FilledButton.icon(
                          key: const Key('link-go'),
                          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                          onPressed: _busy || !s.hasKey ? null : _go,
                          icon: _busy
                              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.open_in_new),
                          label: Text(_sent ? 'Open ${websiteName(s)} again' : 'Continue on ${websiteName(s)}'),
                        ),
                        if (_sent) ...[
                          const SizedBox(height: 12),
                          Text('Signed in on the website? Come back here and it says Linked.', key: const Key('link-waiting'), style: muted),
                          TextButton(
                            key: const Key('link-check'),
                            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                            onPressed: _recheck,
                            child: const Text('Check now'),
                          ),
                        ],
                      ]),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  final int n;
  final String text;
  const _Step({required this.n, required this.text});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CircleAvatar(radius: 12, backgroundColor: t.colorScheme.primary, child: Text('$n', style: TextStyle(color: t.colorScheme.onPrimary, fontSize: 13, fontWeight: FontWeight.w700))),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: t.textTheme.bodyMedium)),
      ]),
    );
  }
}
