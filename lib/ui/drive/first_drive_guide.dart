// "Your first drive": three lines, shown once when a phone with no saved drives first presses Start drive (Start drive in the
// sheet starts it). An empty Drives page and Settings > Help open it again.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../design/adaptive_tiles.dart';
import '../design/app_surfaces.dart';
import '../onboarding/ui_prefs.dart';
import '../theme.dart';

const List<(IconData, String, String)> firstDriveSteps = [
  (Icons.settings_input_antenna_rounded, 'Place the radio high', 'On the dash, by a window or on the roof.'),
  (Icons.directions_car_rounded, 'Just drive', 'Pings go out by themselves while you move.'),
  (Icons.stop_circle_outlined, 'Press Stop when you are done', 'The drive is saved on this phone, with a report.'),
];

/// Whether Start drive shows the guide first: never seen, and no drive on this phone yet.
bool needsFirstDriveGuide(AppState s) {
  final prefs = uiPrefsFor(s);
  return prefs.loaded && !prefs.driveGuideSeen && s.sessions.isEmpty && !s.sessionsLoading;
}

/// Shows the guide. With [offerStart] its button is Start drive; true = the person pressed it.
Future<bool> showFirstDriveGuide(BuildContext context, AppState s, {bool offerStart = false}) async {
  unawaited(uiPrefsFor(s).markDriveGuideSeen());
  // At large text the sheet opens tall and only the main button stays pinned, so the lines have room.
  final large = MediaQuery.textScalerOf(context).scale(10) > 16;
  final v = await showAppSheet<bool>(
    context,
    detents: large ? const [0.92] : const [0.6, 0.92],
    builder: (ctx, controller) => AppSheetScaffold(
      key: const Key('first-drive-guide'),
      controller: controller,
      title: 'Your first drive',
      padding: EdgeInsets.zero,
      primaryAction: FilledButton(
        key: const Key('first-drive-go'),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        onPressed: () => Navigator.pop(ctx, offerStart),
        child: Text(offerStart ? 'Start drive' : 'Done'),
      ),
      secondaryAction: offerStart && !large ? _notNow(ctx) : null,
      children: [
        for (final (icon, title, body) in firstDriveSteps)
          AppListTile(
            minVerticalPadding: Gap.m,
            leading: Icon(icon, color: Theme.of(ctx).colorScheme.primary),
            title: Text(title),
            subtitle: Text(body),
          ),
        if (offerStart && large) _notNow(ctx),
      ],
    ),
  );
  return v == true;
}

Widget _notNow(BuildContext sheet) => TextButton(
      key: const Key('first-drive-later'),
      style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
      onPressed: () => Navigator.pop(sheet, false),
      child: const Text('Not now'),
    );
