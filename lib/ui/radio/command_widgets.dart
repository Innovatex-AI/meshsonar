// The parts of a command line that a repeater's Commands tab and the radio's Console share: what is offered while typing, and the sheet
// with every command by subject.
import 'package:flutter/cupertino.dart' show CupertinoButton, CupertinoTextField;
import 'package:flutter/material.dart';

import '../../radio/repeater_commands.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/tokens.dart';

/// What fits the typed line, over it. A tap fills the line and never sends it.
class CommandOffers extends StatelessWidget {
  final List<CommandOffer> offers;
  final double maxHeight;
  final void Function(String line) onPick;
  const CommandOffers({super.key, required this.offers, required this.maxHeight, required this.onPick});

  @override
  Widget build(BuildContext context) => Container(
        key: const Key('console-offers'),
        constraints: BoxConstraints(maxHeight: maxHeight),
        margin: const EdgeInsets.symmetric(horizontal: Layout.screenMargin),
        decoration: BoxDecoration(color: AppColors.of(context).surface, borderRadius: BorderRadius.circular(10)),
        clipBehavior: Clip.antiAlias,
        child: ListView.builder(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          itemCount: offers.length,
          itemBuilder: (_, i) => CommandRow(line: offers[i].text, what: offers[i].what, onTap: () => onPick(offers[i].text)),
        ),
      );
}

class CommandRow extends StatelessWidget {
  final String line, what;
  final VoidCallback onTap;
  const CommandRow({super.key, required this.line, required this.what, required this.onTap});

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
class AllCommandsSheet extends StatefulWidget {
  final List<RepeaterCommand> commands;
  final ScrollController scroll;
  const AllCommandsSheet({super.key, required this.commands, required this.scroll});
  @override
  State<AllCommandsSheet> createState() => _AllCommandsSheetState();
}

class _AllCommandsSheetState extends State<AllCommandsSheet> {
  String _find = '';

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final words = _find.toLowerCase().trim();
    final here = [
      for (final c in widget.commands)
        if ('${c.plainLine ?? ''} ${c.valueLine ?? ''} ${c.what}'.toLowerCase().contains(words)) c,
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
                          if (c.plainLine case final l?) CommandRow(line: l, what: c.what, onTap: () => Navigator.of(context).pop(l)),
                          if (c.valueLine case final l?) CommandRow(line: l, what: '${c.what}: ${c.value}', onTap: () => Navigator.of(context).pop(l)),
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
