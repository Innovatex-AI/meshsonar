import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/msradio/radio_downloads.dart';
import 'package:meshsonar/core/msradio/radio_file_transfer.dart';
import 'package:meshsonar/radio/radio_fx.dart';

/// A radio following the FX contract: acks every [ackEvery] bytes, keeps what it got across FX_BEGINs of the same
/// file (resume), can drop frames, go silent, refuse, and serve a log download.
class _Radio {
  final StreamController<Uint8List> pushes = StreamController.broadcast();
  final int ackEvery;
  _Radio({this.ackEvery = 4096});

  int kind = 0, total = 0, got = 0;
  Uint8List? sha;
  final BytesBuilder file = BytesBuilder();
  int maxOutstanding = 0; // most bytes seen beyond what was acked
  int lastAck = 0;
  final List<int> cmds = [];
  int? endFlags;
  int begins = 0;
  bool aborted = false;

  /// FX_DATA frame numbers to drop (counted from 0 over the whole run).
  Set<int> drop = {};
  int dataFrames = 0;

  /// Stop answering after this many bytes until the next FX_BEGIN.
  int? silentAt;
  bool silent = false;
  bool refuse = false;
  bool badVerify = false;

  // download
  Uint8List log = Uint8List(0);
  Set<int> dropDown = {};

  void _status(int state, {String msg = '', int err = 0}) {
    pushes.add(encodeFxStatus(FxStatus(kind: kind, state: state, offsetAcked: got, total: total, errCode: err, message: msg)));
  }

  Future<void> write(Uint8List f) async {
    cmds.add(f[0]);
    scheduleMicrotask(() => _on(f));
  }

  void _on(Uint8List f) {
    final d = ByteData.sublistView(f);
    switch (f[0]) {
      case FxCmd.begin:
        begins++;
        final b = decodeFxBegin(f)!;
        silent = false;
        if (refuse) {
          kind = b.kind;
          _status(FxState.error, msg: 'Not enough space', err: 3);
          return;
        }
        if (b.kind == FxKind.log) {
          kind = b.kind;
          total = log.length;
          got = 0;
          _status(FxState.ready);
          _streamLog();
          return;
        }
        final same = kind == b.kind && total == b.totalSize && sha != null && _eq(sha!, b.sha256);
        if (!same) {
          kind = b.kind;
          total = b.totalSize;
          sha = b.sha256;
          got = 0;
          file.clear();
        }
        lastAck = got;
        _status(got == 0 ? FxState.ready : FxState.receiving);
      case FxCmd.data:
        final n = dataFrames++;
        if (drop.contains(n) || silent) return;
        final off = d.getUint32(1, Endian.little);
        final bytes = f.sublist(5);
        if (off != got) return; // out of order: ignored, the app resumes from offset_acked
        file.add(bytes);
        got += bytes.length;
        final out = (got - lastAck);
        if (out > maxOutstanding) maxOutstanding = out;
        if (silentAt != null && got >= silentAt!) {
          silentAt = null;
          silent = true;
          return;
        }
        if (got - lastAck >= ackEvery || got == total) {
          lastAck = got;
          _status(FxState.receiving);
        }
      case FxCmd.end:
        endFlags = f[1];
        _status(FxState.verifying);
        final ok = !badVerify && _eq(Uint8List.fromList(crypto.sha256.convert(file.toBytes()).bytes), sha!);
        scheduleMicrotask(() => ok ? _status(FxState.done, msg: 'Map pack installed') : _status(FxState.error, msg: 'SHA-256 does not match', err: 7));
      case FxCmd.abort:
        aborted = true;
    }
  }

  void _streamLog() {
    var i = 0;
    for (var o = 0; o < log.length; o += 165) {
      final n = i++;
      final chunk = log.sublist(o, (o + 165).clamp(0, log.length));
      if (dropDown.remove(n)) continue;
      pushes.add(encodeFxDownData(o, chunk));
    }
    got = log.length;
    _status(FxState.done);
  }

  static bool _eq(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

Uint8List _data(int n) => Uint8List.fromList(List.generate(n, (i) => (i * 31 + 7) & 0xff));

RadioFileTransfer _fx(_Radio r, {List<bool>? pauses}) => RadioFileTransfer(
      write: r.write,
      pushes: r.pushes.stream,
      pauseBacklog: pauses?.add,
      statusTimeout: const Duration(milliseconds: 80),
      verifyTimeout: const Duration(milliseconds: 200),
      retries: 3,
    );

void main() {
  group('codec', () {
    test('FX_BEGIN layout', () {
      final sha = List.generate(32, (i) => i);
      final f = encodeFxBegin(kind: FxKind.firmware, totalSize: 0x01020304, sha256: sha, chunkSize: 165);
      expect(f.length, 40);
      expect(f[0], 0xE4);
      expect(f[1], 2);
      expect(f.sublist(2, 6), [4, 3, 2, 1]);
      expect(f.sublist(6, 38), sha);
      expect(f.sublist(38), [165, 0]);
      final b = decodeFxBegin(f)!;
      expect((b.kind, b.totalSize, b.chunkSize), (2, 0x01020304, 165));
      expect(encodeFxBegin(kind: FxKind.log, totalSize: 0).sublist(6, 38), List.filled(32, 0));
    });

    test('FX_DATA, FX_END, FX_ABORT', () {
      final f = encodeFxData(0x10203, [9, 8, 7]);
      expect(f, [0xE5, 3, 2, 1, 0, 9, 8, 7]);
      expect(encodeFxData(0, List.filled(fxMaxChunk, 1)).length, fxMaxFrame);
      expect(() => encodeFxData(0, List.filled(fxMaxChunk + 1, 1)), throwsArgumentError);
      expect(encodeFxEnd(restart: true), [0xE6, 1]);
      expect(encodeFxEnd(), [0xE6, 0]);
      expect(encodeFxAbort(), [0xE7]);
    });

    test('FX_STATUS and download FX_DATA round trip', () {
      final s = decodeFxPush(encodeFxStatus(const FxStatus(kind: 1, state: 2, offsetAcked: 4096, total: 9000, errCode: 0, message: 'writing')))
          as FxStatus;
      expect((s.kind, s.state, s.offsetAcked, s.total, s.message), (1, 2, 4096, 9000, 'writing'));
      final raw = Uint8List.fromList([0xEC, 1, 5, 0, 0, 0, 0, 0, 0, 0, 0, 3, ...'No space'.codeUnits, 0, 0]);
      final e = decodeFxPush(raw) as FxStatus;
      expect((e.isError, e.errCode, e.message), (true, 3, 'No space'));
      expect(decodeFxPush(Uint8List.fromList([0xEC, 1, 2])), isNull);
      final dd = decodeFxPush(encodeFxDownData(330, [1, 2, 3])) as FxDownData;
      expect(dd.offset, 330);
      expect(dd.bytes, [1, 2, 3]);
      expect(decodeFxPush(Uint8List.fromList([0xE9, 0])), isNull);
    });
  });

  group('upload', () {
    test('sends the whole file inside the 8 KB window, FX_END, done; backlog paused and resumed', () async {
      final r = _Radio();
      final pauses = <bool>[];
      final fx = _fx(r, pauses: pauses);
      final data = _data(30000);
      final seen = <FxPhase>[];
      fx.progress.listen((p) => seen.add(p.phase));
      final res = await fx.upload(FxKind.mapPack, data);
      expect(res.ok, isTrue, reason: res.message);
      expect(r.file.toBytes(), data);
      expect(r.maxOutstanding, lessThanOrEqualTo(fxWindow));
      expect(r.endFlags, 0);
      expect(pauses, [true, false]);
      expect(seen.first, FxPhase.starting);
      expect(seen, contains(FxPhase.verifying));
      expect(fx.last.phase, FxPhase.done);
    });

    test('never more than 8 KB beyond offset_acked when the radio acks slowly', () async {
      final r = _Radio(ackEvery: 8192);
      final fx = _fx(r);
      final res = await fx.upload(FxKind.mapPack, _data(40000));
      expect(res.ok, isTrue, reason: res.message);
      expect(r.maxOutstanding, lessThanOrEqualTo(fxWindow));
    });

    test('firmware: FX_END with the restart bit', () async {
      final r = _Radio();
      final res = await _fx(r).upload(FxKind.firmware, _data(5000), restart: true);
      expect(res.ok, isTrue);
      expect(r.endFlags, fxEndRestart);
    });

    test('a dropped frame: the status stalls, FX_BEGIN again resumes from offset_acked', () async {
      final r = _Radio()..drop = {10};
      final data = _data(20000);
      final res = await _fx(r).upload(FxKind.mapPack, data);
      expect(res.ok, isTrue, reason: res.message);
      expect(r.file.toBytes(), data);
      expect(r.begins, greaterThanOrEqualTo(2));
    });

    test('resume: a second upload of the same file carries on from where the radio stopped', () async {
      final r = _Radio()..silentAt = 12000;
      final data = _data(30000);
      final fx = RadioFileTransfer(write: r.write, pushes: r.pushes.stream, statusTimeout: const Duration(milliseconds: 60), retries: 0);
      final first = await fx.upload(FxKind.mapPack, data);
      expect(first.ok, isFalse);
      final had = r.got;
      expect(had, greaterThan(0));
      r.dataFrames = 0;
      final framesBefore = r.cmds.where((c) => c == FxCmd.data).length;
      final second = await _fx(r).upload(FxKind.mapPack, data);
      expect(second.ok, isTrue, reason: second.message);
      expect(r.file.toBytes(), data);
      final sentAgain = r.cmds.where((c) => c == FxCmd.data).length - framesBefore;
      expect(sentAgain, lessThan((data.length / fxMaxChunk).ceil()), reason: 'resumed, not from 0');
    });

    test('the radio refuses: its message, FX_ABORT, backlog resumed', () async {
      final r = _Radio()..refuse = true;
      final pauses = <bool>[];
      final res = await _fx(r, pauses: pauses).upload(FxKind.mapPack, _data(100));
      expect(res.ok, isFalse);
      expect(res.message, 'Not enough space');
      expect(r.aborted, isTrue);
      expect(pauses, [true, false]);
    });

    test('a bad SHA-256 on the radio fails with its words', () async {
      final r = _Radio()..badVerify = true;
      final res = await _fx(r).upload(FxKind.mapPack, _data(1000));
      expect(res.ok, isFalse);
      expect(res.message, 'SHA-256 does not match');
    });

    test('no answer at all (old firmware) times out', () async {
      final pushes = StreamController<Uint8List>.broadcast();
      final fx = RadioFileTransfer(write: (_) async {}, pushes: pushes.stream, statusTimeout: const Duration(milliseconds: 30), retries: 1);
      final res = await fx.upload(FxKind.mapPack, _data(10));
      expect(res.ok, isFalse);
      expect(res.message, contains('did not answer'));
    });

    test('cancel sends FX_ABORT and reports cancelled', () async {
      final r = _Radio(ackEvery: 1 << 30); // never acks: the upload waits at the window
      final fx = _fx(r);
      final f = fx.upload(FxKind.mapPack, _data(50000));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await fx.cancel();
      final res = await f;
      expect(res.ok, isFalse);
      expect(res.message, 'Canceled.');
      expect(r.cmds, contains(FxCmd.abort));
      expect(fx.last.phase, FxPhase.cancelled);
    });

    test('one transfer at a time', () async {
      final r = _Radio();
      final fx = _fx(r);
      final a = fx.upload(FxKind.mapPack, _data(3000));
      final b = await fx.upload(FxKind.mapPack, _data(10));
      expect(b.ok, isFalse);
      expect((await a).ok, isTrue);
    });
  });

  group('download', () {
    test('the radio log arrives whole', () async {
      final r = _Radio()..log = _data(2000);
      final res = await _fx(r).download();
      expect(res.ok, isTrue, reason: res.message);
      expect(res.bytes, r.log);
    });

    test('a gap starts it again from 0', () async {
      final r = _Radio()
        ..log = _data(2000)
        ..dropDown = {3};
      final res = await _fx(r).download();
      expect(res.ok, isTrue, reason: res.message);
      expect(res.bytes, r.log);
      expect(r.begins, 2);
    });

    test('an empty log', () async {
      final r = _Radio();
      final res = await _fx(r).download();
      expect(res.ok, isTrue);
      expect(res.bytes, isEmpty);
    });
  });

  group('downloads catalog', () {
    const sha = 'e48489484fbf24cf38d4fe9c9d306a0e1711f6caf20fcdf7fa490e147d5e5b8d';
    const index = 'cmh|Columbus, OH|39.9612|-82.9988|-83.800|39.400|-82.200|40.500|6400000|$sha|cmh-20261108.msmp\n'
        'cin|Cincinnati, OH|39.1031|-84.5120|-85.000|38.800|-84.000|39.500|5000000|$sha|cin-20261108.msmp\n'
        'big|Greater Ohio|40.0|-82.5|-85.000|38.000|-80.000|42.000|6000000|$sha|big-20261108.msmp\n'
        'bad|Broken|x|0|0|0|0|0|1|$sha|bad.msmp\n';

    test('index.txt parses and skips bad lines', () {
      final l = parseMapIndex(index);
      expect(l.map((e) => e.slug), ['cmh', 'cin', 'big']);
      expect(l.first.url.toString(), 'https://meshsonar.com/firmware/maps/cmh-20261108.msmp');
      expect(l.first.size, 6400000);
    });

    test('suggestion: smallest box holding the phone, else nearest', () {
      final l = parseMapIndex(index);
      expect(suggestMapPack(l, lat: 40.1, lon: -82.9)!.slug, 'cmh'); // inside cmh and big: cmh is smaller
      expect(suggestMapPack(l, lat: 36.0, lon: -84.5)!.slug, 'cin'); // inside none: nearest
      expect(suggestMapPack(l), isNull);
      expect(sortMapPacks(l).map((e) => e.slug), ['cin', 'cmh', 'big']);
    });

    test('board slug', () {
      expect(msBoardSlug(boardId: 'heltec_v4_r8_touch'), 'heltec-v4-r8-touch');
      expect(msBoardSlug(boardName: 'Heltec V4 R8 TFT'), 'heltec-v4-r8-touch');
      expect(msBoardSlug(boardName: 'Heltec V4.3 TFT'), 'heltec-v4-touch');
      expect(msBoardSlug(boardId: 'lilygo_tdeck'), 'lilygo-tdeck');
      expect(msBoardSlug(boardName: 'LilyGo T-Deck'), 'lilygo-tdeck');
      expect(msBoardSlug(boardName: 'Elecrow ThinkNode M9'), 'thinknode-m9');
      expect(msBoardSlug(boardName: 'LilyGo T-Deck Pro'), isNull);
      expect(msBoardSlug(boardName: 'RAK 4631'), isNull);
      expect(msFirmwareFeedUrl('heltec-v4-touch').toString(), 'https://meshsonar.com/firmware/heltec-v4-touch/stable.json');
    });

    test('feed checked like the radio', () {
      final o = FirmwareOffer.tryParse(
          '{"version":"0.2.0","build":3,"board":"heltec_v4_touch","url":"https://meshsonar.com/x.bin","size":2862240,"sha256":"${sha.toUpperCase()}","min_version":"0.1.0"}')!;
      expect((o.version, o.size, o.sha256, o.board), ('0.2.0', 2862240, sha, 'heltec_v4_touch'));
      expect(o.allowedFrom('0.1.5'), isTrue);
      expect(o.allowedFrom('0.0.9'), isFalse);
      expect(FirmwareOffer.tryParse('{"version":"0.2.0","url":"http://x","size":1,"sha256":"$sha"}'), isNull);
      expect(FirmwareOffer.tryParse('not json'), isNull);
      expect(compareVersions('0.10.0', '0.9.9'), 1);
    });
  });
}
