// Command line, black as a terminal: type a command, or pick one. What fits is offered while typing, with what it does (as meshcore-cli and MeshCore One
// complete a line), a tap fills the line and never sends it (as the command help of the MeshCore apps), and Command help is the whole list
// by subject. Sent as typed; only what can cut the repeater off, or cannot be undone, asks first.
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator, CupertinoButton, CupertinoTextField;
import 'package:flutter/material.dart';

import '../../../radio/repeater_commands.dart';
import '../../design/app_surfaces.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import '../../radio/command_widgets.dart';
import 'admin_common.dart';
import 'admin_controller.dart';

class AdminCommandsView extends StatefulWidget {
  final RepeaterAdminController controller;
  const AdminCommandsView({super.key, required this.controller});
  @override
  State<AdminCommandsView> createState() => AdminCommandsViewState();
}

class AdminCommandsViewState extends State<AdminCommandsView> {
  final _in = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  int _shown = -1;

  RepeaterAdminController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _in.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _in.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _fill(String line) {
    _in.value = TextEditingValue(text: line, selection: TextSelection.collapsed(offset: line.length));
    _focus.requestFocus();
  }

  Future<void> _send() async {
    final line = tidyCommand(_in.text);
    if (line.isEmpty || c.commandRunning) return;
    if (line == '?' || line.toLowerCase() == 'help') {
      _in.clear();
      return help();
    }
    // The line is free for the next command as soon as this one goes out.
    _in.clear();
    final ask = await c.runCommand(line);
    if (!mounted) return;
    if (ask != null) {
      final ok = await confirmAction(context, title: 'Send "${line.startsWith('password ') ? 'password' : line}"?', body: ask, confirmLabel: 'Send', confirmKey: const Key('console-action-confirm'));
      if (!mounted) return;
      if (!ok) return _putBack(line);
      await c.runCommand(line, confirmed: true);
    }
    if (mounted && c.commandUnsent) _putBack(line);
  }

  /// A command that did not go out comes back, unless something else is typed by now.
  void _putBack(String line) {
    if (_in.text.isEmpty) _in.value = TextEditingValue(text: line, selection: TextSelection.collapsed(offset: line.length));
  }

  Future<void> clear() async {
    final ok = await confirmAction(context, title: 'Delete the command history?', body: 'The commands and answers on this page are removed from your phone.', confirmLabel: 'Delete', danger: true, confirmKey: const Key('clear-confirm'));
    if (ok) c.clearCommandLog();
  }

  /// Every command, with a search. A tap fills the line.
  Future<void> help() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final line = await showAppSheet<String>(context, detents: const [0.92], builder: (_, scroll) => AllCommandsSheet(commands: [for (final x in repeaterCommands) if (x.isFor(room: c.isRoom)) x], scroll: scroll));
    if (line != null && mounted) _fill(line);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final colors = AppColors.of(context);
          final typed = _in.text;
          final offers = commandOffers(typed, room: c.isRoom);
          final hint = valueHint(typed);
          final n = c.commandLog.length;
          if (n != _shown) {
            _shown = n;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
            });
          }
          return PageColumn(
            child: SafeArea(
                top: false,
                child: LayoutBuilder(builder: (context, box) => Column(key: const Key('admin-console'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  // A tap or a pull beside the text puts the keyboard away: it hides the tabs, and an iPhone's has no key for that.
                  Expanded(
                    child: GestureDetector(
                      key: const Key('console-away'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                      onVerticalDragStart: (_) => FocusManager.instance.primaryFocus?.unfocus(), // before the first command there is no list to pull
                      child: NotificationListener<ScrollStartNotification>(
                        // Android sends no scroll update when there is nothing to scroll, so the start of the pull counts.
                        onNotification: (n) {
                          if (n.dragDetails != null) FocusManager.instance.primaryFocus?.unfocus();
                          return false;
                        },
                        child: ColoredBox(color: Colors.black, child: _log()),
                      ),
                    ),
                  ),
                  if (c.commandRunning)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin),
                      child: Row(children: [
                        const CupertinoActivityIndicator(radius: 7),
                        const SizedBox(width: Gap.s),
                        Expanded(child: Text(c.waitingLine ?? 'Waiting for an answer…', key: const Key('console-waiting'), style: AppType.footnote.copyWith(color: colors.textMuted))),
                        CupertinoButton(
                            key: const Key('console-cancel'), minimumSize: const Size(Hit.min, Hit.min), padding: const EdgeInsets.symmetric(horizontal: Gap.s), onPressed: c.session.cancelRequest, child: const Text('Cancel')),
                      ]),
                    )
                  else if (typed.trim().isEmpty)
                    _first(),
                  if (typed.trim().isNotEmpty && offers.isNotEmpty)
                    Padding(padding: const EdgeInsets.only(top: Gap.s), child: CommandOffers(offers: offers, maxHeight: math.min(220, box.maxHeight * 0.45), onPick: _fill)),
                  if (hint != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Layout.screenMargin, 0),
                      child: Text('Then: $hint', key: const Key('console-hint'), style: AppType.footnote.copyWith(color: colors.textMuted)),
                    ),
                  _line(colors),
                ])),
              ),
          );
        },
      );

  Widget _log() {
    final lines = c.commandLog, old = c.earlierLines;
    if (lines.isEmpty && old.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Gap.xl),
          child: Text('Type a command or pick one below.', textAlign: TextAlign.center, style: AppType.body.copyWith(color: Colors.white70)),
        ),
      );
    }
    final all = [...old, ...lines];
    return ListView.builder(
      key: const Key('console-history'),
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(), // a short log can be pulled too
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.s),
      itemCount: all.length,
      itemBuilder: (_, i) {
        final l = all[i];
        final style = TextStyle(fontFamily: 'monospace', fontSize: 14, height: 1.35, color: l.kind == CommandLineKind.problem ? const Color(0xFFFF8A80) : (i < old.length ? Colors.white70 : Colors.white));
        if (l.kind != CommandLineKind.sent) return Padding(padding: const EdgeInsets.only(bottom: Gap.s), child: SelectableText(l.text, style: style));
        // A tap brings a sent command back to the line.
        return Semantics(
          button: true,
          hint: 'Puts it in the line again',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _fill(l.text),
            child: Container(
              constraints: const BoxConstraints(minHeight: 32),
              alignment: Alignment.centerLeft,
              child: Text('> ${l.text}', style: style.copyWith(fontWeight: FontWeight.w700)),
            ),
          ),
        );
      },
    );
  }

  Widget _first() => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, 0),
        child: Row(children: [
          Padding(
            padding: const EdgeInsets.only(right: Gap.s),
            child: ActionChip(key: const Key('console-all'), label: const Text('All commands', style: TextStyle(fontWeight: FontWeight.w700)), onPressed: help),
          ),
          for (final q in firstCommands)
            if (commandFor(q)?.isFor(room: c.isRoom) ?? false) Padding(padding: const EdgeInsets.only(right: Gap.s), child: ActionChip(key: Key('console-q-$q'), label: Text(q), onPressed: () => _fill(q))),
        ]),
      );

  // The key keeps the line, and its keyboard, in place while rows above it come and go.
  Widget _line(AppColors colors) => Padding(
        key: const ValueKey('console-line'),
        padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.s),
        child: Row(children: [
          Expanded(
            child: CupertinoTextField(
              key: const Key('console-input'),
              controller: _in,
              focusNode: _focus,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.none,
              smartQuotesType: SmartQuotesType.disabled,
              smartDashesType: SmartDashesType.disabled,
              textInputAction: TextInputAction.send,
              // The keyboard stays open for the next command.
              onEditingComplete: () {},
              onSubmitted: (_) => _send(),
              placeholder: 'Send a command…',
              placeholderStyle: AppType.body.copyWith(color: colors.textMuted),
              padding: const EdgeInsets.all(Gap.m),
            ),
          ),
          const SizedBox(width: Gap.s),
          IconButton.filled(
            key: const Key('console-send'),
            tooltip: 'Send',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: c.commandRunning || _in.text.trim().isEmpty ? null : _send,
            icon: const AppSymbolIcon(AppSymbols.arrowUp),
          ),
        ]),
      );
}
