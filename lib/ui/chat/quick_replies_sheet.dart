// Quick messages (messaging plan r2, 4.5 rule 6): picked from a sheet opened from the composer's "+"; picking one fills
// the box (MeshCore One QuickMessagesPickerSheet). The list is edited here too. Stored in the chat settings (`quick_replies`).
import 'package:flutter/cupertino.dart';

import '../../chat/quick_replies.dart';
import '../../chat/store.dart';
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/tokens.dart';

/// The edit row of the picker.
const String _editQuick = '\u0000edit';

/// Opens the quick messages picker. Returns the text picked, or null. "Edit quick messages" opens the editor and then the
/// picker again.
Future<String?> pickQuickMessage(BuildContext context, {required ChatStore store}) async {
  for (;;) {
    if (!context.mounted) return null;
    final items = loadQuickReplies(store);
    final pick = await showAppActionSheet<String>(
      context,
      sheetKey: const Key('quick-sheet'),
      title: 'Quick messages',
      actions: [
        for (final r in items) AppAction(r, r, key: Key('quick-$r')),
        const AppAction('Edit quick messages', _editQuick, symbol: AppSymbols.squareAndPencil, key: Key('quick-edit')),
      ],
    );
    if (pick != _editQuick) return pick;
    if (!context.mounted) return null;
    await showQuickRepliesSheet(context, store: store);
  }
}

Future<void> showQuickRepliesSheet(BuildContext context, {required ChatStore store}) {
  return showAppSheet<void>(
    context,
    detents: const [0.6, 0.92],
    builder: (ctx, scroll) => _QuickRepliesBody(store: store, controller: scroll),
  );
}

class _QuickRepliesBody extends StatefulWidget {
  final ChatStore store;
  final ScrollController controller;
  const _QuickRepliesBody({required this.store, required this.controller});
  @override
  State<_QuickRepliesBody> createState() => _QuickRepliesBodyState();
}

class _QuickRepliesBodyState extends State<_QuickRepliesBody> {
  late List<String> _items = List.of(loadQuickReplies(widget.store));
  final _add = TextEditingController();

  @override
  void dispose() {
    _add.dispose();
    super.dispose();
  }

  void _save() => saveQuickReplies(widget.store, _items);

  void _addReply(String v) {
    final t = v.trim();
    if (t.isEmpty) return;
    setState(() {
      // The same reply twice would only waste a chip.
      if (!_items.contains(t)) _items.add(t);
      _add.clear();
      _save();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return AppSheetScaffold(
      controller: widget.controller,
      title: 'Quick messages',
      secondaryAction: CupertinoButton(
        key: const Key('quick-reset'),
        onPressed: () => setState(() {
          _items = List.of(defaultQuickReplies);
          _save();
        }),
        child: const Text('Reset to the standard messages'),
      ),
      children: [
        if (_items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Gap.s),
            child: Text('No quick messages yet. Add one below.', key: const Key('quick-empty'), style: AppType.subhead.copyWith(color: c.textMuted)),
          ),
        for (var i = 0; i < _items.length; i++)
          Container(
            key: Key('quick-row-$i'),
            constraints: BoxConstraints(minHeight: Hit.of(context)),
            child: Row(children: [
              Expanded(child: Text(_items[i], style: AppType.body.copyWith(color: c.textPrimary))),
              CupertinoButton(
                key: Key('quick-delete-$i'),
                padding: EdgeInsets.zero,
                minimumSize: Size.square(Hit.of(context)),
                onPressed: () => setState(() {
                  _items.removeAt(i);
                  _save();
                }),
                child: Semantics(label: 'Remove ${_items[i]}', child: AppSymbolIcon(AppSymbols.xmarkCircleFill, color: c.textMuted)),
              ),
            ]),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Gap.s),
          child: CupertinoTextField(
            key: const Key('quick-add-field'),
            controller: _add,
            placeholder: 'Add a quick message',
            maxLength: 60,
            textInputAction: TextInputAction.done,
            padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.m),
            onChanged: (_) => setState(() {}),
            onSubmitted: _addReply,
            // A visible Add button: the keyboard's Done key alone was easy to miss.
            suffix: CupertinoButton(
              key: const Key('quick-add-button'),
              padding: const EdgeInsets.symmetric(horizontal: Gap.m),
              minimumSize: Size.square(Hit.of(context)),
              onPressed: _add.text.trim().isEmpty ? null : () => _addReply(_add.text),
              child: const Text('Add'),
            ),
          ),
        ),
      ],
    );
  }
}
