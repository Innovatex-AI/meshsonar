// The React sheet: one row of the common emojis, and the full keyboard for any other.
import 'package:flutter/material.dart';

import '../../chat/reactions.dart' show quickReactions;
import '../design/tokens.dart';

/// Returns the chosen emoji, or null when dismissed.
Future<String?> pickReaction(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) => const _ReactionPicker(),
  );
}

class _ReactionPicker extends StatefulWidget {
  const _ReactionPicker();
  @override
  State<_ReactionPicker> createState() => _ReactionPickerState();
}

class _ReactionPickerState extends State<_ReactionPicker> {
  bool _typing = false;
  final _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.l + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.center,
              spacing: Gap.s,
              runSpacing: Gap.s,
              children: [
                for (final e in quickReactions)
                  Semantics(
                    button: true,
                    label: 'React $e',
                    excludeSemantics: true,
                    child: InkResponse(
                      key: Key('react-$e'),
                      radius: 28,
                      onTap: () => Navigator.of(context).pop(e),
                      child: SizedBox(width: 48, height: 48, child: Center(child: Text(e, style: const TextStyle(fontSize: 30)))),
                    ),
                  ),
                Semantics(
                  button: true,
                  label: 'Another emoji',
                  excludeSemantics: true,
                  child: InkResponse(
                    key: const Key('react-more'),
                    radius: 28,
                    onTap: () => setState(() => _typing = true),
                    child: SizedBox(width: 48, height: 48, child: Icon(Icons.add_reaction_outlined, color: c.textMuted)),
                  ),
                ),
              ],
            ),
            if (_typing)
              Padding(
                padding: const EdgeInsets.only(top: Gap.m),
                child: TextField(
                  key: const Key('react-field'),
                  controller: _field,
                  autofocus: true,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 28),
                  decoration: const InputDecoration(hintText: 'Pick one emoji'),
                  onChanged: (v) {
                    final chars = v.characters;
                    if (chars.isEmpty) return;
                    final e = chars.last;
                    if (e.runes.first >= 0x2000 || e.runes.any((r) => r == 0xFE0F)) Navigator.of(context).pop(e);
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
