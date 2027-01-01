// Add a contact: scan a QR code, find a name, paste a link or key, or show this radio's own contact for someone else to scan.
import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoButton, CupertinoTextField;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../chat/contact_manager.dart';
import '../../chat/mesh_links.dart';
import '../../chat/models.dart';
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/tokens.dart';
import 'contacts_controller.dart';
import 'contacts_page.dart';
import 'find_person_screen.dart';
import 'profile_widgets.dart';
import 'qr_scan_screen.dart';
import '../chat/qr_widgets.dart' show QrView;

class AddContactScreen extends StatefulWidget {
  final ContactsController controller;

  /// Tests inject a fake camera; null = the real one.
  final ScannerBuilder? scannerBuilder;

  /// Tests replace the system clipboard and share sheet.
  final Future<String?> Function()? readClipboard;
  final Future<void> Function(String text)? share;
  const AddContactScreen({super.key, required this.controller, this.scannerBuilder, this.readClipboard, this.share});

  @override
  State<AddContactScreen> createState() => _AddContactScreenState();
}

class _AddContactScreenState extends State<AddContactScreen> {
  final _text = TextEditingController();
  final _name = TextEditingController();
  String? _error;
  bool _busy = false;

  ContactManager get _m => widget.controller.manager;

  /// A bare public key (64 hex characters, spaces allowed) instead of a link.
  static bool _isKey(String s) => RegExp(r'^[0-9a-fA-F\s]{64,}$').hasMatch(s.trim());
  bool get _bareKey => _isKey(_text.text);

  @override
  void dispose() {
    _text.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final clip = widget.readClipboard != null ? await widget.readClipboard!() : (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (clip == null || clip.trim().isEmpty) {
      setState(() => _error = 'The clipboard is empty. Copy a meshcore:// link or a contact key first.');
      return;
    }
    setState(() {
      _text.text = clip.trim();
      _error = null;
    });
  }

  Future<void> _submit(String input) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    AddContactResult r;
    try {
      final t = input.trim();
      r = t.toLowerCase().startsWith('meshcore://') || !_bareKey ? await _m.addFromLink(t) : await _m.addByKey(t, name: _name.text.trim());
    } catch (_) {
      r = const AddContactResult(error: 'That did not work. Check the link and try again.');
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      setState(() => _error = r.error ?? 'That could not be added.');
      return;
    }
    showAppToast(context, 'Added ${r.contact!.displayName}.${r.note == null ? '' : ' ${r.note}'}', kind: AppToastKind.success);
    Navigator.of(context).pop();
  }

  void _scan() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => QrScanScreen(
        scannerBuilder: widget.scannerBuilder,
        accept: (c) => c.toLowerCase().startsWith('meshcore://') || _isKey(c),
        onPaste: _paste,
        onCode: (code) {
          setState(() => _text.text = code);
          // A bare key has no name: leave it in the field so a name can be typed before adding.
          if (!_isKey(code)) _submit(code);
        },
      ),
    ));
  }

  void _showMine() {
    final id = _m.radioId;
    String? link;
    if (_m.connected && id != null) {
      var name = widget.controller.chat.selfName();
      name = (name == null || name.trim().isEmpty) ? 'My radio' : name.trim();
      try {
        link = MeshLinks.encodeContact(name: name, publicKey: id, type: ContactType.companion);
      } catch (_) {
        link = MeshLinks.encodeContact(name: 'My radio', publicKey: id, type: ContactType.companion);
      }
    }
    showAppSheet<void>(
      context,
      detents: const [0.92],
      builder: (ctx, scroll) {
        final c = AppColors.of(ctx);
        final l = link;
        return KeyedSubtree(
          key: const Key('my-contact'),
          child: AppSheetScaffold(controller: scroll, title: 'My QR code', padding: EdgeInsets.zero, children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin),
              child: Text(l == null ? 'Connect your radio to show your code.' : 'Someone who scans this adds you as a contact.',
                  textAlign: TextAlign.center, style: AppType.subhead.copyWith(color: c.textMuted)),
            ),
            const SizedBox(height: Gap.l),
            if (l != null) ...[
              Center(child: QrView(data: l, size: 240, semanticLabel: 'QR code with your contact')),
              const SizedBox(height: Gap.l),
              ProfileGroup(rows: [
                ProfileRow(
                  key: const Key('my-share'),
                  label: 'Share link',
                  chevron: true,
                  onTap: () => unawaited(widget.share != null ? widget.share!(l) : SharePlus.instance.share(ShareParams(text: l))),
                ),
                ProfileRow(
                  key: const Key('my-copy'),
                  label: 'Copy link',
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: l));
                    if (ctx.mounted) showAppToast(ctx, 'Link copied');
                  },
                ),
              ]),
            ],
          ]),
        );
      },
    );
  }

  Widget _way(Key key, AppSymbol icon, String title, String body, VoidCallback onTap) {
    final c = AppColors.of(context);
    return Semantics(
      button: true,
      label: '$title. $body',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.m),
          child: Row(children: [
            AppSymbolIcon(icon, size: 26, color: c.accent),
            const SizedBox(width: Gap.l),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: AppType.headline.copyWith(color: c.textPrimary)),
                Text(body, style: AppType.subhead.copyWith(color: c.textMuted)),
              ]),
            ),
            AppSymbolIcon(AppSymbols.chevronRight, size: 14, color: c.textMuted),
          ]),
        ),
      ),
    );
  }

  Widget _field(Key key, TextEditingController ctl, String placeholder, {int maxLines = 1, ValueChanged<String>? onChanged}) {
    final c = AppColors.of(context);
    return CupertinoTextField(
      key: key,
      controller: ctl,
      placeholder: placeholder,
      minLines: 1,
      maxLines: maxLines,
      autocorrect: false,
      enableSuggestions: false,
      onChanged: onChanged,
      style: AppType.body.copyWith(color: c.textPrimary),
      placeholderStyle: AppType.body.copyWith(color: c.textMuted),
      padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: 14),
      decoration: BoxDecoration(color: c.surfaceHigh, borderRadius: BorderRadius.circular(12)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final paste = CupertinoButton(key: const Key('add-clipboard'), minimumSize: const Size(Hit.minAndroid, Hit.minAndroid), onPressed: _paste, child: const Text('Paste'));
    final none = _busy || _text.text.trim().isEmpty;
    final add = CupertinoButton.filled(
      key: const Key('add-submit'),
      minimumSize: const Size(Hit.min, Hit.minAndroid),
      onPressed: none ? null : () => _submit(_text.text),
      child: Text(_busy ? 'Adding…' : 'Add contact', style: none ? TextStyle(color: c.textMuted) : null),
    );
    return ContactsPage(
      title: 'Add contact',
      child: SingleChildScrollView(key: const Key('add-contact'), padding: const EdgeInsets.only(top: Gap.m, bottom: Gap.xl), child: Column(children: [
        ProfileGroup(rows: [
          _way(const Key('add-scan'), AppSymbols.qrcode, 'Scan a QR code', 'Point the camera at their code.', _scan),
          _way(const Key('add-find'), AppSymbols.magnifyingglass, 'Find by name', 'Among everybody heard, and on meshsonar.com.', () => FindPersonScreen.open(context, widget.controller)),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.l),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Or paste a link or key', key: const Key('add-paste-title'), style: AppType.headline.copyWith(color: c.textPrimary)),
            const SizedBox(height: Gap.s),
            _field(const Key('add-text'), _text, 'Link or key', maxLines: 4, onChanged: (_) => setState(() => _error = null)),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: Gap.xs),
                child: Semantics(liveRegion: true, child: Text(_error!, key: const Key('add-error'), style: AppType.footnote.copyWith(color: c.danger))),
              ),
            if (_bareKey) ...[const SizedBox(height: Gap.s), _field(const Key('add-name'), _name, 'Name (optional)')],
            const SizedBox(height: Gap.m),
            if (MediaQuery.textScalerOf(context).scale(10) > 15) ...[paste, const SizedBox(height: Gap.s), add] else Row(children: [paste, const SizedBox(width: Gap.s), Expanded(child: add)]),
          ]),
        ),
        ProfileGroup(rows: [_way(const Key('add-mine'), AppSymbols.qrcode, 'Show my QR code', 'Let someone scan it to add you.', _showMine)]),
      ])),
    );
  }
}
