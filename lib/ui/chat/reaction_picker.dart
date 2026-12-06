// The React sheet: one row of the common emojis, and the full keyboard for any other.
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../chat/reactions.dart' show quickReactions;
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/tokens.dart';

/// Returns the chosen emoji, or null when dismissed.
Future<String?> pickReaction(BuildContext context) {
  return showAppSheet<String>(
    context,
    detents: const [0.35, 0.6],
    builder: (context, scroll) => _ReactionPicker(scroll: scroll),
  );
}

class _ReactionPicker extends StatefulWidget {
  final ScrollController scroll;
  const _ReactionPicker({required this.scroll});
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
      child: ListView(
        controller: widget.scroll,
        padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.l),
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
                    child: SizedBox(width: 48, height: 48, child: AppSymbolIcon(AppSymbols.faceSmiling, color: c.textMuted)),
                  ),
                ),
              ],
            ),
            if (_typing)
              Padding(
                padding: const EdgeInsets.only(top: Gap.m),
                child: CupertinoTextField(
                  key: const Key('react-field'),
                  controller: _field,
                  autofocus: true,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 28, color: c.textPrimary),
                  placeholder: 'Pick one emoji',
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
    );
  }
}
