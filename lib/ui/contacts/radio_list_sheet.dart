// "Contacts on your radio": what the radio's table holds, and a way to free slots without touching the phone's book.
import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';

import '../../chat/contact_manager.dart';
import '../design/app_surfaces.dart';
import '../theme.dart';
import 'contacts_controller.dart';

Future<void> showRadioListSheet(BuildContext context, ContactsController controller) => showAppSheet<void>(
      context,
      detents: const [0.92],
      builder: (_, scroll) => PrimaryScrollController(controller: scroll, child: RadioListSheet(controller: controller)),
    );

class RadioListSheet extends StatefulWidget {
  final ContactsController controller;
  const RadioListSheet({super.key, required this.controller});
  @override
  State<RadioListSheet> createState() => _RadioListSheetState();
}

class _RadioListSheetState extends State<RadioListSheet> {
  final Set<String> _picked = {};
  bool _busy = false;
  String? _error;
  bool _showKept = false;

  Future<void> _remove() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final asked = _picked.length;
      final n = await widget.controller.manager.removeFromRadio(_picked);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _picked.clear();
        if (n < asked) _error = '${asked - n} of $asked could not be taken off: the radio did not answer. Try again.';
      });
      if (n > 0) showAppToast(context, '$n taken off your radio. They are still on this phone.');
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'The radio did not answer. Check it is on and close by, then try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final m = widget.controller.manager;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final s = m.state;
        final cands = m.connected ? m.cleanupSuggestions(limit: 1000) : const <CleanupCandidate>[];
        // Favorites and people with a conversation are never suggested, but a full radio may hold nobody else: they can be
        // picked too, under their own heading.
        final suggested = {for (final c in cands) c.contact.publicKey};
        final id = m.radioId;
        final kept = [
          if (m.connected && id != null)
            for (final c in widget.controller.chat.store.contacts.list(id))
              if (c.onRadio && !suggested.contains(c.publicKey)) c,
        ];
        final showKept = _showKept || cands.isEmpty;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.xl),
          child: Column(
            key: const Key('radio-list-sheet'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Contacts on your radio', style: t.textTheme.titleLarge),
              const SizedBox(height: Gap.s),
              if (s.radioCount != null && s.capacity != null) ...[
                Text('${s.radioCount} of ${s.capacity} used', style: t.textTheme.titleMedium),
                const SizedBox(height: Gap.xs),
                LinearProgressIndicator(value: s.capacity == 0 ? 0 : (s.radioCount! / s.capacity!).clamp(0, 1).toDouble()),
              ],
              const SizedBox(height: Gap.m),
              Text(
                'Your phone keeps every contact. Someone taken off the radio cannot message you until you put them back.',
                style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: Gap.m),
              if (!m.connected)
                Text('Connect your radio to change what is on it.', key: const Key('radio-list-offline'), style: t.textTheme.bodyLarge)
              else if (cands.isEmpty && kept.isEmpty)
                Text('Nobody is on your radio yet.', key: const Key('radio-list-none'), style: t.textTheme.bodyLarge)
              else ...[
                if (cands.isNotEmpty) Row(children: [
                  Expanded(child: Text('Safe to take off', style: t.textTheme.titleSmall)),
                  // One tap for the whole list: ticking twenty strangers one by one was the slow part.
                  if (cands.length > 1)
                    CupertinoButton(
                      key: const Key('radio-list-select-all'),
                      minimumSize: const Size(48, 48),
                      padding: EdgeInsets.zero,
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                if (_picked.containsAll(suggested)) {
                                  _picked.removeAll(suggested);
                                } else {
                                  _picked.addAll(suggested);
                                }
                              }),
                      child: Text(_picked.containsAll(suggested) ? 'Select none' : 'Select all'),
                    ),
                ]),
                for (final c in cands)
                  CheckboxListTile(
                    key: Key('cleanup-${c.contact.publicKey.substring(0, 8)}'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _picked.contains(c.contact.publicKey),
                    onChanged: _busy ? null : (v) => setState(() => v == true ? _picked.add(c.contact.publicKey) : _picked.remove(c.contact.publicKey)),
                    title: Text(c.contact.displayName),
                    subtitle: Text(c.reason),
                  ),
                if (kept.isNotEmpty) ...[
                  const SizedBox(height: Gap.s),
                  if (showKept) Text('Favorites and people you talked to', style: t.textTheme.titleSmall)
                  else
                    CupertinoButton(
                      key: const Key('radio-list-show-kept'),
                      minimumSize: const Size(48, 48),
                      padding: EdgeInsets.zero,
                      onPressed: () => setState(() => _showKept = true),
                      child: Text('Show favorites and people you talked to (${kept.length})'),
                    ),
                  if (showKept)
                    for (final c in kept)
                      CheckboxListTile(
                        key: Key('kept-${c.publicKey.substring(0, 8)}'),
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _picked.contains(c.publicKey),
                        onChanged: _busy ? null : (v) => setState(() => v == true ? _picked.add(c.publicKey) : _picked.remove(c.publicKey)),
                        title: Text(c.displayName),
                        subtitle: Text(c.favourite ? 'Favorite' : 'You have a conversation'),
                      ),
                ],
                if (_error != null) Padding(padding: const EdgeInsets.only(top: Gap.s), child: Text(_error!, style: TextStyle(color: t.colorScheme.error))),
                const SizedBox(height: Gap.m),
                FilledButton(
                  key: const Key('radio-list-remove'),
                  style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 48)),
                  onPressed: _picked.isEmpty || _busy ? null : _remove,
                  child: Text(_picked.isEmpty ? 'Pick who to take off' : 'Take ${_picked.length} off the radio'),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
