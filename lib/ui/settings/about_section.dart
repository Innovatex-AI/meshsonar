// Settings > Help & about: Help (what's wrong, how it works, the map legend, report a problem, the policies) and About
// (version, licenses). The map legend and the terms are in Help only; a search for them opens them (settings_screen.dart).
import 'package:flutter/material.dart';

import '../about_screen.dart';
import '../app.dart';
import '../shell/more_help_screen.dart';
import 'settings_index.dart';
import 'settings_kit.dart';
import '../design/adaptive_tiles.dart';

List<Widget> aboutSectionRows(BuildContext context) {
  final s = AppScope.of(context);
  return [
    SettingsAnchor(
      id: 'help',
      child: AppListTile(
        key: const Key('help'),
        leading: const Icon(Icons.help_outline),
        title: Text(settingsEntry('help').title),
        subtitle: const Text('What went wrong, how it works, report a problem.'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () {
          final shell = ShellScope.maybeRead(context);
          if (shell != null) {
            shell.openMore(MoreItem.help);
          } else {
            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MoreHelpScreen(onOpen: (_) {})));
          }
        },
      ),
    ),
    SettingsAnchor(
      id: 'about',
      child: AppListTile(
        key: const Key('about'),
        leading: const Icon(Icons.info_outline),
        title: Text(settingsEntry('about').title),
        subtitle: Text(s.services.appInfo.version == null ? 'Version unknown' : 'Version ${s.services.appInfo.version}'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AboutScreen())),
      ),
    ),
  ];
}
