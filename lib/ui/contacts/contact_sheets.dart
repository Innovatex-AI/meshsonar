// The small sheets that change one thing about a person: nickname, note, telemetry permissions; and Block with its Undo.
// Nickname and note belong to a key, so they work for somebody who is only on the heard list too.
import 'dart:async';
import 'dart:convert' show utf8;

import 'package:flutter/cupertino.dart' show CupertinoButton, CupertinoTextField;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chat/contact_manager.dart';
import '../../chat/models.dart';
import '../../chat/people.dart';
import '../design/app_surfaces.dart';
import '../design/app_type.dart';
import '../design/app_widgets.dart';
import '../design/tokens.dart';
import 'contact_widgets.dart';
import 'contacts_controller.dart';
import 'profile_widgets.dart';

/// Where a nickname, note or block is kept, in one line.
String keptWhere(PeopleHome home) => switch (home) {
      PeopleHome.radio => 'Kept on your radio.',
      _ => 'Kept on this phone.',
    };

/// Stops typing at [max] UTF-8 bytes (an emoji is four).
class Utf8LimitFormatter extends TextInputFormatter {
  final int max;
  const Utf8LimitFormatter(this.max);
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (utf8.encode(newValue.text).length <= max) return newValue;
    // Added at the end (typed or pasted): as much of it as fits. In the middle: nothing, so the end is never lost.
    if (!newValue.text.startsWith(oldValue.text) && utf8.encode(oldValue.text).length <= max) return oldValue;
    final cut = clampUtf8(newValue.text, max);
    return TextEditingValue(text: cut, selection: TextSelection.collapsed(offset: cut.length));
  }
}

Future<void> showNicknameSheet(BuildContext context, ContactManager m, {required String publicKey, required String name}) => showAppSheet<void>(
      context,
      detents: const [0.6, 0.95],
      builder: (_, scroll) => _TextSheet(
        scroll: scroll,
        title: 'Nickname',
        start: m.people.nickOf(publicKey) ?? '',
        placeholder: name,
        fieldKey: const Key('nickname-field'),
        formatter: const Utf8LimitFormatter(maxNickBytes),
        hint: 'Only you see it. ${keptWhere(m.people.home)}',
        clearLabel: 'Use their own name',
        onSave: (v) => m.rename(publicKey, v.trim() == name ? null : v.trim()),
      ),
    );

Future<void> showNoteSheet(BuildContext context, ContactManager m, {required String publicKey, required String name}) => showAppSheet<void>(
      context,
      detents: const [0.7, 0.95],
      builder: (_, scroll) => _TextSheet(
        scroll: scroll,
        title: 'Note',
        start: m.people.get(publicKey)?.note ?? '',
        placeholder: 'Anything about $name',
        fieldKey: const Key('note-field'),
        lines: 4,
        hint: m.people.home == PeopleHome.radio ? 'Your radio keeps the first $maxRadioNoteBytes characters, this phone all of it.' : 'Kept on this phone.',
        clearLabel: 'Delete note',
        onSave: (v) => m.setNotes(publicKey, v.trim()),
      ),
    );

class _TextSheet extends StatefulWidget {
  final ScrollController scroll;
  final String title, start, placeholder, hint, clearLabel;
  final Key fieldKey;
  final int lines;
  final TextInputFormatter? formatter;
  final void Function(String text) onSave;
  const _TextSheet({
    required this.scroll,
    required this.title,
    required this.start,
    required this.placeholder,
    required this.hint,
    required this.clearLabel,
    required this.fieldKey,
    required this.onSave,
    this.lines = 1,
    this.formatter,
  });
  @override
  State<_TextSheet> createState() => _TextSheetState();
}

class _TextSheetState extends State<_TextSheet> {
  late final _text = TextEditingController(text: widget.start);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save(String v) {
    if (v.trim() != widget.start) widget.onSave(v);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final one = widget.lines == 1;
    return AppSheetScaffold(
      controller: widget.scroll,
      title: widget.title,
      primaryAction: CupertinoButton.filled(key: const Key('text-sheet-save'), minimumSize: const Size(Hit.min, Hit.minAndroid), onPressed: () => _save(_text.text), child: const Text('Save')),
      secondaryAction: widget.start.isEmpty
          ? null
          : ContactTextButton(widget.clearLabel, key: const Key('text-sheet-clear'), () => _save('')),
      children: [
        CupertinoTextField(
          key: widget.fieldKey,
          controller: _text,
          autofocus: true,
          placeholder: widget.placeholder,
          minLines: widget.lines,
          maxLines: one ? 1 : 8,
          inputFormatters: [?widget.formatter],
          textInputAction: one ? TextInputAction.done : TextInputAction.newline,
          onSubmitted: one ? _save : null,
          textCapitalization: TextCapitalization.sentences,
          style: AppType.body.copyWith(color: c.textPrimary),
          placeholderStyle: AppType.body.copyWith(color: c.textMuted),
          padding: const EdgeInsets.all(Gap.m),
          decoration: BoxDecoration(color: c.surfaceHigh, borderRadius: BorderRadius.circular(12)),
        ),
        const SizedBox(height: Gap.s),
        Text(widget.hint, key: const Key('text-sheet-hint'), style: AppType.footnote.copyWith(color: c.textMuted)),
      ],
    );
  }
}

/// Blocks or unblocks [c]; a block is answered with Undo.
void toggleBlocked(BuildContext context, ContactsController controller, Contact c) {
  final m = controller.manager;
  final on = !c.blocked;
  m.setBlocked(c.publicKey, on);
  if (!on) {
    // The name may have been blocked too, from a channel.
    controller.chat.blockedSenders.setBlocked(c.name, false);
    showAppToast(context, '${c.displayName} is unblocked.');
    return;
  }
  controller.chat.markRead(c.type == ContactType.room ? ConvKey.room(c.prefix) : ConvKey.dm(c.prefix));
  showAppToast(context, '${c.displayName} is blocked.', actionLabel: 'Undo', onAction: () => m.setBlocked(c.publicKey, false));
}

/// What [c] may ask this radio for: the three telemetry permission bits the radio keeps with every contact.
Future<void> showTelemetrySheet(BuildContext context, ContactManager m, Contact c) => showAppSheet<void>(
      context,
      detents: const [0.6, 0.95],
      builder: (_, scroll) => _TelemetrySheet(scroll: scroll, manager: m, contact: c),
    );

/// "None", "Battery", "Battery, location".
String telemetryWords(Contact c) {
  final on = [
    if (c.radioFlags & 2 != 0) 'battery',
    if (c.radioFlags & 4 != 0) 'location',
    if (c.radioFlags & 8 != 0) 'sensors',
  ];
  if (on.isEmpty) return 'None';
  final s = on.join(', ');
  return s[0].toUpperCase() + s.substring(1);
}

class _TelemetrySheet extends StatefulWidget {
  final ScrollController scroll;
  final ContactManager manager;
  final Contact contact;
  const _TelemetrySheet({required this.scroll, required this.manager, required this.contact});
  @override
  State<_TelemetrySheet> createState() => _TelemetrySheetState();
}

class _TelemetrySheetState extends State<_TelemetrySheet> {
  late bool _base = widget.contact.radioFlags & 2 != 0;
  late bool _location = widget.contact.radioFlags & 4 != 0;
  late bool _sensors = widget.contact.radioFlags & 8 != 0;
  bool _busy = false;
  String? _error;

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final e = await widget.manager.setTelemetry(widget.contact.publicKey, base: _base, location: _location, environment: _sensors);
    if (!mounted) return;
    if (e == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _busy = false;
        _error = e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return AppSheetScaffold(
      controller: widget.scroll,
      title: 'Telemetry',
      padding: EdgeInsets.zero,
      primaryAction: CupertinoButton.filled(
          key: const Key('telemetry-save'), minimumSize: const Size(Hit.min, Hit.minAndroid), onPressed: _busy ? null : () => unawaited(_save()), child: Text(_busy ? 'Saving…' : 'Save')),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.m),
          child: Text('What ${widget.contact.displayName} may read from your radio.', textAlign: TextAlign.center, style: AppType.subhead.copyWith(color: c.textMuted)),
        ),
        ProfileGroup(
          rows: [
            AppSwitchTile(switchKey: const Key('telemetry-base'), title: 'Battery', value: _base, onChanged: (v) => setState(() => _base = v)),
            AppSwitchTile(switchKey: const Key('telemetry-location'), title: 'Location', value: _location, onChanged: (v) => setState(() => _location = v)),
            AppSwitchTile(switchKey: const Key('telemetry-sensors'), title: 'Sensors', value: _sensors, onChanged: (v) => setState(() => _sensors = v)),
          ],
          footer: 'Counts when telemetry on your radio is set to chosen contacts.',
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin),
            child: Text(_error!, key: const Key('telemetry-error'), style: AppType.subhead.copyWith(color: c.danger)),
          ),
      ],
    );
  }
}
