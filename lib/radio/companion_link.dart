// MeshCoreCompanionLink: a CompanionLink over any ByteTransport (BLE, or the simulator).
//
// Command flow follows MeshCore firmware docs/companion_protocol.md ("Command Sequencing": one command at a time,
// wait for the reply, ~5 s timeout) and examples/companion_radio/MyMesh.cpp (MIT, © 2025 Scott Powell /
// rippleradios.com). ensureChannel() is adapted from the MeshMapper web client (MIT, © 2025 MrAlders0n),
// content/wardrive.js ensureChannel()/createWardriveChannel(): find the channel by name, otherwise write it into the
// first empty slot with the hashtag-derived secret. Noise floor comes from CMD_GET_STATS/STATS_TYPE_RADIO as
// MeshMapper's getRadioStats() does.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import '../core/drive_context.dart';
import '../core/model.dart';
import '../core/power_profile.dart';
import '../core/plan/airtime_calc.dart' show AirRadio, timeOnAir;
import 'claim_radio.dart';
import 'caps.dart';
import 'command_queue.dart';
import 'crypto.dart';
import 'inbound.dart';
import 'link_log.dart';
import 'message_sync.dart';
import 'protocol.dart';
import 'radio_api.dart';
import 'radio_bt_api.dart';
import 'radio_health.dart';
import 'repeater_radio.dart';
import 'repeater_wire.dart';
import 'rx_facts.dart';
import 'scope_guard.dart';

class CompanionException implements Exception {
  final String message;
  final int? errCode;
  CompanionException(this.message, [this.errCode]);
  @override
  String toString() => 'CompanionException: $message${errCode == null ? '' : ' (err $errCode)'}';
}

/// A zero-hop control packet the radio heard (PUSH_CODE_CONTROL_DATA), e.g. a NODE_DISCOVER_RESP.
class ControlPacket {
  final DateTime at;
  final double snrDb;
  final int rssiDbm;
  final int pathLen;
  final Uint8List payload;
  const ControlPacket(this.at, this.snrDb, this.rssiDbm, this.pathLen, this.payload);
}

class MeshCoreCompanionLink implements CompanionLink, RadioStatsSource, ClaimRadio, RepeaterAdminRadio, MessageSource {
  final ByteTransport _transport;
  final Duration timeout;
  final DateTime Function() _clock;
  final String appName;

  /// How long login / CLI / status wait for the repeater's answer after the radio took the command. Null = what the
  /// radio estimates for the trip, doubled, between 15 s and 60 s. Tests set a short one.
  final Duration? claimReplyTimeout;

  final _rx = StreamController<RxPacket>.broadcast();

  /// Every received packet for the phone observer (telemetry), never paused (contract section 8.2, Nov 9 2026: observing
  /// must not stop while a remote request, a ping, chat or a map is busy). Dropping a push here would not spare the
  /// radio's push queue anyway; only the in-app consumers of [rxPackets] pause.
  final _observerRx = StreamController<RxPacket>.broadcast();
  final _control = StreamController<ControlPacket>.broadcast();

  /// Every push frame (code >= 0x80) as received, except the high-volume RX log: the Tools wait on trace, telemetry and
  /// binary replies here (lib/radio/tools).
  final _rawPushes = StreamController<Uint8List>.broadcast();
  Uint8List? _selfTelemetryRaw;

  /// Pushes that are not replies and not rx log / control / claim traffic: DM confirmations, path updates, adverts,
  /// contact table notices. The session turns them into [RadioEvent]s.
  final _unsolicited = StreamController<Frame>.broadcast();

  /// Login/status pushes and contact texts (a repeater's CLI replies), for the claim calls below.
  final _claimEvents = StreamController<Frame>.broadcast();
  StreamSubscription<Uint8List>? _sub;

  final CommandQueue _commands = CommandQueue();

  /// The one command in flight and what may answer it (round 3 rule 2: a reply is matched to its command by reply code).
  _PendingReply? _pending;

  /// The message log's link side (link_log.dart): every command, reply code, timeout, stray frame and delivery push. Null =
  /// nobody listens. Lines carry codes and lengths, never message text or a secret.
  void Function(LinkLogEntry entry)? onLog;

  /// Reply frames discarded because no command was waiting for them or their code cannot answer the one that was (a late
  /// reply after a timeout). Before build 77 such a frame was handed to the next command.
  int strayFrames = 0;

  /// The radio's clock minus the phone's, seconds, as found by [start]: 0 when the radio took the phone's time, positive
  /// when it refused to go back (it was ahead). Null before start or when the radio would not say.
  int? get radioClockAheadSecs => _clockAheadAtStart;
  int? _clockAheadAtStart;

  /// Confirmation codes of direct messages whose SENT reply did not come in time (see [_onFrame]).
  final Set<int> _orphanAcks = <int>{};

  /// Until when a direct message is waiting for its confirmation push (the radio's estimate x 1.2 after the last SENT). The
  /// backup message poll stays quiet meanwhile: the radio's Bluetooth queue is 4 frames on ESP32 and the confirmation is
  /// one of them (defect M5).
  DateTime? _confirmDue;
  bool get awaitingConfirmation {
    final d = _confirmDue;
    return d != null && _clock().isBefore(d);
  }

  void _log(LinkLogKind kind, String text, {int? code}) {
    final cb = onLog;
    if (cb == null) return;
    try {
      cb(LinkLogEntry(_clock(), kind, text, code: code));
    } catch (_) {
      // a log sink must never break the link
    }
  }

  /// While a multi-frame command (GET_CONTACTS) runs, every non-push frame goes here instead of to [_pending].
  void Function(Frame f)? _multi;
  bool _closed = false;
  bool _statsUnsupported = false;

  /// While true, PUSH_LOG_RX_DATA is dropped at the edge: a remote request is in flight and the radio's 4-frame push queue
  /// must not be fed Rx log traffic (remote_request_queue.dart). Set by the session manager from the queue's hook.
  bool rxLogPaused = false;

  /// Remembers recent text packets from the rx log so a message taken off the radio gets its RSSI and hop hashes.
  final RxCorrelator _rxCorrelator = RxCorrelator();

  /// Rx log packets dropped while [rxLogPaused] (shown as the "paused" tag on the Rx log).
  int rxLogDroppedWhilePaused = 0;

  /// Called with every RESP SENT the radio answers to a remote command (est_timeout for the request in flight).
  void Function(SentFrame sent)? onRemoteSent;

  /// Drains the radio's offline message queue (see message_sync.dart). The link feeds it PUSH_MSG_WAITING and starts it
  /// after [start]; the session sets its persister and listens to its messages.
  late final MessageSync sync;

  /// Sets the flood scope right before a flood send (scope_guard.dart).
  final ScopeGuard scopeGuard = ScopeGuard();

  /// GET_STATS sub-types (and -1 = GET_BATT_AND_STORAGE) this radio said it does not support; never asked again.
  final Set<int> _unsupported = {};

  /// MeshSonar commands written with [sendNoReply] whose first answer is still open: a radio that knows them says nothing,
  /// one that does not (any of them over Wi-Fi up to firmware 2.3) answers ERR(UNSUPPORTED_CMD), which must not be taken
  /// for the reply to the next command.
  final Set<int> _noReplyOpen = {};
  final Set<int> _noReplyKnown = {};
  final Set<int> _noReplyRefused = {};
  final _refusedCommands = StreamController<int>.broadcast();

  /// The code of each MeshSonar command this radio turned out not to know, as it says so.
  Stream<int> get refusedCommands => _refusedCommands.stream;

  int? _maxChannels;
  int? _firmwareVerCode;
  DeviceInfoFrame? _deviceInfo;
  int? _maxTxDbm;
  SelfInfo? _self;
  SelfInfoFrame? _selfFrame;
  final Map<int, Uint8List> _secrets = {};
  int _lastSentTs = 0;
  int _lastAttemptTs = 0;

  MeshCoreCompanionLink(this._transport,
      {this.timeout = const Duration(seconds: 5),
      DateTime Function()? clock,
      this.appName = 'MeshSonar',
      this.claimReplyTimeout,
      Duration? messagePollInterval,
      bool holdMessagesUntilSaved = false})
      : _clock = clock ?? DateTime.now {
    sync = MessageSync(this, clock: _clock, pollInterval: messagePollInterval)
      ..requirePersister = holdMessagesUntilSaved
      ..onContactText = _onContactText
      ..rxFacts = ((at, snr, hops) => _rxCorrelator.take(at: at, snrDb: snr, hops: hops))
      ..airMsFor = _airMsFor
      ..holdPoll = (() => awaitingConfirmation);
    _sub = _transport.incoming.listen(_onFrame, onDone: _onTransportDone, onError: (Object _) {});
  }

  /// Time on air of a packet of [bytes] at this radio's SF / bandwidth / coding rate (from SELF_INFO), or null before it is known.
  int? _airMsFor(int bytes) {
    final si = _selfFrame;
    if (si == null || si.sf <= 0 || si.bwHz <= 0 || si.cr <= 0) return null;
    final cr = si.cr < 5 ? si.cr + 4 : si.cr; // the radio reports 5..8 (4/5..4/8); tolerate 1..4
    return timeOnAir(bytes, AirRadio(sf: si.sf, bwKHz: si.bwKhz, cr: cr)).totalMs.round();
  }

  void _onContactText(ContactTextFrame f) {
    if (!_claimEvents.isClosed) _claimEvents.add(f);
  }

  /// Unsolicited pushes for the session (see [_unsolicited]).
  Stream<Frame> get unsolicited => _unsolicited.stream;

  /// Text messages drained from the radio, after the persister (if any) saved them.
  Stream<InboundMessage> get inboundMessages => sync.messages;

  /// DEVICE_INFO as read by [start]; null before, or on firmware too old to answer.
  DeviceInfoFrame? get deviceInfo => _deviceInfo;

  /// Commands waiting behind the one in flight.
  int get commandsPending => _commands.pending;

  /// Frames from the companion that aren't a reply to a command.
  Stream<ControlPacket> get controlPackets => _control.stream;

  SelfInfo? get selfInfo => _self;

  /// FIRMWARE_VER_CODE from DEVICE_INFO (MyMesh.h line 7), or null before start().
  int? get firmwareVerCode => _firmwareVerCode;

  /// The radio's identity beyond Drive Format v1 (stream 7 category `radio_config`): board model string (DEVICE_INFO
  /// manufacturer), firmware ver code + build date, max TX power (SELF_INFO), path hash mode. Null before start().
  CompanionDetails? get companionDetails {
    final di = _deviceInfo;
    if (di == null && _maxTxDbm == null) return null;
    final d = CompanionDetails(
      model: di?.manufacturer,
      fwCode: di?.firmwareVerCode,
      fwBuild: di?.buildDate,
      maxTxDbm: _maxTxDbm,
      pathHashMode: di?.pathHashMode,
    );
    return d.isEmpty ? null : d;
  }

  PathDiscoverySupport _pathDiscovery = PathDiscoverySupport.unknown;

  /// What this radio's firmware can do, from DEVICE_INFO (caps.dart). Baseline before start().
  RadioCaps get radioCaps {
    final di = _deviceInfo;
    final base = di == null ? RadioCaps.baseline : RadioCaps.fromDeviceInfo(di);
    return base.copyWith(pathDiscovery: _pathDiscovery);
  }

  /// A path discovery command (CMD 52) came back ERR 1 UNSUPPORTED_CMD (or worked): remembered in [radioCaps].
  void notePathDiscoverySupport(bool supported) => _pathDiscovery = supported ? PathDiscoverySupport.yes : PathDiscoverySupport.no;

  /// The secret of a channel this link has read or written, for decrypting echoes.
  Uint8List? channelSecret(int index) => _secrets[index];

  /// Timestamp (epoch seconds) put in the most recent CMD_SEND_CHANNEL_TXT_MSG; it is inside the encrypted
  /// payload, so echoes of that exact send can be told apart from earlier ones.
  int get lastSentTimestamp => _lastSentTs;

  /// Timestamp of the most recent channel or contact send ATTEMPT, accepted or not (a timeout leaves the outcome unknown).
  int get lastAttemptTimestamp => _lastAttemptTs;

  @override
  bool get isConnected => !_closed && _transport.isConnected;

  // ---------------------------------------------------------------- frame handling

  void _onFrame(Uint8List data) {
    if (data.isEmpty) return;
    if (data[0] >= 0x80 && data[0] != Push.logRxData && !_rawPushes.isClosed) _rawPushes.add(Uint8List.fromList(data));
    if (data[0] == Push.telemetryResponse) {
      final w = _telemetryWaiter;
      final self = _self?.publicKey;
      final t = decodeSelfTelemetryPush(data, selfPrefix: self == null || self.length < 12 ? null : fromHex(self.substring(0, 12)));
      if (t != null && w != null && !w.isCompleted) {
        _telemetryWaiter = null;
        _selfTelemetryRaw = Uint8List.fromList(data);
        w.complete(t);
      } else if (t == null) {
        // Not our own telemetry: a repeater's answer to a remote telemetry request (admin screens).
        try {
          final f = decodeFrame(data);
          if (f is TelemetryResponsePush && !_claimEvents.isClosed) _claimEvents.add(f);
        } catch (_) {}
      }
      return;
    }
    Frame f;
    try {
      f = decodeFrame(data);
    } catch (_) {
      return; // malformed frame: ignore rather than kill the link
    }
    if (isPushCode(data[0])) {
      _onPush(f);
      return;
    }
    // A message from the radio's queue that no SYNC_NEXT_MESSAGE is waiting for: its sync timed out, but the radio has
    // handed it out, so it is kept (persisted, in order) instead of dropped as a stray (Andy, 2026-12-06: missed
    // messages). Checked before a running contact listing too: no sync can be in flight then.
    if (f is ChannelMsgFrame || f is ContactMsgFrame || f is ChannelDataFrame) {
      final w = _pending;
      if (_multi != null || w == null || w.done.isCompleted || !w.takes(data)) {
        strayFrames++;
        _log(LinkLogKind.stray, '${describeReplyForLog(data)} arrived after its sync timed out: kept', code: data[0]);
        sync.acceptLate(f);
        return;
      }
    }
    if (_noReplyOpen.isNotEmpty) {
      if (f is ErrFrame && f.code == ErrCode.unsupportedCmd) {
        final code = _noReplyOpen.first;
        _noReplyOpen.remove(code);
        _noReplyRefused.add(code);
        _refusedCommands.add(code);
        strayFrames++;
        _log(LinkLogKind.stray, '${describeReplyForLog(data)}: the radio does not know MeshSonar 0x${code.toRadixString(16)}, not sent again on this link', code: data[0]);
        return;
      }
      // The radio is past them, without a word.
      _noReplyKnown.addAll(_noReplyOpen);
      _noReplyOpen.clear();
    }
    final multi = _multi;
    if (multi != null) {
      multi(f);
      return;
    }
    final p = _pending;
    // A SENT whose confirmation code belongs to a direct message that already timed out is that message's late reply,
    // whatever command is waiting now (another send, a login): it must not answer it.
    if (data[0] == Resp.sent && data.length >= 6 && _orphanAcks.isNotEmpty) {
      final tag = ByteData.sublistView(data).getUint32(2, Endian.little);
      if (_orphanAcks.contains(tag) && p?.ownAck != tag) {
        _orphanAcks.remove(tag);
        strayFrames++;
        _log(LinkLogKind.stray, '${describeReplyForLog(data)} discarded: the late reply to a send that already timed out', code: data[0]);
        return;
      }
    }
    if (p != null && !p.done.isCompleted && p.takes(data)) {
      _pending = null;
      _log(LinkLogKind.reply, '${describeReplyForLog(data)} for ${commandName(p.command)} after ${_clock().difference(p.sentAt).inMilliseconds}ms', code: data[0]);
      p.done.complete(f);
      return;
    }
    // Not the reply to the command in flight (or nothing is in flight): the late reply to a command that already timed
    // out. Discarded, never handed to the next command (round 3 rule 2).
    strayFrames++;
    _log(LinkLogKind.stray,
        '${describeReplyForLog(data)} discarded: ${p == null ? 'no command was waiting' : 'not a reply to ${commandName(p.command)}'}',
        code: data[0]);
  }

  void _onPush(Frame f) {
    final now = _clock();
    switch (f) {
      case LogRxDataPush():
        _rxCorrelator.record(now, f.raw, snrDb: f.snrDb, rssiDbm: f.rssiDbm); // for message RSSI, even while the Rx log screen is paused
        final pkt = RxPacket(at: now, raw: f.raw, snrDb: f.snrDb, rssiDbm: f.rssiDbm.toDouble());
        if (!_observerRx.isClosed) _observerRx.add(pkt);
        if (rxLogPaused) {
          rxLogDroppedWhilePaused++;
          break;
        }
        if (!_rx.isClosed) _rx.add(pkt);
      case ControlDataPush():
        if (!_control.isClosed) _control.add(ControlPacket(now, f.snrDb, f.rssiDbm, f.pathLen, f.payload));
      case LoginSuccessPush() || LoginFailPush() || StatusResponsePush() || BinaryResponsePush():
        if (!_claimEvents.isClosed) _claimEvents.add(f);
      case MsgWaitingPush():
        _log(LinkLogKind.push, 'MSG_WAITING(0x83)', code: Push.msgWaiting);
        // Drain the radio's offline queue so it never fills (MyMesh.cpp addToOfflineQueue ~224).
        sync.requestDrain();
      case SendConfirmedPush():
        _log(LinkLogKind.push, describeReplyForLog(encodeSendConfirmed(f.ack, f.tripMs)), code: Push.sendConfirmed);
        if (!_unsolicited.isClosed) _unsolicited.add(f);
      case PathUpdatedPush():
        _log(LinkLogKind.push, describeReplyForLog(encodePathUpdated(f.publicKey)), code: Push.pathUpdated);
        if (!_unsolicited.isClosed) _unsolicited.add(f);
      case ContactDeletedPush():
        _log(LinkLogKind.push, describeReplyForLog(encodeContactDeleted(f.publicKey)), code: Push.contactDeleted);
        if (!_unsolicited.isClosed) _unsolicited.add(f);
      case ContactsFullPush():
        _log(LinkLogKind.push, 'CONTACTS_FULL(0x90)', code: Push.contactsFull);
        if (!_unsolicited.isClosed) _unsolicited.add(f);
      case AdvertPush() || NewAdvertPush():
        if (!_unsolicited.isClosed) _unsolicited.add(f);
      default:
        break;
    }
  }

  void _onTransportDone() {
    _shutdown(StateError('radio disconnected'));
  }

  void _shutdown(Object reason) {
    if (_closed) return;
    _closed = true;
    final p = _pending;
    _pending = null;
    if (p != null && !p.done.isCompleted) p.done.completeError(reason);
    _log(LinkLogKind.note, 'link closed');
    final m = _multi;
    _multi = null;
    if (m != null) m(const ErrFrame(null)); // fails a running GET_CONTACTS at once
    sync.dispose();
    _rx.close();
    _observerRx.close();
    _control.close();
    _rawPushes.close();
    _refusedCommands.close();
    _unsolicited.close();
    _claimEvents.close();
  }

  /// Sends one command and waits for its reply. Commands are strictly serialised; a waiting command with a lower
  /// [priority] number goes first ([CommandPriority]).
  Future<Frame> _command(Uint8List frame, {int priority = CommandPriority.normal, bool Function(Uint8List reply)? match}) =>
      _commands.run(() => _send(frame, match: match), priority: priority);

  /// Writes one command and waits for ITS reply: a frame whose code the command can be answered with
  /// ([expectedReplyCodes]; ERR always can) and, when [match] is given, that [match] accepts (a CONTACT reply must be the
  /// key that was asked for). Anything else that arrives meanwhile is a stray and is discarded by [_onFrame].
  Future<Frame> _send(Uint8List frame, {bool Function(Uint8List reply)? match, int? ownAck}) async {
    if (!isConnected) throw StateError('radio not connected');
    final p = _PendingReply(frame[0], expectedReplyCodes(frame), match, _clock(), ownAck: ownAck);
    _pending = p;
    PowerCounters.inc(PowerCounters.bleCommand);
    _log(LinkLogKind.command, describeCommandForLog(frame), code: frame[0]);
    try {
      await _transport.send(frame);
    } catch (e) {
      if (identical(_pending, p)) _pending = null;
      _log(LinkLogKind.timeout, '${commandName(frame[0])} could not be written: ${e is FrameTooLongForLink ? e : e.runtimeType}', code: frame[0]);
      rethrow;
    }
    try {
      return await p.done.future.timeout(timeout);
    } on StateError {
      throw LinkLostBeforeReply(); // the command was written: what the radio did with it is unknown
    } on TimeoutException {
      if (identical(_pending, p)) _pending = null;
      if (ownAck != null) {
        _orphanAcks.add(ownAck);
        while (_orphanAcks.length > 16) {
          _orphanAcks.remove(_orphanAcks.first);
        }
      }
      _log(LinkLogKind.timeout, 'no reply to ${commandName(frame[0])} after ${timeout.inMilliseconds}ms', code: frame[0]);
      throw TimeoutException('radio did not answer command ${frame[0]}', timeout);
    }
  }

  static Never _fail(String what, Frame f) {
    if (f is ErrFrame) throw CompanionException('$what failed', f.code);
    throw CompanionException('$what: unexpected reply ${f.runtimeType}');
  }

  // ---------------------------------------------------------------- CompanionLink

  /// The start sequence of the official clients (meshcore.js onConnected, meshcore_py): CMD_DEVICE_QUERY declaring protocol
  /// version 3 FIRST (that is what selects the V3 message frames, MyMesh.cpp 1056-1057), then CMD_APP_START, then the clock.
  @override
  Future<SelfInfo> start() async {
    String? firmware;
    try {
      Frame di;
      try {
        di = await _command(encodeDeviceQuery());
      } on TimeoutException {
        // A radio that has just started can be busy for some seconds. Asked once more, the connect does not fail for that.
        if (!isConnected) rethrow;
        di = await _command(encodeDeviceQuery());
      }
      if (di is DeviceInfoFrame) {
        _deviceInfo = di;
        _firmwareVerCode = di.firmwareVerCode;
        _maxChannels = di.maxChannels;
        final v = di.firmwareVersion;
        firmware = (v != null && v.isNotEmpty) ? v : 'ver ${di.firmwareVerCode}';
      }
    } on CompanionException {
      // very old firmware: carry on without device info
    }

    final si = await _command(encodeAppStart(appName));
    if (si is! SelfInfoFrame) _fail('app start', si);
    _selfFrame = si;
    _maxTxDbm = si.maxTxPowerDbm > 0 ? si.maxTxPowerDbm : null;

    // Set the clock. The firmware refuses to move it backwards (ERR ILLEGAL_ARG, MyMesh.cpp 1287-1296): the radio is then
    // AHEAD of the phone. That is not ignored any more (defect M11): the radio's time is read once so the difference is
    // known (room posts are stamped from it, see ChatService.send) and written to the message log.
    final phoneNow = _clock().toUtc().millisecondsSinceEpoch ~/ 1000;
    final setTime = await _command(encodeSetDeviceTime(phoneNow));
    if (setTime is OkFrame) {
      _radioClockOffsetSecs = 0;
      _clockAheadAtStart = 0;
      _log(LinkLogKind.note, 'clock: the radio took the phone time');
    } else if (setTime is ErrFrame) {
      try {
        final t = await _command(encodeGetDeviceTime());
        if (t is CurrTimeFrame) {
          _radioClockOffsetSecs = t.epochSecs - (_clock().toUtc().millisecondsSinceEpoch ~/ 1000);
          _clockAheadAtStart = _radioClockOffsetSecs;
          _log(LinkLogKind.note, 'clock: the radio refused the phone time (${errName(setTime.code)}); it is ${_radioClockOffsetSecs}s ahead of the phone');
        } else {
          _log(LinkLogKind.note, 'clock: the radio refused the phone time (${errName(setTime.code)}) and did not say its own');
        }
      } on TimeoutException {
        _log(LinkLogKind.note, 'clock: the radio refused the phone time (${errName(setTime.code)}) and did not answer GET_DEVICE_TIME');
      }
    } else {
      _fail('set time', setTime);
    }

    final self = SelfInfo(
      publicKey: toHex(si.publicKey),
      name: si.name,
      radio: Radio(
        freqMhz: si.freqKhz > 0 ? si.freqMhz : null,
        bwKhz: si.bwHz > 0 ? si.bwKhz : null,
        sf: si.sf > 0 ? si.sf : null,
        cr: si.cr > 0 ? si.cr : null,
        txDbm: si.txPowerDbm.toDouble(),
      ),
      firmware: firmware,
    );
    _self = self;
    scopeGuard
      ..reset()
      ..firmwareVerCode = _firmwareVerCode;
    // The region override outlives a link (it is in the radio's memory until a restart), so a region another session or
    // another app left behind is cleared before anything is sent.
    await clearFloodScope();
    sync.requestDrain();
    return self;
  }

  /// Clears the radio's region override (command 54, 0), so sends made by the radio itself or by another app use the
  /// radio's own default again: on every connect, at drive stop and before a planned disconnect. Best effort, and nothing
  /// is sent to a firmware without the command (code below 8, or unknown).
  Future<void> clearFloodScope() async {
    if (!isConnected || (_firmwareVerCode ?? 0) < scopeKeyMinFirmware || !scopeGuard.supported) return;
    scopeGuard.unknown();
    try {
      await _commands.run(() => _applyScope(FloodScope.radioDefault), priority: CommandPriority.admin);
    } catch (_) {
      // Not answered: the guard still counts it as set, so the next flood clears it first.
    }
  }

  /// Called right before this link puts a channel on the radio that [ensureChannel] did not find there. Awaited, so the
  /// caller can write down what to take off again before the radio is changed.
  Future<void> Function(String name, Uint8List secret16)? onChannelAdding;

  /// Called after [ensureChannel] added the channel in [slot].
  void Function(int slot, String name, Uint8List secret16)? onChannelAdded;

  /// Takes the channel with [secret16] off the radio when it still has the name it was added with. The slots are read
  /// first, so nothing else is touched. Returns the slot it was in, or null when there was nothing to remove.
  Future<int?> removeChannelIf(String name, Uint8List secret16) async {
    for (final ch in await listChannels()) {
      if (!_bytesEqual(ch.secret, secret16)) continue;
      if (ch.name != name) return null;
      await setChannel(ch.index, '', Uint8List(16));
      return ch.index;
    }
    return null;
  }

  /// Reads one channel slot; null if the index doesn't exist.
  Future<ChannelInfoFrame?> getChannel(int index) async {
    final f = await _command(encodeGetChannel(index));
    if (f is ChannelInfoFrame) return f;
    if (f is ErrFrame && f.code == ErrCode.notFound) return null;
    _fail('get channel $index', f);
  }

  Future<void> setChannel(int index, String name, Uint8List secret16) async {
    final f = await _command(encodeSetChannel(index, name, secret16));
    if (f is! OkFrame) _fail('set channel $index', f);
    _secrets[index] = Uint8List.fromList(secret16);
  }

  @override
  Future<int> ensureChannel(String name) async {
    final wanted = name.trim();
    final derived = wellKnownChannelSecret(wanted);
    final limit = _maxChannels ?? 64;
    int? byName;
    int? bySecret;
    int? firstEmpty;
    for (var i = 0; i < limit; i++) {
      final ch = await getChannel(i);
      if (ch == null) break;
      _secrets[i] = ch.secret;
      if (derived != null && _bytesEqual(ch.secret, derived)) {
        bySecret ??= i;
        break; // the community channel itself: best possible match
      }
      if (byName == null && ch.name.toLowerCase() == wanted.toLowerCase() && !ch.isEmpty) byName = i;
      if (firstEmpty == null && ch.isEmpty) firstEmpty = i;
    }
    final found = bySecret ?? byName;
    if (found != null) return found;
    if (derived == null) {
      throw CompanionException('channel "$wanted" is not on the radio and its key is unknown');
    }
    if (firstEmpty == null) {
      throw CompanionException('no free channel slot on the radio for "$wanted"; free one in your companion app');
    }
    await onChannelAdding?.call(wanted, derived);
    await setChannel(firstEmpty, wanted, derived);
    onChannelAdded?.call(firstEmpty, wanted, derived);
    return firstEmpty;
  }

  @override
  Future<void> sendChannelText(int channelIndex, String text, {int priority = CommandPriority.normal, FloodScope? scope}) async {
    final f = await sendChannelFrame(channelIndex, text, priority: priority, scope: scope);
    // Firmware replies RESP_CODE_OK (MyMesh.cpp ~1196); accept RESP_CODE_SENT too, as the docs describe.
    if (f is OkFrame || f is SentFrame || (f is UnknownFrame && f.code == Resp.sent)) return;
    _fail('send channel text', f);
  }

  /// CMD_SEND_CHANNEL_TXT_MSG with the radio's answer returned as it came (OK, or ERR with the code). [scope] is put on the
  /// radio first, in the same command-queue slot, when the scope guard says the radio holds another one; null = leave it
  /// (and clear a scope an earlier send left behind). Timestamps are strictly increasing so every send has its own
  /// (encrypted) fingerprint.
  ///
  /// No message sync is started after a send (round 3 rule 13: incoming messages are read on the radio's MSG_WAITING push
  /// and on connect; build 76 drained after every send, which put extra frames through the radio's small Bluetooth queue
  /// at the moment a confirmation was due).
  ///
  /// [secret16]: the channel the text was written for. The slot is read in the same queue slot, right before the send; when
  /// another app or the radio's own screen moved the channel, its new slot is used, and when it is gone nothing is sent
  /// ([ChannelNotOnRadio]). Trouble before the send itself is a [ChannelSendNotMade]: then nothing went on the air.
  Future<Frame> sendChannelFrame(int channelIndex, String text,
      {int priority = CommandPriority.normal, FloodScope? scope, Uint8List? secret16}) {
    return _commands.run(() async {
      var slot = channelIndex;
      try {
        if (secret16 != null) slot = await _slotHolding(secret16, channelIndex);
        await _applyScope(scope);
      } on TimeoutException {
        throw const ChannelSendNotMade('the radio is slow to answer');
      } on LinkLostBeforeReply {
        throw StateError('radio disconnected'); // before the message itself: nothing was sent
      }
      var ts = _clock().toUtc().millisecondsSinceEpoch ~/ 1000;
      if (ts <= _lastSentTs) ts = _lastSentTs + 1;
      _lastAttemptTs = ts;
      final f = await _send(encodeSendChannelText(slot, ts, text));
      if (f is OkFrame || f is SentFrame || (f is UnknownFrame && f.code == Resp.sent)) _lastSentTs = ts;
      return f;
    }, priority: priority);
  }

  /// CMD_SEND_TXT_MSG to a contact. Returns the radio's answer: SENT (flood flag, expected ack, estimated timeout) or ERR.
  /// [timestamp] null = now (strictly increasing); a retry passes the first try's timestamp. Returns the timestamp used.
  /// [attempt] goes to the radio untouched (0..7, see [encodeSendTxt]).
  Future<(Frame, int)> sendContactFrame(String pubkeyHex, String text,
      {int attempt = 0, int? timestamp, int priority = CommandPriority.user, FloodScope? scope}) {
    return _commands.run(() async {
      await _applyScope(scope);
      var ts = timestamp ?? _clock().toUtc().millisecondsSinceEpoch ~/ 1000;
      if (timestamp == null) {
        if (ts <= _lastSentTs) ts = _lastSentTs + 1;
        _lastSentTs = ts;
      }
      _lastAttemptTs = ts;
      // The confirmation code this send will get (computed as the radio does). If the radio's SENT for it comes late,
      // after the timeout, that code is how the late frame is recognised and kept away from the next command.
      final self = _self?.publicKey;
      final own = (self == null || self.length != 64) ? null : expectedDmAck(sha256, timestamp: ts, attempt: attempt, text: text, senderPublicKey: fromHex(self));
      final f = await _send(encodeSendTxt(txtTypePlain, attempt, ts, fromHex(pubkeyHex), text), ownAck: own);
      // The confirmation push is due within the radio's estimate (x 1.2, what the outbox waits): keep the backup poll off
      // the link until then.
      if (f is SentFrame) _confirmDue = _clock().add(Duration(milliseconds: (f.estTimeoutMs * 1.2).round()));
      return (f, ts);
    }, priority: priority);
  }

  /// The slot that holds [secret16] now, [hint] first. Runs inside a queue slot.
  Future<int> _slotHolding(Uint8List secret16, int hint) async {
    Future<ChannelInfoFrame?> read(int i) async {
      final f = await _send(encodeGetChannel(i));
      if (f is ChannelInfoFrame) return f;
      if (f is ErrFrame && f.code == ErrCode.notFound) return null;
      _fail('get channel $i', f);
    }

    final there = await read(hint);
    if (there != null && _bytesEqual(there.secret, secret16)) return hint;
    final limit = _maxChannels ?? 64;
    for (var i = 0; i < limit; i++) {
      if (i == hint) continue;
      final ch = await read(i);
      if (ch == null) break;
      if (_bytesEqual(ch.secret, secret16)) return i;
    }
    throw const ChannelNotOnRadio();
  }

  /// Puts the flood scope a send wants on the radio, inside the send's queue slot (see scope_guard.dart).
  Future<void> _applyScope(FloodScope? wanted) async {
    final step = scopeGuard.commandFor(wanted);
    if (step == null) return;
    final Frame f;
    try {
      f = await _send(step.cmd);
    } catch (_) {
      scopeGuard.unknown(); // the radio may hold the old scope or the new one
      rethrow;
    }
    if (f is OkFrame) {
      scopeGuard.applied(step.target);
    } else if (f is ErrFrame && (f.code == ErrCode.unsupportedCmd || f.code == ErrCode.illegalArg)) {
      scopeGuard.disable(); // this firmware does not know the command: stop asking
    }
  }

  @override
  Stream<RxPacket> get rxPackets => _rx.stream;

  /// [rxPackets] for the phone observer: never paused by [rxLogPaused].
  Stream<RxPacket> get observerRxPackets => _observerRx.stream;

  @override
  Future<double?> noiseFloor() async {
    if (_statsUnsupported || !isConnected) return null;
    try {
      final f = await _command(encodeGetStats(StatsType.radio));
      if (f is RadioStatsFrame) {
        // 0 = not calibrated yet (RadioLibWrappers.cpp starts _noise_floor at 0); that's "unknown", not 0 dBm.
        return f.noiseFloorDbm == 0 ? null : f.noiseFloorDbm.toDouble();
      }
      if (f is ErrFrame && f.code == ErrCode.unsupportedCmd) _statsUnsupported = true;
      return null;
    } on TimeoutException {
      return null;
    } on CompanionException {
      return null;
    }
  }

  // ---------------------------------------------------------------- radio health (RadioStatsSource)
  // Each goes through the same single command queue as everything else. Callers must not ask while a ping is in
  // flight (RadioHealthPoller checks the engine first). ERR unsupported (no GET_STATS at all, firmware < v8) or ERR
  // illegal arg (sub-type unknown to this firmware) is remembered per link so the radio is asked once, not every
  // minute. Timeouts and other errors give null for that call only.

  static const _battKey = -1;
  static const _telemetryKey = -2;
  Completer<SelfTelemetry>? _telemetryWaiter;

  Future<T?> _readStats<T extends Frame>(int key, Uint8List cmd, {int priority = CommandPriority.normal}) async {
    if (!isConnected || _unsupported.contains(key)) return null;
    if (key != _battKey && _statsUnsupported) return null;
    try {
      final f = await _command(cmd, priority: priority);
      if (f is T) return f;
      if (f is ErrFrame) {
        if (f.code == ErrCode.unsupportedCmd) {
          if (key == _battKey) {
            _unsupported.add(key);
          } else {
            _statsUnsupported = true;
          }
        } else if (f.code == ErrCode.illegalArg) {
          _unsupported.add(key);
        }
      }
      return null;
    } on TimeoutException {
      return null;
    } on CompanionException {
      return null;
    } on StateError {
      return null;
    }
  }

  @override
  Future<BattAndStorageFrame?> batteryAndStorage() =>
      _readStats<BattAndStorageFrame>(_battKey, encodeGetBattAndStorage());

  @override
  Future<CoreStatsFrame?> coreStats() => _readStats<CoreStatsFrame>(StatsType.core, encodeGetStats(StatsType.core));

  @override
  Future<RadioStatsFrame?> radioStats() => _readStats<RadioStatsFrame>(StatsType.radio, encodeGetStats(StatsType.radio));

  @override
  Future<PacketStatsFrame?> packetStats() =>
      _readStats<PacketStatsFrame>(StatsType.packets, encodeGetStats(StatsType.packets));

  // ---------------------------------------------------------------- Tools (lib/radio/tools)

  /// Every push frame as received (except the RX log), for the Tools' reply waiters.
  Stream<Uint8List> get rawPushes => _rawPushes.stream;

  /// The radio's own settings, people and heard list over this link (MeshSonar radios; lib/radio/radio_bt_api.dart). One per
  /// link: everybody who asks shares its line, so two answers never mix, and it remembers a radio that refused.
  late final RadioBtApi settingsApi = RadioBtApi(write: sendNoReply, pushes: rawPushes, refusals: refusedCommands);

  /// One command through the queue at [priority]; returns the radio's reply frame. Throws TimeoutException when the radio
  /// does not answer and StateError when the link is down. For the Tools only: chat and the wardrive engine have their own
  /// calls.
  Future<Frame> sendToolCommand(Uint8List frame, {int priority = CommandPriority.admin}) => _command(frame, priority: priority);

  /// Writes one frame through the command queue without waiting for a reply: the MeshSonar backlog commands
  /// (lib/radio/radio_backlog.dart) are answered by push frames, which arrive on [rawPushes]. An OK/ERR the radio may
  /// also send is a stray and is discarded, and a command the radio refused is not sent again on this link. [log] false:
  /// no link log line (the thousands of FX_DATA frames of a file transfer, lib/radio/radio_fx.dart).
  Future<void> sendNoReply(Uint8List frame, {int priority = CommandPriority.background, bool log = true}) => _commands.run(() async {
        if (!isConnected) throw StateError('radio not connected');
        if (_noReplyRefused.contains(frame[0])) return;
        if (!_noReplyKnown.contains(frame[0])) _noReplyOpen.add(frame[0]);
        if (log) _log(LinkLogKind.command, 'MeshSonar 0x${frame[0].toRadixString(16)} (${frame.length} bytes)', code: frame[0]);
        await _transport.send(frame);
      }, priority: priority);

  /// GET_STATS at [priority] (the Tools read at the lowest class so a ping or a message is never delayed).
  Future<RadioStatsFrame?> radioStatsAt(int priority) =>
      _readStats<RadioStatsFrame>(StatsType.radio, encodeGetStats(StatsType.radio), priority: priority);
  Future<CoreStatsFrame?> coreStatsAt(int priority) =>
      _readStats<CoreStatsFrame>(StatsType.core, encodeGetStats(StatsType.core), priority: priority);
  Future<PacketStatsFrame?> packetStatsAt(int priority) =>
      _readStats<PacketStatsFrame>(StatsType.packets, encodeGetStats(StatsType.packets), priority: priority);

  /// APP_START again: the radio answers SELF_INFO with its CURRENT settings, which is the read-back after a setting was
  /// written. Null on a timeout or an error reply.
  Future<SelfInfoFrame?> readSelfInfoFrame() async {
    if (!isConnected) return null;
    try {
      final f = await _command(encodeAppStart(appName), priority: CommandPriority.admin);
      return f is SelfInfoFrame ? f : null;
    } on TimeoutException {
      return null;
    } on StateError {
      return null;
    }
  }

  /// The raw frame of the radio's own telemetry answer (every LPP record, not just temperature and voltage); null when the
  /// board does not answer.
  Future<Uint8List?> selfTelemetryFrame() async {
    _selfTelemetryRaw = null;
    final t = await selfTelemetry();
    return t == null ? null : _selfTelemetryRaw;
  }

  /// The radio's own telemetry (MCU temperature, battery voltage): CMD_SEND_TELEMETRY_REQ "self" form, answered by a
  /// PUSH_CODE_TELEMETRY_RESPONSE instead of a reply (protocol.dart decodeSelfTelemetryPush). Goes through the command
  /// queue like every other read; ERR unsupported = asked once per link; timeout = null for this call.
  @override
  Future<SelfTelemetry?> selfTelemetry() async {
    if (!isConnected || _unsupported.contains(_telemetryKey)) return null;
    return _commands.run(() async {
      if (!isConnected) return null;
      final cmd = encodeSelfTelemetryReq();
      final reply = _PendingReply(cmd[0], expectedReplyCodes(cmd), null, _clock()); // answered by a push; only ERR is a reply
      final push = Completer<SelfTelemetry>();
      _pending = reply;
      _telemetryWaiter = push;
      try {
        PowerCounters.inc(PowerCounters.bleCommand);
        _log(LinkLogKind.command, describeCommandForLog(cmd), code: cmd[0]);
        await _transport.send(cmd);
        final r = await Future.any<Object>([reply.done.future, push.future]).timeout(timeout);
        if (r is SelfTelemetry) return r;
        if (r is ErrFrame && (r.code == ErrCode.unsupportedCmd || r.code == ErrCode.illegalArg)) {
          _unsupported.add(_telemetryKey);
        }
        return null;
      } catch (_) {
        return null;
      } finally {
        if (identical(_pending, reply)) _pending = null;
        if (identical(_telemetryWaiter, push)) _telemetryWaiter = null;
      }
    });
  }

  /// Sends a zero-hop NODE_DISCOVER_REQ for repeaters (firmware v8+). Answers arrive on [controlPackets].
  Future<void> sendDiscoverRequest(int tag) async {
    final f = await _command(encodeSendControlData(encodeDiscoverRequestPayload(tag)), priority: CommandPriority.discovery);
    if (f is! OkFrame) _fail('discover request', f);
  }

  // ---------------------------------------------------------------- messages, contacts, channels (for the session)

  /// MessageSource: one SYNC_NEXT_MESSAGE, at admin priority so waiting pings never delay a message off the radio.
  @override
  Future<Frame> syncNextMessage() => _command(encodeSyncNextMessage(), priority: CommandPriority.admin);

  /// GET_CONTACTS (MyMesh.cpp 1238-1258, 2385-2410): CONTACTS_START, N x CONTACT, END_OF_CONTACTS. Each frame must arrive
  /// within [timeout] of the last (the radio sends them at the BLE pace, about 16 a second).
  ///
  /// [onContact] is called for every contact as its frame arrives (with the count so far and the total the radio announced),
  /// so a caller can save progress while a long list is still coming and keep it if the link drops half way.
  Future<ContactListing> getContacts({int since = 0, void Function(RadioContact contact, int received, int total)? onContact}) {
    return _commands.run(() async {
      if (!isConnected) throw StateError('radio not connected');
      final done = Completer<void>();
      final found = <RadioContact>[];
      var total = 0;
      var cursor = 0;
      Timer? idle;
      void arm() {
        idle?.cancel();
        idle = Timer(timeout, () {
          if (!done.isCompleted) done.completeError(TimeoutException('radio stopped sending contacts', timeout));
        });
      }

      _multi = (Frame f) {
        arm();
        switch (f) {
          case ContactsStartFrame():
            total = f.count;
          case ContactFrame():
            final rc = radioContactOf(f);
            found.add(rc);
            if (onContact != null) onContact(rc, found.length, total);
          case EndOfContactsFrame():
            cursor = f.mostRecentLastMod;
            if (!done.isCompleted) done.complete();
          case ErrFrame():
            if (!done.isCompleted) done.completeError(CompanionException('get contacts failed', f.code));
          default:
            break;
        }
      };
      arm();
      try {
        PowerCounters.inc(PowerCounters.bleCommand);
        final cmd = encodeGetContacts(since: since);
        _log(LinkLogKind.command, describeCommandForLog(cmd), code: cmd[0]);
        await _transport.send(cmd);
        await done.future;
        _log(LinkLogKind.reply, 'END_OF_CONTACTS(4) for GET_CONTACTS: ${found.length} of $total', code: Resp.endOfContacts);
      } on TimeoutException {
        // Contact frames still on their way are strays from here on: [_onFrame] discards them (a CONTACT is only taken by
        // GET_CONTACT_BY_KEY when it is the key that was asked for).
        _log(LinkLogKind.timeout, 'GET_CONTACTS stopped after ${found.length} of $total: no frame for ${timeout.inMilliseconds}ms', code: Cmd.getContacts);
        rethrow;
      } finally {
        idle?.cancel();
        _multi = null;
      }
      return ContactListing(totalOnRadio: total, contacts: found, mostRecentLastMod: cursor);
    }, priority: CommandPriority.admin);
  }

  /// ADD_UPDATE_CONTACT with every field.
  Future<void> addOrUpdateContact(RadioContact c) async {
    final f = await _command(
        encodeAddUpdateContact(fromHex(c.publicKeyHex),
            type: c.type,
            name: c.name,
            flags: c.flags,
            outPathLen: c.outPathLen,
            outPath: c.outPath,
            lastAdvert: c.lastAdvert,
            lat: c.lat ?? 0,
            lon: c.lon ?? 0),
        priority: CommandPriority.admin);
    if (f is ErrFrame && f.code == ErrCode.tableFull) throw const RadioTableFull();
    if (f is! OkFrame) _fail('add contact', f);
  }

  /// The radio's own copy of one contact; null when it does not have it (ERR NOT_FOUND).
  Future<RadioContact?> getContactByKey(String publicKeyHex) async {
    final key = fromHex(publicKeyHex);
    final f = await _command(encodeGetContactByKey(key), priority: CommandPriority.admin, match: (r) => _isErrOrContactFor(r, key));
    if (f is ContactFrame) return radioContactOf(f);
    if (f is ErrFrame && f.code == ErrCode.notFound) return null;
    _fail('get contact', f);
  }

  /// REMOVE_CONTACT. False when the radio did not have it (already gone), true when it removed it.
  Future<bool> removeContact(String publicKeyHex) async {
    final f = await _command(encodeRemoveContact(fromHex(publicKeyHex)), priority: CommandPriority.admin);
    if (f is OkFrame) return true;
    if (f is ErrFrame && f.code == ErrCode.notFound) return false;
    _fail('remove contact', f);
  }

  /// RESET_PATH: the next message to this contact floods. False when the radio does not have the contact.
  Future<bool> resetContactPath(String publicKeyHex) async {
    final f = await _command(encodeResetPath(fromHex(publicKeyHex)), priority: CommandPriority.admin);
    if (f is OkFrame) return true;
    if (f is ErrFrame && f.code == ErrCode.notFound) return false;
    _fail('reset path', f);
  }

  /// The last advert packet the radio heard from this contact (null when it holds none: see [encodeExportContact]).
  Future<Uint8List?> exportContactAdvert(String publicKeyHex) async {
    final f = await _command(encodeExportContact(fromHex(publicKeyHex)), priority: CommandPriority.admin);
    if (f is ExportContactFrame) return f.packet;
    if (f is ErrFrame && f.code == ErrCode.notFound) return null;
    _fail('export contact', f);
  }

  /// IMPORT_CONTACT: hands the radio an advert packet to treat as heard. Throws [CompanionException] (ILLEGAL_ARG) when it
  /// is not a valid advert packet.
  Future<void> importContactAdvert(Uint8List packet) async {
    final f = await _command(encodeImportContact(packet), priority: CommandPriority.admin);
    if (f is! OkFrame) _fail('import contact', f);
  }

  /// SHARE_CONTACT (zero-hop). False when the radio has no stored advert packet for it or no free packet.
  Future<bool> shareContactZeroHop(String publicKeyHex) async {
    final f = await _command(encodeShareContact(fromHex(publicKeyHex)), priority: CommandPriority.admin);
    if (f is OkFrame) return true;
    if (f is ErrFrame && (f.code == ErrCode.tableFull || f.code == ErrCode.notFound)) return false;
    _fail('share contact', f);
  }

  /// True for an ERR, or a CONTACT frame that is about [key] (a CONTACT left over from a contact list that timed out is
  /// about someone else and must not answer GET_CONTACT_BY_KEY).
  static bool _isErrOrContactFor(Uint8List reply, List<int> key) {
    if (reply.isEmpty || reply[0] != Resp.contact) return true;
    if (reply.length < 33 || key.length < 32) return false;
    for (var i = 0; i < 32; i++) {
      if (reply[1 + i] != key[i]) return false;
    }
    return true;
  }

  /// SELF_INFO as the radio holds it NOW (APP_START again; harmless mid-session). Another screen may have changed the radio's
  /// "other params" since [start], and SET_OTHER_PARAMS overwrites them all, so never write from a stale copy.
  /// [mustAnswer]: throw instead of using the copy of an earlier read.
  Future<SelfInfoFrame> _freshSelfFrame({bool mustAnswer = false}) async {
    final cached = _selfFrame;
    if (cached == null) throw StateError('radio not started');
    try {
      final f = await _command(encodeAppStart(appName), priority: CommandPriority.admin);
      if (f is SelfInfoFrame) return _selfFrame = f;
      if (mustAnswer) _fail('read settings', f);
    } on TimeoutException {
      if (mustAnswer) rethrow;
    }
    return cached;
  }

  /// What the radio does with a node it hears: from SELF_INFO (manual_add) and AUTOADD_CONFIG. [autoAddSupported] is false
  /// on a firmware without CMD_GET_AUTOADD_CONFIG (the per-type switches then do nothing).
  ///
  /// [fresh] false = use the SELF_INFO this link already holds instead of sending APP_START again. The contact sync on
  /// every connect uses that (round 3, "Removed: the repeated app start during contact sync"); a settings screen that is
  /// about to write passes true.
  Future<ContactPolicy> getContactPolicy({bool fresh = true}) async {
    final si = fresh ? await _freshSelfFrame() : (_selfFrame ?? (throw StateError('radio not started')));
    var cfg = 0; // NodePrefs.h:38 default; also what a firmware without the command does in "ask" mode
    var hops = 0;
    var supported = false;
    final f = await _command(encodeGetAutoAddConfig(), priority: CommandPriority.admin);
    if (f is AutoAddConfigFrame) {
      cfg = f.config;
      hops = f.maxHops;
      supported = true;
    } else if (!(f is ErrFrame && f.code == ErrCode.unsupportedCmd)) {
      _fail('get auto-add config', f);
    }
    return ContactPolicy(
      askBeforeAdding: si.asksBeforeAdding,
      autoAddSupported: supported,
      autoAddChat: (cfg & AutoAddFlags.chat) != 0,
      autoAddRepeaters: (cfg & AutoAddFlags.repeater) != 0,
      autoAddRooms: (cfg & AutoAddFlags.room) != 0,
      autoAddSensors: (cfg & AutoAddFlags.sensor) != 0,
      overwriteOldest: (cfg & AutoAddFlags.overwriteOldest) != 0,
      maxHops: hops,
    );
  }

  /// Writes [policy]. SET_OTHER_PARAMS carries the radio's other settings too, so they are sent back as SELF_INFO gave them.
  Future<void> setContactPolicy(ContactPolicy policy) async {
    final si = await _freshSelfFrame(mustAnswer: true);
    final manual = policy.askBeforeAdding ? (si.manualAdd | 1) : (si.manualAdd & ~1);
    final f = await _command(
        encodeSetOtherParams(manualAdd: manual, telemetryModes: si.telemetryModes, advertLocPolicy: si.advertLocPolicy, multiAcks: si.multiAcks),
        priority: CommandPriority.admin);
    if (f is! OkFrame) _fail('set contact policy', f);
    _selfFrame = SelfInfoFrame(
        advType: si.advType, txPowerDbm: si.txPowerDbm, maxTxPowerDbm: si.maxTxPowerDbm, publicKey: si.publicKey, advLat: si.advLat, advLon: si.advLon,
        freqKhz: si.freqKhz, bwHz: si.bwHz, sf: si.sf, cr: si.cr, name: si.name, multiAcks: si.multiAcks, advertLocPolicy: si.advertLocPolicy,
        telemetryModes: si.telemetryModes, manualAdd: manual);
    if (policy.autoAddSupported) {
      final cfg = (policy.overwriteOldest ? AutoAddFlags.overwriteOldest : 0) |
          (policy.autoAddChat ? AutoAddFlags.chat : 0) |
          (policy.autoAddRepeaters ? AutoAddFlags.repeater : 0) |
          (policy.autoAddRooms ? AutoAddFlags.room : 0) |
          (policy.autoAddSensors ? AutoAddFlags.sensor : 0);
      final g = await _command(encodeSetAutoAddConfig(cfg, maxHops: policy.maxHops), priority: CommandPriority.admin);
      if (g is! OkFrame) _fail('set auto-add config', g);
    }
  }

  /// A radio-side contact frame as the plain type the chat layer uses.
  static RadioContact radioContactOf(ContactFrame f) => RadioContact(
        publicKeyHex: toHex(f.publicKey),
        type: f.type,
        flags: f.flags,
        outPathLen: f.outPathLen,
        outPath: f.outPath,
        name: f.name,
        lastAdvert: f.lastAdvert,
        lat: f.lat == 0 && f.lon == 0 ? null : f.lat,
        lon: f.lat == 0 && f.lon == 0 ? null : f.lon,
        lastMod: f.lastMod,
      );

  /// All channel slots that exist, empty ones included.
  Future<List<RadioChannel>> listChannels() async {
    final out = <RadioChannel>[];
    final limit = _maxChannels ?? 64;
    for (var i = 0; i < limit; i++) {
      final ch = await _channelSlot(i);
      if (ch == null) break;
      _secrets[i] = ch.secret;
      out.add(RadioChannel(i, ch.name, ch.secret));
    }
    return out;
  }

  Future<ChannelInfoFrame?> _channelSlot(int i) async {
    final f = await _command(encodeGetChannel(i), priority: CommandPriority.admin);
    if (f is ChannelInfoFrame) return f;
    if (f is ErrFrame && f.code == ErrCode.notFound) return null;
    _fail('get channel $i', f);
  }


  // ---------------------------------------------------------------- ClaimRadio (login, CLI, status, sign)
  // Frame layouts verified against MeshCore companion_radio/MyMesh.cpp at main (Oct 31 2026); see protocol.dart.

  @override
  String? get selfPublicKey => _self?.publicKey.toLowerCase();

  /// Waits for the first claim event that [test] accepts. Subscribe BEFORE sending the command that causes it.
  _EventWaiter<T> _waitFor<T extends Frame>(bool Function(T f) test) =>
      _EventWaiter<T>(_claimEvents.stream, test, () => const ClaimRadioException(ClaimRadioError.notConnected, 'radio disconnected'));

  void _requireLink() {
    if (!isConnected) throw const ClaimRadioException(ClaimRadioError.notConnected, 'radio not connected');
  }

  /// One command, with radio-side failures mapped to [ClaimRadioException].
  Future<Frame> _claimCommand(Uint8List frame, String what, {bool Function(Uint8List reply)? match}) async {
    _requireLink();
    try {
      final r = await _command(frame, priority: CommandPriority.admin, match: match);
      if (r is SentFrame) onRemoteSent?.call(r);
      return r;
    } on TimeoutException {
      throw ClaimRadioException(ClaimRadioError.silent, 'the radio did not answer ($what)');
    } on StateError {
      throw const ClaimRadioException(ClaimRadioError.notConnected, 'radio disconnected');
    } on CompanionException catch (e) {
      throw ClaimRadioException(ClaimRadioError.radio, e.message, e.errCode);
    }
  }

  static ClaimRadioException _sendFailure(Frame f, String what) {
    if (f is ErrFrame) {
      return switch (f.code) {
        ErrCode.notFound => ClaimRadioException(ClaimRadioError.noContact, '$what: the radio does not know this repeater', f.code),
        ErrCode.tableFull => ClaimRadioException(ClaimRadioError.noContact, '$what: the radio\'s contact list is full', f.code),
        ErrCode.unsupportedCmd => ClaimRadioException(ClaimRadioError.unsupported, '$what: this firmware does not support it', f.code),
        _ => ClaimRadioException(ClaimRadioError.radio, '$what failed', f.code),
      };
    }
    return ClaimRadioException(ClaimRadioError.radio, '$what: unexpected reply ${f.runtimeType}');
  }

  @override
  Future<Uint8List> sign(Uint8List data) async {
    final start = await _claimCommand(encodeSignStart(), 'sign start');
    if (start is! SignStartFrame) throw _sendFailure(start, 'sign start');
    if (data.length > start.maxLen) {
      throw ClaimRadioException(ClaimRadioError.radio, 'the message is longer than the radio signs (${start.maxLen} bytes)');
    }
    for (var at = 0; at < data.length; at += _signChunk) {
      final end = at + _signChunk < data.length ? at + _signChunk : data.length;
      final f = await _claimCommand(encodeSignData(data.sublist(at, end)), 'sign data');
      if (f is! OkFrame) throw _sendFailure(f, 'sign data');
    }
    final fin = await _claimCommand(encodeSignFinish(), 'sign finish');
    if (fin is! SignatureFrame) throw _sendFailure(fin, 'sign finish');
    return fin.signature;
  }

  static const _signChunk = 120;

  /// The radio's own advert packet (CMD_EXPORT_CONTACT with no key).
  Future<Uint8List> exportSelfAdvert() async {
    final f = await _claimCommand(encodeExportSelfContact(), 'export contact');
    if (f is! ExportContactFrame) throw _sendFailure(f, 'export contact');
    return f.packet;
  }

  @override
  Future<void> ensureContact(String pubkeyHex, {required int nodeType, String name = ''}) async {
    final key = fromHex(pubkeyHex);
    final have = await _claimCommand(encodeGetContactByKey(key), 'get contact', match: (r) => _isErrOrContactFor(r, key));
    if (have is ContactFrame) return;
    if (have is! ErrFrame || have.code != ErrCode.notFound) throw _sendFailure(have, 'get contact');
    final add = await _claimCommand(encodeAddUpdateContact(key, type: nodeType, name: name), 'add contact');
    if (add is! OkFrame) throw _sendFailure(add, 'add contact');
  }

  Duration _waitFromSent(SentFrame sent, Duration? override) {
    if (override != null) return override;
    if (claimReplyTimeout != null) return claimReplyTimeout!;
    return Duration(milliseconds: math.max(15000, _replyMs(sent)));
  }

  @override
  Future<RemoteLogin> login(String pubkeyHex, String password, {Duration? timeout}) async {
    final prefix = pubkeyHex.substring(0, 12).toLowerCase();
    final waiter = _waitFor<Frame>((f) => (f is LoginSuccessPush && f.prefixHex == prefix) || (f is LoginFailPush && f.prefixHex == prefix));
    try {
      final sent = await _claimCommand(encodeSendLogin(fromHex(pubkeyHex), password), 'login');
      if (sent is! SentFrame) throw _sendFailure(sent, 'login');
      final f = await waiter.wait(_waitFromSent(sent, timeout), 'the repeater did not answer the login');
      if (f is LoginSuccessPush) {
        // The repeater now holds the radio's login timestamp and ignores any command that is not strictly newer. Re-read the
        // radio's clock (it is at least that late) and start this repeater's command counter from it.
        _radioClockOffsetSecs = null;
        _lastCliTs.remove(pubkeyHex.toLowerCase());
        final seed = await _cliTimestamp(pubkeyHex.toLowerCase());
        _lastCliTs[pubkeyHex.toLowerCase()] = seed;
        return RemoteLogin(isAdmin: f.isAdmin, firmwareLevel: f.firmwareLevel, aclPermissions: f.aclPermissions, serverEpoch: f.serverEpoch);
      }
      throw const ClaimRadioException(ClaimRadioError.radio, 'the repeater refused the login');
    } finally {
      waiter.cancel();
    }
  }

  @override
  Future<void> logout(String pubkeyHex) async {
    try {
      await _claimCommand(encodeLogout(fromHex(pubkeyHex)), 'logout');
    } catch (_) {}
  }

  // Defence in depth: a repeater keeps the timestamp of the last thing a client sent (its login, stamped by the RADIO's clock)
  // and ignores any command that is not strictly newer. The radio refuses to set its clock backwards, so it can be ahead of
  // the phone. Commands are therefore stamped from the radio's own clock and always increase. (The real bug behind "could not
  // read the repeater's name" was the text type: see txtTypeCliData.)
  int? _radioClockOffsetSecs;
  final Map<String, int> _lastCliTs = {};

  Future<int> _cliTimestamp(String pubkeyHex) async {
    final phoneNow = _clock().toUtc().millisecondsSinceEpoch ~/ 1000;
    if (_radioClockOffsetSecs == null) {
      try {
        final f = await _claimCommand(encodeGetDeviceTime(), 'radio clock');
        _radioClockOffsetSecs = f is CurrTimeFrame ? f.epochSecs - phoneNow : 0;
      } on ClaimRadioException catch (e) {
        if (e.kind == ClaimRadioError.notConnected) rethrow;
        _radioClockOffsetSecs = 0; // an old firmware without GET_DEVICE_TIME: the phone's clock is the best guess
      }
    }
    final last = _lastCliTs[pubkeyHex] ?? 0;
    final ts = math.max(phoneNow + _radioClockOffsetSecs!, last + 1);
    _lastCliTs[pubkeyHex] = ts;
    return ts;
  }

  @override
  Future<String> runCli(String pubkeyHex, String command, {Duration? timeout}) async {
    final prefix = pubkeyHex.substring(0, 12).toLowerCase();
    final waiter = _waitFor<ContactTextFrame>((f) => f.prefixHex == prefix && (f.txtType == txtTypeCliData || f.txtType == txtTypeCliCommand));
    try {
      final ts = await _cliTimestamp(pubkeyHex.toLowerCase());
      final sent = await _claimCommand(encodeSendTxt(txtTypeCliData, 0, ts, fromHex(pubkeyHex), command), 'cli');
      if (sent is! SentFrame) throw _sendFailure(sent, 'cli');
      final reply = await waiter.wait(_waitFromSent(sent, timeout), 'the repeater did not reply to "${command.split(' ').first}"');
      return reply.text.trim();
    } finally {
      waiter.cancel();
    }
  }

  @override
  Future<RepeaterStatus?> status(String pubkeyHex, {Duration? timeout}) async {
    final prefix = pubkeyHex.substring(0, 12).toLowerCase();
    final waiter = _waitFor<StatusResponsePush>((f) => f.prefixHex == prefix);
    try {
      final sent = await _claimCommand(encodeSendStatusReq(fromHex(pubkeyHex)), 'status');
      if (sent is! SentFrame) return null;
      return (await waiter.wait(_waitFromSent(sent, timeout), 'no status')).status;
    } on ClaimRadioException {
      return null;
    } finally {
      waiter.cancel();
    }
  }

  // ---------------------------------------------------------------- RepeaterAdminRadio

  /// The radio's own estimate is too short to wait for: for a flood it leaves out the hops (about 3 s, where an answer over six
  /// hops takes 12 and a long one more than 20), and along a path it leaves out the queues of the repeaters between.
  static int _replyMs(SentFrame sent) => sent.flood ? math.max(20000, sent.estTimeoutMs * 2) : (sent.estTimeoutMs * 2).clamp(10000, 40000);

  /// How long an admin call waits after the radio took the command.
  Duration _adminWait(SentFrame sent, Duration? override) {
    if (override != null) return override;
    if (claimReplyTimeout != null) return claimReplyTimeout!;
    return Duration(milliseconds: _replyMs(sent));
  }

  Future<Uint8List> _binary(String keyHex, Uint8List frame, String what, Duration? timeout) async {
    // The answer carries the tag of the SENT frame, which is only known after the send: keep answers that arrive early.
    final done = Completer<Uint8List>();
    done.future.then<void>((_) {}, onError: (_) {});
    final early = <BinaryResponsePush>[];
    int? tag;
    Timer? timer;
    final sub = _claimEvents.stream.listen((f) {
      if (f is! BinaryResponsePush) return;
      if (tag == null) {
        early.add(f);
      } else if (f.tag == tag && !done.isCompleted) {
        done.complete(f.data);
      }
    }, onDone: () {
      if (!done.isCompleted) done.completeError(const ClaimRadioException(ClaimRadioError.notConnected, 'radio disconnected'));
    });
    try {
      final sent = await _claimCommand(frame, what);
      if (sent is! SentFrame) throw _sendFailure(sent, what);
      tag = sent.tag;
      for (final a in early) {
        if (a.tag == tag && !done.isCompleted) done.complete(a.data);
      }
      timer = Timer(_adminWait(sent, timeout), () {
        if (!done.isCompleted) {
          done.completeError(SilentRadioException('the repeater did not answer ($what)',
              () => _listenLate<BinaryResponsePush, Uint8List>((f) => f.tag == tag, (f) => f.data)));
        }
      });
      return await done.future;
    } finally {
      timer?.cancel();
      await sub.cancel();
    }
  }

  @override
  Future<Uint8List> binaryRequest(String keyHex, List<int> request, {Duration? timeout}) =>
      _binary(keyHex, encodeSendBinaryReq(fromHex(keyHex), request), 'binary request', timeout);

  @override
  Future<void> roomKeepAlive(String keyHex, int syncSince) async {
    final sent = await _claimCommand(encodeSendBinaryReq(fromHex(keyHex), roomKeepAliveRequest(syncSince)), 'room keep-alive');
    if (sent is! SentFrame) throw _sendFailure(sent, 'room keep-alive');
  }

  @override
  Future<Uint8List> anonRequest(String keyHex, List<int> request, {Duration? timeout}) =>
      _binary(keyHex, encodeSendAnonReq(fromHex(keyHex), request), 'anonymous request', timeout);

  /// Sends one request and waits for the frame that [test] accepts. When none comes in time, the error can still take a late one.
  Future<R> _ask<F extends Frame, R extends Object>(String what, bool Function(F f) test, Future<Frame> Function() send,
      {required String silent, required R Function(F f) read, Duration? timeout}) async {
    final waiter = _waitFor<F>(test);
    try {
      final sent = await send();
      if (sent is! SentFrame) throw _sendFailure(sent, what);
      return read(await waiter.wait(_adminWait(sent, timeout), silent));
    } on ClaimRadioException catch (e) {
      if (e.kind != ClaimRadioError.silent) rethrow;
      throw SilentRadioException(e.message, () => _listenLate(test, read));
    } finally {
      waiter.cancel();
    }
  }

  LateAnswer _listenLate<F extends Frame, R extends Object>(bool Function(F f) test, R Function(F f) read) {
    final waiter = _waitFor<F>(test);
    return LateAnswer(waiter.frame.then<Object>(read), waiter.cancel);
  }

  @override
  Future<Uint8List> telemetryRequest(String keyHex, {Duration? timeout}) {
    final prefix = keyHex.substring(0, 12).toLowerCase();
    return _ask<TelemetryResponsePush, Uint8List>('telemetry', (f) => f.prefixHex == prefix,
        () => _claimCommand(encodeSendRemoteTelemetryReq(fromHex(keyHex)), 'telemetry'),
        silent: 'the repeater did not send telemetry', read: (f) => f.lpp, timeout: timeout);
  }

  @override
  Future<Uint8List> statusBytes(String keyHex, {Duration? timeout}) {
    final prefix = keyHex.substring(0, 12).toLowerCase();
    return _ask<StatusResponsePush, Uint8List>(
        'status', (f) => f.prefixHex == prefix, () => _claimCommand(encodeSendStatusReq(fromHex(keyHex)), 'status'),
        silent: 'the repeater did not send its status', read: (f) => f.statsBytes ?? Uint8List(0), timeout: timeout);
  }

  @override
  Future<String> runTaggedCli(String keyHex, String tag, String command, {Duration? timeout}) {
    final prefix = keyHex.substring(0, 12).toLowerCase();
    return _ask<ContactTextFrame, String>(
        'cli',
        (f) => f.prefixHex == prefix && (f.txtType == txtTypeCliData || f.txtType == txtTypeCliCommand) && f.text.startsWith('$tag|'),
        () async => _claimCommand(
            encodeSendTxt(txtTypeCliData, 0, await _cliTimestamp(keyHex.toLowerCase()), fromHex(keyHex), '$tag|$command'), 'cli'),
        silent: 'the repeater did not reply',
        read: (f) => f.text.substring(tag.length + 1).trim(),
        timeout: timeout);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _shutdown(StateError('link closed'));
    await _sub?.cancel();
    try {
      await _transport.disconnect();
    } catch (_) {}
  }

  static bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}


/// The link dropped after a command was written and before its answer: the radio may or may not have acted on it. A
/// [StateError], so callers that only care that the link is gone need not know.
class LinkLostBeforeReply extends StateError {
  LinkLostBeforeReply() : super('radio disconnected');
}

/// A channel send that ended before the message was handed to the radio: nothing went on the air.
class ChannelSendNotMade implements Exception {
  final String message;
  const ChannelSendNotMade(this.message);
  @override
  String toString() => message;
}

/// The channel a message was written for is in none of the radio's slots.
class ChannelNotOnRadio implements Exception {
  const ChannelNotOnRadio();
  @override
  String toString() => 'the channel is not on the radio';
}

/// The command in flight: its code, the reply codes that can answer it (null = any), an optional closer check, and when
/// it was written.
class _PendingReply {
  final int command;
  final Set<int>? accept;
  final bool Function(Uint8List reply)? match;
  final DateTime sentAt;

  /// For a direct message: the confirmation code its own SENT reply will carry.
  final int? ownAck;
  final Completer<Frame> done = Completer<Frame>();
  _PendingReply(this.command, this.accept, this.match, this.sentAt, {this.ownAck});

  bool takes(Uint8List reply) {
    final code = reply[0];
    final a = accept;
    if (code != Resp.err && a != null && !a.contains(code)) return false;
    final m = match;
    return m == null || m(reply);
  }
}

/// One-shot wait for a claim event; the timer only starts in [wait], so the subscription can be made before the
/// command goes out.
class _EventWaiter<T extends Frame> {
  final Completer<T> _done = Completer<T>();
  late final StreamSubscription<Frame> _sub;
  Timer? _timer;

  _EventWaiter(Stream<Frame> events, bool Function(T f) test, ClaimRadioException Function() onClosed) {
    _sub = events.listen((f) {
      if (f is T && !_done.isCompleted && test(f)) _done.complete(f);
    }, onDone: () {
      if (!_done.isCompleted) _done.completeError(onClosed());
    });
    // a waiter nobody awaited (command failed first) must not report an unhandled error
    _done.future.then<void>((_) {}, onError: (_) {});
  }

  Future<T> get frame => _done.future;

  Future<T> wait(Duration timeout, String silentMessage) {
    _timer = Timer(timeout, () {
      if (!_done.isCompleted) _done.completeError(ClaimRadioException(ClaimRadioError.silent, silentMessage));
    });
    return _done.future;
  }

  void cancel() {
    _timer?.cancel();
    _sub.cancel();
  }
}
