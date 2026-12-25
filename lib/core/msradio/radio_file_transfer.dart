// MeshSonar radio file transfer over Bluetooth (lib/radio/radio_fx.dart): sends a map pack (kind 1) or a firmware image
// (kind 2) to the connected MeshSonar radio, or downloads its packet log (kind 3). One transfer at a time; the backlog
// hand-off (RadioBacklogPuller) is paused while one runs so its BK_GET rounds do not share the link.
//   * Upload: FX_BEGIN (size, SHA-256, chunk), the radio's FX_STATUS gives offset_acked (0, or where an earlier transfer
//     of the same file stopped: resume), then FX_DATA frames with at most [window] bytes beyond offset_acked. The radio
//     sends FX_STATUS about every 4 KB. When no status comes for [statusTimeout] the app sends FX_BEGIN again (same size
//     and SHA-256) and carries on from the offset_acked it answers; after [retries] such rounds in a row it gives up.
//     When offset_acked reaches the size: FX_END (bit 0 = restart, firmware), then FX_STATUS verifying / done.
//   * Download: FX_BEGIN kind 3 (size 0, SHA-256 zeros); FX_STATUS ready gives the total, then the radio streams FX_DATA
//     (0xED) frames. A gap or a stall starts the download again from 0 (FX_ABORT, FX_BEGIN), up to [retries] times.
//   * Cancel sends FX_ABORT.
// Pure Dart: no Flutter imports.
import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import '../../radio/radio_fx.dart';

enum FxPhase { starting, sending, receiving, verifying, done, failed, cancelled }

class FxProgress {
  final FxPhase phase;
  final int kind;

  /// Bytes the radio confirmed (upload) or the app received (download).
  final int done;
  final int total;

  /// The radio's own text (FX_STATUS message) or the app's reason when it failed.
  final String message;
  const FxProgress(this.phase, {this.kind = 0, this.done = 0, this.total = 0, this.message = ''});

  double get fraction => total <= 0 ? 0 : (done / total).clamp(0.0, 1.0);
  bool get running => phase == FxPhase.starting || phase == FxPhase.sending || phase == FxPhase.receiving || phase == FxPhase.verifying;
}

class FxResult {
  final bool ok;
  final String message;

  /// The downloaded file (kind 3).
  final Uint8List? bytes;

  /// The raw error behind [message], for the diagnostic log. Never shown.
  final Object? cause;
  const FxResult(this.ok, this.message, {this.bytes, this.cause});
}

class _Stop implements Exception {
  final FxResult r;
  const _Stop(this.r);
}

class RadioFileTransfer {
  final Future<void> Function(Uint8List frame) write;
  final Stream<Uint8List> pushes;

  /// Writes FX_DATA frames ([write] when not given): the link's quiet write, so a pack is not thousands of log lines.
  final Future<void> Function(Uint8List frame)? writeData;

  /// Pauses (true) and resumes (false) the backlog hand-off.
  final void Function(bool paused)? pauseBacklog;
  final int window;
  final int chunk;
  final Duration statusTimeout;
  final Duration verifyTimeout;
  final int retries;

  RadioFileTransfer({
    required this.write,
    required this.pushes,
    this.writeData,
    this.pauseBacklog,
    this.window = fxWindow,
    this.chunk = fxMaxChunk,
    this.statusTimeout = const Duration(seconds: 10),
    this.verifyTimeout = const Duration(seconds: 60),
    this.retries = 5,
  }) : assert(chunk > 0 && chunk <= fxMaxChunk);

  final StreamController<FxProgress> _changes = StreamController.broadcast();
  Stream<FxProgress> get progress => _changes.stream;
  FxProgress _last = const FxProgress(FxPhase.done);
  FxProgress get last => _last;

  bool _busy = false;
  bool get busy => _busy;
  bool _cancelled = false;
  int _kind = 0;

  StreamSubscription<Uint8List>? _sub;
  FxStatus? _status;
  int _seq = 0; // bumps on every FX frame of this transfer
  Completer<void>? _tick;

  // download
  BytesBuilder? _down;
  int _downAt = 0;
  bool _gap = false;

  /// A download round was asked for: its FX_STATUS ready opens the buffer, so frames left from an aborted round (which
  /// all come before that status on the link) are not taken as this round's.
  bool _downArm = false;

  void _emit(FxProgress p) {
    _last = p;
    if (!_changes.isClosed) _changes.add(p);
  }

  void _onPush(Uint8List f) {
    if (f.isEmpty || !FxPush.isFx(f[0])) return;
    final m = decodeFxPush(f);
    switch (m) {
      case FxStatus():
        if (m.kind != _kind && m.kind != 0) return;
        _status = m;
        if (_kind == FxKind.log && _downArm && (m.state == FxState.ready || m.state == FxState.receiving)) {
          _downArm = false;
          _down = BytesBuilder(copy: false);
          _downAt = 0;
          _gap = false;
        }
      case FxDownData():
        if (_kind != FxKind.log) return;
        final b = _down;
        if (b == null) return;
        if (m.offset == _downAt) {
          b.add(m.bytes);
          _downAt += m.bytes.length;
        } else if (m.offset > _downAt) {
          _gap = true;
        } // an older offset: a repeat, ignored
      default:
        return;
    }
    _seq++;
    final t = _tick;
    _tick = null;
    t?.complete();
  }

  /// Waits until a frame newer than [since] came; false on [timeout] or cancel.
  Future<bool> _wait(int since, Duration timeout) async {
    final until = DateTime.now().add(timeout);
    while (_seq == since) {
      if (_cancelled) return false;
      final left = until.difference(DateTime.now());
      if (left <= Duration.zero) return false;
      final c = _tick ??= Completer<void>();
      try {
        await c.future.timeout(left);
      } on TimeoutException {
        return false;
      }
    }
    return !_cancelled;
  }

  void _checkCancel() {
    if (_cancelled) throw _Stop(FxResult(false, 'Canceled.'));
  }

  Never _fail(String why) => throw _Stop(FxResult(false, why));

  String _radioError(FxStatus s) => s.message.isNotEmpty ? s.message : 'The radio stopped the transfer (error ${s.errCode}).';

  /// FX_BEGIN, then the radio's first answer for this kind.
  Future<FxStatus> _begin(int kind, int total, List<int>? sha) async {
    for (var a = 0; a <= retries; a++) {
      _checkCancel();
      final since = _seq;
      _status = null;
      await write(encodeFxBegin(kind: kind, totalSize: total, sha256: sha, chunkSize: chunk));
      var seen = since;
      while (await _wait(seen, statusTimeout)) {
        seen = _seq;
        final s = _status;
        if (s == null) continue; // a download data frame from before
        if (s.isError) _fail(_radioError(s));
        if (s.state != FxState.idle) return s;
      }
      _checkCancel();
    }
    _fail('The radio did not answer. Its firmware may not have Bluetooth transfer yet.');
  }

  Future<FxResult> _run(int kind, Future<FxResult> Function() body) async {
    if (_busy) return const FxResult(false, 'Another transfer is running.');
    _busy = true;
    _cancelled = false;
    _kind = kind;
    _status = null;
    _sub ??= pushes.listen(_onPush);
    pauseBacklog?.call(true);
    try {
      final r = await body();
      _emit(FxProgress(FxPhase.done, kind: kind, done: _last.total, total: _last.total, message: r.message));
      return r;
    } on _Stop catch (s) {
      if (_cancelled) {
        _emit(FxProgress(FxPhase.cancelled, kind: kind, done: _last.done, total: _last.total, message: 'Canceled.'));
        return const FxResult(false, 'Canceled.');
      }
      try {
        await write(encodeFxAbort());
      } catch (_) {}
      _emit(FxProgress(FxPhase.failed, kind: kind, done: _last.done, total: _last.total, message: s.r.message));
      return s.r;
    } catch (e) {
      const m = 'The connection to the radio broke off. Stay close to it and try again.';
      _emit(FxProgress(FxPhase.failed, kind: kind, done: _last.done, total: _last.total, message: m));
      return FxResult(false, m, cause: e);
    } finally {
      _down = null;
      _downArm = false;
      _busy = false;
      _kind = 0;
      pauseBacklog?.call(false);
    }
  }

  /// Sends [data] as [kind] (FxKind.mapPack or FxKind.firmware). [restart]: FX_END bit 0 (firmware).
  Future<FxResult> upload(int kind, Uint8List data, {bool restart = false}) => _run(kind, () async {
        final total = data.length;
        if (total == 0) _fail('The file is empty.');
        final sha = crypto.sha256.convert(data).bytes;
        _emit(FxProgress(FxPhase.starting, kind: kind, total: total));
        var st = await _begin(kind, total, sha);
        var acked = st.offsetAcked.clamp(0, total);
        var sent = acked;
        var seen = _seq;
        var misses = 0;
        _emit(FxProgress(FxPhase.sending, kind: kind, done: acked, total: total, message: st.message));
        while (acked < total) {
          _checkCancel();
          if (_seq != seen) {
            seen = _seq;
            final s = _status;
            if (s != null) {
              if (s.isError) _fail(_radioError(s));
              st = s;
              if (s.offsetAcked > acked) misses = 0;
              acked = s.offsetAcked.clamp(0, total);
              if (sent < acked) sent = acked;
              _emit(FxProgress(FxPhase.sending, kind: kind, done: acked, total: total, message: s.message));
              if (s.state == FxState.verifying || s.state == FxState.done) break;
            }
          }
          if (acked >= total) break;
          if (sent < total && sent - acked < window) {
            // never more than [window] bytes beyond offset_acked
            final n = [total - sent, chunk, window - (sent - acked)].reduce((a, b) => a < b ? a : b);
            await (writeData ?? write)(encodeFxData(sent, Uint8List.sublistView(data, sent, sent + n)));
            sent += n;
            continue;
          }
          if (await _wait(seen, statusTimeout)) continue;
          _checkCancel();
          // No status: ask where the radio is (FX_BEGIN with the same size and SHA-256 resumes) and go on from there.
          if (++misses > retries) _fail('The radio stopped answering at ${_pct(acked, total)}.');
          st = await _begin(kind, total, sha);
          seen = _seq;
          acked = st.offsetAcked.clamp(0, total);
          sent = acked;
        }
        // Everything confirmed: FX_END, then verifying / done.
        _emit(FxProgress(FxPhase.verifying, kind: kind, done: total, total: total, message: 'Checking on the radio...'));
        var verifying = st.state == FxState.verifying;
        if (st.state != FxState.done) {
          seen = _seq;
          await write(encodeFxEnd(restart: restart));
          while (true) {
            if (!await _wait(seen, verifyTimeout)) {
              _checkCancel();
              if (restart && verifying) return const FxResult(true, 'Sent. The radio is restarting.');
              _fail('The radio did not confirm the file.');
            }
            seen = _seq;
            final s = _status;
            if (s == null) continue;
            if (s.isError) _fail(_radioError(s));
            if (s.state == FxState.verifying) verifying = true;
            if (s.state == FxState.done) {
              st = s;
              break;
            }
          }
        }
        final msg = st.message.isNotEmpty ? st.message : (restart ? 'Sent. The radio is restarting.' : 'Sent.');
        return FxResult(true, msg);
      });

  /// Downloads the radio's packet log (kind 3).
  Future<FxResult> download() => _run(FxKind.log, () async {
        _emit(const FxProgress(FxPhase.starting, kind: FxKind.log));
        for (var round = 0; round <= retries; round++) {
          _checkCancel();
          if (round > 0) await write(encodeFxAbort());
          _down = null;
          _downAt = 0;
          _gap = false;
          _downArm = true;
          final st = await _begin(FxKind.log, 0, null);
          final total = st.total;
          _emit(FxProgress(FxPhase.receiving, kind: FxKind.log, done: _downAt, total: total, message: st.message));
          var seen = _seq;
          while (_downAt < total && !_gap) {
            if (!await _wait(seen, statusTimeout)) break;
            seen = _seq;
            final s = _status;
            if (s != null && s.isError) _fail(_radioError(s));
            _emit(FxProgress(FxPhase.receiving, kind: FxKind.log, done: _downAt.clamp(0, total), total: total, message: s?.message ?? ''));
          }
          _checkCancel();
          if (total == 0) return FxResult(true, 'The radio log is empty.', bytes: Uint8List(0));
          final buf = _down;
          if (!_gap && buf != null && _downAt >= total) {
            return FxResult(true, 'Saved.', bytes: Uint8List.sublistView(buf.toBytes(), 0, total));
          }
        }
        _fail('The download kept stopping at ${_pct(_downAt, _last.total)}.');
      });

  /// Stops the running transfer (FX_ABORT).
  Future<void> cancel() async {
    if (!_busy) return;
    _cancelled = true;
    final t = _tick;
    _tick = null;
    t?.complete();
    try {
      await write(encodeFxAbort());
    } catch (_) {}
  }

  Future<void> dispose() async {
    await cancel();
    await _sub?.cancel();
    _sub = null;
    await _changes.close();
  }
}

String _pct(int done, int total) => total <= 0 ? '0%' : '${(done * 100 / total).floor()}%';
