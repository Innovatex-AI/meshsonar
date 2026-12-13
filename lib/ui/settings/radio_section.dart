// Settings > Radio, the one home of everything about your radio (build 83): Set up my radio (name, position, power,
// frequency), Device settings (contacts, privacy, delivery, PIN, backup, restart: each radio setting has exactly one home),
// the MeshSonar radio page for a MeshSonar radio, Compare with region preset (read-only), Auto-connect, the saved radios list and each
// radio's antenna setup. The pinging controls (channel, discovery, interval, distance, listen window) are Driving.
import 'package:flutter/material.dart';

import '../design/app_surfaces.dart' show showAppAlert;
import '../../alerts/alert_prefs.dart';
import '../../alerts/alerts_runtime.dart';
import '../../core/antenna_profile.dart';
import '../antenna_sheet.dart';
import '../app.dart';
import '../msradio/ms_radio_page.dart' show MsRadioEntryRow;
import '../radio/device_settings_screen.dart';
import '../radio/radio_screen.dart';
import '../radios/radio_setup/radio_setup_screen.dart';
import '../saved_radios_screen.dart';
import 'settings_index.dart';
import 'settings_kit.dart';
import '../design/adaptive_tiles.dart';
import '../../radio/path_tools.dart' show unnamedLabel;

/// Under the Auto-connect choices: mid-drive reconnect is not governed by the setting.
const String autoConnectFooter = 'While driving, a dropped radio is always reconnected.';

const String radioHelp = 'Only Set up my radio and Device settings change your radio. Each change is read back from it.';

List<Widget> radioSectionRows(BuildContext context) {
  final s = AppScope.of(context);
  final st = s.settings;
  return [
    SettingsAnchor(
      id: 'radio-setup',
      child: AppListTile(
        key: const Key('radio-setup-link'),
        leading: const Icon(Icons.tune),
        title: Text(settingsEntry('radio-setup').title),
        subtitle: Text(s.connected ? 'Name, position, power, frequency' : 'Connect a radio to change it'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RadioSetupScreen())),
      ),
    ),
    SettingsAnchor(
      id: 'device-settings',
      child: AppListTile(
        key: const Key('device-settings-link'),
        leading: const Icon(Icons.settings_outlined),
        title: Text(settingsEntry('device-settings').title),
        subtitle: Text(s.connected ? 'Contacts, privacy, delivery, PIN, backup, restart' : 'Connect a radio to change it'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DeviceSettingsScreen())),
      ),
    ),
    // A MeshSonar Firmware radio only: nothing for a stock MeshCore radio.
    const SettingsAnchor(id: 'ms-radio', child: MsRadioEntryRow()),
    SettingsAnchor(
      id: 'radio-tab',
      // Server (advanced) > Radio preset (until build 77) showed the same comparison: its id lands here.
      child: SettingsAnchor(
        id: 'site-radio-preset',
        child: AppListTile(
          key: const Key('radio-tab-link'),
          leading: const Icon(Icons.settings_input_antenna),
          title: Text(settingsEntry('radio-tab').title),
          subtitle: Text(
            s.connected ? 'What your radio reports, next to the region\'s preset.' : 'No radio connected. Tap to connect one.',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RadioScreen())),
        ),
      ),
    ),
    const SettingsAnchor(id: 'auto-connect', child: AutoConnectTile()),
    const SettingsAnchor(id: 'saved-radios', child: SavedRadiosRow()),
    SettingsAnchor(
      id: 'antenna',
      child: Column(
        key: const Key('antenna-group'),
        children: [
          if (st.antennaProfiles.isEmpty)
            AppListTile(
              key: const Key('antenna-none'),
              leading: const Icon(Icons.info_outline),
              title: const Text('Antenna: no radio set up yet'),
              subtitle: const Text('Connect a radio and MeshSonar asks about its antenna.'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RadioScreen())),
            ),
          for (final e in st.antennaProfiles.entries) AntennaProfileTile(radioKey: e.key, profile: e.value),
        ],
      ),
    ),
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
            subtitle: const SettingsWhyNot('Not available in this build: connect from the Chats tab.'),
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
    final store = AlertsHost.runtime.value?.savedRadios;
    final e = settingsEntry('saved-radios');
    if (store == null) {
      return AppListTile(
        key: const Key('saved-radios'),
        leading: const Icon(Icons.bluetooth),
        title: Text(e.title),
        subtitle: const SettingsWhyNot('Not available in this build: connect from the Chats tab.'),
      );
    }
    return ListenableBuilder(
      listenable: store,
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
                : '$n ${n == 1 ? 'radio' : 'radios'}${star != null ? ' · auto-connect: ${star.displayName}' : ''}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => openSavedRadios(context),
        );
      },
    );
  }
}

/// One saved radio in Settings → Radio: tap to edit, or forget it (it is asked again on its next connect).
class AntennaProfileTile extends StatelessWidget {
  final String radioKey;
  final AntennaProfile profile;
  const AntennaProfileTile({super.key, required this.radioKey, required this.profile});

  Future<void> _forget(BuildContext context, String name) async {
    final s = AppScope.read(context);
    final ok = await showAppAlert(
      context,
      title: 'Forget the antenna of $name?',
      message:
          'Its drives keep what they recorded. The next time this radio connects, MeshSonar asks '
          'about its antenna again.',
      confirmLabel: 'Forget',
      destructive: true,
      confirmKey: const Key('antenna-forget-confirm'),
    );
    if (ok == true) await s.forgetAntennaProfile(radioKey);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final name = s.radioName(radioKey) ?? unnamedLabel(radioKey, 'Radio');
    // The radio in use keeps its antenna until the drive ends (the drive has already recorded it).
    final locked = s.driving && s.selfInfo?.publicKey.toLowerCase() == radioKey;
    return AppListTile(
      key: ValueKey('antenna-profile-$radioKey'),
      leading: Icon(locked ? Icons.lock_outline : Icons.settings_input_antenna),
      title: Text('Antenna: $name'),
      subtitle: locked
          ? SettingsWhyNot('${profile.summaryIn(s.units)}\nLocked while this radio is on a drive: stop the drive to change it.')
          : Text(profile.summaryIn(s.units)),
      trailing: IconButton(
        key: ValueKey('antenna-forget-$radioKey'),
        tooltip: 'Forget this radio\'s antenna',
        icon: const Icon(Icons.delete_outline),
        onPressed: locked ? null : () => _forget(context, name),
      ),
      onTap: locked ? null : () => showAntennaSheet(context, radioKey: radioKey),
    );
  }
}
