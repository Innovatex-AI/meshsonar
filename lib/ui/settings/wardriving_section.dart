// Settings > Wardriving: everything about the pings this phone sends, in one place. Which channel they go out on, whether they
// are sent at all, what exactly goes on the air, what it costs in airtime, how often, and what became of the ones of the
// current drive (heard by repeaters on the phone, confirmed by observers on the server).
//
// Honest by construction: MeshSonar transmits two things while wardriving. A zero-hop discovery request (only repeaters in
// direct range answer; nothing is repeated), and, where the map has no result from the last 3 days (or right after a check
// nobody answered) and at most once every 30 s, the flood ping "MS:" + 10 random characters on the wardrive channel; the two take
// 15 s turns. That flood is what the network's observers hear and report. The driver sets Check every / Flood every or turns floods off. "Send pings to the mesh" off = listen-only: nothing is transmitted and no observer can confirm anything.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../app/ping_feedback.dart';
import '../../core/api.dart' show Settings;
import '../../core/wardrive_api.dart' show DriveMode, ForcedMode;
import '../../radio/airtime.dart';
import '../../radio/wardrive_engine.dart' show formatPingText, pingTagLength;
import '../app.dart';
import 'ping_feedback_rows.dart';
import 'settings_index.dart';
import 'settings_kit.dart';
import '../design/adaptive_tiles.dart';

/// The rule, in words (Driving > Advanced ping settings). Andy 2026-12-20: check, 15 s, flood, 15 s, check.
const String automaticPingRule = 'Pings start once you have moved the minimum distance, and take turns 15 s apart.\n'
    'Check: asks repeaters in direct range to answer. Nothing crosses the mesh.\n'
    'Flood: repeaters pass it on. Sent only where the map has no recent result, or after a check nobody answered. '
    'Survey floods everywhere.';

const String _notSendingReason = 'Listen only sends nothing. Pick Standard or Survey to use it.';

/// The three cadence sliders. [prefix] keeps the keys of the Settings copy and the Drive tab's quick sheet apart (that sheet is
/// lib/ui/drive/ping_settings_sheet.dart). Changes apply straight away, even mid-drive.
List<Widget> pingCadenceTiles(BuildContext context, {String prefix = ''}) {
  final s = AppScope.of(context);
  final st = s.settings;
  final units = s.units;
  final sending = !st.discoveryMode;
  return [
    SliderTile(
      key: Key('${prefix}interval'),
      sliderKey: Key('${prefix}interval-slider'),
      icon: Icons.timer_outlined,
      title: 'Check every',
      stops: intervalStops,
      value: st.intervalSec,
      label: (v) => 'Every ${turnLabel(v)}',
      caption: 'Repeaters answer only 4 checks every 2 minutes, shared by everyone nearby.',
      disabledReason: _notSendingReason,
      minLabel: '${Settings.minIntervalSec} s',
      maxLabel: '2 min',
      enabled: sending,
      onChanged: (v) => s.updateSettings(s.settings.copyWith(intervalSec: v)),
    ),
    SliderTile(
      key: Key('${prefix}min-distance'),
      sliderKey: Key('${prefix}min-distance-slider'),
      icon: Icons.straighten,
      title: 'Minimum distance',
      stops: units.minDistanceStops(distanceStops),
      value: st.minDistanceM,
      label: units.sliderDistance,
      caption: 'No automatic ping until you have moved this far.',
      disabledReason: _notSendingReason,
      minLabel: units.sliderDistance(units.minDistanceStops(distanceStops).first),
      maxLabel: units.sliderDistance(units.minDistanceStops(distanceStops).last),
      enabled: sending,
      onChanged: (v) => s.updateSettings(s.settings.copyWith(minDistanceM: v)),
    ),
    SliderTile(
      key: Key('${prefix}listen-window'),
      sliderKey: Key('${prefix}listen-window-slider'),
      icon: Icons.hearing_outlined,
      title: 'Listen window',
      stops: listenStops,
      value: st.listenWindowSec,
      label: (v) => '$v s',
      caption: 'How long each ping waits for an answer.',
      disabledReason: _notSendingReason,
      minLabel: '${Settings.minListenSec} s',
      maxLabel: '${Settings.maxListenSec} s',
      enabled: sending,
      onChanged: (v) => s.updateSettings(s.settings.copyWith(listenWindowSec: v)),
    ),
  ];
}

/// An example of what goes on the air, for the preview row ("MS:" and ten characters).
String pingPreviewText() => formatPingText('k3x9m2q7ab'.substring(0, pingTagLength));

/// "214 ms" / "1.2 s".
String airtimeLabel(double ms) => ms < 1000 ? '${ms.round()} ms' : '${(ms / 1000).toStringAsFixed(1)} s';

/// Driving, first level: what goes out, and what you feel or hear. Timing and the rest are one level down
/// ([drivingAdvancedRows]); the defaults suit almost everyone.
List<Widget> wardrivingSectionRows(BuildContext context) => [
      const SettingsAnchor(id: 'send-pings', child: WardriveModePicker()),
      const SettingsAnchor(id: 'floods-on', child: FloodSwitchTile()),
      pingFeedbackRows(context),
    ];

/// Driving > Advanced ping settings: how often and how far apart, the channel, and the read-only facts in a fold.
List<Widget> drivingAdvancedRows(BuildContext context) {
  final s = AppScope.of(context);
  final st = s.settings;
  final sending = !st.discoveryMode;
  final info = s.selfInfo;
  final airMs = info == null
      ? null
      : wardrivePingAirtimeMs(radioName: info.name, sf: info.radio.sf, bwKhz: info.radio.bwKhz, cr: info.radio.cr);
  // Floods: at most one per the driver's Flood every (wardrive_engine.dart floodMinGap).
  final perMin = 60 / st.floodEverySec;
  final shareOfTime = airMs == null || !st.floodsOn ? null : 100 * airMs * perMin / (60 * 1000);
  final shown = info?.name.isNotEmpty == true ? info!.name : 'Your radio';
  final cadence = pingCadenceTiles(context);
  return [
    SettingsAnchor(id: 'interval', child: cadence[0]),
    const SettingsAnchor(id: 'floods-per-minute', child: FloodRateTile()),
    SettingsAnchor(id: 'min-distance', child: cadence[1]),
    SettingsAnchor(id: 'listen-window', child: cadence[2]),
    SettingsAnchor(
      id: 'channel',
      child: AppListTile(
        key: const Key('channel'),
        leading: const Icon(Icons.tag),
        title: const Text('Wardrive channel'),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(st.channel, key: const Key('channel-name')),
          if (s.driving) const SettingsWhyNot('Locked while driving: stop the drive to change it.'),
        ]),
        trailing: s.driving ? const Icon(Icons.lock_outline) : const Icon(Icons.chevron_right),
        onTap: s.driving
            ? null
            : () async {
                final v = await editSettingText(context,
                    title: 'Wardrive channel',
                    initial: st.channel,
                    hint: '#wardriving',
                    help: 'The channel your mesh community wardrives on.',
                    validate: (v) => v.trim().isEmpty ? 'Enter a channel name' : null);
                if (v != null) {
                  var c = v.trim();
                  if (!c.startsWith('#')) c = '#$c';
                  await s.updateSettings(st.copyWith(channel: c));
                }
              },
      ),
    ),
    SettingsAnchor(
      id: 'heard-hold',
      child: SliderTile(
        key: const Key('heard-hold'),
        sliderKey: const Key('heard-hold-slider'),
        icon: Icons.cell_tower,
        title: settingsEntry('heard-hold').title,
        stops: holdStops,
        value: st.heardHoldPings,
        label: (v) => '$v ping${v == 1 ? '' : 's'}',
        caption: 'How long a repeater stays bright after it was last heard.',
        minLabel: '1',
        maxLabel: '10',
        onChanged: (v) => s.updateSettings(s.settings.copyWith(heardHoldPings: v)),
      ),
    ),
    SettingsFold(
      id: 'ping-facts',
      icon: Icons.info_outline,
      title: 'About these pings',
      caption: 'How they work, what is sent, region rules, airtime, this drive.',
      children: [
        SettingsAnchor(
          id: 'ping-rule',
          child: AppListTile(
            key: const Key('ping-rule'),
            leading: const Icon(Icons.rule),
            title: const Text('How automatic pings work'),
            subtitle: sending
                ? const Text(automaticPingRule, key: Key('ping-rule-text'))
                : const SettingsWhyNot('Listen only sends nothing. Pick Standard or Survey to send pings.'),
          ),
        ),
        SettingsAnchor(
          id: 'ping-message',
          child: AppListTile(
            key: const Key('ping-message'),
            leading: const Icon(Icons.chat_bubble_outline),
            title: const Text('What goes on the air'),
            subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$shown: ${pingPreviewText()}', key: const Key('ping-preview')),
              const Text('Ten random characters, new for every ping. No position, nothing about you.'),
            ]),
          ),
        ),
        SettingsAnchor(id: 'region-rules', child: RegionRulesTile(state: s)),
        SettingsAnchor(id: 'flood-scope', child: FloodScopeTile(state: s)),
        SettingsAnchor(
          id: 'ping-airtime',
          child: AppListTile(
            key: const Key('ping-airtime'),
            leading: const Icon(Icons.timer_outlined),
            title: const Text('Airtime per flood'),
            subtitle: Text(
              airMs == null
                  ? 'Connect a radio to see how long one flood is on the air.'
                  : 'About ${airtimeLabel(airMs)} on air at SF${info!.radio.sf} / ${info.radio.bwKhz!.toStringAsFixed(1)} kHz for this radio, '
                      'and again for each repeat'
                      '${shareOfTime == null || !sending ? '' : '. At most ${shareOfTime.toStringAsFixed(2)}% of the time with a flood every ${turnLabel(st.floodEverySec)}'}.',
            ),
          ),
        ),
        SettingsAnchor(id: 'wardrive-counters', child: WardriveCountersTile(state: s)),
      ],
    ),
  ];
}

/// "This drive": pings sent, repeaters that heard them, observers that confirmed them.
class WardriveCountersTile extends StatefulWidget {
  final AppState state;
  const WardriveCountersTile({super.key, required this.state});
  @override
  State<WardriveCountersTile> createState() => _WardriveCountersTileState();
}

class _WardriveCountersTileState extends State<WardriveCountersTile> {
  @override
  void initState() {
    super.initState();
    // Opening the page asks the server once for the newest observer numbers (also for a drive that just ended).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.state.hasKey) widget.state.pollObservers();
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    return AppListTile(
      key: const Key('wardrive-counters'),
      leading: const Icon(Icons.fact_check_outlined),
      title: const Text('This drive'),
      subtitle: Text(driveCounterSummary(s), key: const Key('wardrive-counters-text')),
    );
  }
}

/// The counters in words. Observer numbers say where they stand: waiting for the first upload, live, or not offered.
String driveCounterSummary(AppState s) {
  if (!s.driving && s.txPingCount == 0) {
    return 'No drive running.';
  }
  if (s.settings.discoveryMode && s.driving) {
    return 'Listen only: nothing is sent. ${s.pingCount} repeater sighting${s.pingCount == 1 ? '' : 's'} recorded so far.';
  }
  final b = StringBuffer('${s.txPingCount} ping${s.txPingCount == 1 ? '' : 's'} sent, heard by repeaters ${s.heardCount} time${s.heardCount == 1 ? '' : 's'} '
      '(${s.echoCount} repeater hearing${s.echoCount == 1 ? '' : 's'}). ');
  final skipped = s.skippedPingCounts.values.fold<int>(0, (a, b) => a + b);
  if (skipped > 0) {
    b.write('$skipped held back. ');
  }
  b.write(observerLine(s));
  return b.toString().trim();
}

String observerLine(AppState s) {
  final f = s.pingFeedback;
  return switch (f.state) {
    ObserverFeedbackState.live => 'Observers confirmed ${f.confirmedPings} of ${f.answeredPings} uploaded pings.',
    ObserverFeedbackState.waiting => 'Observers: waiting for the first upload.',
    ObserverFeedbackState.unavailable => 'Observers: this server does not report them.',
    ObserverFeedbackState.noKey => 'Observers: starts once this phone is set up.',
  };
}

/// "Flood scope": the region a #wardriving flood carries, read from the radio (its saved default scope). Unscoped floods
/// reach every repeater that allows them; a scoped flood stops at repeaters that do not list that region.
class FloodScopeTile extends StatefulWidget {
  final AppState state;
  const FloodScopeTile({super.key, required this.state});
  @override
  State<FloodScopeTile> createState() => _FloodScopeTileState();
}

class _FloodScopeTileState extends State<FloodScopeTile> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.state.connected && !widget.state.driving) unawaited(widget.state.refreshFloodScope());
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    return AppListTile(
      key: const Key('flood-scope'),
      leading: const Icon(Icons.travel_explore),
      title: const Text('Flood scope'),
      subtitle: Text(
          s.wardriveRulesHere.floodScope == null
              ? floodScopeSummary(s.driveFloodScope, connected: s.connected)
              : '#${s.wardriveRulesHere.floodScope}, set by this region\'s admins. Only repeaters that carry it repeat your floods.',
          key: const Key('flood-scope-text')),
    );
  }
}

/// The flood scope in words for the settings row and the drive screen.
String floodScopeSummary(String? scope, {required bool connected}) {
  if (scope == null) {
    return connected
        ? 'Could not read it. Floods use the scope saved in the radio.'
        : 'Connect a radio to see which scope its floods carry.';
  }
  if (scope.isEmpty) {
    return 'Unscoped: any repeater that allows it repeats your floods. Set a default scope under Radio to change this.';
  }
  return '#$scope: only repeaters that carry it repeat your floods. Set under Radio.';
}

/// Listen only / Standard / Survey (wardriving plan v2 section 4). Locked while driving.
class WardriveModePicker extends StatelessWidget {
  const WardriveModePicker({super.key});

  static const hints = {
    DriveMode.listen: 'Sends nothing. Records the repeaters your radio hears.',
    DriveMode.standard: 'Pings nearby repeaters, and floods where the map has no recent result.',
    DriveMode.survey: 'Also floods roads that are already mapped. For a new area or repeater.',
  };

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final st = s.settings;
    final cur = st.discoveryMode ? DriveMode.listen : (st.survey ? DriveMode.survey : DriveMode.standard);
    const label = {DriveMode.listen: 'Listen only', DriveMode.standard: 'Standard', DriveMode.survey: 'Survey'};
    return AppListTile(
      key: const Key('send-pings'),
      leading: Icon(s.driving ? Icons.lock_outline : (cur == DriveMode.listen ? Icons.hearing_outlined : Icons.podcasts)),
      title: const Text('Wardriving mode'),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 6),
          child: SegmentedButton<DriveMode>(
            key: const Key('drive-mode-selector'),
            showSelectedIcon: false,
            segments: [
              for (final m in DriveMode.values) ButtonSegment(value: m, label: segmentLabel(label[m]!, key: Key('drive-mode-${m.name}'))),
            ],
            selected: {cur},
            onSelectionChanged: s.driving
                ? null
                : (v) => s.updateSettings(st.copyWith(discoveryMode: v.first == DriveMode.listen, survey: v.first == DriveMode.survey)),
          ),
        ),
        Text(hints[cur]!, key: const Key('drive-mode-now')),
        // The region's admins can hold floods or all pings: say it where the choice is made.
        if (cur != DriveMode.listen && s.wardriveRulesHere.forcedMode != null)
          SettingsWhyNot(
            s.wardriveRulesHere.forcedMode == ForcedMode.listen
                ? 'This region allows listening only. Nothing is sent here.'
                : 'This region allows no floods.',
            key: const Key('drive-mode-forced'),
          ),
        if (s.driving) const SettingsWhyNot('Locked while driving: stop the drive to change it.'),
      ]),
    );
  }
}

/// Floods to #wardriving on or off (Andy 2026-12-20): off = zero-hop checks and listening only. Applies at once, mid-drive too.
class FloodSwitchTile extends StatelessWidget {
  const FloodSwitchTile({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final st = s.settings;
    final sending = !st.discoveryMode;
    final tile = AppSwitchListTile(
      key: const Key('floods-on'),
      secondary: const Icon(Icons.cell_tower),
      title: Text('Floods to #${st.channel.replaceFirst('#', '')}'),
      subtitle: !sending
          ? null
          : Text(st.floodsOn
              ? 'Repeaters pass these on across the mesh.'
              : 'Off: only repeaters in direct range are asked.'),
      value: st.floodsOn && sending,
      onChanged: sending ? (v) => s.updateSettings(s.settings.copyWith(floodsOn: v)) : null,
    );
    if (sending) return tile;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      tile,
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: SettingsWhyNot('Listen only sends nothing. Pick Standard or Survey to send floods.'),
      ),
    ]);
  }
}

/// "Flood every": the shortest gap between this driver's automatic floods, 30 s to 2 min (default 30 s, two a minute, the most the
/// server allows). The region's limit can be slower.
class FloodRateTile extends StatelessWidget {
  const FloodRateTile({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final st = s.settings;
    final on = !st.discoveryMode && st.floodsOn;
    return AppListTile(
      key: const Key('floods-per-minute'),
      leading: const Icon(Icons.speed),
      title: const Text('Flood every'),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 6),
          child: SegmentedButton<int>(
            key: const Key('flood-every-selector'),
            showSelectedIcon: false,
            segments: [
              for (final v in Settings.turnStops)
                ButtonSegment(value: v, label: segmentLabel(turnLabel(v), key: Key('flood-every-$v'))),
            ],
            selected: {st.floodEverySec},
            onSelectionChanged: on ? (v) => s.updateSettings(s.settings.copyWith(floodEverySec: v.first)) : null,
          ),
        ),
        if (!on)
          SettingsWhyNot(
            st.discoveryMode
                ? 'Listen only sends nothing. Pick Standard or Survey to send floods.'
                : 'Floods are off. Turn them on in Settings › Driving.',
            textKey: const Key('floods-per-minute-now'),
          )
        else
          Text(
            st.floodEverySec <= 30
                ? 'The default. Maps the most.'
                : 'Uses less airtime, maps less.',
            key: const Key('floods-per-minute-now'),
          ),
      ]),
    );
  }
}

/// The rules of the region the phone is in (set by its admins on the website), and this driver's flood limit right now.
class RegionRulesTile extends StatelessWidget {
  final AppState state;
  const RegionRulesTile({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final s = state;
    final r = s.wardriveRulesHere;
    final c = s.wardriveCheckin;
    final where = s.currentRegionName ?? 'this area';
    final lines = <String>[
      r.forcedMode == ForcedMode.listen
          ? 'Listen only is required here: nothing is sent.'
          : r.forcedMode == ForcedMode.discovery
              ? 'Zero-hop checks only here: no floods.'
              : r.floodBudgetPerHour == 0
                  ? 'Floods are off here.'
                  : r.floodBudgetPerHour >= 120
                      ? 'At most one flood every 30 s per driver.'
                      : r.floodBudgetPerHour == 60
                          ? 'At most one flood a minute per driver.'
                          : 'At most ${r.floodBudgetPerHour} floods an hour per driver.',
      'No flood where the map has a result from the last ${r.freshnessDays} days.',
      if (r.floodScope != null) 'Floods carry the region scope #${r.floodScope}.',
      if (r.pathHashBytes != null) 'The region uses ${r.pathHashBytes}-byte path hashes.',
      if (s.driving && c != null)
        '${c.activeDrivers} driver${c.activeDrivers == 1 ? '' : 's'} active here now'
            '${c.floodInterval == null ? '' : ': your floods at most every ${_mins(c.floodInterval!)}'}.',
      if (s.driving && s.wardriveBudgetOffline) 'Offline: using the last known rules.',
    ];
    return AppListTile(
      key: const Key('region-rules'),
      leading: const Icon(Icons.policy_outlined),
      title: Text('Rules in $where'),
      subtitle: Text(lines.join(' '), key: const Key('region-rules-text')),
    );
  }

  static String _mins(Duration d) => d.inSeconds % 60 == 0 ? '${d.inMinutes} min' : '${d.inMinutes} min ${d.inSeconds % 60} s';
}
