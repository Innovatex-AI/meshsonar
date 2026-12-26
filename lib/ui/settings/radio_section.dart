// Settings > Radio (app overhaul, Dec 13): ONE way into the radio's own settings, Radio settings (name, position,
// frequency, power, antenna, repeat mode, contacts, privacy, PIN, backup, restart), then the MeshSonar radio page for a
// MeshSonar radio, Auto-connect and the saved radios list. Each saved radio's antenna is set from its row there. The
// pinging controls (channel, discovery, interval, distance, listen window) are Driving.
import 'package:flutter/material.dart' hide Radio;

import '../../alerts/alert_prefs.dart';
import '../../alerts/alerts_runtime.dart';
import '../app.dart';
import '../../core/model.dart' show Radio;
import '../../core/radio_presets.dart' show compareRegionPreset;
import '../msradio/ms_radio_page.dart' show MsRadioEntryRow;
import '../region/preset_info.dart';
import '../radio/radio_page.dart';
import '../saved_radios_screen.dart';
import 'settings_index.dart';
import 'settings_kit.dart';
import '../design/adaptive_tiles.dart';

/// Under the Auto-connect choices: mid-drive reconnect is not governed by the setting.
const String autoConnectFooter = 'While driving, a dropped radio is always reconnected.';

const String radioHelp = 'Only Radio settings changes your radio. Each change is read back from it.';

List<Widget> radioSectionRows(BuildContext context) {
  final s = AppScope.of(context);
  return [
    // The merged pages keep their ids as anchors on the one row (old links, search, tests).
    SettingsAnchor(
      id: 'radio-setup',
      child: SettingsAnchor(
        id: 'device-settings',
        child: SettingsAnchor(
          id: 'antenna',
          child: SettingsAnchor(
            id: 'radio-settings',
            child: AppListTile(
              key: const Key('radio-settings-link'),
              leading: const Icon(Icons.tune),
              title: Text(settingsEntry('radio-settings').title),
              subtitle: Text(s.connected ? 'Name, frequency, power, antenna, contacts, PIN, backup' : 'Connect a radio to change it'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RadioPage())),
            ),
          ),
        ),
      ),
    ),
    // The viewed region's preset, read-only, also with no radio connected (it was the Compare with region preset page).
    const SettingsAnchor(
      id: 'radio-tab',
      child: SettingsAnchor(
        id: 'site-radio-preset',
        child: SettingsAnchor(id: 'region-preset', child: RegionPresetTile()),
      ),
    ),
    // A MeshSonar Firmware radio only: nothing for a stock MeshCore radio.
    const SettingsAnchor(id: 'ms-radio', child: MsRadioEntryRow()),
    const SettingsAnchor(id: 'auto-connect', child: AutoConnectTile()),
    const SettingsAnchor(id: 'saved-radios', child: SavedRadiosRow()),
  ];
}

/// Settings > Radio > Auto-connect: one switch (build 77, redesign round 5 decision 5; it was Always / At launch / Off), with
/// the mid-drive footer.
class AutoConnectTile extends StatelessWidget {
  const AutoConnectTile({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AlertsRuntime?>(
      valueListenable: AlertsHost.runtime,
      builder: (context, rt, _) {
        if (rt == null) {
          return AppListTile(
            key: const Key('auto-connect'),
            leading: const Icon(Icons.bluetooth_searching),
            title: Text(settingsEntry('auto-connect').title),
            subtitle: const SettingsWhyNot('Not available in this build.'),
          );
        }
        return ListenableBuilder(
          listenable: rt.prefs,
          builder: (context, _) {
            final cur = rt.prefs.autoConnect;
            return AppSwitchListTile(
              key: const Key('auto-connect'),
              secondary: const Icon(Icons.bluetooth_searching),
              title: Text(settingsEntry('auto-connect').title),
              subtitle: Text('${cur.summary} $autoConnectFooter', key: const Key('auto-connect-footer')),
              value: cur == AutoConnectMode.always,
              onChanged: (v) => rt.setAutoConnect(v ? AutoConnectMode.always : AutoConnectMode.off),
            );
          },
        );
      },
    );
  }
}

/// Settings > Radio > Saved radios: opens the list (the same one the connect screen shows).
class SavedRadiosRow extends StatelessWidget {
  const SavedRadiosRow({super.key});

  @override
  Widget build(BuildContext context) {
    final rt = AlertsHost.runtime.value, store = rt?.savedRadios;
    final e = settingsEntry('saved-radios');
    if (rt == null || store == null) {
      return AppListTile(
        key: const Key('saved-radios'),
        leading: const Icon(Icons.bluetooth),
        title: Text(e.title),
        subtitle: const SettingsWhyNot('Not available in this build.'),
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([store, rt.prefs]), // the switch above changes this line too
      builder: (context, _) {
        final n = store.radios.length;
        final star = store.starred;
        return AppListTile(
          key: const Key('saved-radios'),
          leading: const Icon(Icons.bluetooth),
          title: Text(e.title),
          subtitle: Text(
            n == 0
                ? 'None yet. Every radio you connect to is saved here.'
                : '$n ${n == 1 ? 'radio' : 'radios'}${star != null && rt.prefs.autoConnect.onForeground ? ' · auto-connect: ${star.displayName}' : ''}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => openSavedRadios(context),
        );
      },
    );
  }
}

/// Settings > Radio > Region preset: the frequency settings the viewed region's repeaters use, where they come from, and,
/// with a radio connected, whether it matches. Read-only; changing the radio is on Radio settings.
class RegionPresetTile extends StatelessWidget {
  const RegionPresetTile({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final region = s.viewingRegion;
    final preset = s.viewingPreset;
    final loaded = s.siteConfig != null && s.siteConfigIsForViewing;
    final Radio? radio = s.connected ? s.selfInfo?.radio : null;
    // The zeros go only after a point: 250 kHz stays 250, 62.500 becomes 62.5.
    String fmt(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');
    final Widget body;
    if (region == null && s.regionIndex.isNotEmpty) {
      body = const Text('Choose a region on the map to see its preset.');
    } else if (!loaded) {
      body = const Text('The region preset has not loaded yet.');
    } else if (preset == null) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('This region has no suggested preset.'),
          const SizedBox(height: 4),
          NoPresetNote(regionName: region?.name ?? 'This region', none: s.viewingPresetNone),
        ],
      );
    } else {
      final cmp = radio == null ? null : compareRegionPreset(radio, preset);
      final prov = presetProvenanceText(preset);
      body = Column(
        key: const Key('radio-region-compare'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // A number and its unit stay on one line.
          Text('${preset.name}: ${preset.freqMhz.toStringAsFixed(3)}\u00A0MHz, ${fmt(preset.bwKhz)}\u00A0kHz, SF${preset.sf}, CR${preset.cr}'),
          if (prov != null) Text(prov, key: const Key('radio-region-provenance'), style: muted),
          Text(
            radio == null
                ? 'Connect your radio to compare.'
                : cmp!.allMatch
                ? 'Your radio matches.'
                : cmp.anyDiffers
                ? 'Your radio differs in: ${cmp.differing.join(', ')}. Change it in Radio settings.'
                : 'Your radio did not report enough to compare.',
            key: const Key('radio-region-verdict'),
          ),
        ],
      );
    }
    return AppListTile(
      key: const Key('radio-region-preset'),
      leading: const Icon(Icons.settings_input_antenna),
      title: Text(region == null ? 'Region preset' : 'Region preset: ${region.name}'),
      subtitle: body,
    );
  }
}
