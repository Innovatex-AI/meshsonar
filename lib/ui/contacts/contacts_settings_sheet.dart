// Manage contacts: a link to the radio's contact rules (Radio settings) and the nodes the user said no to.
import 'package:flutter/material.dart';

import '../radio/radio_page.dart' show RadioPage;
import '../design/adaptive_tiles.dart';
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../theme.dart';
import 'contacts_controller.dart';

Future<void> showContactsSettings(BuildContext context, ContactsController controller) => showAppSheet<void>(
      context,
      detents: const [0.92],
      builder: (_, scroll) => PrimaryScrollController(controller: scroll, child: ContactsSettingsSheet(controller: controller)),
    );

class ContactsSettingsSheet extends StatefulWidget {
  final ContactsController controller;
  const ContactsSettingsSheet({super.key, required this.controller});
  @override
  State<ContactsSettingsSheet> createState() => _ContactsSettingsSheetState();
}

class _ContactsSettingsSheetState extends State<ContactsSettingsSheet> {
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final m = widget.controller.manager;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ignored = m.ignored();
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.xl),
          child: Column(
            key: const Key('contacts-settings'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Manage contacts', style: t.textTheme.titleLarge),
              const SizedBox(height: Gap.s),
              // Overhaul 12-13: the radio's contact rules (Add new contacts automatically, by type, distance, a full list)
              // have one home, Settings > Radio > Radio settings > Contacts. This sheet links there.
              AppListTile(
                key: const Key('contacts-radio-rules'),
                contentPadding: EdgeInsets.zero,
                minTileHeight: 56,
                leading: const AppSymbolIcon(AppSymbols.antenna),
                title: const Text('Contact rules on your radio'),
                subtitle: const Text('Who your radio adds by itself, by type and distance. In Radio settings.'),
                trailing: const AppSymbolIcon(AppSymbols.chevronRight),
                onTap: () {
                  Navigator.of(context).pop();
                  openRadioContactRules(context);
                },
              ),
              const SizedBox(height: Gap.l),
              Text('Ignored', style: t.textTheme.titleLarge),
              if (ignored.isEmpty)
                Padding(padding: const EdgeInsets.only(top: Gap.s), child: Text('No one. Anyone you ignore in New nodes nearby is listed here.', style: t.textTheme.bodyMedium))
              else
                for (final a in ignored)
                  ListTile(
                    key: Key('ignored-${a.publicKey.substring(0, 8)}'),
                    contentPadding: EdgeInsets.zero,
                    minTileHeight: 56,
                    title: Text(a.name),
                    trailing: TextButton(style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => m.restoreIgnored(a.publicKey), child: const Text('Restore')),
                  ),
            ],
          ),
        );
      },
    );
  }
}

/// Opens Settings > Radio > Radio settings (its Contacts section holds the radio's contact rules).
void openRadioContactRules(BuildContext context) => radioContactRulesOpener(context);

/// Test seam: what opening the radio's contact rules does (the Radio page needs the app around it).
@visibleForTesting
void Function(BuildContext context) radioContactRulesOpener =
    (context) => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => const RadioPage()));
