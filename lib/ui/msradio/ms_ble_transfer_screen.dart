// MeshSonar radio > "Over Bluetooth (uses this phone's internet)": the phone downloads a map pack or a firmware update
// from meshsonar.com (lib/core/msradio/radio_downloads.dart, SHA-256 checked) and sends it to the radio over the BLE
// companion link (lib/core/msradio/radio_file_transfer.dart, FX_BEGIN / FX_DATA / FX_END), or downloads the radio's
// packet log and shares it. Needs no Wi-Fi pairing. The backlog hand-off pauses while a transfer runs.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/mqtt/radio_handoff.dart' show RadioBacklogPuller;
import '../../core/msradio/msradio.dart';
import '../../core/msradio/radio_downloads.dart';
import '../../core/msradio/radio_file_transfer.dart';
import '../../radio/meshsonar_fw.dart';
import '../../radio/radio_fx.dart' show FxKind;
import '../app.dart' show AppScope;
import '../design/app_surfaces.dart';
import '../design/tokens.dart';
import 'ms_b_common.dart';

/// Shares the downloaded radio log (a seam for tests).
typedef MsLogSaver = Future<void> Function(Uint8List bytes, String fileName);

Future<void> _shareLog(Uint8List bytes, String fileName) async {
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/$fileName');
  await f.writeAsBytes(bytes, flush: true);
  await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'application/octet-stream')], subject: 'MeshSonar radio log'));
}

class MsBleTransferScreen extends StatefulWidget {
  final RadioBacklogPuller puller;
  final MeshSonarFw fw;

  /// The radio's controller, for the pack on the radio and the board id when it is paired; null otherwise.
  final MsRadioController? controller;
  final http.Client? client;
  final RadioFileTransfer? transfer;
  final MsLogSaver saveLog;
  const MsBleTransferScreen({
    super.key,
    required this.puller,
    required this.fw,
    this.controller,
    this.client,
    this.transfer,
    this.saveLog = _shareLog,
  });

  @override
  State<MsBleTransferScreen> createState() => _MsBleTransferScreenState();
}

class _MsBleTransferScreenState extends State<MsBleTransferScreen> {
  late final RadioDownloads _dl = RadioDownloads(client: widget.client);
  late final RadioFileTransfer _fx = widget.transfer ??
      RadioFileTransfer(
        write: widget.puller.write,
        writeData: widget.puller.writeQuiet,
        pushes: widget.puller.pushes,
        pauseBacklog: widget.puller.setPaused,
      );
  StreamSubscription<FxProgress>? _sub;

  // phone position
  double? _lat, _lon;

  // map packs
  List<MapPackEntry>? _packs;
  String? _packsError;
  String? _onRadio; // the pack name the radio reports over Wi-Fi; null when unknown
  bool _showAll = false;

  // firmware
  FirmwareOffer? _offer;
  String? _offerError;
  String? _slug;

  // the job
  String? _job; // what runs: "Downloading ...", "Sending ..."
  int _netDone = 0, _netTotal = 0;
  FxProgress? _p;
  String? _result;
  bool _resultOk = false;

  bool get _running => _job != null;

  @override
  void initState() {
    super.initState();
    _sub = _fx.progress.listen((p) {
      if (mounted) setState(() => _p = p);
    });
    final board = widget.controller?.state.info?.board;
    _slug = msBoardSlug(boardId: board, boardName: widget.fw.boardName);
    scheduleMicrotask(_load);
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    if (widget.transfer == null) unawaited(_fx.dispose());
    _dl.close();
    super.dispose();
  }

  Future<void> _load() async {
    unawaited(_position());
    unawaited(_radioPack());
    unawaited(_loadPacks());
    unawaited(_loadOffer());
  }

  Future<void> _position() async {
    final s = AppScope.maybeOf(context);
    if (s == null) return;
    final f = s.status.lastFix;
    if (f != null) {
      setState(() {
        _lat = f.lat;
        _lon = f.lon;
      });
      return;
    }
    try {
      final loc = s.activeLocation;
      if (!await loc.ensurePermission()) return;
      final g = await loc.current();
      if (g == null || !mounted) return;
      setState(() {
        _lat = g.lat;
        _lon = g.lon;
      });
    } catch (_) {}
  }

  Future<void> _radioPack() async {
    final api = widget.controller?.api;
    if (api == null || widget.controller?.state.paired != true) return;
    try {
      final m = await api.maps();
      if (!mounted) return;
      setState(() => _onRadio = m.pack == null ? 'No map pack' : (m.pack!.name ?? 'A map pack with no name'));
    } catch (_) {}
  }

  Future<void> _loadPacks() async {
    try {
      final l = await _dl.mapPacks();
      if (mounted) setState(() => _packs = l);
    } on DownloadFailed catch (e) {
      if (mounted) setState(() => _packsError = 'Could not load the map pack list. ${e.message}');
    }
  }

  Future<void> _loadOffer() async {
    final slug = _slug;
    if (slug == null) {
      setState(() => _offerError = 'This app does not know the radio\'s board (${widget.fw.boardName.isEmpty ? 'not reported' : widget.fw.boardName}).');
      return;
    }
    try {
      final o = await _dl.firmware(slug);
      if (mounted) setState(() => _offer = o);
    } on DownloadFailed catch (e) {
      if (mounted) setState(() => _offerError = 'Could not load the update feed. ${e.message}');
    }
  }

  void _begin(String job) => setState(() {
        _job = job;
        _netDone = 0;
        _netTotal = 0;
        _p = null;
        _result = null;
      });

  void _finish(bool ok, String text, {Object? cause}) {
    if (cause != null && mounted) AppScope.maybeOf(context)?.diagnostics.add('Radio file transfer: $text $cause');
    if (!mounted) return;
    setState(() {
      _job = null;
      _result = text;
      _resultOk = ok;
    });
  }

  Future<Uint8List?> _fetch(Uri url, int size, String sha) async {
    try {
      return await _dl.verified(url, size: size, sha256: sha, onProgress: (d, t) {
        if (!mounted) return;
        setState(() {
          _netDone = d;
          _netTotal = t;
        });
      });
    } on DownloadFailed catch (e) {
      _finish(false, e.message);
      return null;
    }
  }

  Future<void> _sendPack(MapPackEntry p) async {
    if (_running) return;
    _begin('Downloading the ${p.name} map pack');
    final bytes = await _fetch(p.url, p.size, p.sha256);
    if (bytes == null || !mounted) return;
    setState(() => _job = 'Sending the ${p.name} map pack to the radio');
    final r = await _fx.upload(FxKind.mapPack, bytes);
    _finish(r.ok, r.ok ? 'Done. The radio has the ${p.name} map pack. ${r.message == 'Sent.' ? '' : r.message}'.trim() : r.message, cause: r.cause);
    if (r.ok) unawaited(_radioPack());
  }

  Future<void> _sendFirmware() async {
    final o = _offer;
    if (o == null || _running) return;
    if (o.board.isNotEmpty && o.board.replaceAll('_', '-') != _slug) {
      _finish(false, 'The update feed is for another board (${o.board}).');
      return;
    }
    // Never a downgrade: the radio runs a newer version than the published one (e.g. radio 0.3.0, stable feed 0.2.0).
    if (compareVersions(o.version, widget.fw.msVersion) < 0) {
      _finish(false, 'This radio runs a newer version than the published one.');
      return;
    }
    if (!o.allowedFrom(widget.fw.msVersion)) {
      _finish(false, 'MeshSonar ${o.version} needs ${o.minVersion} or later on the radio first. Update from a computer on the Firmware page of meshsonar.com.');
      return;
    }
    final ok = await msBConfirm(context,
        key: 'ble-fw',
        title: 'Update the radio to MeshSonar ${o.version}?',
        body: 'This phone downloads it (${msBBytes(o.size)}) and sends it to the radio over Bluetooth. The radio restarts when it '
            'has it. Keep the app open and the radio near the phone until it says Done.',
        confirmLabel: 'Update');
    if (!ok || !mounted) return;
    _begin('Downloading MeshSonar ${o.version}');
    final bytes = await _fetch(Uri.parse(o.url), o.size, o.sha256);
    if (bytes == null || !mounted) return;
    setState(() => _job = 'Sending MeshSonar ${o.version} to the radio');
    // It restarts by itself when it has the file.
    AppScope.maybeOf(context)?.radioRestarts(within: const Duration(minutes: 30));
    final r = await _fx.upload(FxKind.firmware, bytes, restart: true);
    _finish(r.ok, r.ok ? 'Done. ${r.message}' : r.message, cause: r.cause);
  }

  Future<void> _saveLog() async {
    if (_running) return;
    _begin('Downloading the radio log');
    final r = await _fx.download();
    final b = r.bytes;
    if (!r.ok || b == null) {
      _finish(false, r.message, cause: r.cause);
      return;
    }
    if (b.isEmpty) {
      _finish(true, r.message);
      return;
    }
    final now = DateTime.now();
    String two(int x) => x.toString().padLeft(2, '0');
    final name = 'meshsonar-radio-log-${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}.bin';
    try {
      await widget.saveLog(b, name);
      _finish(true, 'Done. ${msBBytes(b.length)} saved as $name.');
    } catch (e) {
      _finish(false, 'Could not save the log. Try again.', cause: e);
    }
  }

  List<Widget> _progress(ThemeData t) {
    final out = <Widget>[];
    final job = _job;
    if (job != null) {
      final p = _p;
      if (p != null && p.running) {
        final what = switch (p.phase) {
          FxPhase.starting => 'waiting for the radio',
          FxPhase.verifying => 'the radio is checking it',
          _ => '${msBBytes(p.done)} of ${msBBytes(p.total)}',
        };
        out.add(MsBProgress('$job: $what', key: const Key('ms-ble-progress'), value: p.phase == FxPhase.starting ? null : p.fraction));
      } else {
        out.add(MsBProgress('$job: ${_netTotal == 0 ? 'starting' : '${msBBytes(_netDone)} of ${msBBytes(_netTotal)}'}',
            key: const Key('ms-ble-progress'), value: _netTotal == 0 ? null : _netDone / _netTotal));
      }
      out.add(MsBButtons([
        OutlinedButton(key: const Key('ms-ble-cancel'), onPressed: () => unawaited(_fx.cancel()), child: const Text('Cancel')),
      ]));
    }
    final r = _result;
    if (r != null) {
      out.add(MsBBlock(child: NoteCard(r, key: const Key('ms-ble-result'), kind: _resultOk ? NoteKind.good : NoteKind.problem)));
    }
    return out;
  }

  List<Widget> _mapPack(ThemeData t) {
    final packs = _packs;
    final out = <Widget>[];
    final rows = <Widget>[
      MsBValueRow(title: 'On the radio', value: _onRadio ?? 'Unknown'),
    ];
    final best = packs == null ? null : suggestMapPack(packs, lat: _lat, lon: _lon);
    if (best != null) {
      rows.add(InsetRow(
        key: const Key('ms-ble-pack-suggested'),
        title: 'Send ${best.name} (${best.slug.toUpperCase()})',
        subtitle: '${msBBytes(best.size)} · nearest to this phone',
        onTap: _running ? null : () => _sendPack(best),
      ));
    }
    out.add(InsetGroup(header: 'Map pack', groupKey: const Key('ms-ble-pack'), rows: rows));
    if (_packsError != null) out.add(MsBError(_packsError, noteKey: const Key('ms-ble-pack-error')));
    if (packs == null && _packsError == null) out.add(const MsBProgress('Loading the map pack list', value: null));
    if (packs != null) {
      final sorted = sortMapPacks(packs, lat: _lat, lon: _lon);
      final shown = _showAll ? sorted : sorted.take(6).toList();
      out.add(InsetGroup(
        header: _lat == null ? 'All areas (A to Z)' : 'Other areas (nearest first)',
        groupKey: const Key('ms-ble-pack-list'),
        rows: [
          for (final p in shown)
            InsetRow(
              key: Key('ms-ble-pack-${p.slug}'),
              title: '${p.name} (${p.slug.toUpperCase()})',
              value: msBBytes(p.size),
              onTap: _running ? null : () => _sendPack(p),
            ),
          if (!_showAll && sorted.length > shown.length)
            InsetRow(key: const Key('ms-ble-pack-all'), title: 'Show all ${sorted.length} areas', onTap: () => setState(() => _showAll = true)),
        ],
      ));
    }
    return out;
  }

  List<Widget> _firmware(ThemeData t) {
    final o = _offer;
    final rows = <Widget>[
      MsBValueRow(title: 'On the radio', value: 'MeshSonar ${widget.fw.msVersion}'),
      if (o != null) MsBValueRow(title: 'Latest (stable)', value: 'MeshSonar ${o.version} · ${msBBytes(o.size)}'),
    ];
    // > 0: the feed is newer (Update); 0: the same version (Send again); < 0: the radio is newer, nothing to send.
    final cmp = o == null ? 0 : compareVersions(o.version, widget.fw.msVersion);
    return [
      InsetGroup(header: 'Firmware', groupKey: const Key('ms-ble-fw'), rows: rows),
      if (_offerError != null) MsBError(_offerError, noteKey: const Key('ms-ble-fw-error')),
      if (o != null && cmp >= 0)
        MsBButtons([
          FilledButton.icon(
            key: const Key('ms-ble-fw-send'),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: _running ? null : _sendFirmware,
            icon: const Icon(Icons.system_update_outlined),
            label: Text(cmp > 0 ? 'Update to ${o.version} over Bluetooth' : 'Send ${o.version} again over Bluetooth'),
          ),
        ]),
      if (o != null && cmp == 0) MsBBlock(child: Text('The radio is up to date.', style: t.textTheme.bodySmall)),
      if (o != null && cmp < 0)
        MsBBlock(
            key: const Key('ms-ble-fw-newer'),
            child: Text('This radio runs a newer version than the published one.', style: t.textTheme.bodySmall)),
    ];
  }

  List<Widget> _log(ThemeData t) => [
        InsetGroup(header: 'Radio log', rows: [
          InsetRow(
            key: const Key('ms-ble-log-save'),
            title: 'Save radio log',
            subtitle: 'Download the packets the radio logged and share the file',
            onTap: _running ? null : _saveLog,
          ),
        ]),
      ];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final children = <Widget>[
      MsBBlock(
        child: Text(
          'This phone downloads the file and sends it over Bluetooth. Keep the app open and the radio near until it says Done. If it stops, start it again and it carries on.',
          style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
        ),
      ),
      ..._progress(t),
      ..._mapPack(t),
      ..._firmware(t),
      ..._log(t),
    ];
    return PopScope(
      canPop: !_running,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _running) {
          showAppToast(context, 'Cancel the transfer first.');
        }
      },
      child: Scaffold(
        key: const Key('ms-ble-transfer'),
        appBar: AppBar(title: const Text('Send over Bluetooth')),
        body: SafeArea(
          child: ListView(
            key: const Key('ms-ble-transfer-list'),
            padding: const EdgeInsets.only(top: Gap.l, bottom: Gap.xl),
            children: [for (final w in children) Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 720), child: w))],
          ),
        ),
      ),
    );
  }
}
