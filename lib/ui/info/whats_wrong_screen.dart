// Help > What's wrong?: the four questions people really ask, each with at most three short steps. A step that has a tool
// opens it. No new tools here, only the way to the ones the app has.
import '../design/app_surfaces.dart' show PageColumn;
import 'package:flutter/material.dart';

import '../app.dart';
import '../connect_screen.dart';
import '../design/adaptive_tiles.dart';
import '../my_repeaters/my_repeaters_screen.dart';

/// One step: what to do and, when there is a tool for it, how to open it.
class HelpStep {
  final String title, text;
  final void Function(BuildContext context)? open;
  const HelpStep(this.title, this.text, [this.open]);
}

class WhatsWrongScreen extends StatelessWidget {
  /// Opens a place in the app (the same callback as Help's rows).
  final void Function(MoreItem) onOpen;
  const WhatsWrongScreen({super.key, required this.onOpen});

  static void _push(BuildContext context, Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

  /// The questions, in the order people ask them: (id, icon, question, steps).
  List<(String, IconData, String, List<HelpStep>)> get questions => [
        ('message', Icons.chat_bubble_outline, 'My message didn\'t get through', [
          HelpStep('See who heard it', 'Hold the message in the chat and tap Details.', (c) => ShellScope.maybeRead(c)?.select(AppTab.chat)),
          HelpStep('Find who hears you', 'If no repeater answers, move or go higher, then send again.', (_) => onOpen(MoreItem.discover)),
          HelpStep('Trace the path', 'See which hop on the way is weak.', (_) => onOpen(MoreItem.trace)),
        ]),
        ('heard', Icons.hearing, 'Does anyone hear me?', [
          HelpStep('Discover nearby nodes', 'Lists the repeaters that hear you directly.', (_) => onOpen(MoreItem.discover)),
          HelpStep('Check the frequency', 'Your radio must use the same preset as the repeaters around you.', (_) => onOpen(MoreItem.radioSettings)),
          HelpStep('Send an advert', 'Others then see your radio in their list.', (_) => onOpen(MoreItem.adverts)),
        ]),
        ('connect', Icons.bluetooth_disabled, 'My radio won\'t connect', [
          const HelpStep('Close other apps that use it', 'A radio talks to one phone and one app at a time.'),
          HelpStep('Connect again', 'Radio on and close by, Bluetooth on. The first time, enter its PIN.', (c) => _push(c, const ConnectScreen())),
          const HelpStep('Still no?', 'Forget the radio in your phone\'s Bluetooth settings, restart the radio, then connect again.'),
        ]),
        ('repeater', Icons.cell_tower, 'My repeater went quiet', [
          HelpStep('See when it was last heard', 'My repeaters shows it, and can alert you next time.', MyRepeatersScreen.open),
          HelpStep('Go near it and look for it', 'Discover shows it if it is still on air.', (_) => onOpen(MoreItem.discover)),
          const HelpStep('Not there?', 'Check its power, then its antenna and cable.'),
        ]),
      ];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('What\'s wrong?')),
      body: PageColumn(child: SafeArea(
        top: false,
        child: ListView(
          key: const Key('whats-wrong-list'),
          children: [
            for (final (id, icon, question, steps) in questions)
              ExpansionTile(
                key: Key('whats-wrong-$id'),
                leading: Icon(icon),
                title: Text(question),
                shape: const Border(),
                collapsedShape: const Border(),
                children: [
                  for (final (i, step) in steps.indexed)
                    AppListTile(
                      key: Key('whats-wrong-$id-${i + 1}'),
                      minVerticalPadding: Gap.s,
                      leading: SizedBox(
                        width: 24,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('${i + 1}', style: t.textTheme.titleMedium?.copyWith(color: t.colorScheme.primary)),
                        ),
                      ),
                      title: Text(step.title),
                      subtitle: Text(step.text),
                      trailing: step.open == null ? null : const Icon(Icons.chevron_right),
                      onTap: step.open == null ? null : () => step.open!(context),
                    ),
                ],
              ),
            const SizedBox(height: Gap.xl),
          ],
        ),
      )),
    );
  }
}
