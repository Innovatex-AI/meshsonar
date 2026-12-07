// "Yours" on a repeater's page (app 1.0): for a repeater the person claimed or starred, the alert for this one, and the way in
// to manage it over the radio (log in, settings, neighbours, restart: the existing admin screens). Absent for anyone else's.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/my_repeater_alerts.dart';
import '../design/adaptive_tiles.dart';
import '../network/network_context.dart';
import '../radios/admin_launcher.dart' show openRepeaterAdmin;
import '../theme.dart';
import 'my_repeaters_common.dart';
import 'my_repeaters_screen.dart';

class MyRepeaterOwnerCard extends StatelessWidget {
  final String nodeKey, name, role;
  const MyRepeaterOwnerCard({super.key, required this.nodeKey, required this.name, required this.role});

  @override
  Widget build(BuildContext context) => FavouritesListener(builder: (context, _) {
        if (!myNodesOf(context).keys.contains(nodeKey.toLowerCase())) return const SizedBox.shrink();
        if (role != 'repeater' && role != 'room') return const SizedBox.shrink();
        final a = myRepeaterAlertsOf(context);
        return ListenableBuilder(
          listenable: a,
          builder: (context, _) {
            final t = Theme.of(context);
            final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
            final w = a.watched(nodeKey);
            final watching = a.watches(nodeKey);
            return Container(
              key: const Key('node-owner-card'),
              margin: const EdgeInsets.only(top: Gap.m),
              padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.m, Gap.s),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Corners.card),
                border: Border.all(color: t.colorScheme.primary.withValues(alpha: 0.5)),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(Icons.verified_outlined, size: 18, color: t.colorScheme.primary),
                  const SizedBox(width: Gap.xs),
                  Expanded(child: Semantics(header: true, child: Text('One of my repeaters', style: t.textTheme.titleSmall))),
                  TextButton(key: const Key('node-owner-all'), onPressed: () => MyRepeatersScreen.open(context), child: const Text('All of mine')),
                ]),
                if (a.supported)
                  AppSwitchListTile(
                    key: const Key('node-owner-alert'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Alert me when it goes quiet'),
                    subtitle: Text(
                      !a.enabled
                          ? 'Your phone gets a notification, even with the app closed.'
                          : !watching
                              ? 'Off for this one.'
                              : w?.quietAfterMin != null
                                  ? 'After ${quietWords(w!.quietAfterMin!)} without being heard anywhere.'
                                  : 'After ${quietWords(a.quietMin)} without being heard anywhere.',
                      style: muted,
                    ),
                    value: watching,
                    onChanged: a.busy ? null : (on) => unawaited(_set(a, on)),
                  ),
                if (a.error != null) Text(a.error!, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.error)),
                AppListTile(
                  key: const Key('node-owner-manage'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.settings_remote_outlined),
                  title: const Text('Manage it over your radio'),
                  subtitle: Text('Log in for its battery, settings, neighbours and restart', style: muted),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openRepeaterAdmin(context, keyHex: nodeKey, name: name, isRoom: role == 'room'),
                ),
              ]),
            );
          },
        );
      });

  Future<void> _set(MyRepeaterAlerts a, bool on) async {
    await a.addToList((key: nodeKey.toLowerCase(), label: name));
    if (on) {
      if (a.isMuted(nodeKey)) await a.setMuted(nodeKey, false);
      if (!a.enabled) await a.setEnabled(true);
    } else {
      await a.setMuted(nodeKey, true);
    }
  }
}
