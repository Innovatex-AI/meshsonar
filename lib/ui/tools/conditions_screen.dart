// Tools > Conditions (build 92): will radio reach further than usual tonight? The LoRa Lab's tropospheric outlook for where
// you are (the phone, else the region you view): now, the next hours, last night's long links and how well the outlook has
// matched what our observers heard. Reads the site's public conditions endpoint (lib/core/conditions_api.dart); needs the
// internet, not the radio.
//
// Keys: 'tool-conditions', 'conditions-now', 'conditions-hour-<i>', 'conditions-last-night', 'conditions-unavailable',
// 'conditions-retry'.
import 'package:flutter/material.dart';

import '../../core/conditions_api.dart';
import '../../core/region_dataset_fetch.dart' show RegionFetch;
import '../../core/startup_location.dart' show MapStartKind;
import '../../core/time_format.dart' as tf;
import '../app.dart';
import '../design/adaptive_tiles.dart';

/// Tests replace it.
ConditionsApi Function(String baseUrl) conditionsApiFactory = (b) => ConditionsApi(b);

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
  bool _loading = false;
  String _where = '';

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
    if (m.lat == null || m.lon == null) return null;
    _where = m.kind == MapStartKind.phone ? 'where you are' : (s.viewingRegion?.name ?? 'your region');
    return (lat: m.lat!, lon: m.lon!);
  }

  Future<void> _load() async {
    final spot = _spot();
    if (spot == null) {
      setState(() => _res = const RegionFetch.fail('Turn on location, or pick a region, to see conditions near you.'));
      return;
    }
    setState(() => _loading = true);
    final r = await conditionsApiFactory(widget.baseUrl ?? AppScope.read(context).settings.serverUrl).fetch(spot.lat, spot.lon);
    if (!mounted) return;
    setState(() {
      _res = r;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = _res;
    return Scaffold(
      key: const Key('tool-conditions'),
      appBar: AppBar(title: const Text('Conditions')),
      body: SafeArea(
        child: r == null || (_loading && r.data == null)
            ? const Center(child: CircularProgressIndicator.adaptive())
            : r.data == null
                ? _unavailable(context, r)
                : RefreshIndicator.adaptive(onRefresh: _load, child: _body(context, r.data!)),
      ),
    );
  }

  Widget _unavailable(BuildContext context, RegionFetch<Conditions> r) {
    final msg = r.notFound ? 'Conditions aren\'t published for this area yet.' : r.error ?? 'Conditions aren\'t available right now.';
    return Center(
      key: const Key('conditions-unavailable'),
      child: Padding(
        padding: const EdgeInsets.all(Gap.xl),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(msg, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: Gap.l),
          FilledButton(key: const Key('conditions-retry'), onPressed: _load, child: const Text('Try again')),
        ]),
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
    return ListView(
      padding: const EdgeInsets.only(bottom: Gap.xl),
      children: [
        if (cur != null) _NowCard(hour: cur, band: band, where: _where),
        if (best != null && best.outlook > (cur?.outlook ?? 0))
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, 0),
            child: Text('Best ahead: ${outlookWord(best.outlook).toLowerCase()} around ${tf.hourLabel(best.t.toLocal())}.', style: t.textTheme.bodyMedium),
          ),
        if (ahead.isNotEmpty) ...[
          _heading('Next hours'),
          for (var i = 0; i < ahead.length; i++) _HourRow(key: Key('conditions-hour-$i'), hour: ahead[i], band: band),
        ],
        if (c.lastNight.isNotEmpty) ...[
          _heading('Long links last night'),
          if (c.lastNightNote != null)
            Padding(padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.xs), child: Text(_sentence(c.lastNightNote!), style: t.textTheme.bodySmall)),
          for (final l in c.lastNight.take(10))
            AppListTile(
              key: l == c.lastNight.first ? const Key('conditions-last-night') : null,
              title: Text(AppScope.unitsOf(context).distance(l.km * 1000.0)),
              subtitle: Text([if (l.region != null) l.region!, if (l.hour != null) tf.hourLabel(l.hour!.toLocal())].join(', ')),
            ),
        ],
        _heading('About this outlook'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.l),
          child: Text(_about(c), style: t.textTheme.bodySmall),
        ),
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
      'k is the effective earth-radius factor: 1.33 is standard air, higher bends signals further over the horizon. A duct traps the signal in a layer and can carry it hundreds of km.',
      if (c.liftNight != null && c.scoredPairs != null)
        'Checked against ${c.scoredPairs} pairs of radios: on nights with a better outlook, long links were heard ${c.liftNight!.toStringAsFixed(2)} times as often.',
      if (c.generated != null) 'Updated ${tf.relativeTime(c.generated)}.',
      ?c.attribution,
    ];
    return parts.join(' ');
  }
}

class _NowCard extends StatelessWidget {
  final ConditionsHour hour;
  final String band;
  final String where;
  const _NowCard({required this.hour, required this.band, required this.where});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final duct = hour.ductOn(band);
    final color = _outlookColor(context, hour.outlook);
    return Card(
      key: const Key('conditions-now'),
      margin: const EdgeInsets.fromLTRB(Gap.l, Gap.l, Gap.l, 0),
      child: Padding(
        padding: const EdgeInsets.all(Gap.l),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Now, ${where.isEmpty ? 'near you' : where}', style: t.textTheme.labelLarge),
          const SizedBox(height: Gap.xs),
          Text(outlookWord(hour.outlook), style: t.textTheme.headlineSmall?.copyWith(color: color, fontWeight: FontWeight.w600)),
          const SizedBox(height: Gap.s),
          _Meter(value: hour.outlook, color: color),
          const SizedBox(height: Gap.s),
          Wrap(spacing: Gap.l, runSpacing: Gap.xs, children: [
            Text('Outlook ${hour.outlook} of 10', style: t.textTheme.bodyMedium),
            if (hour.k != null) Text('k ${hour.k!.toStringAsFixed(2)}', style: t.textTheme.bodyMedium),
            if (hour.extraRangePct != null) Text('${_signed(hour.extraRangePct!)}% range', style: t.textTheme.bodyMedium),
            Text(duct ? 'Duct at $band MHz' : 'No duct at $band MHz', style: t.textTheme.bodyMedium?.copyWith(fontWeight: duct ? FontWeight.w600 : null)),
          ]),
        ]),
      ),
    );
  }
}

class _HourRow extends StatelessWidget {
  final ConditionsHour hour;
  final String band;
  const _HourRow({super.key, required this.hour, required this.band});

  @override
  Widget build(BuildContext context) {
    final duct = hour.ductOn(band);
    final parts = [
      if (hour.k != null) 'k ${hour.k!.toStringAsFixed(2)}',
      if (hour.extraRangePct != null) '${_signed(hour.extraRangePct!)}% range',
      if (duct) 'duct',
    ];
    return AppListTile(
      title: Text('${tf.hourLabel(hour.t.toLocal())}  ${outlookWord(hour.outlook)}'),
      subtitle: Text(parts.join(', ')),
      trailing: SizedBox(width: 56, child: _Meter(value: hour.outlook, color: _outlookColor(context, hour.outlook))),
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

String _signed(int v) => v > 0 ? '+$v' : '$v';

/// Grey for normal air, then the coverage greens for better reach, the accent for a duct.
Color _outlookColor(BuildContext context, int o) {
  final m = MeshSonarColors.of(context);
  if (o <= 1) return Theme.of(context).colorScheme.outline;
  if (o <= 4) return m.levelGood;
  if (o <= 7) return m.levelStrong;
  return Theme.of(context).colorScheme.primary;
}
