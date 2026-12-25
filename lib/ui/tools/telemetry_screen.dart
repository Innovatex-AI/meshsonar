// Telemetry: ask this radio or a contact for its sensor readings (battery, temperature, position, ...).
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../core/heard.dart' show haversineM;
import '../../core/units.dart' show formatTemperatureC;
import '../../radio/inbound.dart';
import '../../radio/protocol.dart' show AdvType;
import '../../radio/tools/lpp.dart';
import '../../radio/tools/radio_tools.dart';
import '../../radio/tools/telemetry_history.dart';
import '../../radio/tools/telemetry_tool.dart';
import '../app.dart';
import '../design/app_surfaces.dart';
import 'contact_ref.dart';
import 'discover_screen.dart';
import 'telemetry_history_card.dart';
import 'tool_kit.dart';
import 'tools_host.dart';
import '../../radio/path_tools.dart' show meshId, unnamedLabel;
import '../settings/settings_kit.dart' show segmentLabel;

/// "45.0 °C" or "113.0 °F".
String formatTemperature(double celsius, {required bool imperial}) => formatTemperatureC(celsius, imperial: imperial);

String _typeWord(int t) => switch (t) { AdvType.chat => 'Companion', AdvType.repeater => 'Repeater', AdvType.room => 'Room server', AdvType.sensor => 'Sensor', _ => 'Node' };

/// Repeaters, rooms and sensors first (they answer), then chat contacts; by name inside each group.
List<RadioContact> telemetryContactOrder(Iterable<RadioContact> all) {
  int rank(RadioContact c) => c.type == AdvType.chat ? 1 : 0;
  return all.toList()
    ..sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
}

class TelemetryScreen extends StatelessWidget {
  /// Opens with this contact picked ("A contact" tab).
  final ContactRef? contact;
  const TelemetryScreen({super.key, this.contact});

  @override
  Widget build(BuildContext context) => ToolPage(
        id: 'telemetry',
        title: 'Telemetry',
        about: 'Telemetry reads battery and sensor values from your radio, or asks a repeater or sensor for its own.',
        builder: (context, host, tools) => _TelemetryBody(key: ValueKey(identityHashCode(tools)), host: host, tools: tools, contact: contact),
      );
}

class _TelemetryBody extends StatefulWidget {
  final ToolsHost host;
  final RadioTools tools;
  final ContactRef? contact;
  const _TelemetryBody({super.key, required this.host, required this.tools, this.contact});
  @override
  State<_TelemetryBody> createState() => _TelemetryBodyState();
}

class _TelemetryBodyState extends State<_TelemetryBody> {
  bool _self = true;
  List<RadioContact>? _contacts;
  bool _loadingContacts = false;
  String? _contactsError;
  String? _picked;
  TelemetryResult? _shown;

  /// "Find a contact": shown when the radio holds more contacts than fit a phone screen.
  final TextEditingController _find = TextEditingController();

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  TelemetryTool get _t => widget.tools.telemetry;

  @override
  void initState() {
    super.initState();
    final ref = widget.contact;
    if (ref != null) {
      _self = false;
      _picked = ref.keyHex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _contacts == null) _loadContacts();
      });
    }
  }

  Future<void> _loadContacts() async {
    setState(() {
      _loadingContacts = true;
      _contactsError = null;
    });
    // The list this phone saved last time, at once; the radio's own takes seconds over Bluetooth and then replaces it.
    if (_contacts == null) {
      final saved = await widget.host.savedContacts();
      if (!mounted) return;
      final ref = widget.contact;
      if (saved.isNotEmpty && (ref == null || saved.any((c) => c.publicKeyHex == ref.keyHex))) {
        setState(() {
          _contacts = telemetryContactOrder(saved);
          _loadingContacts = false;
        });
      }
    }
    try {
      final c = await widget.tools.radio.contacts();
      if (!mounted) return;
      setState(() {
        _contacts = telemetryContactOrder(c);
        _loadingContacts = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingContacts = false;
        _contactsError = 'Could not read the radio’s contacts. Try again.';
      });
    }
  }

  Future<void> _readSelf() async {
    final r = await _t.requestSelf();
    if (mounted) setState(() => _shown = r);
  }

  bool _adding = false;

  /// The node this page was opened for, when it is the one picked and the radio does not have it as a contact: a radio asks
  /// only its own contacts.
  ContactRef? get _missing {
    final ref = widget.contact, all = _contacts;
    if (ref == null || all == null || _picked != ref.keyHex || all.any((c) => c.publicKeyHex == ref.keyHex)) return null;
    return ref;
  }

  Future<void> _add(ContactRef ref) async {
    setState(() => _adding = true);
    var ok = true;
    try {
      // As Discover nearby nodes does it: no route yet (the first request floods), and no advert time, so its next announce counts.
      await widget.tools.radio.addContact(RadioContact(publicKeyHex: ref.keyHex, type: ref.type, outPath: Uint8List(0), name: ref.name, lat: ref.lat, lon: ref.lon));
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() => _adding = false);
    if (ok) {
      await _loadContacts();
    } else {
      showAppToast(context, 'The radio did not take the contact. Its contact list may be full.', kind: AppToastKind.error);
    }
  }

  Future<void> _ask() async {
    final c = _contacts?.where((c) => c.publicKeyHex == _picked).firstOrNull;
    if (c == null) return;
    var r = await _t.requestContact(c);
    // One packet lost on the way there or back is normal on a weak route: ask once more before saying "No answer".
    if (r.status == TelemetryStatus.silent && mounted) r = await _t.requestContact(c, user: true);
    if (mounted) setState(() => _shown = r);
  }

  @override
  Widget build(BuildContext context) {
    return ToolListener(
      sources: [_t.changed],
      builder: (context) {
        final t = Theme.of(context);
        final shown = _shown != null && _shown!.isSelf == _self ? _shown : null;
        return ListView(
          key: const Key('telemetry-list'),
          padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.l, Gap.xl),
          children: [
            SegmentedButton<bool>(
              key: const Key('telemetry-mode'),
              showSelectedIcon: false,
              style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.padded, minimumSize: WidgetStatePropertyAll(Size(kToolTarget, kToolTarget))),
              segments: [
                ButtonSegment(value: true, label: segmentLabel('This radio'), tooltip: 'Read this radio’s sensors'),
                ButtonSegment(value: false, label: segmentLabel('A contact'), tooltip: 'Ask a contact over the air'),
              ],
              selected: {_self},
              onSelectionChanged: (s) {
                setState(() => _self = s.first);
                // Read the contact table only when it is wanted (it is a few hundred frames over Bluetooth).
                if (!_self && _contacts == null && !_loadingContacts) _loadContacts();
              },
            ),
            const SizedBox(height: Gap.m),
            if (_self) ..._selfControls(context) else ..._contactControls(context),
            if (_t.busy) ...[
              const SizedBox(height: Gap.m),
              Row(key: const Key('telemetry-busy'), children: [
                const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: Gap.m),
                Expanded(child: Text('Waiting for the answer…', style: t.textTheme.bodyMedium)),
              ]),
            ],
            if (shown != null) ...[
              const SizedBox(height: Gap.m),
              _ResultCard(result: shown, host: widget.host),
            ],
            _history(context),
            _latest(context),
          ],
        );
      },
    );
  }

  List<Widget> _selfControls(BuildContext context) => [
        FilledButton.icon(
          key: const Key('telemetry-read-self'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(kToolTarget)),
          onPressed: _t.busy ? null : _readSelf,
          icon: const Icon(Icons.sensors),
          label: const Text('Read this radio'),
        ),
        const SizedBox(height: Gap.xs),
        Text('Battery and built-in sensors. Nothing is sent over the air.', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ];

  List<Widget> _contactControls(BuildContext context) {
    final t = Theme.of(context);
    final contacts = _contacts;
    final q = _find.text.trim().toLowerCase();
    // The picked contact stays in the list whatever is typed, so the choice is never hidden.
    // A long list folds to the picked contact, so the Ask button is on screen; "Pick another" opens the list again.
    final folded = _picked != null && q.isEmpty && (contacts?.length ?? 0) > 8;
    final shownContacts = [
      for (final c in contacts ?? const <RadioContact>[])
        if (folded ? c.publicKeyHex == _picked : q.isEmpty || c.publicKeyHex == _picked || c.name.toLowerCase().contains(q) || c.publicKeyHex.toLowerCase().startsWith(q)) c,
    ];
    final picked = contacts?.where((c) => c.publicKeyHex == _picked).firstOrNull;
    final missing = _missing;
    final pickedName = picked == null ? null : (picked.name.isEmpty ? unnamedLabel(picked.publicKeyHex, 'Node') : picked.name);
    return [
      Text('Repeaters and sensors answer only if they are set to share readings, so silence is normal.', style: t.textTheme.bodyMedium),
      const SizedBox(height: Gap.m),
      if (_loadingContacts)
        const Row(children: [SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)), SizedBox(width: Gap.m), Text('Reading contacts…')])
      else if (_contactsError != null) ...[
        NoteCard(_contactsError!, key: const Key('telemetry-contacts-error'), kind: NoteKind.problem),
        const SizedBox(height: Gap.s),
        OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(kToolTarget, kToolTarget)), onPressed: _loadContacts, child: const Text('Try again')),
      ] else if (missing != null) ...[
        NoteCard('${missing.name.isEmpty ? 'This node' : missing.name} is not a contact on your radio yet. A radio can only ask its own contacts.', key: const Key('telemetry-not-contact')),
        const SizedBox(height: Gap.s),
        FilledButton.icon(
          key: const Key('telemetry-add-contact'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(kToolTarget)),
          onPressed: _adding ? null : () => _add(missing),
          icon: const Icon(Icons.person_add_alt),
          label: const Text('Add to my radio'),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('telemetry-pick-another'),
            style: TextButton.styleFrom(minimumSize: const Size(kToolTarget, kToolTarget)),
            onPressed: () => setState(() => _picked = null),
            child: const Text('Pick another'),
          ),
        ),
      ] else if (contacts == null || contacts.isEmpty)
        ...[
        const NoteCard('This radio has no contacts yet. Use Discover nearby nodes to find and add repeaters.', key: Key('telemetry-no-contacts')),
        const SizedBox(height: Gap.s),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const Key('telemetry-open-discover'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(kToolTarget, kToolTarget)),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DiscoverScreen())),
            icon: const Icon(Icons.radar),
            label: const Text('Open Discover nearby nodes'),
          ),
        ),
      ] else ...[
        Semantics(header: true, child: Text('Choose a contact', style: t.textTheme.titleSmall)),
        if (contacts.length > 8)
          Padding(
            padding: const EdgeInsets.only(top: Gap.s),
            child: TextField(
              key: const Key('telemetry-find'),
              controller: _find,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'Find among ${contacts.length} contacts',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
        if (shownContacts.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Gap.m),
            child: Text('No contact matches "${_find.text.trim()}".', key: const Key('telemetry-find-none'), style: t.textTheme.bodyMedium),
          ),
        RadioGroup<String>(
          groupValue: _picked,
          onChanged: (v) => setState(() => _picked = v),
          child: Column(key: const Key('telemetry-contacts'), children: [
            for (final c in shownContacts)
              RadioListTile<String>(
                key: Key('telemetry-contact-${c.publicKeyHex.substring(0, 8)}'),
                contentPadding: EdgeInsets.zero,
                value: c.publicKeyHex,
                title: Text(c.name.isEmpty ? unnamedLabel(c.publicKeyHex, 'Node') : c.name),
                subtitle: Text('${_typeWord(c.type)} · ${meshId(c.publicKeyHex)}'),
              ),
          ]),
        ),
        if (folded)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('telemetry-pick-another'),
              style: TextButton.styleFrom(minimumSize: const Size(kToolTarget, kToolTarget)),
              onPressed: () => setState(() => _picked = null),
              child: const Text('Pick another'),
            ),
          ),
        const SizedBox(height: Gap.s),
        CooldownButton(
          key: const Key('telemetry-ask'),
          label: pickedName == null ? 'Ask for telemetry' : 'Ask $pickedName',
          icon: Icons.sensors,
          cooldown: _t.cooldown,
          busy: _t.busy,
          onPressed: _picked == null ? null : _ask,
        ),
        if (_picked == null) Padding(padding: const EdgeInsets.only(top: Gap.xs), child: Text('Pick a contact first.', style: t.textTheme.bodySmall)),
        const SizedBox(height: Gap.s),
        AirtimeNote(tools: widget.tools, ms: _t.estimateAirtimeMs(), action: 'A telemetry request'),
      ],
    ];
  }

  /// The kept answers of the radio or contact picked now.
  Widget _history(BuildContext context) {
    final key = _self ? TelemetryHistory.selfKey : _picked;
    if (key == null) return const SizedBox.shrink();
    final pts = _t.saved.pointsFor(key);
    // One answer is already on screen as the result; history starts to say something from the second.
    if (pts.length < 2) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: Gap.m),
      child: TelemetryHistoryCard(
        points: pts,
        units: AppScope.unitsOf(context),
        onClear: () async {
          await _t.saved.clear(key);
          if (mounted) setState(() {});
        },
      ),
    );
  }

  Widget _latest(BuildContext context) {
    final t = Theme.of(context);
    final items = _t.latest.values.where((r) => r.ok).toList()..sort((a, b) => b.at.compareTo(a.at));
    if (items.isEmpty) return const SizedBox.shrink();
    final units = AppScope.unitsOf(context);
    final now = DateTime.now();
    return Column(key: const Key('telemetry-latest'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      const ToolHeading('Latest answers'),
      for (final r in items)
        Semantics(
          container: true,
          button: true,
          label: '${r.who}: ${_summaryLine(r, units.temperatureImperial)}, ${fmtAgo(now.difference(r.at))}. Shows the whole answer.',
          excludeSemantics: true,
          child: InkWell(
            key: Key('telemetry-latest-${r.isSelf ? 'self' : r.who}'),
            onTap: () => setState(() {
              _self = r.isSelf;
              _shown = r;
              if (!r.isSelf && _contacts == null && !_loadingContacts) _loadContacts();
            }),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kToolTarget),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Gap.xs),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                      Text(r.who, style: t.textTheme.titleSmall),
                      Text('${_summaryLine(r, units.temperatureImperial)} · ${fmtAgo(now.difference(r.at))}', style: t.textTheme.bodyMedium),
                    ]),
                  ),
                  Icon(Icons.chevron_right, size: 20, color: t.colorScheme.onSurfaceVariant),
                ]),
              ),
            ),
          ),
        ),
    ]);
  }

  static String _summaryLine(TelemetryResult r, bool imperial) {
    final parts = <String>[
      if (r.battery != null) r.battery!.text,
      if (r.temperature != null) formatTemperature(r.temperature!.value!, imperial: imperial),
      if (r.position != null) 'position',
    ];
    return parts.isEmpty ? 'no readings' : parts.join(', ');
  }
}

class _ResultCard extends StatelessWidget {
  final TelemetryResult result;
  final ToolsHost host;
  const _ResultCard({required this.result, required this.host});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = result;
    final (NoteKind kind, String title) = switch (r.status) {
      TelemetryStatus.ok => (NoteKind.good, 'Answer from ${r.who}'),
      TelemetryStatus.empty => (NoteKind.info, 'No readings'),
      TelemetryStatus.silent => (NoteKind.info, 'No answer'),
      TelemetryStatus.noContact => (NoteKind.info, 'Not a contact yet'),
      TelemetryStatus.refused => (NoteKind.info, 'The radio refused'),
      TelemetryStatus.notConnected => (NoteKind.problem, 'No radio'),
      TelemetryStatus.tooSoon => (NoteKind.info, 'Please wait a moment'),
      TelemetryStatus.cancelled => (NoteKind.info, 'Canceled'),
    };
    if (!r.ok) {
      final detail = r.status == TelemetryStatus.noContact ? '${r.detail ?? ''} Discover nearby nodes can find and add it.' : (r.detail ?? '');
      return NoteCard(detail.trim(), key: const Key('telemetry-result'), kind: kind, title: title);
    }
    final imperial = AppScope.unitsOf(context).temperatureImperial;
    final units = AppScope.unitsOf(context);
    final pos = r.position;
    final rows = <(String, String)>[];
    for (final x in r.readings) {
      if (x.kind == LppKind.gps) continue;
      final text = x.kind == LppKind.temperature ? formatTemperature(x.value!, imperial: imperial) : x.text;
      // A companion without a sensor reports the heat of its own chip on channel 1: that is not the air.
      final chip = r.isSelf && x.kind == LppKind.temperature && x.channel == 1;
      rows.add((x.kind == LppKind.voltage ? 'Battery voltage' : chip ? 'Temperature inside the radio' : x.label, text));
    }
    String? where;
    if (pos != null) {
      final from = host.lastPosition;
      where = '${pos.text}${r.isSelf || from == null ? '' : ', ${units.distance(haversineM(from.lat, from.lon, pos.lat!, pos.lon!), approx: true)} from you'}';
    }
    final now = DateTime.now();
    return Container(
      key: const Key('telemetry-result'),
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(color: t.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(Corners.small)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Text(title, style: t.textTheme.titleMedium)),
        const SizedBox(height: Gap.s),
        for (final (l, v) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Semantics(
              container: true,
              label: '$l $v',
              excludeSemantics: true,
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(flex: 4, child: Text(l, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant))),
                Expanded(flex: 5, child: Text(v, style: numberStyle(context, size: 18))),
              ]),
            ),
          ),
        if (where != null) ...[
          const SizedBox(height: Gap.s),
          Text('Position: $where', key: const Key('telemetry-position')),
          if (r.isSelf)
            Padding(
              padding: const EdgeInsets.only(top: Gap.xs),
              child: Text('Shown here only. MeshSonar does not store or upload it.', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
            ),
          const SizedBox(height: Gap.s),
          ToolMap(
            pins: [MapPin(point: LatLng(pos!.lat!, pos.lon!), label: r.who, role: r.isSelf ? 'companion' : 'repeater')],
            semanticLabel: '${r.who} is at $where.',
            height: 180,
          ),
        ],
        const SizedBox(height: Gap.s),
        Text('Read at ${fmtClock(r.at)} (${fmtAgo(now.difference(r.at))})', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
      ]),
    );
  }
}
