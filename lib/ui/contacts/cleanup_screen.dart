// Clean up: contacts nobody heard for 30, 60 or 90 days, shown first, deleted only when asked, with Undo. Favorites are never
// in the list; somebody there are messages with is, but not ticked.
import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';

import '../../chat/contact_manager.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/state_views.dart';
import '../design/tokens.dart';
import 'contact_remove.dart';
import 'contact_widgets.dart';
import 'contacts_controller.dart';
import 'contacts_page.dart';

class CleanupScreen extends StatefulWidget {
  final ContactsController controller;
  const CleanupScreen({super.key, required this.controller});

  static const List<int> choices = [30, 60, 90];

  static Future<void> open(BuildContext context, ContactsController controller) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CleanupScreen(controller: controller)));

  @override
  State<CleanupScreen> createState() => _CleanupScreenState();
}

class _CleanupScreenState extends State<CleanupScreen> {
  int _days = 30;

  /// Ticks the person changed: everything else stands as proposed.
  final Map<String, bool> _ticks = {};

  ContactsController get _c => widget.controller;

  bool _on(CleanupCandidate x) => _ticks[x.contact.publicKey] ?? !x.hasChat;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _c,
        builder: (context, _) {
          final col = AppColors.of(context);
          final list = _c.manager.notHeardFor(_days);
          final picked = [for (final x in list) if (_on(x)) x.contact];
          final now = _c.nowMs();
          return ContactsPage(
            title: 'Clean up',
            footer: list.isEmpty
                ? null
                : SizedBox(
                    width: double.infinity,
                    child: CupertinoButton(
                      key: const Key('cleanup-delete'),
                      color: col.danger,
                      disabledColor: col.surfaceHigh,
                      minimumSize: const Size(Hit.min, Hit.minAndroid),
                      onPressed: picked.isEmpty
                          ? null
                          : () {
                              final nav = Navigator.of(context);
                              deleteWithUndo(context, _c, picked);
                              nav.pop();
                            },
                      child: Text(picked.isEmpty ? 'Nobody picked' : 'Delete ${contactsCount(picked.length)}',
                          style: TextStyle(color: picked.isEmpty ? col.textMuted : Colors.white, fontWeight: FontWeight.w600)),
                    ),
                  ),
            child: ListView(key: const Key('cleanup'), padding: const EdgeInsets.only(bottom: Gap.xl), children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, 0),
                child: Text('Not heard for', style: AppType.subhead.copyWith(color: col.textMuted)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.xs),
                child: Wrap(spacing: Gap.s, children: [
                  for (final d in CleanupScreen.choices)
                    ContactChip(key: Key('cleanup-$d'), label: '$d days', selected: d == _days, onTap: () => setState(() => _days = d)),
                ]),
              ),
              if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: Gap.xl),
                  child: AppEmptyView(
                    key: const Key('cleanup-none'),
                    symbol: AppSymbols.checkmarkCircleFill,
                    title: 'Nobody to clean up',
                    message: 'Everyone on your radio was heard in the last $_days days, or is a favorite.',
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Layout.screenMargin, Gap.s),
                  child: Text('Favorites are never in this list.', style: AppType.footnote.copyWith(color: col.textMuted)),
                ),
                for (final x in list) _row(context, x, now),
              ],
            ]),
          );
        },
      );

  Widget _row(BuildContext context, CleanupCandidate x, int now) {
    final col = AppColors.of(context);
    final c = x.contact;
    final on = _on(x);
    void tap() => setState(() => _ticks[c.publicKey] = !on);
    final sub = '${contactTypeLabel(c.type)} · ${heardText(x.heardMs, now).toLowerCase()}${x.hasChat ? ' · has messages' : ''}';
    return Semantics(
      container: true,
      checked: on,
      label: '${c.displayName}, $sub',
      excludeSemantics: true,
      onTap: tap,
      child: GestureDetector(
        key: Key('cleanup-row-${c.publicKey.substring(0, 8)}'),
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.s),
          child: Row(children: [
            AppSymbolIcon(on ? AppSymbols.checkmarkCircleFill : AppSymbols.circle, size: 24, color: on ? col.accent : col.textMuted),
            const SizedBox(width: Gap.m),
            ContactAvatar(c, size: 40),
            const SizedBox(width: Gap.m),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.displayName, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.headline.copyWith(color: col.textPrimary)),
                Text(wholeFacts(sub), style: AppType.subhead.copyWith(color: col.textMuted)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
