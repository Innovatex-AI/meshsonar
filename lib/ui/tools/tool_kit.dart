// Shared pieces of the Tools screens: the page that explains "no radio" in plain words, a button with a visible cooldown,
// the airtime note, notes with an icon AND words (colour never carries meaning alone), the small map, and formatters.
// Every Tools screen is built from these so the empty / disconnected / busy / error states read the same everywhere.
import '../design/app_surfaces.dart' show PageColumn;
import '../map/map_preview.dart';
import 'dart:async';

import '../../core/time_format.dart' show relativeDuration, timeOfDay;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../radio/session.dart' show LinkState;
import '../../radio/tools/radio_tools.dart';
import '../theme.dart';
import 'tools_host.dart';
import '../../radio/protocol.dart' show AdvType;
import '../map/look_marker.dart';
import '../map/still/path_layer.dart';
import '../map/still/path_map.dart';
import '../../core/signal_scale.dart';

/// Smallest tap target (logical px).
const double kToolTarget = 48;

// ---------------------------------------------------------------- page

/// A Tools screen: app bar, safe area, and the gate: with no usable radio the body is [ToolUnavailable], never an empty
/// or half-working screen.
class ToolPage extends StatelessWidget {
  /// Key prefix: the scaffold is `tool-<id>`.
  final String id;
  final String title;
  final Widget Function(BuildContext context, ToolsHost host, RadioTools tools) builder;
  final List<Widget> Function(BuildContext context, ToolsHost host, RadioTools tools)? actions;

  /// One sentence on what the tool does, shown with the "no radio" page so the person knows what connecting gets them.
  final String? about;
  const ToolPage({super.key, required this.id, required this.title, required this.builder, this.actions, this.about});

  @override
  Widget build(BuildContext context) {
    final host = ToolsHostScope.of(context);
    return ListenableBuilder(
      listenable: host,
      builder: (context, _) {
        final tools = host.tools;
        return Scaffold(
          key: Key('tool-$id'),
          appBar: AppBar(title: Text(title), actions: tools == null ? null : actions?.call(context, host, tools)),
          body: SafeArea(child: PageColumn(child: tools == null ? ToolUnavailable(host: host, about: about) : builder(context, host, tools))),
        );
      },
    );
  }
}

/// Why a tool cannot run right now, in plain language, with the one thing to do about it.
class ToolUnavailable extends StatelessWidget {
  final ToolsHost host;
  final String? about;
  const ToolUnavailable({super.key, required this.host, this.about});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final state = host.linkState;
    // A dead end has a way out: a link that cannot run the tools offers another radio.
    final otherRadio = state == LinkState.connected;
    final (IconData icon, String title, String body, bool canConnect) = switch (state) {
      LinkState.reconnecting => (
          Icons.bluetooth_searching,
          'Getting your radio back',
          'The Bluetooth link dropped. MeshSonar is reconnecting; this screen comes back by itself.',
          false
        ),
      LinkState.connecting => (Icons.bluetooth_searching, 'Connecting', 'MeshSonar is connecting to your radio.', false),
      LinkState.handedOver => (
          Icons.swap_horiz,
          'Radio handed to another app',
          'You gave your radio to another app, so MeshSonar left it alone. Connect again to use this tool.',
          true
        ),
      LinkState.connected => (
          Icons.link_off,
          'This radio connection cannot run the tools',
          'This tool needs a MeshCore companion radio over Bluetooth. The radio connected now does not offer it.',
          false
        ),
      LinkState.disconnected => (
          Icons.bluetooth_disabled,
          'Radio not connected',
          'This tool works through your MeshCore radio. Nothing is sent to the mesh until you ask.',
          true
        ),
    };
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Gap.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            key: const Key('tool-unavailable'),
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 48, color: t.colorScheme.onSurfaceVariant),
              const SizedBox(height: Gap.m),
              Text(title, style: t.textTheme.titleLarge, textAlign: TextAlign.center),
              const SizedBox(height: Gap.s),
              Text(body, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant), textAlign: TextAlign.center),
              if (about != null) ...[
                const SizedBox(height: Gap.m),
                Text(about!, key: const Key('tool-about'), style: t.textTheme.bodyMedium, textAlign: TextAlign.center),
              ],
              if (otherRadio) ...[
                const SizedBox(height: Gap.l),
                OutlinedButton.icon(
                  key: const Key('tool-connect-other'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(kToolTarget, kToolTarget)),
                  onPressed: () => host.openConnect(context),
                  icon: const Icon(Icons.bluetooth),
                  label: const Text('Choose another radio'),
                ),
              ],
              if (canConnect) ...[
                const SizedBox(height: Gap.l),
                FilledButton.icon(
                  key: const Key('tool-connect'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(kToolTarget)),
                  onPressed: () => host.openConnect(context),
                  icon: const Icon(Icons.bluetooth),
                  label: const Text('Connect a radio'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- live updates

/// Rebuilds [builder] when any of [sources] fires (the tools' `changed` streams), at most [every] apart, so a burst of
/// packets is a few frames, not hundreds.
class ToolListener extends StatefulWidget {
  final List<Stream<void>> sources;
  final WidgetBuilder builder;
  final Duration every;
  const ToolListener({super.key, required this.sources, required this.builder, this.every = const Duration(milliseconds: 250)});
  @override
  State<ToolListener> createState() => _ToolListenerState();
}

class _ToolListenerState extends State<ToolListener> {
  final List<StreamSubscription<void>> _subs = [];
  Timer? _timer, _ages;
  bool _dirty = false;

  void _listen() {
    for (final s in widget.sources) {
      _subs.add(s.listen((_) => _poke()));
    }
  }

  void _poke() {
    if (!mounted) return;
    if (_timer != null) {
      _dirty = true;
      return;
    }
    setState(() {});
    _timer = Timer(widget.every, () {
      _timer = null;
      if (_dirty && mounted) {
        _dirty = false;
        setState(() {});
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _listen();
    // "2 min ago" moves on while nothing new comes in.
    _ages = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(ToolListener old) {
    super.didUpdateWidget(old);
    final same = old.sources.length == widget.sources.length && [for (var i = 0; i < old.sources.length; i++) identical(old.sources[i], widget.sources[i])].every((x) => x);
    if (!same) {
      for (final s in _subs) {
        s.cancel();
      }
      _subs.clear();
      _listen();
    }
  }

  @override
  void dispose() {
    _ages?.cancel();
    _timer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

// ---------------------------------------------------------------- cooldown button

/// A button that counts its own cooldown down in words ("Send local advert" -> "Wait 23 s"), disabled meanwhile. A cooldown is
/// a normal state, never an error.
class CooldownButton extends StatefulWidget {
  final String label;
  final IconData icon;

  /// Time left, or null when the action may go now.
  final Duration? Function() cooldown;
  final VoidCallback? onPressed;
  final bool busy;
  final bool filled;
  const CooldownButton({
    super.key,
    required this.label,
    required this.icon,
    required this.cooldown,
    required this.onPressed,
    this.busy = false,
    this.filled = true,
  });
  @override
  State<CooldownButton> createState() => _CooldownButtonState();
}

class _CooldownButtonState extends State<CooldownButton> {
  Timer? _t;

  void _arm() {
    _t?.cancel();
    _t = null;
    if (widget.cooldown() != null) {
      _t = Timer(const Duration(seconds: 1), () {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  static String waitText(Duration d) {
    final s = (d.inMilliseconds / 1000).ceil();
    return s >= 90 ? '${(s / 60).ceil()} min' : '$s s';
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.cooldown();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _arm();
    });
    final waiting = left != null;
    final enabled = !waiting && !widget.busy && widget.onPressed != null;
    final label = waiting ? 'Wait ${waitText(left)}' : (widget.busy ? 'Working' : widget.label);
    final icon = widget.busy
        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
        : Icon(waiting ? Icons.hourglass_bottom : widget.icon);
    final style = ButtonStyle(minimumSize: WidgetStateProperty.all(const Size(kToolTarget, kToolTarget)));
    final button = widget.filled
        ? FilledButton.icon(style: style, onPressed: enabled ? widget.onPressed : null, icon: icon, label: Text(label))
        : OutlinedButton.icon(style: style, onPressed: enabled ? widget.onPressed : null, icon: icon, label: Text(label));
    return Semantics(
      container: true,
      label: waiting ? '${widget.label}. Available again in ${waitText(left)}.' : widget.label,
      excludeSemantics: true,
      button: true,
      enabled: enabled,
      child: button,
    );
  }
}

// ---------------------------------------------------------------- notes

enum NoteKind { info, problem, good }

/// A short note with an icon and words. [kind] changes the icon and tint; the words always say what it means.
class NoteCard extends StatelessWidget {
  final NoteKind kind;
  final String text;
  final String? title;
  final Widget? trailing;
  const NoteCard(this.text, {super.key, this.kind = NoteKind.info, this.title, this.trailing});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final (IconData icon, Color bg, Color fg, String word) = switch (kind) {
      NoteKind.info => (Icons.info_outline, c.surfaceContainerHigh, c.onSurface, 'Note'),
      NoteKind.good => (Icons.check_circle_outline, c.primaryContainer, c.onPrimaryContainer, 'OK'),
      NoteKind.problem => (Icons.error_outline, c.errorContainer, c.onErrorContainer, 'Problem'),
    };
    return Semantics(
      container: true,
      label: '$word. ${title == null ? '' : '$title. '}$text',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.all(Gap.m),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Corners.small)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: fg, size: 22),
          const SizedBox(width: Gap.m),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (title != null) Text(title!, style: t.textTheme.titleSmall?.copyWith(color: fg)),
              Text(text, style: t.textTheme.bodyMedium?.copyWith(color: fg)),
            ]),
          ),
          ?trailing,
        ]),
      ),
    );
  }
}

/// "This trace uses about 0.4 s of airtime.", and once half of the hour's allowance is gone, how much is left of it.
class AirtimeNote extends StatelessWidget {
  final RadioTools tools;

  /// Estimated airtime of the action about to be taken, ms.
  final double? ms;
  final String? action;
  const AirtimeNote({super.key, required this.tools, this.ms, this.action});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final own = tools.noise.ownAirtime;
    final text = [
      if (ms != null) '${action ?? 'This'} uses about ${fmtAir(ms!)} of airtime.',
      if (ms == null || own.fractionOfCap >= 0.5) 'You have used ${fmtAir(own.lastHourMs)} of ${fmtAir(own.capMs)} this hour.',
    ].join(' ');
    return Semantics(
      container: true,
      label: 'Airtime. $text',
      excludeSemantics: true,
      child: Row(key: const Key('airtime-note'), crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.graphic_eq, size: 18, color: t.colorScheme.onSurfaceVariant),
        const SizedBox(width: Gap.s),
        Expanded(child: Text(text, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant))),
      ]),
    );
  }
}

/// A section heading (announced as a heading to a screen reader).
class ToolHeading extends StatelessWidget {
  final String text;
  const ToolHeading(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: Gap.l, bottom: Gap.s),
        child: Semantics(container: true, header: true, child: Text(text, style: Theme.of(context).textTheme.titleMedium)),
      );
}

// ---------------------------------------------------------------- signal words

/// The word for a link's SNR ([signalWord]), "Unknown" when nobody measured it.
String snrWord(double? snr) => snr == null ? 'Unknown' : signalWord(snr);

/// "+3.2 dB" / "-4.0 dB" / "unknown".
String fmtDb(double? v, {int digits = 1}) => v == null ? 'unknown' : '${v >= 0 ? '+' : '−'}${v.abs().toStringAsFixed(digits)} dB';

/// SNR text with its word: "+3.2 dB, good".
String fmtSnr(double? v) => v == null ? 'unknown' : '${fmtDb(v)}, ${snrWord(v).toLowerCase()}';

/// Airtime: "0.4 s", "36 s", "2.1 min".
String fmtAir(double ms) {
  if (ms < 1000) return '${(ms / 1000).toStringAsFixed(1)} s';
  if (ms < 100000) return '${(ms / 1000).toStringAsFixed(ms < 10000 ? 1 : 0)} s';
  return '${(ms / 60000).toStringAsFixed(1)} min';
}

/// "just now", "12 s ago", then the app's one wording ("4 min ago", "2 h ago", "3 d ago"). The radio tools keep the
/// seconds under a minute and a half: a live reading that old is worth counting.
String fmtAgo(Duration d) {
  final s = d.inSeconds;
  if (s < 5) return 'just now';
  if (s < 90) return '$s s ago';
  return relativeDuration(d);
}

/// The clock time with seconds, in the zone the app shows ("2:05:09 PM", "14:05:09" on a 24-hour phone, with "UTC"
/// under the UTC setting): Round 2 N-U8.
String fmtClock(DateTime t) => timeOfDay(t, seconds: true);

// ---------------------------------------------------------------- map

class MapPin {
  final LatLng point;

  /// Spoken label for the pin.
  final String label;

  /// The node symbol role in the person's icon set: `repeater`, `room`, `companion` (your own radio, "You"), `sensor`, `observer`.
  final String role;

  /// The colour-by fill (a link's SNR colour from [MeshSonarColors.forPing]), or null = the set's plain look.
  final Color? tint;

  /// A hop number, drawn as the path badge at the upper right of the symbol's head (look_marker.dart).
  final int? n;
  const MapPin({required this.point, required this.label, this.role = 'repeater', this.tint, this.n});
}

/// The icon set role of a MeshCore advert type (protocol.dart AdvType): chat = companion, repeater, room, sensor, else unknown.
String lookRoleOfAdvType(int type) => switch (type) {
  AdvType.chat => 'companion',
  AdvType.repeater => 'repeater',
  AdvType.room => 'room',
  AdvType.sensor => 'sensor',
  _ => 'unknown',
};

/// A tool map pin: the person's symbol for [p.role] at their Icon size, with its hop badge.
Marker toolPinMarker(MapPin p) => Marker(
      point: p.point,
      width: 44,
      height: 44,
      child: Center(child: LookMarker(role: p.role, tint: p.tint?.toARGB32(), badge: p.n)),
    );

class MapLine {
  final List<LatLng> points;
  final Color color;
  final double width;
  const MapLine(this.points, this.color, {this.width = 4});
}

/// A small non-interactive map that fits [pins] and [lines]. Tiles are the same OSM raster the other small maps use; with no
/// network the canvas colour and the lines still draw. The map itself is hidden from screen readers; [semanticLabel] says
/// what it shows and the screen lists the same facts as text.
class ToolMap extends StatelessWidget {
  /// Widget tests turn tiles off (no network).
  static bool tilesEnabled = true;

  final List<MapPin> pins;
  final List<MapLine> lines;
  final double height;
  final String semanticLabel;

  /// MAP slice 5: the numbered, named path (the ONE path layer, page `path`). Drawn instead of [pins] and [lines] when the Map
  /// Definition carries `symbols.path`; then only [pathPins] (a "You" pin) are drawn beside it, and the path key sits under the
  /// map. Without the definition's path style the map draws [pins] and [lines] exactly as build 73 did.
  final PathSpec? path;
  final List<MapPin> pathPins;
  const ToolMap({super.key, required this.pins, this.lines = const [], this.height = 220, required this.semanticLabel, this.path, this.pathPins = const []});

  @override
  Widget build(BuildContext context) {
    final m = MeshSonarColors.of(context);
    final style = path == null ? null : activePathStyle();
    if (style != null) return _pathMap(context, path!, style);
    final pts = <LatLng>[for (final p in pins) p.point, for (final l in lines) ...l.points];
    if (pts.isEmpty) {
      return Container(
        key: const Key('tool-map-empty'),
        height: height * 0.5,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(Gap.l),
        decoration: BoxDecoration(color: m.mapBackground, borderRadius: BorderRadius.circular(Corners.small)),
        child: Text(semanticLabel, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium),
      );
    }
    final fit = pts.length == 1
        ? null
        : CameraFit.bounds(bounds: LatLngBounds.fromPoints(pts), padding: const EdgeInsets.all(36), maxZoom: 15);
    return Semantics(
      container: true,
      label: semanticLabel,
      excludeSemantics: true,
      child: ClipRRect(
        key: const Key('tool-map'),
        borderRadius: BorderRadius.circular(Corners.small),
        child: SizedBox(
          height: height,
          child: MapPreview(
            center: pts.first,
            zoom: 13,
            fit: fit,
            interaction: MapPreviewInteraction.zoom,
            tiles: tilesEnabled,
            coverage: kPreviewCoverage,
            overlays: [
              if (lines.isNotEmpty)
                PolylineLayer(polylines: [
                  for (final l in lines)
                    Polyline(points: l.points, strokeWidth: l.width, color: l.color, borderStrokeWidth: 1.5, borderColor: m.linkLineCasing),
                ]),
              MarkerLayer(markers: [for (final p in pins) toolPinMarker(p)]),
            ],
          ),
        ),
      ),
    );
  }

  /// The path version of the map: the ONE path layer and its key.
  Widget _pathMap(BuildContext context, PathSpec spec, MapPathStyle style) {
    final m = MeshSonarColors.of(context);
    final pts = [...spec.points, for (final p in pathPins) p.point];
    if (pts.isEmpty) {
      return Container(
        key: const Key('tool-map-empty'),
        height: height * 0.5,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(Gap.l),
        decoration: BoxDecoration(color: m.mapBackground, borderRadius: BorderRadius.circular(Corners.small)),
        child: Text(semanticLabel, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      KeyedSubtree(
        key: const Key('tool-map'),
        child: StillPathMap(
          spec: spec,
          style: style,
          semanticLabel: semanticLabel,
          fallbackHeight: height,
          tiles: tilesEnabled,
          extraPoints: [for (final p in pathPins) p.point],
          overlays: [
            MarkerLayer(markers: [for (final p in pathPins) toolPinMarker(p)]),
          ],
        ),
      ),
      // A map of separate nodes has no hops and no lines to explain.
      if (spec.chain) const SizedBox(height: Gap.xs),
      if (spec.chain) PathKey(key: const Key('tool-map-path-key'), style: style, unplaced: spec.unplaced.length, total: spec.hops.length),
    ]);
  }
}

/// A hop number beside a path (the trace list): the same badge as the hop on the map (look_marker.dart [HopBadge]), sized to its box.
class NumberDot extends StatelessWidget {
  final int n;
  const NumberDot(this.n, {super.key});
  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, c) => Center(child: HopBadge(n, radius: (c.biggest.shortestSide.isFinite ? c.biggest.shortestSide : 28) / 2)),
      );
}
