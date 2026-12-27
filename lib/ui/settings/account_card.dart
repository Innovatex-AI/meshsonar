// Settings > Account, first row (Dec 20 2026 rebuild, Andy: "the entire user/device/key/radio sections need audited fixed
// and rebuilt. they are confusing to user and hard to setup and manage. needs to be simple, user friendly and just work").
//
// One card says where this phone stands, in words a driver uses, and offers the one thing to do next:
//   * Setting up: the app makes this phone's upload key by itself (ensureKey). Nothing to type or copy.
//   * Ready: "Drives upload as KE4BFI" and whether the phone is linked to a website account.
//   * Not linked: "Link to my account" is one tap (Dec 21 2026): the server makes a 10-minute code from this phone's key
//     (driver-link-start) and the app opens meshsonar.com/me/devices?code=…. Whichever account signs in there (email, Apple,
//     Google, Discord or GitHub) takes the phone, whatever its email. Back in the app the card checks again and says "Linked".
// The key itself (show, copy, use a different one, remove) and the server are on Settings > Account > Advanced.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../app/messages.dart' show friendlyError;
import '../../core/api.dart' show CmatException, DriverKeyStatus;
import '../../core/driver_account.dart' show DriverDevices;
import '../app.dart';
import '../design/app_surfaces.dart' show showAppToast, AppToastKind;
import '../widgets.dart';
import 'account_section.dart' show KeyStatusBadge;
import 'confirm_sheet.dart';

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

  /// The account's callsign, when it has one.
  final String? account;
  const AccountLinkState({required this.linked, required this.driverId, this.account});
}

/// The phone's link state, read from `driver-devices`; null when there is no key or the server could not say.
Future<AccountLinkState?> readAccountLink(AppState s) async {
  if (!s.hasKey) return null;
  try {
    final DriverDevices d = await s.loadDriverDevices();
    return AccountLinkState(linked: d.linked, driverId: d.driver.id, account: d.accountName);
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
    DriverKeyStatus.rejected || DriverKeyStatus.revoked => 'This phone was removed, so its drives do not upload. They stay on this phone.',
    _ => 'The server does not know this phone, so its drives do not upload. They stay on this phone.',
  };
}

/// The server refuses this phone's key (removed on the website, turned down, or not known): only a new key helps.
bool phoneKeyDead(AppState s) =>
    s.hasKey &&
    switch (s.settings.keyStatus) {
      DriverKeyStatus.rejected || DriverKeyStatus.revoked || DriverKeyStatus.unknown => true,
      _ => false,
    };

/// Keeps an open page the same as the other devices: reads the account's radios and stars when the page opens and every 20 seconds
/// while it is the page in front. [anywhere]: around the whole app, once a minute whichever page is open, so units, the clock and stars
/// changed on another device arrive without going back to one of those pages.
class FollowAccount extends StatefulWidget {
  final Widget child;
  final bool anywhere;
  const FollowAccount({super.key, required this.child, this.anywhere = false});
  static const every = Duration(seconds: 20), everyAnywhere = Duration(seconds: 60);
  @override
  State<FollowAccount> createState() => _FollowAccountState();
}

class _FollowAccountState extends State<FollowAccount> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (!widget.anywhere) WidgetsBinding.instance.addPostFrameCallback((_) => _read()); // the app reads by itself when it starts
    _timer = Timer.periodic(widget.anywhere ? FollowAccount.everyAnywhere : FollowAccount.every, (_) {
      final front = WidgetsBinding.instance.lifecycleState;
      if (front != null && front != AppLifecycleState.resumed) return;
      if (mounted && (widget.anywhere || (ModalRoute.of(context)?.isCurrent ?? true))) _read();
    });
  }

  void _read() {
    if (!mounted) return;
    final s = AppScope.maybeOf(context);
    if (s != null && s.hasKey) unawaited(s.refreshAccount());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// On an empty My radios or My repeaters: a phone that is not linked says that linking brings what another device has.
/// Shows nothing on a linked phone, without a key, or when the server cannot be asked.
class LinkForMyRadios extends StatefulWidget {
  const LinkForMyRadios({super.key});
  @override
  State<LinkForMyRadios> createState() => _LinkForMyRadiosState();
}

class _LinkForMyRadiosState extends State<LinkForMyRadios> {
  AccountLinkState? _link;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  Future<void> _check() async {
    if (!mounted) return;
    final s = AppScope.maybeOf(context);
    if (s == null) return;
    final r = await readAccountLink(s);
    if (!mounted || r == null) return;
    if (r.linked && _link?.linked == false) unawaited(s.accountLinked());
    setState(() => _link = r);
  }

  @override
  Widget build(BuildContext context) {
    if (_link == null || _link!.linked) return const SizedBox.shrink();
    return Padding(
      key: const Key('link-for-my-radios'),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Have radios on another device? Link this ${deviceWordOf(context)} to your account and they show here.',
            style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const Key('link-for-my-radios-button'),
          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LinkAccountScreen(driverId: _link?.driverId)));
            if (mounted) unawaited(_check());
          },
          icon: const Icon(Icons.link),
          label: const Text('Link to my account'),
        ),
      ]),
    );
  }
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

  bool _renewing = false;
  String? _renewError;

  /// A dead key: asks the server once more (it may be fine again), then makes a new one. Offline changes nothing.
  Future<void> _renew() async {
    final s = AppScope.read(context);
    final key = s.settings.driverKey;
    if (key == null || _renewing) return;
    final ok = await showConfirmSheet(
      context,
      sheetKey: const Key('account-renew-sheet'),
      title: 'Set up this phone again?',
      body: 'It gets a new upload key. Drives already uploaded stay under the old one. If this phone was linked to your '
          'account, link it again afterward.',
      confirmLabel: 'Set up again',
      confirmKey: const Key('account-renew-confirm'),
    );
    if (!ok || !mounted) return;
    setState(() {
      _renewing = true;
      _renewError = null;
    });
    String? problem;
    try {
      var alive = false;
      try {
        final st = (await s.client.status(key)).status;
        alive = st == DriverKeyStatus.approved || st == DriverKeyStatus.pending;
      } on CmatException catch (e) {
        if (e.status != 401) rethrow; // offline or a server error: keep what is here
      }
      if (alive) {
        await s.refreshKeyStatus();
      } else if (s.settings.driverKey == key) {
        await s.forgetKey();
        await s.requestKey(name: AppState.autoKeyName); // a failure shows as keyError with "Set up this phone now"
      }
    } catch (e) {
      problem = friendlyError(e, action: 'Setting up this phone');
    }
    if (!mounted) return;
    setState(() {
      _renewing = false;
      _renewError = problem;
      _link = null;
    });
    unawaited(_check());
  }

  bool _unlinking = false;

  /// Takes this device off the account: it lets go of the account's key and gets a new one of its own. Offline changes nothing.
  Future<void> _unlink() async {
    final s = AppScope.read(context);
    final key = s.settings.driverKey;
    if (key == null || _unlinking) return;
    final word = deviceWordOf(context);
    final ok = await showConfirmSheet(
      context,
      sheetKey: const Key('account-unlink-sheet'),
      title: 'Unlink this $word?',
      body: 'Your radios and drives stay in your account and on your other devices. New drives from this $word no longer go to it. '
          'You can link it again any time.',
      confirmLabel: 'Unlink',
      destructive: true,
      confirmKey: const Key('account-unlink-confirm'),
    );
    if (!ok || !mounted) return;
    setState(() => _unlinking = true);
    var done = false;
    try {
      await s.client.status(key); // the server must be reachable, or this device would be left with no key
      if (s.settings.driverKey == key) {
        await s.forgetKey();
        done = await s.requestKey(name: AppState.autoKeyName); // a failure shows as keySetupError with its button
        if (done) unawaited(s.refreshAccount());
      }
    } catch (e) {
      if (mounted) showAppToast(context, friendlyError(e, action: 'Unlinking'), kind: AppToastKind.error);
    }
    if (!mounted) return;
    setState(() {
      _unlinking = false;
      if (s.settings.driverKey != key) _link = null;
    });
    if (done) showAppToast(context, 'Unlinked from your account', kind: AppToastKind.success);
    unawaited(_check());
  }

  Future<void> _check() async {
    final s = AppScope.read(context);
    if (!s.hasKey || _checking) return;
    setState(() => _checking = true);
    final r = await readAccountLink(s);
    if (!mounted) return;
    if (r?.linked == true && _link?.linked == false) unawaited(s.accountLinked());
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
    return FollowAccount(
        child: Padding(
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
        if (!s.hasKey && !s.keyBusy && !_renewing) ...[
          const SizedBox(height: 8),
          if (s.keySetupError != null) ErrorBanner(s.keySetupError!),
          FilledButton.icon(
            key: const Key('account-setup'),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => s.requestKey(name: AppState.autoKeyName),
            icon: const Icon(Icons.refresh),
            label: const Text('Set up this phone now'),
          ),
        ],
        if (phoneKeyDead(s) || _renewing) ...[
          const SizedBox(height: 10),
          if (_renewError != null) ErrorBanner(_renewError!, key: const Key('account-renew-error')),
          FilledButton.icon(
            key: const Key('account-renew'),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: _renewing || s.keyBusy ? null : _renew,
            icon: _renewing
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh),
            label: Text(_renewing ? 'Setting up…' : 'Set up this phone again'),
          ),
        ] else if (s.hasKey) ...[
          const SizedBox(height: 14),
          Divider(height: 1, color: t.colorScheme.outlineVariant.withValues(alpha: 0.5)),
          const SizedBox(height: 12),
          Text('MeshSonar account', style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          if (linked) ...[
            Row(children: [
              Icon(Icons.check_circle, size: 18, color: MeshSonarColors.of(context).snrStrong),
              const SizedBox(width: 6),
              Expanded(child: Text('Linked to your account${_link?.account == null ? '' : ' (${_link!.account})'}. Your radios and stars are the same on all your devices.', key: const Key('account-linked'), style: t.textTheme.bodyMedium)),
            ]),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('account-open-web'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => s.openWebPage('/me/devices'),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text('My phones on ${websiteName(s)}'),
            ),
            TextButton(
              key: const Key('account-unlink'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: _unlinking || s.keyBusy ? null : _unlink,
              child: Text(_unlinking ? 'Unlinking…' : 'Unlink this ${deviceWordOf(context)}'),
            ),
          ] else ...[
            Text('Optional. Link this ${deviceWordOf(context)} to have the same radios, stars and drives on all your devices and on ${websiteName(s)}.', key: const Key('account-not-linked'), style: muted),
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
    ));
  }
}

/// "Link to my account": opens the website with a code from this phone's key; whoever signs in there takes the phone. Checks
/// again when the person comes back.
class LinkAccountScreen extends StatefulWidget {
  final String? driverId;
  const LinkAccountScreen({super.key, this.driverId});
  @override
  State<LinkAccountScreen> createState() => _LinkAccountScreenState();
}

class _LinkAccountScreenState extends State<LinkAccountScreen> with WidgetsBindingObserver {
  bool _busy = false;
  bool _sent = false;
  bool _linked = false;
  String? _error;

  /// Asks every few seconds while this page is open: the link may be finished on another device's browser. Stops with the code's 10 minutes.
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _watch() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 5), (t) {
      if (_linked || t.tick > 120) return t.cancel();
      unawaited(_recheck());
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _sent && !_linked) unawaited(_recheck());
  }

  Future<void> _recheck() async {
    final s = AppScope.read(context);
    final r = await readAccountLink(s);
    if (!mounted || r == null || _linked) return;
    if (r.linked) unawaited(s.accountLinked());
    setState(() => _linked = r.linked);
    if (r.linked) showAppToast(context, 'Linked to your account', kind: AppToastKind.success);
  }

  /// Dec 21 2026: one tap. The server makes a code from this phone's key and the website links the phone to whichever account
  /// signs in there (email, Apple, Google, Discord or GitHub), so no email is typed here.
  Future<void> _go() async {
    final s = AppScope.read(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    final problem = await s.openPhoneLink();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = problem;
      if (problem == null) _sent = true;
    });
    if (problem == null) _watch();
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
                      Text('Your radios, stars and drives are now the same here and on ${websiteName(s)}.', textAlign: TextAlign.center, style: muted),
                      const SizedBox(height: 20),
                      FilledButton(
                        key: const Key('link-done'),
                        style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                        onPressed: () => Navigator.of(context).maybePop(),
                        child: const Text('Done'),
                      ),
                    ])
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text('How it works', style: t.textTheme.titleMedium),
                      const SizedBox(height: 8),
                      _Step(n: 1, text: 'MeshSonar opens ${websiteName(s)}.'),
                      const _Step(n: 2, text: 'Sign in with your email, Apple, Google, Discord or GitHub. Have an account? Sign in the way you did before. New here? Signing in makes your account.'),
                      _Step(n: 3, text: 'This ${deviceWordOf(context)} links by itself. Come back here and it says Linked.'),
                      const SizedBox(height: 16),
                      if (_error != null) ErrorBanner(_error!, key: const Key('link-error')),
                      if (!s.hasKey) ...[
                        Text('This phone sets itself up as soon as it is online. Then you can link it here.',
                            key: const Key('link-no-key'), style: muted),
                        const SizedBox(height: 12),
                      ],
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
