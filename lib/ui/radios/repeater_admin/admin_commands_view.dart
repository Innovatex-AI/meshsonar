// The Commands tab: type a command, or pick one. What fits is offered while typing, with what it does (as meshcore-cli and MeshCore One
// complete a line), a tap fills the line and never sends it (as the command help of the MeshCore apps), and "All commands" is the whole list
// by subject. Sent as typed; only what can cut the repeater off, or cannot be undone, asks first.
import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator, CupertinoButton, CupertinoTextField;
import 'package:flutter/material.dart';

import '../../../radio/repeater_commands.dart';
import '../../design/app_surfaces.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import 'admin_common.dart';
import 'admin_controller.dart';

class AdminCommandsView extends StatefulWidget {
  final RepeaterAdminController controller;
  const AdminCommandsView({super.key, required this.controller});
  @override
  State<AdminCommandsView> createState() => _AdminCommandsViewState();
}

class _AdminCommandsViewState extends State<AdminCommandsView> {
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
      return _all();
    }
    final ask = await c.runCommand(line);
    if (!mounted) return;
    if (ask != null) {
      final ok = await confirmAction(context, title: 'Send "${line.startsWith('password ') ? 'password' : line}"?', body: ask, confirmLabel: 'Send', confirmKey: const Key('console-action-confirm'));
      if (!ok || !mounted) return;
      _in.clear();
      await c.runCommand(line, confirmed: true);
      return;
    }
    // Kept in the line when it could not go out, to correct it.
    final last = c.commandLog.lastOrNull;
    if (last?.kind != CommandLineKind.problem) _in.clear();
  }

  Future<void> _all() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final line = await showAppSheet<String>(context, detents: const [0.92], builder: (_, scroll) => _AllCommands(room: c.isRoom, scroll: scroll));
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
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: SafeArea(
                top: false,
                child: LayoutBuilder(builder: (context, box) => Column(key: const Key('admin-console'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: _log(colors)),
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
                    _first()
                  else if (offers.isNotEmpty)
                    _offers(colors, offers, math.min(220, box.maxHeight * 0.45)),
                  if (hint != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Layout.screenMargin, 0),
                      child: Text('Then: $hint', key: const Key('console-hint'), style: AppType.footnote.copyWith(color: colors.textMuted)),
                    ),
                  _line(colors),
                ])),
              ),
            ),
          );
        },
      );

  Widget _log(AppColors colors) {
    final lines = c.commandLog, old = c.earlier;
    if (lines.isEmpty && old.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Gap.xl),
          child: Text('Type a command or pick one below.', textAlign: TextAlign.center, style: AppType.body.copyWith(color: colors.textMuted)),
        ),
      );
    }
    final all = [...old, ...lines];
    return ListView.builder(
      key: const Key('console-history'),
      controller: _scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.s),
      itemCount: all.length,
      itemBuilder: (_, i) {
        final l = all[i];
        final style = TextStyle(fontFamily: 'monospace', fontSize: 14, height: 1.35, color: l.kind == CommandLineKind.problem ? colors.danger : (i < old.length ? colors.textMuted : colors.textPrimary));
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
        padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin),
        child: Row(children: [
          Padding(
            padding: const EdgeInsets.only(right: Gap.s),
            child: ActionChip(key: const Key('console-all'), label: const Text('All commands', style: TextStyle(fontWeight: FontWeight.w700)), onPressed: _all),
          ),
          for (final q in firstCommands)
            if (commandFor(q)?.isFor(room: c.isRoom) ?? false) Padding(padding: const EdgeInsets.only(right: Gap.s), child: ActionChip(key: Key('console-q-$q'), label: Text(q), onPressed: () => _fill(q))),
        ]),
      );

  Widget _offers(AppColors colors, List<CommandOffer> offers, double maxHeight) => Container(
        key: const Key('console-offers'),
        constraints: BoxConstraints(maxHeight: maxHeight),
        margin: const EdgeInsets.symmetric(horizontal: Layout.screenMargin),
        decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(10)),
        clipBehavior: Clip.antiAlias,
        child: ListView.builder(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          itemCount: offers.length,
          itemBuilder: (_, i) => _CommandRow(line: offers[i].text, what: offers[i].what, onTap: () => _fill(offers[i].text)),
        ),
      );

  Widget _line(AppColors colors) => Padding(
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
              onSubmitted: (_) => _send(),
              placeholder: 'Command',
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

class _CommandRow extends StatelessWidget {
  final String line, what;
  final VoidCallback onTap;
  const _CommandRow({required this.line, required this.what, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Semantics(
      key: Key('command-${line.trim()}'),
      button: true,
      label: '${line.trim()}, $what',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: Hit.min),
          padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.xs),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(line.trim(), style: TextStyle(fontFamily: 'monospace', fontSize: 15, fontWeight: FontWeight.w600, color: colors.textPrimary)),
            Text(what, style: AppType.footnote.copyWith(color: colors.textMuted)),
          ]),
        ),
      ),
    );
  }
}

/// Every command by subject, with a search. Returns the line to fill in.
class _AllCommands extends StatefulWidget {
  final bool room;
  final ScrollController scroll;
  const _AllCommands({required this.room, required this.scroll});
  @override
  State<_AllCommands> createState() => _AllCommandsState();
}

class _AllCommandsState extends State<_AllCommands> {
  String _find = '';

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final words = _find.toLowerCase().trim();
    final here = [
      for (final c in repeaterCommands)
        if (c.isFor(room: widget.room) && '${c.plainLine ?? ''} ${c.valueLine ?? ''} ${c.what}'.toLowerCase().contains(words)) c,
    ];
    return Material(
      color: colors.bg,
      child: SafeArea(
        key: const Key('all-commands'),
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Gap.xs, 0),
            child: Row(children: [
              Expanded(child: Semantics(header: true, child: Text('All commands', style: AppType.headline))),
              CupertinoButton(key: const Key('all-commands-close'), minimumSize: const Size(Hit.min, Hit.min), onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.xs),
            child: CupertinoTextField(
              key: const Key('all-commands-find'),
              autocorrect: false,
              onChanged: (v) => setState(() => _find = v),
              placeholder: 'Search',
              padding: const EdgeInsets.all(Gap.m),
              prefix: Padding(padding: const EdgeInsets.only(left: Gap.m), child: AppSymbolIcon(AppSymbols.magnifyingglass, size: 18, color: colors.textMuted)),
            ),
          ),
          Expanded(
            child: ListView(controller: widget.scroll, padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.xl), children: [
              if (here.isEmpty) Padding(padding: const EdgeInsets.all(Gap.xl), child: Text('No command matches.', textAlign: TextAlign.center, style: AppType.body.copyWith(color: colors.textMuted))),
              for (final g in CommandGroup.values)
                if (here.any((c) => c.group == g)) ...[
                  Padding(padding: const EdgeInsets.only(top: Gap.l, bottom: Gap.xs), child: Semantics(header: true, child: Text(g.label, style: AppType.footnote.copyWith(color: colors.textMuted)))),
                  Container(
                    decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(10)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (final c in here)
                        if (c.group == g) ...[
                          if (c.plainLine case final l?) _CommandRow(line: l, what: c.what, onTap: () => Navigator.of(context).pop(l)),
                          if (c.valueLine case final l?) _CommandRow(line: l, what: '${c.what}: ${c.value}', onTap: () => Navigator.of(context).pop(l)),
                        ],
                    ]),
                  ),
                ],
            ]),
          ),
        ]),
      ),
    );
  }
}
