// The Drive tab's Pings row: says what the drive is doing ("Check 30 s · flood 30 s / 15 m") and opens Settings > Driving, where the
// interval, distance and listen window live (one home). Changes there save at once and reach a running drive.
import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../app.dart';
import 'drive_controls.dart' show DrivePanelRow;
import '../settings/settings_kit.dart' show distanceStops, turnLabel;
import '../settings_screen.dart' show openSettingsTarget;

/// "Ping 30 s / 100 m": what the next drive (or this one) pings by. Opens Settings > Driving.
class PingSettingsChip extends StatelessWidget {
  final AppState state;
  const PingSettingsChip({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final s = state;
    final st = s.settings;
    final String text;
    if (st.discoveryMode) {
      text = 'Listen only';
    } else if (s.pingsPaused) {
      text = 'Pings paused';
    } else {
      final flood = st.floodsOn ? 'flood ${turnLabel(st.floodEverySec)}' : 'no floods';
      text = 'Check ${turnLabel(st.intervalSec)} · $flood / ${s.units.minDistanceLabel(st.minDistanceM, distanceStops)}';
    }
    return DrivePanelRow(
      key: const Key('ping-settings-chip'),
      icon: Icons.tune_rounded,
      label: 'Pings',
      value: text,
      semanticsHint: 'How often checks and floods go out, and the distance between pings',
      onTap: () => openPingSettings(context),
    );
  }
}

/// "Floods: unscoped" / "Floods: #cmh": the scope this drive's #wardriving floods carry (wardriving plan v2, Stage 1 item 5).
/// Shown while a drive that sends pings is running; opens Settings > Driving > Ping details.
class FloodScopeRow extends StatelessWidget {
  final AppState state;
  const FloodScopeRow({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final s = state;
    if (!s.driving || s.settings.discoveryMode) return const SizedBox.shrink();
    final region = s.wardriveRulesHere;
    final scope = region.floodScope ?? s.driveFloodScope;
    final c = s.wardriveCheckin;
    final where = !s.settings.floodsOn
        ? 'Off (your setting)'
        : region.forcedMode != null || region.floodBudgetPerHour == 0
        ? 'Off here'
        : scope == null
            ? 'Radio default scope'
            : (scope.isEmpty ? 'Unscoped' : '#$scope');
    // The slower of the region's per-driver gap and the driver's own Flood every.
    final own = Duration(seconds: s.settings.floodEverySec);
    final regionGap = c?.floodInterval;
    final gap = regionGap == null || regionGap < own ? own : regionGap;
    final every = !s.settings.floodsOn || where == 'Off here' ? '' : ' · every ${gap.inSeconds % 60 == 0 ? '${gap.inMinutes} min' : '${gap.inSeconds} s'}';
    return DrivePanelRow(
      key: const Key('flood-scope-row'),
      icon: Icons.travel_explore,
      label: 'Floods',
      value: '$where$every',
      semanticsHint: 'Which region scope this drive\'s floods carry',
      onTap: () => openSettingsTarget(Navigator.of(context), 'flood-scope'),
    );
  }
}

/// Opens Settings > Driving, the one home of the ping settings (overhaul 12-13: no second copy of the sliders). Changes
/// there reach a running drive at once (AppState._applyPingCadence).
void openPingSettings(BuildContext context) {
  final shell = ShellScope.maybeRead(context);
  if (shell != null) {
    shell.openMore(MoreItem.wardriving);
  } else {
    openSettingsTarget(Navigator.of(context), 'wardriving');
  }
}
