// Console: the radio's own command line (RUN_CLI_COMMAND 66, firmware 1.18+). Type a line, see the reply; tap a past line to
// put it back in the box. What fits is offered while typing and "All commands" is the whole list (as on a repeater's Commands tab); a
// tap fills the line and never sends it. Lines that reboot, erase or reveal the key never leave the phone (blockedCliReason).
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../radio/companion_commands.dart';
import '../../radio/repeater_commands.dart';
import '../../radio/tools/device_settings.dart';
import '../design/app_surfaces.dart' show PageColumn, showAppSheet, showAppToast;
import '../design/tokens.dart';
import '../theme.dart' show numberStyle;
import 'command_widgets.dart';

class DeviceConsoleScreen extends StatefulWidget {
  final DeviceSettingsTool tool;
  const DeviceConsoleScreen({super.key, required this.tool});
  @override
  State<DeviceConsoleScreen> createState() => _DeviceConsoleScreenState();
}

class _Entry {
  final String line;
  String? reply;
  bool error = false;
  _Entry(this.line);
}

class _DeviceConsoleScreenState extends State<DeviceConsoleScreen> {
  final _c = TextEditingController();
  final _focus = FocusNode();
  final _entries = <_Entry>[];
  bool _busy = false;

  @override
  void dispose() {
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _fill(String line) {
    _c.value = TextEditingValue(text: line, selection: TextSelection.collapsed(offset: line.length));
    _focus.requestFocus();
    setState(() {});
  }

  Future<void> _all() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final line = await showAppSheet<String>(context, detents: const [0.92], builder: (_, scroll) => AllCommandsSheet(commands: companionCommands, scroll: scroll));
    if (line != null && mounted) _fill(line);
  }

  Future<void> _run() async {
    final line = tidyCommand(_c.text, list: companionCommands);
    if (line.isEmpty || _busy) return;
    if (line == '?' || line.toLowerCase() == 'help') {
      _c.clear();
      return _all();
    }
    final e = _Entry(line);
    setState(() {
      _entries.add(e);
      _busy = true;
      _c.clear();
    });
    final r = await widget.tool.runCli(line);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r.failure != null) {
        e.reply = r.failure!.message;
        e.error = true;
      } else {
        e.reply = r.reply!.isEmpty ? '(no output)' : r.reply;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final mono = numberStyle(context, size: 14);
    final offers = commandOffers(_c.text, room: false, list: companionCommands);
    final hint = valueHint(_c.text, list: companionCommands);
    return Scaffold(
      key: const Key('device-console'),
      appBar: AppBar(title: const Text('Console')),
      body: PageColumn(child: SafeArea(
        child: LayoutBuilder(builder: (context, box) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: _entries.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(Layout.screenMargin),
                    child: Text('Type a command or pick one below. Commands that restart or erase it, or show its key, are never sent.',
                        key: const Key('console-empty'), style: t.textTheme.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
                  )
                : ListView.builder(
                    key: const Key('console-list'),
                    reverse: true,
                    padding: const EdgeInsets.all(Layout.screenMargin),
                    itemCount: _entries.length,
                    itemBuilder: (context, i) {
                      final e = _entries[_entries.length - 1 - i];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: Gap.m),
                        child: InkWell(
                          onTap: () => _fill(e.line),
                          // Press and hold copies the reply (build 76): it could not be selected or shared before.
                          onLongPress: e.reply == null
                              ? null
                              : () async {
                                  await Clipboard.setData(ClipboardData(text: e.reply!));
                                  if (context.mounted) showAppToast(context, 'Reply copied.');
                                },
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('> ${e.line}', style: mono.copyWith(color: c.primary)),
                            if (e.reply == null) Text('...', style: mono) else Text(e.reply!, style: mono.copyWith(color: e.error ? c.error : c.onSurface)),
                          ]),
                        ),
                      );
                    },
                  ),
          ),
          if (_c.text.trim().isEmpty)
            SizedBox(
              height: Hit.min + Gap.s,
              child: ListView(
                key: const Key('console-quick'),
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: Gap.s),
                    child: Center(child: ActionChip(key: const Key('console-all'), label: const Text('All commands', style: TextStyle(fontWeight: FontWeight.w700)), onPressed: _all)),
                  ),
                  for (final q in firstCompanionCommands)
                    Padding(
                      padding: const EdgeInsets.only(right: Gap.s),
                      child: Center(child: ActionChip(key: Key('console-q-$q'), label: Text(q, style: mono), onPressed: () => _fill(q))),
                    ),
                ],
              ),
            )
          else if (offers.isNotEmpty)
            CommandOffers(offers: offers, maxHeight: math.min(220, box.maxHeight * 0.45), onPick: _fill),
          if (hint != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Layout.screenMargin, Gap.xs),
              child: Text('Then: $hint', key: const Key('console-hint'), style: t.textTheme.bodySmall?.copyWith(color: c.onSurfaceVariant)),
            ),
          Container(
            decoration: BoxDecoration(border: Border(top: BorderSide(color: c.outlineVariant))),
            padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Gap.s, Gap.s),
            child: Row(children: [
              Expanded(
                child: TextField(
                  key: const Key('console-input'),
                  controller: _c,
                  focusNode: _focus,
                  textCapitalization: TextCapitalization.none,
                  smartQuotesType: SmartQuotesType.disabled,
                  smartDashesType: SmartDashesType.disabled,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.send,
                  decoration: const InputDecoration(hintText: 'Command', border: InputBorder.none),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _run(),
                ),
              ),
              // Off while the box is empty or a command is running, so a tap never looks like it did nothing.
              IconButton.filled(
                key: const Key('console-send'),
                constraints: const BoxConstraints(minWidth: Hit.min, minHeight: Hit.min),
                onPressed: _busy || _c.text.trim().isEmpty ? null : () => _run(),
                icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.arrow_upward),
                tooltip: 'Send',
              ),
            ]),
          ),
        ])),
      )),
    );
  }
}
