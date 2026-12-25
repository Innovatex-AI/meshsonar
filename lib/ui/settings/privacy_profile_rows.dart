// Settings > Sharing & privacy > "How you appear": callsign, display name, anonymous drives and the leaderboard opt-in.
// The same four settings as the website's /me/privacy "How you appear" (callsign, display name, Stay anonymous, List me on
// the leaderboard), edited here first and mirrored on the server (lib/app/driver_settings_controller.dart). Shown only when
// the server has `driverSettings` and this phone has a driver key; an older server keeps today's behaviour.
import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../app/driver_settings_controller.dart';
import '../../core/driver_settings.dart';
import '../app.dart';
import '../widgets.dart' show SetUpPhoneFirst;
import 'settings_index.dart';
import 'settings_kit.dart';
import '../design/adaptive_tiles.dart';

/// The searchable rows (spread into [privacySettingsEntries]); each id is a SettingsAnchor in [PrivacyProfileRows].
const List<SettingsEntry> privacyProfileEntries = [
  SettingsEntry('profile-callsign', 'driver', 'Callsign',
      'Your public name on drives and the leaderboard. Leave it empty and you show as "Driver N".',
      page: 'profile', was: 'Privacy & data sharing', keywords: ['callsign', 'name', 'call sign', 'public name', 'ke4bfi', 'driver'], available: profileRowsAvailable),
  SettingsEntry('profile-display', 'driver', 'Display name',
      'An optional longer name shown next to your callsign.',
      page: 'profile', was: 'Privacy & data sharing', keywords: ['display name', 'name', 'nickname', 'how you appear'], available: profileRowsAvailable),
  SettingsEntry('profile-anonymous', 'driver', 'Stay anonymous',
      'Public pages say "anonymous" instead of your callsign. Your drives still count toward coverage.',
      page: 'profile', was: 'Privacy & data sharing', keywords: ['anonymous', 'hide my name', 'private', 'callsign', 'drives'], available: profileRowsAvailable),
  SettingsEntry('profile-leaderboard', 'driver', 'List me on the leaderboard',
      'Shows your callsign with your distance, drives and cells covered. Off by default.',
      page: 'profile', was: 'Privacy & data sharing', keywords: ['leaderboard', 'rank', 'ranking', 'opt in', 'public', 'stats'], available: profileRowsAvailable),
];

/// The server takes `driverSettings` and this phone has a driver key.
bool profileRowsAvailable(AppState s) => s.hasKey && s.driverSettings.supported;

class PrivacyProfileRows extends StatefulWidget {
  const PrivacyProfileRows({super.key});

  @override
  State<PrivacyProfileRows> createState() => _PrivacyProfileRowsState();
}

class _PrivacyProfileRowsState extends State<PrivacyProfileRows> {
  DriverSettingsController? _c;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c == null) {
      final c = AppScope.read(context).driverSettings;
      _c = c..addListener(_changed);
      c.load().then((_) => c.sync());
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _c?.removeListener(_changed);
    super.dispose();
  }

  Future<void> _editText(String title, String? current, SettingField f, {String? Function(String)? problem, int maxLength = 40, TextCapitalization caps = TextCapitalization.none}) async {
    final r = await editSettingText(
      context,
      title: title,
      initial: current ?? '',
      caps: caps,
      validate: (v) => v.length > maxLength ? 'At most $maxLength characters' : problem?.call(v),
    );
    if (r != null) await _c!.set(f, r);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = _c;
    if (c == null || !profileRowsAvailable(s)) {
      return Padding(
        key: const Key('profile-unavailable'),
        padding: const EdgeInsets.all(16),
        child: s.hasKey ? Text('This server has no public profiles.', style: Theme.of(context).textTheme.bodyMedium) : SetUpPhoneFirst(s),
      );
    }
    final t = Theme.of(context);
    final leaderboardNeedsAccount = !c.leaderboardAvailable;
    String? status;
    if (c.hasPending) {
      status = c.status == SettingsSyncStatus.waitingForKey ? 'Saved on this phone. Sent once this phone is set up.' : 'Saved on this phone. Sent when the server can be reached.';
    } else if (c.status == SettingsSyncStatus.rejected && c.error != null) {
      status = c.error;
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SettingsAnchor(
        id: 'profile-callsign',
        child: AppListTile(
          key: const Key('profile-callsign'),
          leading: const Icon(Icons.badge_outlined),
          title: Text(settingsEntry('profile-callsign').title),
          subtitle: Text(c.callsign ?? 'Not set: you show as "Driver N"'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _editText('Callsign', c.callsign, SettingField.callsign,
              problem: callsignProblem, maxLength: kCallsignMax, caps: TextCapitalization.characters),
        ),
      ),
      SettingsAnchor(
        id: 'profile-display',
        child: AppListTile(
          key: const Key('profile-display'),
          leading: const Icon(Icons.person_outline),
          title: Text(settingsEntry('profile-display').title),
          subtitle: Text(c.display ?? 'Optional'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _editText('Display name', c.display, SettingField.display, maxLength: kDisplayNameMax),
        ),
      ),
      SettingsAnchor(
        id: 'profile-anonymous',
        child: AppSwitchListTile(
          key: const Key('profile-anonymous'),
          secondary: const Icon(Icons.visibility_off_outlined),
          title: Text(settingsEntry('profile-anonymous').title),
          subtitle: Text(settingsEntry('profile-anonymous').summary),
          value: c.anonymous,
          onChanged: (v) => c.set(SettingField.anonymous, v),
        ),
      ),
      SettingsAnchor(
        id: 'profile-leaderboard',
        child: AppSwitchListTile(
          key: const Key('profile-leaderboard'),
          secondary: const Icon(Icons.leaderboard_outlined),
          title: Text(settingsEntry('profile-leaderboard').title),
          subtitle: leaderboardNeedsAccount
              ? const SettingsWhyNot('Sign in on the website to join the leaderboard: it needs an account.')
              : Text(settingsEntry('profile-leaderboard').summary),
          value: !leaderboardNeedsAccount && c.leaderboardOptIn,
          onChanged: leaderboardNeedsAccount ? null : (v) => c.set(SettingField.leaderboardOptIn, v),
        ),
      ),
      if (status != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(status, key: const Key('profile-status'), style: t.textTheme.bodySmall),
        ),
    ]);
  }
}
