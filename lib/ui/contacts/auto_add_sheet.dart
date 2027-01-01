// "Who gets added": what the radio does by itself with somebody it hears. Everyone, only chosen kinds, or nobody (they wait
// on the Heard list). MeshCore's own settings: manual_add_contacts (CMD_SET_OTHER_PARAMS) and CMD_SET_AUTOADD_CONFIG (58).
import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator, CupertinoButton;
import 'package:flutter/material.dart';

import '../../chat/chat_copy.dart' show connectRadioFirst;
import '../../chat/contact_manager.dart';
import '../../radio/inbound.dart' show ContactPolicy;
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/app_widgets.dart';
import '../design/tokens.dart';
import 'contact_widgets.dart';
import 'profile_widgets.dart';

enum AddMode { everyone, chosen, ask }

AddMode addModeOf(ContactPolicy p) => !p.askBeforeAdding
    ? AddMode.everyone
    : (p.autoAddChat || p.autoAddRepeaters || p.autoAddRooms || p.autoAddSensors ? AddMode.chosen : AddMode.ask);

Future<void> showWhoGetsAdded(BuildContext context, ContactManager m) async {
  if (!m.connected) {
    showAppToast(context, connectRadioFirst);
    return;
  }
  await showAppSheet<void>(context, detents: const [0.92], builder: (_, scroll) => _AutoAddSheet(scroll: scroll, manager: m));
}

class _AutoAddSheet extends StatefulWidget {
  final ScrollController scroll;
  final ContactManager manager;
  const _AutoAddSheet({required this.scroll, required this.manager});
  @override
  State<_AutoAddSheet> createState() => _AutoAddSheetState();
}

class _AutoAddSheetState extends State<_AutoAddSheet> {
  ContactPolicy? _p;
  late AddMode _mode;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _error = null);
    ContactPolicy? p;
    try {
      p = await widget.manager.loadPolicy();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _p = p;
      if (p == null) {
        _error = 'The radio did not answer.';
      } else {
        _mode = addModeOf(p);
      }
    });
  }

  ContactPolicy _result(ContactPolicy p) => switch (_mode) {
        AddMode.everyone => p.copyWith(askBeforeAdding: false),
        AddMode.chosen => p.copyWith(askBeforeAdding: true),
        AddMode.ask => p.copyWith(askBeforeAdding: true, autoAddChat: false, autoAddRepeaters: false, autoAddRooms: false, autoAddSensors: false),
      };

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.manager.setPolicy(_result(_p!));
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'The radio did not take that. Check that it is on and close by.';
        });
      }
    }
  }

  void _pick(AddMode m) => setState(() {
        _mode = m;
        // "Chosen kinds" with none chosen is "Ask me": start with people.
        final p = _p!;
        if (m == AddMode.chosen && addModeOf(p.copyWith(askBeforeAdding: true)) == AddMode.ask) _p = p.copyWith(autoAddChat: true);
      });

  static String hopsWord(int n) => switch (n) { 0 => 'Any', 1 => 'Direct only', 2 => '1 hop', _ => '${n - 1} hops' };

  Widget _choice(AddMode m, String title, String sub) {
    final c = AppColors.of(context);
    final on = _mode == m;
    return Semantics(
      button: true,
      selected: on,
      label: '$title. $sub',
      excludeSemantics: true,
      onTap: () => _pick(m),
      child: GestureDetector(
        key: Key('add-mode-${m.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _pick(m),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.m),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: AppType.body.copyWith(color: c.textPrimary)),
                Text(sub, style: AppType.footnote.copyWith(color: c.textMuted)),
              ]),
            ),
            const SizedBox(width: Gap.m),
            AppSymbolIcon(on ? AppSymbols.checkmarkCircleFill : AppSymbols.circle, size: 24, color: on ? c.accent : c.textMuted),
          ]),
        ),
      ),
    );
  }

  Widget _sw(String key, String title, bool v, ValueChanged<bool> set, {String? sub}) => AppSwitchTile(switchKey: Key(key), title: title, subtitle: sub, value: v, onChanged: set);

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final p = _p;
    return AppSheetScaffold(
      controller: widget.scroll,
      title: 'Who gets added',
      padding: EdgeInsets.zero,
      primaryAction: p == null
          ? null
          : CupertinoButton.filled(
              key: const Key('who-save'), minimumSize: const Size(Hit.min, Hit.minAndroid), onPressed: _busy ? null : () => unawaited(_save()), child: Text(_busy ? 'Saving…' : 'Save')),
      children: [
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.m),
            child: Text(_error!, key: const Key('who-error'), textAlign: TextAlign.center, style: AppType.subhead.copyWith(color: c.danger)),
          ),
        if (p == null)
          Padding(
            padding: const EdgeInsets.all(Gap.xl),
            child: Center(child: _error == null ? const CupertinoActivityIndicator() : ContactTextButton('Ask the radio again', () => unawaited(_load()))),
          )
        else ...[
          ProfileGroup(rows: [
            _choice(AddMode.everyone, 'Everyone', 'Everybody your radio hears becomes a contact.'),
            if (p.autoAddSupported) _choice(AddMode.chosen, 'Chosen kinds', 'The rest waits under Heard.'),
            _choice(AddMode.ask, 'Ask me', 'Everybody waits under Heard until you add them.'),
          ]),
          if (_mode == AddMode.chosen)
            ProfileGroup(rows: [
              _sw('who-people', 'People', p.autoAddChat, (v) => setState(() => _p = p.copyWith(autoAddChat: v))),
              _sw('who-repeaters', 'Repeaters', p.autoAddRepeaters, (v) => setState(() => _p = p.copyWith(autoAddRepeaters: v))),
              _sw('who-rooms', 'Rooms', p.autoAddRooms, (v) => setState(() => _p = p.copyWith(autoAddRooms: v))),
              _sw('who-sensors', 'Sensors', p.autoAddSensors, (v) => setState(() => _p = p.copyWith(autoAddSensors: v))),
            ]),
          if (p.autoAddSupported && _mode != AddMode.ask)
            ProfileGroup(rows: [
              _sw('who-overwrite', 'Replace the oldest when full', p.overwriteOldest, (v) => setState(() => _p = p.copyWith(overwriteOldest: v)), sub: 'Never a favorite.'),
              AppMenuAnchor<int>(
                actions: [
                  for (final n in {0, 1, 2, 3, 4, 6, 9, p.maxHops}.toList()..sort()) AppAction(hopsWord(n), n, checked: n == p.maxHops, key: Key('who-hops-$n')),
                ],
                onSelected: (n) => setState(() => _p = p.copyWith(maxHops: n)),
                builder: (context, open) => ProfileRow(key: const Key('who-hops'), label: 'Farthest away', value: hopsWord(p.maxHops), chevron: true, onTap: open),
              ),
            ]),
        ],
      ],
    );
  }
}
