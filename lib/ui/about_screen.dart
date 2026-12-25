// About: what MeshSonar is, its GPL licence, and third-party notices.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../core/api.dart' show openMeteoCredit;
import '../core/server_url.dart' show discordInviteUrl, privacyPolicyUrl;
import 'app.dart';
import 'design/app_surfaces.dart' show PageColumn, AppToastKind, showAppToast;
import 'design/adaptive_tiles.dart';

/// The licence notice shown in About. The full text is LICENSE in the source and on gnu.org.
const String licenseNoticeText = '''GNU General Public License, version 3 or later

Copyright (C) 2026 Innovatex-AI and MeshSonar contributors

MeshSonar is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version.

MeshSonar is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

Additional permission (GPL section 7): you may convey MeshSonar through the Apple App Store, Google Play or another app store, under that store's terms, as long as you also make the Corresponding Source available under the GPL.

Versions up to 0.50.x were released under the MIT License, and copies of those versions keep it.''';

/// Where the full GPL text lives.
final Uri gplTextUrl = Uri.parse('https://www.gnu.org/licenses/gpl-3.0.html');

/// Short credits for projects MeshSonar builds on. Full texts: THIRD_PARTY_NOTICES.md in the source.
/// The licence file is hard-wrapped at about 75 columns; on a phone those line breaks leave ragged short lines. Joins
/// the lines of each paragraph and keeps the blank lines between paragraphs.
String unwrapParagraphs(String text) =>
    text.split(RegExp(r'\n\s*\n')).map((p) => p.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).join(' ')).join('\n\n');

const List<({String name, String license, String note})> thirdPartyNotices = [
  (
    name: 'MeshCore Open',
    license: 'MIT, © 2025 zjs81',
    note: 'Where MeshSonar adapts code from this project, the source file says so.',
  ),
  (
    name: 'MeshMapper web client',
    license: 'MIT, © 2025 MrAlders0n',
    note: 'Where MeshSonar adapts code from this project, the source file says so.',
  ),
  (name: 'Flutter', license: 'BSD-3-Clause, © The Flutter Authors', note: 'App framework.'),
  (name: 'flutter_reactive_ble', license: 'BSD-3-Clause, © Philips Hue / Signify', note: 'Bluetooth LE.'),
  (name: 'MeshCore firmware', license: 'MIT, © Scott Powell / rippleradios.com', note: 'Companion protocol and packet formats, re-implemented in Dart.'),
  (name: 'geolocator', license: 'MIT, © Baseflow', note: 'GPS.'),
  (name: 'share_plus, path_provider', license: 'BSD-3-Clause, © Flutter Community / The Flutter Authors', note: 'Sharing and file locations.'),
  (name: 'http, path, uuid', license: 'BSD-3-Clause / MIT', note: 'Networking and utilities.'),
  (name: 'pdf', license: 'Apache-2.0, © David PHAM-VAN', note: 'Drive and region reports as PDF (made on the phone).'),
  (
    name: 'Open Location Code',
    license: 'Apache-2.0, © Google (google/open-location-code)',
    note: 'MeshTrack Plus Codes, computed on the phone from the published algorithm. Nothing calls Google.',
  ),
  (
    name: 'MeshCore-TEAM',
    license: 'CC BY-NC-SA 4.0, © tmacinc (tmacinc/MeshCore-TEAM)',
    note: 'MeshTrack reads its position messages so TEAM friends show on your map. Format read for interop; no code used.',
  ),
  (
    name: 'Open-Meteo',
    license: 'Data under CC BY 4.0. Its free service is for non-commercial use.',
    note: openMeteoCredit,
  ),
];

/// Credits that link out: the notice name -> the page its credit line opens.
final Map<String, Uri> thirdPartyNoticeLinks = {'Open-Meteo': Uri.parse('https://open-meteo.com')};

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    final version = s.services.appInfo.version;
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    // Long legal text sits behind rows that open (build 76): the page is five rows, not a wall of licence text.
    Widget fold({required String id, required IconData icon, required String title, String? subtitle, required List<Widget> children}) => ExpansionTile(
          key: Key(id),
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          expandedAlignment: Alignment.centerLeft,
          shape: const Border(),
          collapsedShape: const Border(),
          leading: Icon(icon),
          title: Text(title),
          subtitle: subtitle == null ? null : Text(subtitle),
          children: children,
        );
    return Scaffold(
      appBar: AppBar(title: const Text('About MeshSonar')),
      body: PageColumn(child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('MeshSonar', style: t.textTheme.headlineSmall),
            const SizedBox(height: 4),
            const Text('Maps MeshCore radio coverage as you drive. Free and open source.', key: Key('about-summary')),
            const SizedBox(height: 8),
            _VersionTile(version: version),
            AppListTile(
              key: const Key('about-discord'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.forum_outlined),
              title: const Text('Discord'),
              subtitle: const Text('Talk with drivers and operators'),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () => s.services.openUrl(Uri.parse(discordInviteUrl)),
            ),
            AppListTile(
              key: const Key('about-privacy-policy'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.policy_outlined),
              title: const Text('Privacy policy'),
              subtitle: const Text('Opens in your browser'),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () => s.services.openUrl(Uri.parse(privacyPolicyUrl)),
            ),
            // Build 77 (round 5 S12): beside the privacy policy here and in Help (it was only in Settings > About).
            AppListTile(
              key: const Key('about-terms'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.description_outlined),
              title: const Text('Terms of service'),
              subtitle: const Text('Opens in your browser'),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () => s.openWebPage('/terms'),
            ),
            fold(
              id: 'about-licence',
              icon: Icons.gavel_outlined,
              title: 'License',
              subtitle: 'GNU GPL v3 or later',
              children: [
                Text(unwrapParagraphs(licenseNoticeText), key: const Key('license-notice'), style: muted),
                AppListTile(
                  key: const Key('about-gpl-text'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Full license text'),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () => s.services.openUrl(gplTextUrl),
                ),
              ],
            ),
            fold(
              id: 'about-credits',
              icon: Icons.favorite_border,
              title: 'Credits',
              subtitle: '${thirdPartyNotices.length} projects MeshSonar builds on',
              children: [
                for (final n in thirdPartyNotices)
                  AppListTile(
                    contentPadding: EdgeInsets.zero,
                    key: Key('notice-${n.name}'),
                    title: Text(n.name),
                    subtitle: Text('${n.license}\n${n.note}'),
                    isThreeLine: true,
                    trailing: thirdPartyNoticeLinks[n.name] == null ? null : const Icon(Icons.open_in_new, size: 18),
                    onTap: thirdPartyNoticeLinks[n.name] == null ? null : () => s.services.openUrl(thirdPartyNoticeLinks[n.name]!),
                  ),
              ],
            ),
            AppListTile(
              key: const Key('show-licenses'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.description_outlined),
              title: const Text('All package licenses'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'MeshSonar',
                applicationVersion: version,
                applicationLegalese: 'GNU General Public License, version 3 or later.',
              ),
            ),
          ],
        ),
      )),
    );
  }
}

/// The version row: a tap copies it; 7 taps in a row turn Settings > Storage & diagnostics > Tester tools on or off.
class _VersionTile extends StatefulWidget {
  final String? version;
  const _VersionTile({required this.version});
  @override
  State<_VersionTile> createState() => _VersionTileState();
}

class _VersionTileState extends State<_VersionTile> {
  int _taps = 0;
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _tap() async {
    final now = DateTime.now();
    _taps = now.difference(_last) > const Duration(seconds: 2) ? 1 : _taps + 1;
    _last = now;
    final s = AppScope.read(context);
    if (_taps >= 7) {
      _taps = 0;
      final on = !s.settings.testerTools;
      await s.updateSettings(s.settings.copyWith(testerTools: on));
      if (mounted) {
        showAppToast(context, on ? 'Tester tools are on: Settings › Storage & diagnostics › Tester tools.' : 'Tester tools are hidden again.',
            kind: AppToastKind.success);
      }
      return;
    }
    if (_taps == 1) {
      await Clipboard.setData(ClipboardData(text: 'MeshSonar ${widget.version ?? 'unknown version'}'));
      if (mounted) showAppToast(context, 'Version copied.', kind: AppToastKind.success);
    }
  }

  @override
  Widget build(BuildContext context) => AppListTile(
        key: const Key('about-version'),
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.info_outline),
        title: Text(widget.version == null ? 'Version unknown' : 'Version ${widget.version}'),
        subtitle: const Text('Tap to copy'),
        trailing: const Icon(Icons.copy, size: 18),
        onTap: () => unawaited(_tap()),
      );
}
