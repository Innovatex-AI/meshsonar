// Tools > Conditions (build 92): will radio reach further than usual tonight? The LoRa Lab's tropospheric outlook for where
// you are (the phone, else the region you view): now, the next hours, last night's long links and how well the outlook has
// matched what our observers heard. Reads the site's public conditions endpoint (lib/core/conditions_api.dart); needs the
// internet, not the radio.
//
// Keys: 'tool-conditions', 'conditions-now', 'conditions-hour-<i>', 'conditions-last-night', 'conditions-unavailable',
// 'conditions-retry'.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/conditions_api.dart';
import '../../core/region_dataset_fetch.dart' show RegionFetch;
import '../../core/startup_location.dart' show MapStartKind;
import '../../core/time_format.dart' as tf;
import '../app.dart';
import '../design/adaptive_tiles.dart';
import '../design/app_surfaces.dart' show PageColumn, showAppToast;
import '../map/look_marker.dart';
import '../map/map_preview.dart';
import '../region/region_switcher.dart' show showRegionSwitcher;
import '../widgets.dart' show EmptyState, StatStrip, StatTile;
import 'tool_kit.dart' show ToolMap;

/// Tests replace it.
ConditionsApi Function(String baseUrl) conditionsApiFactory = (b) => ConditionsApi(b);

/// The picture for a frame URL. Tests replace it (no network).
ImageProvider Function(Uri url) conditionsFrameImage = (u) => NetworkImage(u.toString());

class ConditionsScreen extends StatefulWidget {
  /// Where to ask about; null = the phone, else the viewed region's centre.
  final ({double lat, double lon})? at;
  final DateTime Function() now;

  /// The server; null = the app's server setting.
  final String? baseUrl;
  const ConditionsScreen({super.key, this.at, this.now = DateTime.now, this.baseUrl});

  @override
  State<ConditionsScreen> createState() => _ConditionsScreenState();
}

class _ConditionsScreenState extends State<ConditionsScreen> {
  RegionFetch<Conditions>? _res;
  ConditionsIndex? _index;
  ConditionsApi? _api;
  ({double lat, double lon})? _at;
  bool _loading = false;
  String _where = '';
  _LabTab _tab = _LabTab.forecast;
  bool _allHours = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_res == null && !_loading) _load();
  }

  ({double lat, double lon})? _spot() {
    if (widget.at != null) {
      _where = 'this spot';
      return widget.at;
    }
    final s = AppScope.read(context);
    final m = s.mapStart;
    // The middle of the whole network is nobody's place.
    if (m.kind != MapStartKind.phone && m.kind != MapStartKind.region || m.lat == null || m.lon == null) return null;
    _where = m.kind == MapStartKind.phone ? 'where you are' : (s.viewingRegion?.name ?? 'your region');
    return (lat: m.lat!, lon: m.lon!);
  }

  Future<void> _load() async {
    final spot = _spot();
    if (spot == null) {
      setState(() => _res = const RegionFetch.fail('Turn on location, or choose a region, to see conditions near you.'));
      return;
    }
    setState(() => _loading = true);
    final api = _api = conditionsApiFactory(widget.baseUrl ?? AppScope.read(context).settings.serverUrl);
    _at = spot;
    final rs = await Future.wait([api.fetch(spot.lat, spot.lon), api.fetchIndex()]);
    if (!mounted) return;
    setState(() {
      final fresh = rs[0] as RegionFetch<Conditions>;
      // A failed refresh leaves the forecast that is there and says so.
      if (fresh.data == null && _res?.data != null) {
        _loading = false;
        showAppToast(context, 'Could not refresh. ${fresh.error ?? 'Try again in a moment.'}');
        return;
      }
      _res = fresh;
      // The map is extra: without the index the page still shows the numbers.
      _index = (rs[1] as RegionFetch<ConditionsIndex>).data;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = _res;
    return Scaffold(
      key: const Key('tool-conditions'),
      appBar: AppBar(title: const Text('Propagation Lab')),
      body: SafeArea(
        child: PageColumn(child: r == null || (_loading && r.data == null)
            ? const Center(child: CircularProgressIndicator.adaptive())
            : r.data == null
                ? _unavailable(context, r)
                : RefreshIndicator.adaptive(onRefresh: _load, child: _body(context, r.data!))),
      ),
    );
  }

  Widget _unavailable(BuildContext context, RegionFetch<Conditions> r) {
    final msg = r.notFound ? 'Conditions aren\'t published for this area yet.' : r.error ?? 'Conditions aren\'t available right now.';
    final offline = _at != null && r.error?.startsWith('No connection') == true;
    return Center(
      key: const Key('conditions-unavailable'),
      child: EmptyState(
        icon: offline ? Icons.cloud_off : Icons.waves,
        title: offline ? 'No connection' : 'No forecast to show',
        body: offline ? 'The Propagation Lab needs the internet. Connect, then tap Try again.' : msg,
        action: _at == null
            ? FilledButton(
                key: const Key('conditions-region'),
                onPressed: () async {
                  await showRegionSwitcher(context);
                  if (mounted) await _load();
                },
                child: const Text('Choose a region'),
              )
            : FilledButton.icon(key: const Key('conditions-retry'), onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Try again')),
      ),
    );
  }

  Widget _body(BuildContext context, Conditions c) {
    final t = Theme.of(context);
    final now = widget.now().toUtc();
    final cur = c.hourAt(now);
    final ahead = c.ahead(now);
    final best = c.bestAhead(now);
    final band = c.band;
    // The site's tabs (meshsonar.com/propagation, Dec 9 2026): the top card and figures stay, each tab holds one part.
    final List<Widget> tab = switch (_tab) {
      _LabTab.forecast => [
          if (best != null && best.outlook > (cur?.outlook ?? 0))
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, 0),
              child: Text('Best ahead: ${hourOutlook(best).word.toLowerCase()} ${_dayHour(best.t, now, sentence: true)}.', style: t.textTheme.bodyMedium),
            ),
          if (_index != null && _api != null && _index!.drawable.isNotEmpty) ...[
            _heading('Map'),
            ConditionsMap(index: _index!, api: _api!, at: _at, now: now),
          ],
          if (ahead.isNotEmpty) ...[
            _heading('Next hours'),
            for (var i = 0; i < (_allHours ? ahead.length : math.min(12, ahead.length)); i++)
              _HourRow(key: Key('conditions-hour-$i'), hour: ahead[i], band: band, now: now),
            if (!_allHours && ahead.length > 12)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Gap.s),
                  child: TextButton(key: const Key('conditions-all-hours'), onPressed: () => setState(() => _allHours = true), child: Text('Show all ${ahead.length} hours')),
                ),
              ),
          ],
        ],
      _LabTab.links => [
          _heading('Long links last night'),
          if (c.lastNightNote != null)
            Padding(padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.xs), child: Text(_sentence(c.lastNightNote!), style: t.textTheme.bodySmall)),
          if (c.lastNight.isEmpty)
            Padding(
              key: const Key('conditions-no-links'),
              padding: const EdgeInsets.symmetric(horizontal: Gap.l),
              child: Text('No long links (${AppScope.unitsOf(context).about(50000)} and up) were decoded near here last night.', style: t.textTheme.bodyMedium),
            ),
          for (final l in c.lastNight.take(10))
            AppListTile(
              key: l == c.lastNight.first ? const Key('conditions-last-night') : null,
              title: Text(AppScope.unitsOf(context).distance(l.km * 1000.0)),
              subtitle: Text([if (l.region != null) l.region!, if (l.hour != null) tf.hourLabel(l.hour!.toLocal())].join(', ')),
            ),
          if (c.liftNight != null && c.scoredPairs != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.l, 0),
              child: Text('Checked against ${c.scoredPairs} pairs of radios: on nights with a better outlook, long links were heard ${c.liftNight!.toStringAsFixed(2)} times as often.',
                  style: t.textTheme.bodySmall),
            ),
        ],
      _LabTab.balloon => [_BalloonSection(api: _api, at: _at, hours: c.hours, where: _where)],
      _LabTab.how => [
          if (cur != null) ...[
            _heading('How it is worked out'),
            ConditionsMath(hour: cur, band: band),
          ],
          _heading('About this outlook'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.l),
            child: Text(_about(c), style: t.textTheme.bodySmall),
          ),
        ],
    };
    return ListView(
      padding: const EdgeInsets.only(bottom: Gap.xl),
      children: [
        if (cur != null) _NowCard(hour: cur, band: band, where: _where, far: c.ductRuleFar),
        _Figures(c: c, cur: cur, now: now),
        Padding(
          padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.l, 0),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<_LabTab>(
              key: const Key('conditions-tabs'),
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                selectedBackgroundColor: t.colorScheme.primaryContainer,
                selectedForegroundColor: t.colorScheme.onPrimaryContainer,
                visualDensity: VisualDensity.compact,
              ),
              segments: [
                for (final (v, label) in const [
                  (_LabTab.forecast, 'Forecast'),
                  (_LabTab.links, 'Links'),
                  (_LabTab.balloon, 'Balloon'),
                  (_LabTab.how, 'How'),
                ])
                  ButtonSegment(value: v, label: FittedBox(fit: BoxFit.scaleDown, child: Text(label, key: Key('conditions-tab-${v.name}'), maxLines: 1))),
              ],
              selected: {_tab},
              onSelectionChanged: (v) => setState(() => _tab = v.first),
            ),
          ),
        ),
        ...tab,
      ],
    );
  }

  static Widget _heading(String text) => Builder(
        builder: (context) => Padding(
          padding: const EdgeInsets.fromLTRB(Gap.l, Gap.l, Gap.l, Gap.xs),
          child: Semantics(header: true, child: Text(text, style: Theme.of(context).textTheme.titleMedium)),
        ),
      );

  static String _sentence(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}${s.endsWith('.') ? '' : '.'}';

  String _about(Conditions c) {
    final parts = <String>[
      'k is the effective earth-radius factor: 1.33 is standard air, higher bends signals further over the horizon. A duct traps the signal in a layer and can carry it hundreds of miles.',
      if (c.generated != null) 'Updated ${tf.relativeTime(c.generated)}.',
      ?c.attribution,
    ];
    return parts.join(' ');
  }
}

enum _LabTab { forecast, links, balloon, how }

/// The site's figures row (meshsonar.com/propagation): radio horizon now against normal air, the best hour in the next 48 h,
/// and last night's long links. Units follow the phone.
class _Figures extends StatelessWidget {
  final Conditions c;
  final ConditionsHour? cur;
  final DateTime now;
  const _Figures({required this.c, required this.cur, required this.now});

  @override
  Widget build(BuildContext context) {
    final units = AppScope.unitsOf(context);
    final k = cur?.k;
    final in48 = [for (final h in c.ahead(now)) if (h.t.isBefore(now.add(const Duration(hours: 48)))) h];
    ConditionsHour? peak;
    for (final h in in48) {
      if (peak == null || h.outlook > peak.outlook) peak = h;
    }
    final longest = c.lastNight.isEmpty ? null : c.lastNight.first.km;
    return Padding(
      key: const Key('conditions-figures'),
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.l, 0),
      child: Column(children: [
        StatStrip(tiles: [
          StatTile(
            label: 'Horizon, normal ${units.distance(horizonM(4 / 3))}',
            value: k == null ? '—' : units.distance(horizonM(k)),
            valueKey: const Key('conditions-fig-horizon'),
          ),
          StatTile(
            label: peak == null ? 'Best in 48 h' : 'Best in 48 h, ${_dayHour(peak.t, now)}',
            value: peak == null ? '—' : '${peak.outlook}/10',
            valueKey: const Key('conditions-fig-best'),
          ),
        ]),
        const SizedBox(height: Gap.s),
        StatStrip(tiles: [
          StatTile(label: 'Long links last night', value: '${c.lastNight.length}', valueKey: const Key('conditions-fig-links')),
          StatTile(label: 'Longest', value: longest == null ? '—' : units.distance(longest * 1000.0), valueKey: const Key('conditions-fig-longest')),
        ]),
      ]),
    );
  }
}

/// The newest weather balloon near the spot (the site's BalloonPanel, words for words, heights in feet): what it measured,
/// and the model's sharpest layer for the same hour beside it.
class _BalloonSection extends StatefulWidget {
  final ConditionsApi? api;
  final ({double lat, double lon})? at;
  final List<ConditionsHour> hours;
  final String where;
  const _BalloonSection({required this.api, required this.at, required this.hours, required this.where});

  @override
  State<_BalloonSection> createState() => _BalloonSectionState();
}

class _BalloonSectionState extends State<_BalloonSection> {
  static final Map<String, (DateTime, Future<RegionFetch<Sonde>>)> _cache = {};
  Future<RegionFetch<Sonde>>? _f;

  @override
  void initState() {
    super.initState();
    final api = widget.api, at = widget.at;
    if (api == null || at == null) return;
    final key = '${at.lat.toStringAsFixed(1)},${at.lon.toStringAsFixed(1)}';
    final kept = _cache[key];
    // Balloons go up twice a day: an hour old is fresh. A read that failed is not kept.
    if (kept != null && DateTime.now().difference(kept.$1) < const Duration(hours: 1)) {
      _f = kept.$2;
      return;
    }
    final f = _f = api.fetchSonde(at.lat, at.lon);
    _cache[key] = (DateTime.now(), f);
    f.then((r) {
      if (r.data == null && !r.notFound && identical(_cache[key]?.$2, f)) _cache.remove(key);
    }, onError: (_) {
      _cache.remove(key);
    });
  }

  ConditionsHour? _modelAt(DateTime valid) {
    ConditionsHour? best;
    var gap = const Duration(hours: 2);
    for (final h in widget.hours) {
      final g = h.t.difference(valid).abs();
      if (g <= gap) {
        gap = g;
        best = h;
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final place = widget.where.isEmpty ? 'here' : widget.where;
    Widget pad(Widget w) => Padding(padding: const EdgeInsets.fromLTRB(Gap.l, Gap.l, Gap.l, 0), child: w);
    final f = _f;
    if (f == null) return pad(Text('Turn on location, or choose a region, to see the nearest weather balloon.', style: t.textTheme.bodyMedium));
    return FutureBuilder<RegionFetch<Sonde>>(
      future: f,
      builder: (context, snap) {
        final r = snap.data;
        if (r == null) return pad(const Center(child: CircularProgressIndicator.adaptive()));
        if (r.notFound) {
          return pad(Text('No weather balloon is launched within ${AppScope.unitsOf(context).about(500000)} of $place, so there is no measured profile to show here.',
              key: const Key('conditions-balloon-none'), style: t.textTheme.bodyMedium));
        }
        final s = r.data;
        if (s == null) return pad(Text(r.error ?? 'The balloon profile isn\'t available right now.', style: t.textTheme.bodyMedium));
        final units = AppScope.unitsOf(context);
        final l = s.latest;
        final model = _modelAt(l.valid);
        String ft(double m) => units.heightRounded(m);
        final words = StringBuffer('The balloon launched from ${s.stationName} (${units.distance(s.stationKm * 1000)} from $place) at '
            '${tf.dateTime(l.valid.toLocal())} found ${s.verdict(units)}.');
        if (l.extraRangePct != null) {
          words.write(' Averaged over the lowest ${lowest300(units)}, its air put the radio horizon ${l.extraRangePct!.abs()}% ${l.extraRangePct! >= 0 ? 'further' : 'shorter'} than normal.');
        }
        if (model?.gminNPerKm != null && l.gmin != null) {
          words.write(' The model for that hour had the sharpest layer at ${model!.gminNPerKm} N/km; the balloon measured ${l.gmin!.round()}.');
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _ConditionsScreenState._heading('Weather balloon'),
          Padding(padding: const EdgeInsets.symmetric(horizontal: Gap.l), child: Text(words.toString(), key: const Key('conditions-balloon'), style: t.textTheme.bodyMedium)),
          const SizedBox(height: Gap.s),
          AppListTile(
            title: Text('Sharpest layer below ${belowSharpLayer(units)}'),
            trailing: Text(l.gmin == null ? '—' : '${l.gmin!.round()} N/km${l.gminZ != null ? ' at ${ft(l.gminZ!)}' : ''}'),
          ),
          AppListTile(
            title: Text('Average, lowest ${lowest300(units)}'),
            trailing: Text('${l.g300?.round() ?? '—'} N/km, k ${l.k?.toStringAsFixed(2) ?? '—'}'),
          ),
          AppListTile(
            title: Text('Ducts below ${belowDuctCeiling(units)}'),
            subtitle: Text(l.ducts.isEmpty ? 'None' : l.ducts.map((d) => '${ft(d.base)} to ${ft(d.top)}${d.traps915 ? ' (traps 915 MHz)' : ''}').join(', ')),
          ),
          if (model?.gminNPerKm != null)
            AppListTile(
              title: const Text('Model, same hour'),
              trailing: Text('${model!.gminNPerKm} N/km, k ${model.k?.toStringAsFixed(2) ?? '—'}'),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, 0),
            child: Text('A duct is a layer where the air bends radio back toward the ground. One thick and strong enough traps 915 MHz and carries it far past the horizon. '
                'Data: NOAA radiosondes via the Iowa Environmental Mesonet, launched twice a day.',
                style: t.textTheme.bodySmall),
          ),
        ]);
      },
    );
  }
}

class _NowCard extends StatelessWidget {
  final ConditionsHour hour;
  final String band;
  final String where;
  final double? far;
  const _NowCard({required this.hour, required this.band, required this.where, this.far});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final duct = hour.ductOn(band);
    final o = hourOutlook(hour);
    final color = _toneColor(context, o.tone);
    return Card(
      key: const Key('conditions-now'),
      margin: const EdgeInsets.fromLTRB(Gap.l, Gap.l, Gap.l, 0),
      child: Padding(
        padding: const EdgeInsets.all(Gap.l),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Now, ${where.isEmpty ? 'near you' : where}', style: t.textTheme.labelLarge),
          const SizedBox(height: Gap.xs),
          Text(o.word, style: t.textTheme.headlineSmall?.copyWith(color: color, fontWeight: FontWeight.w600)),
          const SizedBox(height: Gap.s),
          _Meter(value: hour.outlook, color: color),
          const SizedBox(height: Gap.s),
          Wrap(spacing: Gap.l, runSpacing: Gap.xs, children: [
            Text('Outlook ${hour.outlook} of 10', style: t.textTheme.bodyMedium),
            if (hour.k != null) Text('k ${hour.k!.toStringAsFixed(2)}', style: t.textTheme.bodyMedium),
            if (hour.extraRangePct != null) Text('${_signed(hour.extraRangePct!)}% range', style: t.textTheme.bodyMedium),
            Text(duct ? 'Duct at $band MHz' : 'No duct at $band MHz', style: t.textTheme.bodyMedium?.copyWith(fontWeight: duct ? FontWeight.w600 : null)),
          ]),
          const SizedBox(height: Gap.s),
          // The site's sentence (nowSentence): it explains "duct possible" next to a short or shrinking range.
          Text(nowSentence(hour, far: far),
              key: Key(!hour.ductOn('915') && hour.ductPossible ? 'conditions-duct-possible' : 'conditions-now-text'),
              style: t.textTheme.bodySmall),
        ]),
      ),
    );
  }
}

class _HourRow extends StatelessWidget {
  final ConditionsHour hour;
  final String band;
  final DateTime now;
  const _HourRow({super.key, required this.hour, required this.band, required this.now});

  @override
  Widget build(BuildContext context) {
    final duct = hour.ductOn(band);
    final parts = [
      if (hour.k != null) 'k ${hour.k!.toStringAsFixed(2)}',
      if (hour.extraRangePct != null) '${_signed(hour.extraRangePct!)}% range',
      if (duct) 'duct' else if (hour.ductPossible && !hour.ductOn('915')) 'duct possible',
    ];
    final o = hourOutlook(hour);
    // At the largest text an hour is one or two lines: the time and the word, plus "Duct" when there is one.
    if (largeAccessibilityText(context)) {
      return AppListTile(
        title: Text('${_dayHour(hour.t, now)}: ${o.word}${duct ? '. Duct' : ''}'),
      );
    }
    return AppListTile(
      title: Text('${_dayHour(hour.t, now)}  ${o.word}'),
      subtitle: Text(parts.join(', ')),
      trailing: SizedBox(width: 56, child: _Meter(value: hour.outlook, color: _toneColor(context, o.tone))),
    );
  }
}

class _Meter extends StatelessWidget {
  final int value;
  final Color color;
  const _Meter({required this.value, required this.color});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(value: value / 10, minHeight: 6, color: color, backgroundColor: color.withValues(alpha: 0.18)),
        ),
      );
}

/// An hour that may be on another day: "6 PM" today, "Tomorrow 6 PM", then "Sat 6 PM".
String _dayHour(DateTime t, DateTime now, {bool sentence = false}) {
  final a = tf.wallClock(t), b = tf.wallClock(now);
  final days = DateTime.utc(a.year, a.month, a.day).difference(DateTime.utc(b.year, b.month, b.day)).inDays;
  final hour = tf.hourLabel(t);
  if (days == 0) return sentence ? 'around $hour' : hour;
  if (days == 1) return sentence ? 'tomorrow around $hour' : 'Tomorrow $hour';
  final day = const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][a.weekday - 1];
  return sentence ? '$day around $hour' : '$day $hour';
}

String _signed(int v) => v > 0 ? '+$v' : '$v';

/// Grey for normal air, then the coverage greens for better reach, the accent for a duct.
/// An outlook tone's colour (the site's calm / some / good / duct).
Color _toneColor(BuildContext context, OutlookTone tone) {
  final m = MeshSonarColors.of(context);
  return switch (tone) {
    OutlookTone.calm => Theme.of(context).colorScheme.outline,
    OutlookTone.some => m.levelGood,
    OutlookTone.good => m.levelStrong,
    OutlookTone.duct => Theme.of(context).colorScheme.primary,
  };
}

/// The outlook map: the lab's 915 MHz picture for one hour over the whole US and Canada frame, last night's long links as
/// lines, your spot as a dot, and a slider through the hours that have a picture (analysis then forecast).
class ConditionsMap extends StatefulWidget {
  final ConditionsIndex index;
  final ConditionsApi api;
  final ({double lat, double lon})? at;
  final DateTime now;
  const ConditionsMap({super.key, required this.index, required this.api, required this.now, this.at});

  @override
  State<ConditionsMap> createState() => _ConditionsMapState();
}

class _ConditionsMapState extends State<ConditionsMap> {
  late int _i = widget.index.indexAt(widget.now) ?? 0;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final frames = widget.index.drawable;
    final f = frames[_i.clamp(0, frames.length - 1)];
    final ix = widget.index;
    final bounds = LatLngBounds(LatLng(ix.south, ix.west), LatLng(ix.north, ix.east));
    final at = widget.at;
    final center = at == null ? bounds.center : LatLng(at.lat, at.lon);
    // Last night's long links are drawn as the map's link lines (the person's palette: colour, casing and dash from the definition).
    final mc = MeshSonarColors.of(context);
    final label = '${f.forecast ? 'Forecast' : 'Analysis'}, ${tf.dateTime(f.t.toLocal())}';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.l),
        child: Semantics(
          label: 'Conditions map, $label',
          excludeSemantics: true,
          child: ClipRRect(
            key: const Key('conditions-map'),
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: 260,
              child: MapPreview(
                center: center,
                zoom: at == null ? 3 : 5,
                minZoom: 3,
                maxZoom: 9,
                interaction: MapPreviewInteraction.zoom,
                tiles: ToolMap.tilesEnabled,
                overlays: [
                  OverlayImageLayer(overlayImages: [
                    OverlayImage(
                      key: ValueKey('conditions-frame-${f.stamp}'),
                      bounds: bounds,
                      opacity: 0.8,
                      imageProvider: conditionsFrameImage(widget.api.frameUri(f)),
                    ),
                  ]),
                  if (ix.lastNight.isNotEmpty)
                    PolylineLayer(polylines: [
                      for (final l in ix.lastNight)
                        Polyline(
                          points: [LatLng(l.aLat, l.aLon), LatLng(l.bLat, l.bLon)],
                          strokeWidth: 2.5,
                          color: mc.linkLine,
                          borderStrokeWidth: 1.5,
                          borderColor: mc.linkLineCasing,
                          pattern: mc.linkLineDashed ? StrokePattern.dashed(segments: const [9, 5]) : const StrokePattern.solid(),
                        ),
                    ]),
                  if (at != null)
                    MarkerLayer(markers: [
                      // Your spot: your radio in the person's icon set, like "You" on every tool map.
                      Marker(point: LatLng(at.lat, at.lon), width: 44, height: 44, child: const Center(child: LookMarker(role: 'companion'))),
                    ]),
                ],
              ),
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, 0),
        child: Text(label, key: const Key('conditions-map-time'), style: t.textTheme.bodyMedium),
      ),
      if (frames.length > 1)
        Slider.adaptive(
          key: const Key('conditions-map-slider'),
          value: _i.toDouble().clamp(0, frames.length - 1.0),
          min: 0,
          max: frames.length - 1.0,
          divisions: frames.length - 1,
          semanticFormatterCallback: (_) => label,
          onChanged: (v) => setState(() => _i = v.round()),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.l),
        child: Wrap(key: const Key('conditions-map-key'), spacing: Gap.m, runSpacing: Gap.xs, children: [
          for (final (c, label) in kConditionsRasterKey) _Swatch(c, label),
          _Swatch(mc.linkLine, 'Long link last night', line: true),
        ]),
      ),
    ]);
  }
}

/// The key of the outlook picture. The picture is a PNG the lab renders on the server (bin/build_app.py) with its own ramp, so these
/// four colours describe that image and cannot follow the person's palette: they must match the pixels (the same as
/// meshsonar.com/propagation). Everything the app draws itself on this map (links, your spot) follows the Map look and palette.
const List<(Color, String)> kConditionsRasterKey = [
  (Color(0xFF2878A5), '10-25% further'),
  (Color(0xFFE6D250), '45%'),
  (Color(0xFFDC323C), '80%+'),
  (Color(0xFFFF4628), 'Duct'),
];

class _Swatch extends StatelessWidget {
  final Color color;
  final String label;
  final bool line;
  const _Swatch(this.color, this.label, {this.line = false});

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 14, height: line ? 3 : 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: Gap.xs),
        Flexible(child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
      ]);
}

/// "Show the math" (Andy, Dec 6): the numbers behind the outlook for the hour on screen, with a picture of what k does to
/// the radio horizon. Formulas are the lab's (bin/build_app.py): extra range = (sqrt(k / (4/3)) - 1) x 100, a duct when the
/// refractivity gradient below 1 km reaches -157 N/km, outlook = extra range / 12 (at least 8 with a duct at the band).
class ConditionsMath extends StatelessWidget {
  final ConditionsHour hour;
  final String band;

  /// Antenna height for the horizon example (a typical repeater).
  final double antennaM;
  const ConditionsMath({super.key, required this.hour, required this.band, this.antennaM = 10});

  static const double earthKm = 6371;
  static const double standardK = 4 / 3;

  /// Radio horizon of an antenna [hM] metres up for effective earth-radius factor [k], km: sqrt(2 k R h).
  static double horizonKm(double k, double hM) => math.sqrt(2 * k * earthKm * hM / 1000);

  /// Extra range over standard air, percent.
  static double extraPct(double k) => (math.sqrt(k / standardK) - 1) * 100;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final units = AppScope.unitsOf(context);
    final k = hour.k ?? standardK;
    final h0 = horizonKm(standardK, antennaM), h1 = horizonKm(k, antennaM);
    final extra = extraPct(k);
    final duct = hour.ductOn(band);
    final g = hour.gminNPerKm;
    final fromRange = (extra.clamp(0, 120) / 12).round();
    final mono = t.textTheme.bodyMedium?.copyWith(fontFeatures: const [ui.FontFeature.tabularFigures()]);
    Widget step(String title, String body, {Key? key}) => Padding(
          key: key,
          padding: const EdgeInsets.only(top: Gap.s),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: t.textTheme.titleSmall),
            Text(body, style: mono),
          ]),
        );
    return Padding(
      key: const Key('conditions-math'),
      padding: const EdgeInsets.symmetric(horizontal: Gap.l),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          label: 'Picture: a ${units.height(antennaM)} antenna reaches ${units.distance(h0 * 1000)} in standard air and ${units.distance(h1 * 1000)} now.',
          excludeSemantics: true,
          child: SizedBox(height: 120, child: CustomPaint(painter: _HorizonPainter(k: k, colors: t.colorScheme, ducting: duct))),
        ),
        Wrap(spacing: Gap.m, runSpacing: Gap.xs, children: [
          _Swatch(t.colorScheme.outline, 'Standard air, k 1.33', line: true),
          _Swatch(t.colorScheme.primary, 'Now, k ${k.toStringAsFixed(2)}', line: true),
        ]),
        step('1. Bending (k)',
            'The weather model gives k = ${k.toStringAsFixed(2)} for this hour. 1.33 is standard air; more bends the signal further round the earth.'),
        step('2. Horizon',
            'Horizon = √(2 × k × earth radius × height). For a ${units.height(antennaM)} antenna: ${units.distance(h0 * 1000)} in standard air, ${units.distance(h1 * 1000)} now.'),
        step('3. Extra range', '(√(k ÷ 1.33) − 1) × 100 = ${extra >= 0 ? '+' : ''}${extra.toStringAsFixed(0)}%'),
        step(
            '4. Duct',
            g == null
                ? 'A duct forms when refractivity falls by 157 N-units per km or faster in the lowest kilometer.'
                : 'Sharpest drop in the lowest km: $g N/km. A duct needs −157 or steeper: ${duct ? 'there is one at $band MHz' : 'no duct at $band MHz'}.'),
        step('5. Outlook', 'Extra range ÷ 12 = $fromRange${duct ? ', raised to at least 8 for the duct' : ''}. Outlook ${hour.outlook} of 10.',
            key: const Key('conditions-math-outlook')),
      ]),
    );
  }
}

/// The earth's curve with an antenna on the left, a standard-air ray and this hour's ray, each ending at its horizon.
class _HorizonPainter extends CustomPainter {
  final double k;
  final ColorScheme colors;
  final bool ducting;
  _HorizonPainter({required this.k, required this.colors, required this.ducting});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    // Ground: a gentle arc (exaggerated curvature).
    double groundY(double x) => h * 0.55 + (x / w) * (x / w) * h * 0.4;
    final ground = ui.Path()..moveTo(0, groundY(0));
    for (var x = 0.0; x <= w; x += 4) {
      ground.lineTo(x, groundY(x));
    }
    canvas.drawPath(ground, Paint()
      ..color = colors.outlineVariant
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2);
    // Antenna.
    final ax = w * 0.06, top = groundY(ax) - h * 0.28;
    canvas.drawLine(Offset(ax, groundY(ax)), Offset(ax, top), Paint()
      ..color = colors.onSurface
      ..strokeWidth = 2);
    void ray(double kk, Color c, double width) {
      // Horizon scales with sqrt(k); standard air ends at 45% of the width. A duct is drawn reaching the far edge.
      final reach = (ducting && kk == k) ? w * 0.98 : (w * 0.45 * math.sqrt(kk / (4 / 3))).clamp(w * 0.12, w * 0.98);
      final end = Offset(reach, groundY(reach) - 2);
      // More bending (higher k) bows the ray down toward the ground.
      final bow = (kk / (4 / 3) - 1).clamp(-0.5, 2.0) * h * 0.12;
      final mid = Offset((ax + reach) / 2, (top + end.dy) / 2 + bow);
      final p = ui.Path()
        ..moveTo(ax, top)
        ..quadraticBezierTo(mid.dx, mid.dy, end.dx, end.dy);
      canvas.drawPath(p, Paint()
        ..color = c
        ..style = PaintingStyle.stroke
        ..strokeWidth = width);
      canvas.drawCircle(end, 3.5, Paint()..color = c);
    }

    ray(4 / 3, colors.outline, 2);
    ray(k, colors.primary, 3);
  }

  @override
  bool shouldRepaint(_HorizonPainter old) => old.k != k || old.ducting != ducting || old.colors != colors;
}
