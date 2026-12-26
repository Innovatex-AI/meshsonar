// Change identity key, as in the official MeshCore app: a new key pair, made here at random, from a seed, or with a chosen prefix. The repeater
// gets the private key once, over the login's encrypted link, and uses it after a reboot. Nothing here is kept or logged.
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/dart.dart' show DartEd25519, DartSha512;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../../../radio/crypto.dart' show fromHex, toHex;
import '../../contacts/profile_widgets.dart' show middleEllipsis;
import '../../design/app_surfaces.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import 'admin_common.dart';
import 'admin_controller.dart';

/// An Ed25519 identity as MeshCore keeps it: the public key, and the private key expanded from the seed (RFC 8032).
class NewIdentity {
  final String seed, publicKey, privateKey;
  const NewIdentity(this.seed, this.publicKey, this.privateKey);

  static Future<NewIdentity> fromSeed(List<int> seed) async {
    final pair = await DartEd25519().newKeyPairFromSeed(seed);
    final pub = await pair.extractPublicKey();
    final h = Uint8List.fromList((await const DartSha512().hash(seed)).bytes);
    h[0] &= 248;
    h[31] = (h[31] & 63) | 64;
    return NewIdentity(toHex(seed), toHex(pub.bytes), toHex(h));
  }

  static List<int> randomSeed() {
    final r = Random.secure();
    return [for (var i = 0; i < 32; i++) r.nextInt(256)];
  }

  /// A repeater does not take a key that starts with 00 or FF: those bytes are reserved.
  bool get allowed => !publicKey.startsWith('00') && !publicKey.startsWith('ff');

  static Future<NewIdentity> random({String prefix = ''}) async {
    while (true) {
      final id = await fromSeed(randomSeed());
      if (id.allowed && id.publicKey.startsWith(prefix)) return id;
    }
  }
}

class IdentityKeyPage extends StatefulWidget {
  final RepeaterAdminController controller;
  const IdentityKeyPage({super.key, required this.controller});

  @override
  State<IdentityKeyPage> createState() => _IdentityKeyPageState();
}

class _IdentityKeyPageState extends State<IdentityKeyPage> {
  final _pub = TextEditingController(), _prv = TextEditingController(), _seed = TextEditingController();
  RepeaterAdminController get c => widget.controller;
  NewIdentity? _id;
  bool _saving = false;
  Isolate? _search;

  @override
  void dispose() {
    _search?.kill(priority: Isolate.immediate);
    for (final t in [_pub, _prv, _seed]) {
      t.dispose();
    }
    super.dispose();
  }

  void _use(NewIdentity id) => setState(() {
        _id = id;
        _pub.text = id.publicKey;
        _prv.text = id.privateKey;
        _seed.text = id.seed;
      });

  Future<String?> _ask(String title, String label, String button, String? Function(String) problem) =>
      showAppSheet<String>(context, detents: const [0.6, 0.92], keyboardAware: true, builder: (_, scroll) => _HexSheet(title: title, label: label, button: button, problem: problem, scroll: scroll));

  Future<void> _fromSeed() async {
    final s = await _ask('Enter seed', 'Seed, 64 hex characters', 'Use seed', (v) => RegExp(r'^[0-9a-f]{64}$').hasMatch(v) ? null : 'A seed is 64 characters, 0 to 9 and a to f.');
    if (s == null || !mounted) return;
    final id = await NewIdentity.fromSeed(fromHex(s));
    if (!mounted) return;
    if (!id.allowed) return showAppToast(context, 'That seed gives a key repeaters cannot use. Try another one.', kind: AppToastKind.error);
    _use(id);
  }

  Future<void> _prefix() async {
    final p = await _ask('Choose prefix', 'Prefix, 1 to 4 characters', 'Find a key', (v) {
      if (!RegExp(r'^[0-9a-f]{1,4}$').hasMatch(v)) return '1 to 4 characters, 0 to 9 and a to f.';
      return v.startsWith('00') || v.startsWith('ff') ? 'A key cannot start with 00 or ff.' : null;
    });
    if (p == null || !mounted) return;
    final port = ReceivePort();
    _search = await Isolate.spawn(_find, (port.sendPort, p));
    if (!mounted) return _search?.kill(priority: Isolate.immediate);
    setState(() {});
    final found = await port.first;
    if (!mounted || _search == null) return;
    setState(() => _search = null);
    if (found case (final String s, final String pub, final String prv)) _use(NewIdentity(s, pub, prv));
  }

  static Future<void> _find((SendPort, String) a) async {
    final id = await NewIdentity.random(prefix: a.$2);
    a.$1.send((id.seed, id.publicKey, id.privateKey));
  }

  void _stop() {
    _search?.kill(priority: Isolate.immediate);
    setState(() => _search = null);
  }

  Future<void> _save() async {
    final id = _id;
    if (id == null) return showAppToast(context, 'Make a new key first.', kind: AppToastKind.error);
    final go = await confirmAction(context,
        title: 'Change its identity key?',
        body: 'It becomes a new contact for everyone after a reboot, and its old contact stops working. Back up the new key first.',
        confirmLabel: 'Change key',
        danger: true,
        confirmKey: const Key('identity-confirm'));
    if (!go || !mounted) return;
    setState(() => _saving = true);
    final ok = await runAndSay(context, () => c.setIdentity(id.privateKey));
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      c.identityChanged(id.publicKey);
      final rebooted = await confirmAndReboot(context, c);
      if (mounted) Navigator.of(context).maybePop();
      if (rebooted) c.oldKeyGone();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context), busy = _saving || _search != null;
    Widget copy(String what, TextEditingController t) => AdminIcon(
          key: Key('copy-$what'),
          symbol: AppSymbols.docOnDoc,
          label: 'Copy the $what',
          onTap: _id == null
              ? null
              : () async {
                  await Clipboard.setData(ClipboardData(text: t.text));
                  if (context.mounted) showAppToast(context, 'Copied');
                },
        );
    return AdminPage(
      controller: c,
      title: 'Change identity key',
      actions: [AdminIcon(key: const Key('page-save'), symbol: AppSymbols.checkmark, label: 'Save', color: colors.accent, onTap: busy ? null : _save)],
      body: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: Gap.xl),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const AdminNote('With a new key this shows up as a new contact on the mesh. Back up the keys before you save them.'),
          Text(c.name, textAlign: TextAlign.center, style: AppType.headline.copyWith(color: colors.textPrimary)),
          Text(middleEllipsis(c.session.keyHex), textAlign: TextAlign.center, style: AppType.footnote.copyWith(color: colors.textMuted)),
          const SizedBox(height: Gap.m),
          AdminField(fieldKey: const Key('identity-public'), label: 'Public key', text: _pub, readOnly: true, symbol: AppSymbols.key, trailing: copy('public key', _pub)),
          AdminField(fieldKey: const Key('identity-private'), label: 'Private key', text: _prv, readOnly: true, secret: true, symbol: AppSymbols.lock, trailing: copy('private key', _prv)),
          AdminField(fieldKey: const Key('identity-seed'), label: 'Seed', text: _seed, readOnly: true, secret: true, symbol: AppSymbols.lock, problem: c.notices['identity']?.text, trailing: copy('seed', _seed)),
          const SizedBox(height: Gap.m),
          if (_search != null)
            AdminEmpty(symbol: AppSymbols.key, title: 'Looking for a key', text: 'Four characters can take several minutes.', button: 'Stop', buttonKey: const Key('identity-stop'), onTap: _stop)
          else ...[
            ToolRow(key: const Key('identity-prefix'), symbol: AppSymbols.numberSign, title: 'Choose prefix', detail: 'Pick how its key starts.', onTap: _prefix),
            ToolRow(key: const Key('identity-from-seed'), symbol: AppSymbols.key, title: 'Enter seed', detail: 'Use an Ed25519 seed you have.', onTap: _fromSeed),
            ToolRow(
                key: const Key('identity-random'),
                symbol: AppSymbols.dice,
                title: 'Generate random',
                detail: 'Make a random key.',
                onTap: () async {
                  final id = await NewIdentity.random();
                  if (mounted) _use(id);
                }),
          ],
        ]),
      ),
    );
  }
}

class _HexSheet extends StatefulWidget {
  final String title, label, button;
  final String? Function(String) problem;
  final ScrollController scroll;
  const _HexSheet({required this.title, required this.label, required this.button, required this.problem, required this.scroll});

  @override
  State<_HexSheet> createState() => _HexSheetState();
}

class _HexSheetState extends State<_HexSheet> {
  final _text = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() {
    final v = _text.text.trim().toLowerCase(), why = widget.problem(v);
    why == null ? Navigator.of(context).pop(v) : setState(() => _error = why);
  }

  @override
  Widget build(BuildContext context) => AppSheetScaffold(
        controller: widget.scroll,
        title: widget.title,
        primaryAction: AdminButton(key: const Key('sheet-done'), wide: true, label: widget.button, onTap: _done),
        children: [
          AdminField(fieldKey: const Key('sheet-text'), label: widget.label, text: _text, autofocus: true, onSubmitted: (_) => _done()),
          if (_error != null) Padding(padding: const EdgeInsets.all(Gap.m), child: Text(_error!, style: AppType.footnote.copyWith(color: AppColors.of(context).danger))),
        ],
      );
}
