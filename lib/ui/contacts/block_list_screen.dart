// Blocked: everybody whose messages are hidden, in direct messages and channels. Most are blocked by key; somebody known only
// from a channel is blocked by the name they write under. Each can be let back in, and a name can be added.
import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoButton, CupertinoTextField;
import 'package:flutter/material.dart';

import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/state_views.dart';
import '../design/tokens.dart';
import 'contact_sheets.dart';
import 'contact_widgets.dart';
import 'contacts_controller.dart';
import 'contacts_page.dart';
import 'profile_widgets.dart';

class BlockListScreen extends StatelessWidget {
  final ContactsController controller;
  const BlockListScreen({super.key, required this.controller});

  static Future<void> open(BuildContext context, ContactsController controller) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BlockListScreen(controller: controller)));

  /// The best name there is for a blocked key.
  String _nameOf(String key12) {
    final m = controller.manager;
    final id = m.radioId!;
    final c = controller.chat.store.contacts.byPrefix(id, key12);
    if (c != null) return c.displayName;
    final nick = m.people.nickOf(key12);
    if (nick != null) return nick;
    for (final r in controller.chat.store.adverts.list(id)) {
      if (r.publicKey.startsWith(key12)) return r.name;
    }
    return 'Key ${key12.substring(0, 8)}';
  }

  void _unblockKey(BuildContext context, String key12, String name) {
    controller.manager.setBlocked(key12, false);
    _said(context, name, () => controller.manager.setBlocked(key12, true));
  }

  void _unblockName(BuildContext context, String name) {
    controller.chat.blockedSenders.setBlocked(name, false);
    _said(context, name, () => controller.chat.blockedSenders.setBlocked(name, true));
  }

  void _said(BuildContext context, String name, VoidCallback undo) => showAppToast(context, '$name is unblocked.', actionLabel: 'Undo', onAction: undo);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([controller, controller.chat.blockedSenders]),
        builder: (context, _) {
          final m = controller.manager;
          final keys = [for (final r in m.people.blocked) (key: r.key12, name: _nameOf(r.key12))]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
          final names = controller.chat.blockedSenders.names.toList()..sort();
          Widget unblock(Key key, VoidCallback onTap) => ContactTextButton('Unblock', key: key, onTap);
          return ContactsPage(
            title: 'Blocked',
            trailing: ContactTextButton('Add name', key: const Key('block-add'), () => unawaited(_addName(context))),
            child: keys.isEmpty && names.isEmpty
                ? const AppEmptyView(
                    key: Key('blocked-none'),
                    symbol: AppSymbols.eyeSlash,
                    title: 'Nobody is blocked',
                    message: 'You see no messages from people you block. They are not told.',
                  )
                : ListView(key: const Key('blocked-list'), padding: const EdgeInsets.only(top: Gap.m, bottom: Gap.xl), children: [
                    if (keys.isNotEmpty)
                      ProfileGroup(
                        rows: [
                          for (final k in keys) ProfileRowWithButton(label: k.name, button: unblock(Key('unblock-${k.key.substring(0, 8)}'), () => _unblockKey(context, k.key, k.name))),
                        ],
                        footer: 'You see none of their messages. ${keptWhere(m.people.home)}',
                      ),
                    if (names.isNotEmpty)
                      ProfileGroup(
                        rows: [
                          for (final n in names) ProfileRowWithButton(label: n, button: unblock(Key('unblock-name-$n'), () => _unblockName(context, n))),
                        ],
                        footer: 'Blocked by name in channels: anyone writing under this name is hidden.',
                      ),
                  ]),
          );
        },
      );

  Future<void> _addName(BuildContext context) async {
    final text = TextEditingController();
    final name = await showAppSheet<String>(
      context,
      detents: const [0.5, 0.95],
      builder: (ctx, scroll) {
        final c = AppColors.of(ctx);
        return AppSheetScaffold(
          controller: scroll,
          title: 'Block a name',
          primaryAction: CupertinoButton.filled(
              key: const Key('block-name-save'), minimumSize: const Size(Hit.min, Hit.minAndroid), onPressed: () => Navigator.of(ctx).pop(text.text.trim()), child: const Text('Block')),
          children: [
            CupertinoTextField(
              key: const Key('block-name-field'),
              controller: text,
              autofocus: true,
              autocorrect: false,
              placeholder: 'Name as it shows in the channel',
              style: AppType.body.copyWith(color: c.textPrimary),
              placeholderStyle: AppType.body.copyWith(color: c.textMuted),
              padding: const EdgeInsets.all(Gap.m),
              decoration: BoxDecoration(color: c.surfaceHigh, borderRadius: BorderRadius.circular(12)),
            ),
            const SizedBox(height: Gap.s),
            Text('Upper and lower case count.', style: AppType.footnote.copyWith(color: c.textMuted)),
          ],
        );
      },
    );
    // The sheet is still closing: its field needs the text a moment longer.
    Future<void>.delayed(const Duration(seconds: 1), text.dispose);
    if (name != null && name.isNotEmpty) controller.chat.blockedSenders.setBlocked(name, true);
  }
}

/// A name with a button at the end of the row.
class ProfileRowWithButton extends StatelessWidget {
  final String label;
  final Widget button;
  const ProfileRowWithButton({super.key, required this.label, required this.button});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: Layout.screenMargin, right: Gap.s),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: Hit.minAndroid),
          child: Row(children: [
            Expanded(child: Text(label, style: AppType.body.copyWith(color: AppColors.of(context).textPrimary))),
            button,
          ]),
        ),
      );
}
