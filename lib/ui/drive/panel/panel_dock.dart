// The dock row (72 pt) in its four states (Drive plan 4.2, 4.4, 5.2):
//   idle        status line + subtitle on the left, Start drive 148x52 at the Stop position
//   connecting  spinner + "Connecting…" / "Reconnecting…" + the radio's name, Cancel
//   driving     three elements only: hero block (repeaters that heard the last ping + time since), Ping circle (64, draining
//               ring, seconds to the next automatic ping), Stop 116x56 always labelled
//   finished    "Drive saved" + its counts (or the upload note), View report + New drive at their full text size
// Every state carries the MeshTrack button (56 x 52, 48 x 52 under 400 pt; panel_meshtrack.dart) left of its main button,
// tinted while sharing. Start, Ping and Stop are opaque 48+ pt hit boxes that never scroll.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../alerts/alerts_runtime.dart';
import '../../../app/app_state.dart';
import '../../../core/dead_area.dart' show silentPingStreak;
import '../../../core/api.dart' show Settings;
import '../../../core/model.dart';
import '../../../core/startup_location.dart' show LocationAccess;
import '../../../radio/radio_api.dart';
import '../../antenna_sheet.dart' show showAntennaSheet;
import '../../settings/drives_section.dart' show uploadSetupNote;
import '../../design/tokens.dart';
import '../drive_controls.dart' show confirmAndStopDrive, openConnect, openFinishedDriveReport, startDriveNow;
import '../radio_link_status.dart';
import '../drive_clock.dart';
import 'panel_meshtrack.dart';

/// Distinct repeaters that heard [p]. A repeater is counted once however many echoes it produced.
int heardBy(DrivePing p) => {for (final e in p.echoes) e.repeater}.length;

/// The newest transmitted ping, from a newest-first list (AppState.recentPings), or null.
DrivePing? lastTxPing(Iterable<DrivePing> newestFirst) {
  for (final p in newestFirst) {
    if (p.kind == PingKind.tx) return p;
  }
  return null;
}

/// "4 s", "1m05s": elapsed since a ping, for the hero caption.
String agoShort(Duration d) {
  final s = d.inSeconds < 0 ? 0 : d.inSeconds;
  if (s < 60) return '$s s';
  final m = s ~/ 60;
  return '${m}m${(s % 60).toString().padLeft(2, '0')}s';
}

/// Ping debounce: ignored while a ping is in flight and for 2 s after the last accepted tap (airtime protection).
class PingDebounce {
  static const Duration quiet = Duration(seconds: 2);
  DateTime? _last;

  /// True (and starts the quiet period) when a tap at [now] may send a ping.
  bool accept(DateTime now, {required bool inFlight}) {
    if (inFlight) return false;
    final l = _last;
    if (l != null && now.difference(l) < quiet) return false;
    _last = now;
    return true;
  }
}

class DriveDock extends StatelessWidget {
  final AppState state;

  /// Called for a Ping tap that passed the debounce; the owner may inject a fake in tests.
  final Future<void> Function()? onPing;
  final PingDebounce debounce;
  const DriveDock({super.key, required this.state, required this.debounce, this.onPing});

  /// Text scale at which the dock becomes two rows (plan 4.13, 4.20).
  static bool isAx(BuildContext context) => MediaQuery.textScalerOf(context).scale(16) / 16 >= 2.0;

  @override
  Widget build(BuildContext context) {
    // The radio link (connecting, automatic reconnect after launch) changes this row; AppState alone does not tell about the latter.
    return ListenableBuilder(listenable: RadioLinkStatus.listenable(state), builder: _row);
  }

  Widget _row(BuildContext context, Widget? _) {
    final s = state;
    final ax = isAx(context);
    final link = RadioLinkStatus.of(s);
    final Widget row;
    if (s.driving) {
      row = _DrivingDock(state: s, debounce: debounce, onPing: onPing, ax: ax);
    } else if (link.working) {
      row = _ConnectingDock(state: s, link: link, ax: ax);
    } else if (s.lastFinishedSessionId != null) {
      row = _FinishedDock(state: s, sessionId: s.lastFinishedSessionId!, ax: ax);
    } else {
      row = _IdleDock(state: s, ax: ax);
    }
    // The 300 pt side card of a landscape phone: tighter margins; the hero caption scales down instead of overflowing.
    return LayoutBuilder(
      builder: (context, box) => Padding(padding: EdgeInsets.symmetric(horizontal: box.maxWidth < 340 ? 12 : Layout.screenMargin), child: row),
    );
  }
}

/// Dock status text at most 1.3x so the line never clips (the full sentence is Medium's first row).
Widget _dockText(BuildContext context, Widget child) =>
    MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3)), child: child);

// ------------------------------------------------------------------------------------------------ idle

class _IdleDock extends StatelessWidget {
  final AppState state;
  final bool ax;
  const _IdleDock({required this.state, this.ax = false});

  @override
  Widget build(BuildContext context) {
    final s = state;
    final t = Theme.of(context);
    final c = AppColors.fromTheme(t);
    final busy = s.busy || s.connecting;
    // Idle table (plan 4.20, simplified in build 76): not connected -> "Not connected" + Connect radio, and nothing else (the
    // old second line "Connect your radio to begin" repeated the button and was cut off on every iPhone narrower than a
    // Pro Max); after the automatic reconnect gave up the second line says "Could not reach <radio>". Location off ->
    // "Location is off for MeshSonar" (Start disabled; the strip above carries Allow location / Open Settings).
    final locationOff = s.locationNote != null;
    // Build 76: the lines are short enough for the 130 pt an iPhone SE leaves them ("Location is off for MeshSonar" and
    // "Set your antenna first (open the panel)" were cut off), and the antenna line opens the antenna sheet itself.
    // Build 77 (round 5 decision 4): the antenna no longer blocks Start, so a radio that was never set up reads "Ready" with
    // "Antenna not set" under it (a tap opens the sheet); Start records "Don't know". 128 check: "Antenna not set · tap to set"
    // was cut off ("tap to...") on an iPhone 18 Pro, so the line is the action itself, "Set your antenna" (fits the SE's 130 pt).
    final String title = !s.connected ? RadioLinkStatus.of(s).statusLabel : (locationOff ? 'Location is off' : 'Ready');
    final String? sub = !s.connected
        ? RadioLinkStatus.detailOf(s)
        : (locationOff ? 'Allow it to start' : (s.needsAntennaSetup ? 'Set your antenna' : s.connectionLabel));
    final antennaTap = s.connected && s.needsAntennaSetup && !locationOff;
    Widget text = _dockText(
      context,
      Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(title, key: const Key('status-line'), maxLines: 1, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          ),
          if (sub != null) ...[
            const SizedBox(height: 2),
            Text(sub, key: const Key('dock-subtitle'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: antennaTap ? c.accent : c.textMuted)),
          ],
        ],
      ),
    );
    if (antennaTap) {
      text = Semantics(
        button: true,
        label: 'Set up this radio\'s antenna',
        excludeSemantics: true,
        onTap: () => showAntennaSheet(context),
        child: GestureDetector(
          key: const Key('dock-antenna-setup'),
          behavior: HitTestBehavior.opaque,
          onTap: () => showAntennaSheet(context),
          child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 44), child: Align(alignment: Alignment.centerLeft, heightFactor: 1, child: text)),
        ),
      );
    }
    final button = _StartStopButton(state: s, busy: busy, fullWidth: ax);
    if (ax) {
      return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        SizedBox(height: 64, child: Row(children: [Expanded(child: Align(alignment: Alignment.centerLeft, child: text)), const MeshTrackDockButton()])),
        button,
      ]);
    }
    return Row(children: [Expanded(child: text), const MeshTrackDockButton(), const SizedBox(width: 8), button]);
  }
}

/// Start is disabled with a reason when the phone cannot place pings at all (denied / not asked); approximate still starts, the strip warns.
bool _locationUsable(AppState s) => s.locationNote == null || s.locationAccess == LocationAccess.approximate;

/// Start drive / Connect radio (idle) or Stop (driving): the one button at the thumb corner. 148x52 idle, 116x56 driving.
class _StartStopButton extends StatelessWidget {
  final AppState state;
  final bool busy;
  final bool fullWidth;
  const _StartStopButton({required this.state, required this.busy, this.fullWidth = false});

  @override
  Widget build(BuildContext context) {
    final s = state;
    final t = Theme.of(context);
    final driving = s.driving;
    final link = RadioLinkStatus.of(s);
    final dark = t.brightness == Brightness.dark;
    final stopBg = dark ? const Color(0xFFFF8A80) : t.colorScheme.error;
    final stopFg = dark ? const Color(0xFF2A0A08) : t.colorScheme.onError;
    return SizedBox(
      width: fullWidth ? double.infinity : (driving ? 116 : 148),
      height: fullWidth || driving ? 56 : 52,
      child: FilledButton(
        key: const Key('start-stop'),
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          backgroundColor: driving ? stopBg : null,
          foregroundColor: driving ? stopFg : null,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          minimumSize: const Size(0, 52),
        ),
        // The antenna question no longer blocks Start (round 5 decision 4): startDriveNow records "Don't know".
        onPressed: busy || (!driving && s.connected && s.locationNote != null && !_locationUsable(s))
            ? null
            : () async {
                if (driving) {
                  await confirmAndStopDrive(context, s);
                } else if (!s.connected) {
                  openConnect(context);
                } else {
                  await startDriveNow(s);
                }
              },
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (driving)
                const Icon(Icons.stop_rounded, size: 22)
              else if (s.connected)
                const Icon(Icons.play_arrow_rounded, size: 22)
              else
                link.leading(context, size: 22, color: IconTheme.of(context).color),
              const SizedBox(width: 6),
              Text(driving ? 'Stop' : link.label, maxLines: 1, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------------ connecting

/// Wireframe B: spinner + "Connecting…" / "Reconnecting…" (the one wording, [RadioLinkStatus]), the radio's name under it, and a
/// Cancel text button that returns to idle with no confirmation. It sits in the Dock like every other state: it never changes
/// the detent and never covers the map. Build 76: the second line is the radio's name (it was "Looking for GPS - step outside
/// if indoors" while connecting, which is not what a radio connect does and never fitted the row), and the words stay on one
/// line (two lines overflowed the 72 pt row at large text).
class _ConnectingDock extends StatelessWidget {
  final AppState state;
  final RadioLinkStatus link;
  final bool ax;
  const _ConnectingDock({required this.state, required this.link, this.ax = false});

  void _cancel() {
    state.cancelConnect();
    AlertsHost.runtime.value?.reconnect?.cancel();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.fromTheme(Theme.of(context));
    final String? sub = RadioLinkStatus.detailOf(state);
    final text = _dockText(
      context,
      Row(children: [
        link.leading(context, size: 18, color: c.accent),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(link.label, key: const Key('status-line'), maxLines: 1, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              ),
              if (sub != null) Text(sub, key: const Key('dock-subtitle'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: c.textMuted)),
            ],
          ),
        ),
      ]),
    );
    final cancel = Semantics(
      button: true,
      label: 'Cancel connecting',
      excludeSemantics: true,
      onTap: _cancel,
      child: GestureDetector(
        key: const Key('connect-cancel'),
        behavior: HitTestBehavior.opaque,
        onTap: _cancel,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 72),
          // Looks like the button it is (build 76; it was bare accent text).
          child: DecoratedBox(
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: c.outline, width: 1.5)),
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: Center(widthFactor: 1, child: Text('Cancel', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: c.accent)))),
          ),
        ),
      ),
    );
    if (ax) {
      return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        SizedBox(height: 72, child: Row(children: [Expanded(child: Align(alignment: Alignment.centerLeft, child: text)), const MeshTrackDockButton()])),
        SizedBox(height: 56, child: cancel),
      ]);
    }
    return Row(children: [Expanded(child: text), const MeshTrackDockButton(), const SizedBox(width: 8), cancel]);
  }
}

// ------------------------------------------------------------------------------------------------ finished

class _FinishedDock extends StatelessWidget {
  final AppState state;
  final String sessionId;
  final bool ax;
  const _FinishedDock({required this.state, required this.sessionId, this.ax = false});

  static const TextStyle _titleStyle = TextStyle(fontSize: 17, fontWeight: FontWeight.w600);
  static const TextStyle _buttonStyle = TextStyle(fontSize: 15, fontWeight: FontWeight.w600);
  static const double _buttonPad = 12;

  @override
  Widget build(BuildContext context) {
    final s = state;
    final c = AppColors.fromTheme(Theme.of(context));
    final heard = s.heardCount, total = s.pingCount;
    final counts = total == 0 ? 'No pings this drive' : '$total ${total == 1 ? 'ping' : 'pings'}, $heard heard';
    // Round 5 O5: drives wait on a phone that has no driver key yet; the row says so instead of the counts.
    final note = uploadSetupNote(s);
    final sub = note ?? counts;
    void report() => openFinishedDriveReport(context, sessionId);
    final VoidCallback? next = s.busy ? null : () => s.connected ? startDriveNow(s) : openConnect(context);
    final nextLabel = s.connected ? 'New drive' : 'Connect radio';
    if (ax) {
      final text = _dockText(
        context,
        Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Drive saved', key: Key('status-line'), maxLines: 1, overflow: TextOverflow.ellipsis, style: _titleStyle),
            const SizedBox(height: 2),
            Text(sub, key: const Key('dock-subtitle'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: c.textMuted)),
          ],
        ),
      );
      return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        SizedBox(height: 64, child: Row(children: [Expanded(child: Align(alignment: Alignment.centerLeft, child: text)), const MeshTrackDockButton()])),
        Row(children: [
          Expanded(child: SizedBox(height: 56, child: OutlinedButton(key: const Key('view-report'), onPressed: report, child: const Text('View report', maxLines: 1)))),
          const SizedBox(width: 8),
          Expanded(child: SizedBox(height: 56, child: FilledButton(key: const Key('start-stop'), onPressed: next, child: Text(nextLabel, maxLines: 1)))),
        ]),
      ]);
    }
    // Build 77 (Round 1 F7): nothing in this row shrinks its text any more (the labels were scaled down to fit, visibly tight
    // on an iPhone SE). The two buttons keep their words at the dock's text size; the LEFT text gives way instead, by
    // measuring what is left of the row: "Drive saved" over the counts (two lines) > "Drive saved" stacked on two lines >
    // "Report" for "View report" (the 300 pt landscape card). Should even that not fit (very large text on a narrow card),
    // a button's words wrap to a second line; they are never scaled down. The words and counts are always in the VoiceOver
    // label. MeshTrack stays (it is the "you are sharing" indicator).
    return _dockText(
      context,
      LayoutBuilder(builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context);
        double w(String t, TextStyle st) {
          final p = TextPainter(text: TextSpan(text: t, style: st), maxLines: 1, textDirection: TextDirection.ltr, textScaler: scaler)..layout();
          final out = p.width;
          p.dispose();
          return out;
        }

        final mt = (MeshTrackDockButton.compactFor(context) ? MeshTrackDockButton.compactWidth : MeshTrackDockButton.width) + 8;
        double buttonW(String label) => w(label, _buttonStyle) + 2 * _buttonPad + 2;
        double buttonsFor(String report) => buttonW(report) + buttonW(nextLabel) + 8 + 8;
        final full = w('Drive saved', _titleStyle);
        final word = [w('Drive', _titleStyle), w('saved', _titleStyle)].reduce((a, b) => a > b ? a : b);
        final reportLabel = box.maxWidth - mt - buttonsFor('View report') >= word ? 'View report' : 'Report';
        final room = box.maxWidth - mt - buttonsFor(reportLabel);
        // Not even the shorter row fits: the buttons share what is left and wrap their words instead of overflowing.
        final squeezed = room < 0;
        final oneLine = room >= full;
        final text = Semantics(
          container: true,
          label: 'Drive saved. $sub',
          excludeSemantics: true,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Stacks to two lines ("Drive" / "saved") when the row is narrow.
              Text('Drive saved', key: const Key('status-line'), maxLines: oneLine ? 1 : 2, overflow: TextOverflow.ellipsis, style: _titleStyle.copyWith(height: 1.15)),
              if (oneLine) ...[
                const SizedBox(height: 2),
                // Two lines when needed ("12 pings," / "8 heard"), never cut.
                Text(sub, key: const Key('dock-subtitle'), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, height: 1.15, color: c.textMuted)),
              ],
            ],
          ),
        );
        ButtonStyle pad(ButtonStyle? base) => (base ?? const ButtonStyle()).copyWith(
              minimumSize: const WidgetStatePropertyAll(Size(0, 52)),
              padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: _buttonPad)),
            );
        Widget fit(Widget b) => squeezed ? Flexible(child: b) : b;
        return Row(
          children: [
            if (squeezed) Flexible(child: text) else Expanded(child: text),
            const MeshTrackDockButton(),
            const SizedBox(width: 8),
            fit(SizedBox(
              height: 52,
              child: OutlinedButton(
                key: const Key('view-report'),
                style: pad(OutlinedButton.styleFrom()),
                onPressed: report,
                child: Text(reportLabel, maxLines: squeezed ? 2 : 1, softWrap: squeezed, textAlign: TextAlign.center, style: _buttonStyle),
              ),
            )),
            const SizedBox(width: 8),
            fit(SizedBox(
              height: 52,
              child: FilledButton(
                key: const Key('start-stop'),
                style: pad(FilledButton.styleFrom()),
                onPressed: next,
                child: Text(nextLabel, maxLines: squeezed ? 2 : 1, softWrap: squeezed, textAlign: TextAlign.center, style: _buttonStyle),
              ),
            )),
          ],
        );
      }),
    );
  }
}

// ------------------------------------------------------------------------------------------------ driving

class _DrivingDock extends StatelessWidget {
  final AppState state;
  final PingDebounce debounce;
  final Future<void> Function()? onPing;
  final bool ax;
  const _DrivingDock({required this.state, required this.debounce, this.onPing, this.ax = false});

  @override
  Widget build(BuildContext context) {
    final s = state;
    final discovery = s.settings.discoveryMode;
    if (ax) {
      // Row 1: hero (1.3x) + Ping; row 2: Stop full width, 56 pt (dock 152 with the grabber row).
      return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        SizedBox(
          height: 72,
          child: Row(children: [
            Expanded(child: DockHero(state: s)),
            if (!discovery) PingCircle(state: s, debounce: debounce, onPing: onPing),
            const MeshTrackDockButton(gap: 12),
          ]),
        ),
        _StartStopButton(state: s, busy: s.busy, fullWidth: true),
      ]);
    }
    return Row(
      children: [
        Expanded(child: DockHero(state: s)),
        if (!discovery) ...[
          const SizedBox(width: 12),
          PingCircle(state: s, debounce: debounce, onPing: onPing),
        ],
        const MeshTrackDockButton(),
        // Stop is the largest target in the row (116 x 56, build 76; it was 104 x 52) and stands 14 pt clear of its neighbour.
        const SizedBox(width: 14),
        _StartStopButton(state: s, busy: s.busy),
      ],
    );
  }
}

/// Left of the driving dock: the number of repeaters that heard the last ping (34 pt), its caption and the time since.
class DockHero extends StatefulWidget {
  final AppState state;
  const DockHero({super.key, required this.state});
  @override
  State<DockHero> createState() => _DockHeroState();
}

class _DockHeroState extends State<DockHero> with DriveClock {
  // The 1 s clock exists only while a drive runs, this is visible and the app is in front (DriveClock).

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    wantClock(s.driving);
    final c = AppColors.fromTheme(Theme.of(context));
    final last = lastTxPing(s.recentPings);
    final scale = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    if (last == null) {
      return MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: scale),
        child: Semantics(
          label: 'Listening, no ping yet',
          excludeSemantics: true,
          child: Text('Listening', key: const Key('dock-hero-listening'), maxLines: 1, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: c.textPrimary)),
        ),
      );
    }
    final n = heardBy(last);
    final none = n == 0;
    final ago = agoShort(s.services.clock().toUtc().difference(last.ts.toUtc()));
    final streak = silentPingStreak(s.drivePings);
    final color = none ? c.warning : c.textPrimary;
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: scale),
      child: Semantics(
        label: none ? 'No repeater heard the last ping, $ago ago' : '$n ${n == 1 ? 'repeater' : 'repeaters'} heard the last ping, $ago ago',
        value: s.heardPercent == null ? null : '${s.heardCount} of ${s.pingCount} pings heard',
        excludeSemantics: true,
        // The bigger figures scale down as one block on a narrow or large-text Dock, never overflow.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('$n', key: const Key('dock-hero'), style: TextStyle(fontSize: 38, height: 1.0, fontWeight: FontWeight.w600, color: color, fontFeatures: const [FontFeature.tabularFigures()])),
                if (streak >= 5) ...[const SizedBox(width: 4), Icon(Icons.warning_amber_rounded, key: const Key('dock-hero-streak'), size: 18, color: c.warning)],
              ],
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(none ? 'No echo · $ago' : 'heard · $ago', key: const Key('dock-hero-caption'), maxLines: 1, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: none ? c.warning : c.textPrimary)),
            ),
          ],
        ),
        ),
      ),
    );
  }
}

/// The Ping button: 64 pt circle, a 4 pt ring that drains between automatic pings, the seconds to the next one. Tap = ping now,
/// ignored while a ping is in flight and for 2 s after a tap.
class PingCircle extends StatefulWidget {
  final AppState state;
  final PingDebounce debounce;
  final Future<void> Function()? onPing;
  const PingCircle({super.key, required this.state, required this.debounce, this.onPing});
  @override
  State<PingCircle> createState() => _PingCircleState();
}

class _PingCircleState extends State<PingCircle> with DriveClock {
  // The 1 s clock exists only while a drive runs, this is visible and the app is in front (DriveClock).

  void _tap() {
    final s = widget.state;
    if (!widget.debounce.accept(s.services.clock(), inFlight: s.pinging || s.busy)) return;
    final f = widget.onPing;
    if (f != null) {
      f();
    } else {
      s.pingNow();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    wantClock(s.driving);
    final t = Theme.of(context);
    final c = AppColors.fromTheme(t);
    final st = s.status;
    final interval = Settings.pingStepSec; // automatic pings take 15 s turns
    final now = s.services.clock();
    int? secs;
    var distanceWait = false;
    if (st.waitingFor == PingWait.gps || (st.waitingFor == PingWait.distance && (st.metresToGo ?? 0) > 0)) {
      distanceWait = true;
    } else if (st.nextPingAt != null) {
      final v = (st.nextPingAt!.difference(now).inMilliseconds / 1000).ceil();
      if (v > 0) secs = v.clamp(0, 999);
    }
    final frac = secs == null || interval <= 0 ? 0.0 : (secs / interval).clamp(0.0, 1.0);
    final canPing = !s.pinging && !s.busy;
    final label = distanceWait
        ? 'Ping now. Next automatic ping waits for ${st.waitingFor == PingWait.gps ? 'GPS' : 'distance'}'
        : (secs == null ? 'Ping now' : 'Ping now. Next automatic ping in $secs seconds');
    return Semantics(
      button: true,
      enabled: canPing,
      label: label,
      excludeSemantics: true,
      onTap: canPing ? _tap : null,
      child: GestureDetector(
        key: const Key('ping-now'),
        behavior: HitTestBehavior.opaque,
        onTap: _tap,
        child: SizedBox(
          width: 64,
          height: 64,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(size: const Size(64, 64), painter: _RingPainter(frac: s.pinging ? 1.0 : frac, color: canPing ? c.accent : c.outline, track: c.outline.withValues(alpha: 0.3))),
              s.pinging
                  ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: c.accent))
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.wifi_tethering, size: 20, color: canPing ? c.accent : c.textMuted),
                        SizedBox(
                          width: 28,
                          height: 16,
                          child: Center(
                            child: Text(
                              distanceWait ? '' : (secs?.toString() ?? ''),
                              key: const Key('next-ping-seconds'),
                              maxLines: 1,
                              textScaler: TextScaler.noScaling,
                              style: TextStyle(fontSize: 13, color: c.textMuted, fontFeatures: const [FontFeature.tabularFigures()]),
                            ),
                          ),
                        ),
                      ],
                    ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double frac;
  final Color color, track;
  _RingPainter({required this.frac, required this.color, required this.track});
  @override
  void paint(Canvas canvas, Size size) {
    const w = 4.0;
    final rect = (Offset.zero & size).deflate(w / 2);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, math.pi * 2, false, p..color = track);
    if (frac > 0) canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * frac, false, p..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter o) => o.frac != frac || o.color != color || o.track != track;
}
