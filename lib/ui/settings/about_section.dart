// Settings > About: Help (how it works, the intro, report a problem, privacy policy; build 83), version and licences,
// the map legend and the terms.
import 'package:flutter/material.dart';

import '../about_screen.dart';
import '../app.dart';
import '../map/legend_sheet.dart' show showMapLegend;
import '../shell/more_help_screen.dart';
import 'privacy_section.dart' show termsOfServiceRow;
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
        subtitle: const Text('How it works, map legend, report a problem.'),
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
    SettingsAnchor(
      id: 'map-legend',
      child: AppListTile(
        key: const Key('map-legend'),
        leading: const Icon(Icons.legend_toggle_rounded),
        title: Text(settingsEntry('map-legend').title),
        subtitle: const Text('What the colours and symbols on the maps mean.'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => showMapLegend(context),
      ),
    ),
    termsOfServiceRow(context),
  ];
}
