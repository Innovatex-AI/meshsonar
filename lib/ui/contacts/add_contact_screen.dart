// Add a contact: scan a QR code, paste a link or key, or show this radio's own contact for someone else to scan.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../chat/contact_manager.dart';
import '../../chat/mesh_links.dart';
import '../../chat/models.dart';
import '../design/app_surfaces.dart';
import '../theme.dart';
import 'contacts_controller.dart';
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
    final connected = _m.connected && id != null;
    showAppSheet<void>(
      context,
      detents: const [0.92],
      builder: (ctx, scroll) {
        String? link;
        if (connected) {
          var name = widget.controller.chat.selfName();
          name = (name == null || name.trim().isEmpty) ? 'My radio' : name.trim();
          try {
            link = MeshLinks.encodeContact(name: name, publicKey: id, type: ContactType.companion);
          } catch (_) {
            link = MeshLinks.encodeContact(name: 'My radio', publicKey: id, type: ContactType.companion);
          }
        }
        final t = Theme.of(ctx);
        return SingleChildScrollView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.xl),
          child: Column(
            key: const Key('my-contact'),
            children: [
              Text('My QR code', style: t.textTheme.titleLarge),
              const SizedBox(height: Gap.m),
              if (link == null)
                Text('Connect your radio to show your code.', style: t.textTheme.bodyLarge, textAlign: TextAlign.center)
              else ...[
                Text('Someone who scans this adds you as a contact.', style: t.textTheme.bodyMedium, textAlign: TextAlign.center),
                const SizedBox(height: Gap.m),
                QrView(data: link, size: 240, semanticLabel: 'QR code with your contact'),
                const SizedBox(height: Gap.m),
                Wrap(spacing: Gap.s, runSpacing: Gap.s, alignment: WrapAlignment.center, children: [
                  OutlinedButton.icon(
                    key: const Key('my-copy'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                    icon: const Icon(Icons.copy_rounded),
                    label: const Text('Copy link'),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: link!));
                      if (ctx.mounted) showAppToast(ctx, 'Link copied');
                    },
                  ),
                  OutlinedButton.icon(
                    key: const Key('my-share'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                    icon: const Icon(Icons.ios_share_rounded),
                    label: const Text('Share'),
                    onPressed: () async => widget.share != null ? widget.share!(link!) : await SharePlus.instance.share(ShareParams(text: link!)),
                  ),
                ]),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _tile(Key key, IconData icon, String title, String body, VoidCallback onTap) => Card(
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(Corners.card),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 72),
            child: Padding(
              padding: const EdgeInsets.all(Gap.l),
              child: Row(children: [
                Icon(icon, size: 28),
                const SizedBox(width: Gap.l),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: Theme.of(context).textTheme.titleMedium),
                    Text(body, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Add contact')),
      body: PageColumn(child: SafeArea(
        child: ListView(
          key: const Key('add-contact'),
          padding: const EdgeInsets.all(Gap.l),
          children: [
            _tile(const Key('add-scan'), Icons.qr_code_scanner_rounded, 'Scan a QR code', 'Point the camera at their code.', _scan),
            Padding(
                padding: const EdgeInsets.symmetric(vertical: Gap.m),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text('Or paste a link or key', key: const Key('add-paste-title'), style: t.textTheme.titleMedium),
                  const SizedBox(height: Gap.s),
                  TextField(
                    key: const Key('add-text'),
                    controller: _text,
                    minLines: 1,
                    maxLines: 4,
                    autocorrect: false,
                    enableSuggestions: false,
                    onChanged: (_) => setState(() => _error = null),
                    decoration: InputDecoration(labelText: 'Link or key', errorText: _error, errorMaxLines: 4, border: const OutlineInputBorder()),
                  ),
                  if (_bareKey) ...[
                    const SizedBox(height: Gap.s),
                    TextField(key: const Key('add-name'), controller: _name, decoration: const InputDecoration(labelText: 'Name (optional)', border: OutlineInputBorder())),
                  ],
                  const SizedBox(height: Gap.s),
                  Builder(builder: (context) {
                    final paste = OutlinedButton.icon(
                      key: const Key('add-clipboard'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                      icon: const Icon(Icons.paste_rounded),
                      label: const Text('Paste'),
                      onPressed: _paste,
                    );
                    final add = FilledButton(
                      key: const Key('add-submit'),
                      style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                      onPressed: _busy || _text.text.trim().isEmpty ? null : () => _submit(_text.text),
                      child: Text(_busy ? 'Adding…' : 'Add contact'),
                    );
                    if (MediaQuery.textScalerOf(context).scale(10) > 15) {
                      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [paste, const SizedBox(height: Gap.s), add]);
                    }
                    return Row(children: [paste, const SizedBox(width: Gap.s), Expanded(child: add)]);
                  }),
                ]),
              ),
            _tile(const Key('add-mine'), Icons.qr_code_2_rounded, 'Show my QR code', 'Let someone scan it to add you.', _showMine),
          ],
        ),
      )),
    );
  }
}
