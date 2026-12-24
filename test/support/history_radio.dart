// A companion radio with a message queue and, when [history] is true, the chat history of MeshSonar Firmware 2.4.0+
// (meshsonar-firmware docs/message-history.md). It outlives its links: each [connect] is a new Bluetooth connection.
import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:meshsonar/radio/protocol.dart';
import 'package:meshsonar/radio/radio_api.dart';
import 'package:meshsonar/radio/radio_history.dart';

int nowSecs() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

class HistoryRadio {
  HistoryRadio({this.history = true, this.firmware = 'v1.19.0-ms2.4.0'});
  final bool history;
  final String firmware;
  final Uint8List publicKey = Uint8List(32)..[0] = 0xE8;
  final List<Uint8List> queue = [];
  final Map<int, (String, Uint8List)> channels = {};
  final List<(Uint8List, String)> contacts = [];

  int storeId = 7001;
  int _next = 1;
  final Map<int, HistRecord> records = {};

  /// What the app asked for, in order: 'sync', 'get 5', 'read ch 9'.
  final List<String> asked = [];

  /// Number of MSG_REC frames still to lose on the way.
  int loseRecs = 0;

  /// The link drops after this many more MSG_REC frames.
  int? dropAfterRecs;

  /// This many GET_CHANNEL commands are answered with an error.
  int failChannelReads = 0;

  /// MSG_GET is not answered while true.
  bool deaf = false;
  HistoryLinkSim? link;

  HistoryLinkSim connect() => link = HistoryLinkSim(this);

  List<int> channelKey(int slot) => [slot, ...sha256.convert(Uint8List(32)..setRange(0, 16, channels[slot]!.$2)).bytes.take(5)];

  int add(HistRecord Function(int id) make) {
    final id = _next++;
    records[id] = make(id);
    if (history && link != null) link!.changed(id);
    return id;
  }

  void put(HistRecord r) {
    records[r.id] = r;
    if (history && link != null) link!.changed(r.id);
  }

  HistRecord edit(int id, {int? status, int? flags}) {
    final r = records[id]!;
    final n = HistRecord(
        id: r.id, kind: r.kind, status: status ?? r.status, flags: flags ?? r.flags, snr: r.snr, hops: r.hops, key: r.key, ts: r.ts, senderTs: r.senderTs, senderName: r.senderName, text: r.text);
    put(n);
    return n;
  }

  /// A new history file: ids start again.
  void newStore(int id) {
    storeId = id;
    _next = 1;
    records.clear();
  }

  /// A direct message reaches the radio at [at]. [taken]: another app already took it out of the queue.
  int dm(Uint8List from, String text, {required int at, int? senderTs, bool taken = false, int flags = 0}) {
    final ts = senderTs ?? at;
    if (!taken) {
      queue.add(encodeContactText(from, text, txtType: txtTypePlain, timestamp: ts, pathLen: 0xFF, snrDb: 5));
      link?.waiting();
    }
    return add((id) => HistRecord(id: id, kind: HistKind.dmIn, key: Uint8List.fromList(from.sublist(0, 6)), ts: at, senderTs: ts, flags: flags, text: text));
  }

  int channel(int slot, String name, String text, {required int at, int? senderTs, bool taken = false, int flags = 0}) {
    final ts = senderTs ?? at;
    if (!taken) {
      queue.add(encodeChannelMsg(slot, '$name: $text', timestamp: ts, pathLen: 1, snrDb: 4));
      link?.waiting();
    }
    return add((id) => HistRecord(
        id: id, kind: HistKind.channelIn, key: Uint8List.fromList(channelKey(slot)), hops: 1, ts: at, senderTs: ts, flags: flags, senderName: name, text: text));
  }

  /// A message typed on the radio itself.
  int typedDm(Uint8List to, String text, {required int at, int status = HistStatus.sending}) =>
      add((id) => HistRecord(id: id, kind: HistKind.dmOut, status: status, key: Uint8List.fromList(to.sublist(0, 6)), ts: at, senderTs: at, text: text));

  int typedChannel(int slot, String text, {required int at, int status = HistStatus.heard, bool viaApp = false}) => add((id) => HistRecord(
      id: id, kind: HistKind.channelOut, status: status, flags: viaApp ? HistFlag.viaApp : 0, key: Uint8List.fromList(channelKey(slot)), ts: at, senderTs: at, text: text));
}

class HistoryLinkSim implements ByteTransport {
  final HistoryRadio r;
  final _in = StreamController<Uint8List>.broadcast();
  bool _up = true;
  bool _asked = false;
  HistoryLinkSim(this.r);

  @override
  Stream<Uint8List> get incoming => _in.stream;
  @override
  bool get isConnected => _up;

  void _emit(Uint8List f) => scheduleMicrotask(() {
        if (_up && !_in.isClosed) _in.add(f);
      });

  void waiting() => _emit(encodeMsgWaiting());

  /// Only a link that asked for the history gets the push.
  void changed(int id) {
    if (_asked) _emit(encodeHistChanged(id, r._next - 1));
  }

  @override
  Future<void> disconnect() async {
    if (!_up) return;
    _up = false;
    if (identical(r.link, this)) r.link = null;
    await _in.close();
  }

  @override
  Future<void> send(Uint8List f) async {
    if (!_up) throw StateError('disconnected');
    switch (f[0]) {
      case Cmd.deviceQuery:
        _emit(encodeDeviceInfo(firmwareVerCode: 14, maxContactsHalf: 50, maxChannels: 4, buildDate: '24 Dec 2026', manufacturer: 'Heltec V4', firmwareVersion: r.firmware));
      case Cmd.appStart:
        _emit(encodeSelfInfo(txPowerDbm: 22, maxTxPowerDbm: 22, publicKey: r.publicKey, freqKhz: 910525, bwHz: 62500, sf: 7, cr: 5, name: 'V4'));
      case Cmd.setDeviceTime:
        _emit(encodeOk());
      case Cmd.getContacts:
        _emit(encodeContactsStart(r.contacts.length));
        for (final (k, n) in r.contacts) {
          _emit(encodeContactFrame(k, type: 1, name: n, lastMod: 5));
        }
        _emit(encodeEndOfContacts(5));
      case Cmd.getChannel:
        if (r.failChannelReads > 0) {
          r.failChannelReads--;
          return _emit(encodeErr(ErrCode.badState));
        }
        final c = r.channels[f[1]];
        _emit(f[1] >= 4 ? encodeErr(ErrCode.notFound) : encodeChannelInfo(f[1], c?.$1 ?? '', c?.$2 ?? Uint8List(16)));
      case Cmd.syncNextMessage:
        r.asked.add('sync');
        _emit(r.queue.isEmpty ? encodeNoMoreMessages() : r.queue.removeAt(0));
      case Cmd.sendTxtMsg:
        final ts = ByteData.sublistView(f).getUint32(3, Endian.little);
        r.add((id) => HistRecord(
            id: id, kind: HistKind.dmOut, status: HistStatus.sentFlood, flags: HistFlag.viaApp, key: Uint8List.fromList(f.sublist(7, 13)), ts: nowSecs(), senderTs: ts, text: String.fromCharCodes(f.sublist(13))));
        _emit(encodeSent(flood: true, tag: 4242, estTimeoutMs: 60000));
      case Cmd.sendChannelTxtMsg:
        final ts = ByteData.sublistView(f).getUint32(3, Endian.little);
        r.typedChannel(f[2], String.fromCharCodes(f.sublist(7)), at: ts, viaApp: true, status: HistStatus.sentFlood);
        _emit(encodeOk());
      case HistCmd.get when r.history:
        _asked = true;
        final from = ByteData.sublistView(f).getUint32(1, Endian.little);
        r.asked.add('get $from');
        if (!r.deaf) _serve(from, f[5] == 0 ? 16 : f[5]);
      case HistCmd.read when r.history:
        r.asked.add('read ${f[1] == 1 ? 'ch' : 'dm'} ${ByteData.sublistView(f).getUint32(8, Endian.little)}');
      default:
        _emit(encodeErr(ErrCode.unsupportedCmd));
    }
  }

  void _serve(int from, int max) {
    final ids = r.records.keys.where((i) => i >= from).toList()..sort();
    final page = ids.take(max).toList();
    for (final id in page) {
      for (final frame in encodeHistRec(r.records[id]!)) {
        if (r.dropAfterRecs != null && r.dropAfterRecs! <= 0) {
          r.dropAfterRecs = null;
          scheduleMicrotask(disconnect);
          return;
        }
        if (r.dropAfterRecs != null) r.dropAfterRecs = r.dropAfterRecs! - 1;
        if (r.loseRecs > 0) {
          r.loseRecs--;
          continue;
        }
        _emit(frame);
      }
    }
    final all = r.records.keys;
    _emit(encodeHistDone(HistDone(
        lastId: page.isEmpty ? 0 : page.last,
        newestId: r._next - 1,
        oldestId: all.isEmpty ? 0 : all.reduce((a, b) => a < b ? a : b),
        storeId: r.storeId,
        more: ids.length > page.length,
        sent: page.length)));
  }
}
