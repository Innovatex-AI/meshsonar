// MessageSync: drains the radio's offline message queue, persist-first.
//
// Why it is careful (design doc B section 3, firmware 81dbae5):
//  - Every DM and channel message the radio receives is appended to a RAM queue (addToOfflineQueue, MyMesh.cpp 224) and
//    announced with PUSH_MSG_WAITING (0x83), a one-byte push that goes through the same lossy BLE queue as everything else
//    (4 frames deep on ESP32, a full queue DROPS frames: SerialBLEInterface). So PUSH_MSG_WAITING can be lost: besides
//    draining on the push, on connect and on return to the front, a backup "safety poll" asks now and then. Build 77:
//    no drain after a send any more (round 3 rule 13), and the backup poll holds off while a direct message waits for
//    its confirmation ([holdPoll]). Build 70 (battery plan A7): its interval comes from the battery mode, PowerSettings.radioPollFrontS in front and
//    radioPollBackS in the background (0 = no backup poll, push only); Balanced = 30 s / 120 s, Max data = 5 s.
//  - SYNC_NEXT_MESSAGE (10) is destructive: it pops the head and sends it. If the frame is lost on the way or the app dies
//    with it in memory, the message is gone. So every frame is handed to the persister and that is AWAITED before the next
//    SYNC_NEXT_MESSAGE goes out.
//  - The queue holds 16 frames by default (256 on many builds). When full, the oldest CHANNEL message is evicted, or the new
//    frame is dropped if there is none (MyMesh.cpp 224-244). Draining early and often is the only defence.
//  - The same queue carries CHANNEL_DATA_RECV (27) datagrams (isChannelMsg, MyMesh.cpp 219-222): the drain steps over them
//    instead of stopping.
//
// Idempotent: a message with the same conversation, sender timestamp and text as one seen before is dropped (a retried DM
// arrives again as a new frame; replaying a frame list twice yields each message once). Pure Dart.
import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../core/app_foreground.dart';
import '../core/power_profile.dart';
import 'inbound.dart';
import 'protocol.dart';
import 'rx_facts.dart';

/// The one thing MessageSync needs from the link.
abstract class MessageSource {
  bool get isConnected;

  /// Sends SYNC_NEXT_MESSAGE and returns the radio's answer.
  Future<Frame> syncNextMessage();
}

class MessageSync {
  final MessageSource source;
  final DateTime Function() _clock;

  /// Frames taken per drain at most. The queue holds up to 256.
  final int maxPerDrain;

  /// How often the safety poll asks while there are listeners. Null (the app) = the battery mode's
  /// PowerSettings.radioPollFrontS / radioPollBackS for the app's foreground state ([AppForeground]); tests pin one.
  final Duration? pollInterval;

  /// Called for EVERY contact text frame including CLI replies (txt_type 1), for the claim flows.
  void Function(ContactTextFrame frame)? onContactText;

  /// Persist-first hook: awaited for every message before the next is requested. With [requirePersister], setting one
  /// starts the drain that was held back for it.
  Future<void> Function(InboundMessage message)? get persist => _persist;
  set persist(Future<void> Function(InboundMessage message)? p) {
    _persist = p;
    if (p != null && _late.isNotEmpty) unawaited(_flushLate());
    if (p != null && _heldForPersister) {
      _heldForPersister = false;
      requestDrain();
    }
  }

  Future<void> Function(InboundMessage message)? _persist;

  /// Take nothing out of the radio until a persister is set (the app's chat store). SYNC_NEXT_MESSAGE is destructive: a
  /// drain with no persister hands the messages to whoever listens right then and the radio no longer has them. On every
  /// connect the link asks for a drain as soon as the handshake ends, which is BEFORE the app has bound its chat store to
  /// the new session, so without this the messages the radio stored while the phone was away were taken and lost on every
  /// reconnect (Andy, 2026-12-06). A drain asked for meanwhile waits and runs when the persister arrives.
  bool requirePersister = false;
  bool _heldForPersister = false;

  /// A drain is waiting for a persister ([requirePersister]).
  bool get heldForPersister => _heldForPersister;

  /// Called when persisting a message failed after the retries (it is still emitted; the radio no longer has it).
  void Function(InboundMessage message, Object error)? onPersistError;

  /// Called when a drain finishes (the radio said "no more", or the link went) with how many message frames it took out
  /// of the radio's queue. A drain that finds many frames waiting means the app was away or slow while the radio's small
  /// queue (16 by default) filled, so the oldest may already be gone: the alerts layer warns on it (RadioQueueWatch).
  void Function(int frames)? onDrained;

  /// Finds the logged packet a message came from (RSSI, hop hashes). Null = never correlated. The link wires its
  /// [RxCorrelator] here.
  RxFacts? Function(DateTime at, double? snrDb, int? hops)? rxFacts;

  /// Time on air in ms of a packet of [bytes] on this radio's settings; null when unknown. The link wires it.
  int? Function(int bytes)? airMsFor;

  /// Return true to skip one backup poll: a direct message is waiting for its confirmation push and the radio's Bluetooth
  /// queue (4 frames on ESP32) must not be fed a poll's reply just then (round 3, defect M5). A drain asked for by the
  /// radio's own MSG_WAITING push, on connect or by the person is never held.
  bool Function()? holdPoll;

  int? _air(RxFacts? f) => f == null || f.rawLength <= 0 ? null : airMsFor?.call(f.rawLength);

  final _out = StreamController<InboundMessage>.broadcast();
  final LinkedHashSet<String> _seen = LinkedHashSet<String>();
  static const int _seenMax = 512;
  Timer? _poll;
  Duration? _pollEvery;
  bool _again = false;
  bool _disposed = false;

  /// Counters for the debug screen.
  int drained = 0;
  int duplicates = 0;
  int persistFailures = 0;
  int drains = 0;

  /// When this link was opened (the sync is made with it). See [InboundMessage.linkUpAt].
  final DateTime linkUpAt;

  /// False until the radio has said "no more messages" once on this link: every message handed over before that waited on
  /// the radio (or arrived behind ones that did). See [InboundMessage.backlog].
  bool get caughtUp => _caughtUp.isCompleted;
  final Completer<void> _caughtUp = Completer<void>();

  /// Completes when the first sync of this link has emptied the radio's queue. Never completes on a link that drops first.
  Future<void> get firstDrainDone => _caughtUp.future;

  MessageSync(this.source, {DateTime Function()? clock, this.maxPerDrain = 512, this.pollInterval})
      : _clock = clock ?? DateTime.now,
        linkUpAt = (clock ?? DateTime.now)() {
    _out
      ..onListen = _maybePoll
      ..onCancel = _maybePoll;
    AppForeground.addListener(_onForeground);
    PowerProfile.addListener(_onProfile);
  }

  /// The safety poll interval right now; null = no backup poll (push only).
  Duration? get currentPollInterval {
    final fixed = pollInterval;
    if (fixed != null) return fixed;
    final p = PowerProfile.current;
    final s = AppForeground.inForeground ? p.radioPollFrontS : p.radioPollBackS;
    return s <= 0 ? null : Duration(seconds: s);
  }

  void _onForeground(bool fg) {
    if (_disposed) return;
    _restartPoll();
    // Back in front: drain once now, so a message whose push was lost while locked shows at once.
    if (fg && source.isConnected && _out.hasListener) requestDrain();
  }

  void _onProfile() {
    if (_disposed) return;
    if (_pollEvery != currentPollInterval) _restartPoll();
  }

  void _restartPoll() {
    _poll?.cancel();
    _poll = null;
    _pollEvery = null;
    _maybePoll();
  }

  /// Messages, after they were persisted. Broadcast. Listening starts the safety poll.
  Stream<InboundMessage> get messages => _out.stream;

  bool get draining => _run != null;

  void _maybePoll() {
    if (_disposed) return;
    final every = currentPollInterval;
    if (_out.hasListener && every != null) {
      if (_poll != null && _pollEvery == every) return;
      _poll?.cancel();
      _pollEvery = every;
      _poll = Timer.periodic(every, (_) {
        if (source.isConnected && _run == null && !(holdPoll?.call() ?? false)) {
          PowerCounters.inc(PowerCounters.blePoll);
          unawaited(drain());
        }
      });
    } else {
      _poll?.cancel();
      _poll = null;
      _pollEvery = null;
    }
  }

  /// Asks for a drain without waiting (PUSH_MSG_WAITING). Coalesces with one that is running.
  void requestDrain() {
    if (_disposed) return;
    unawaited(drain());
  }

  /// Drains until the radio says there are no more messages. A call while a drain runs makes it go round once more and
  /// completes when that is done.
  Future<void> drain() {
    if (_disposed) return Future.value();
    if (requirePersister && _persist == null) {
      _heldForPersister = true;
      return Future.value();
    }
    final running = _run;
    if (running != null) {
      _again = true; // a message was queued while we were finishing: go round once more
      return running;
    }
    drains++;
    return _run = () async {
      _runFrames = 0;
      try {
        do {
          _again = false;
          await _drainOnce();
        } while (_again && source.isConnected && !_disposed);
      } finally {
        _run = null;
        lastDrainFrames = _runFrames;
        if (_runFrames > 0) onDrained?.call(_runFrames);
      }
    }();
  }

  Future<void>? _run;
  int _runFrames = 0;

  /// Message frames taken by the most recent drain (0 when the queue was empty).
  int lastDrainFrames = 0;

  Future<void> _drainOnce() async {
    try {
      for (var n = 0; n < maxPerDrain && source.isConnected && !_disposed; n++) {
        if (requirePersister && _persist == null) {
          _heldForPersister = true; // the chat store went away mid-drain: leave the rest on the radio
          break;
        }
        final f = await source.syncNextMessage();
        if (!await _handle(f)) {
          // NO_MORE_MESSAGES, an error, or anything else
          if (f is NoMoreMessagesFrame && _late.isEmpty && !_flushingLate && !caughtUp) _caughtUp.complete();
          break;
        }
        _runFrames++;
      }
    } catch (_) {
      // best effort: the next push or poll tries again
    }
  }

  /// One frame from the radio's queue. False when it is not a message (NO_MORE_MESSAGES, an error...).
  Future<bool> _handle(Frame f) async {
    if (f is ChannelMsgFrame) {
      await _deliver(_fromChannel(f));
      return true;
    }
    if (f is ContactTextFrame) {
      onContactText?.call(f);
      if (f.txtType != txtTypeCliData && f.txtType != txtTypeCliCommand) await _deliver(_fromContact(f));
      return true;
    }
    if (f is ChannelDataFrame) {
      // Another app's data. The radio hands its queue out in order and cannot take a packet back, so it has to be read to
      // reach the messages behind it. Nothing is changed or answered; only its size is noted.
      channelDataFrames++;
      onChannelData?.call(f.dataType, f.data.length);
      return true;
    }
    return f is ContactMsgFrame; // undecodable: step over it
  }

  /// Channel data packets (response 27) this link has read past, and a listener for the log (type and size, no content).
  int channelDataFrames = 0;
  void Function(int dataType, int bytes)? onChannelData;

  final List<Frame> _late = [];
  bool _flushingLate = false;

  /// Message frames that arrived after their SYNC_NEXT_MESSAGE had timed out (the link calls this instead of dropping
  /// them as strays). The radio has already handed them out, and on MeshSonar firmware 2.1.1+ the next SYNC confirms
  /// them, so dropping one lost it (Andy, 2026-12-06). Kept in order, persisted like any other, then the drain resumes.
  int lateFrames = 0;
  void acceptLate(Frame f) {
    if (_disposed) return;
    lateFrames++;
    _late.add(f);
    unawaited(_flushLate());
  }

  Future<void> _flushLate() async {
    if (_flushingLate) return;
    _flushingLate = true;
    try {
      while (_late.isNotEmpty && !_disposed) {
        if (requirePersister && _persist == null) {
          _heldForPersister = true; // kept until the chat store is bound again
          return;
        }
        await _handle(_late.removeAt(0));
      }
    } finally {
      _flushingLate = false;
    }
    if (source.isConnected) requestDrain(); // the timeout ended the drain: the rest is still on the radio
  }

  Future<void> _deliver(InboundMessage m) async {
    if (!_seen.add(m.contentKey)) {
      duplicates++;
      return;
    }
    if (_seen.length > _seenMax) _seen.remove(_seen.first);
    drained++;
    final p = _persist;
    if (p != null) {
      Object? error;
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          await p(m);
          error = null;
          break;
        } catch (e) {
          error = e;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
      if (error != null) {
        persistFailures++;
        onPersistError?.call(m, error);
      }
    }
    if (!_out.isClosed) _out.add(m);
  }

  InboundMessage _fromChannel(ChannelMsgFrame f) {
    final split = splitSenderPrefix(f.text);
    final at = _clock();
    final facts = rxFacts?.call(at, f.snrDb, f.pathLen == 0xFF ? null : f.pathLen & 63);
    return InboundMessage(
      kind: InboundKind.channel,
      channelIndex: f.channelIndex,
      senderName: split.$1,
      text: split.$2,
      fullText: f.text,
      txtType: f.txtType,
      senderTimestamp: f.timestamp,
      receivedAt: at,
      snrDb: f.snrDb,
      pathLen: f.pathLen,
      raw: f.raw ?? Uint8List(0),
      rssiDbm: facts?.rssiDbm,
      pathHashesHex: facts?.pathHashes,
      hashSize: facts?.hashSize ?? (f.pathLen == 0xFF ? null : (f.pathLen >> 6) + 1),
      airMs: _air(facts),
      linkUpAt: linkUpAt,
      backlog: !caughtUp,
    );
  }

  InboundMessage _fromContact(ContactTextFrame f) {
    final at = _clock();
    final facts = rxFacts?.call(at, f.snrDb, f.pathLen == 0xFF ? null : f.pathLen & 63);
    return InboundMessage(
        kind: InboundKind.contact,
        senderPrefixHex: f.prefixHex,
        signerPrefixHex: f.signerPrefixHex,
        text: f.text,
        fullText: f.text,
        txtType: f.txtType,
        senderTimestamp: f.timestamp,
        receivedAt: at,
        snrDb: f.snrDb,
        pathLen: f.pathLen,
        raw: f.data,
        rssiDbm: facts?.rssiDbm,
        pathHashesHex: facts?.pathHashes,
        hashSize: facts?.hashSize ?? (f.pathLen == 0xFF ? null : (f.pathLen >> 6) + 1),
        airMs: _air(facts),
        linkUpAt: linkUpAt,
        backlog: !caughtUp,
      );
  }

  void dispose() {
    _disposed = true;
    AppForeground.removeListener(_onForeground);
    PowerProfile.removeListener(_onProfile);
    _poll?.cancel();
    _poll = null;
    unawaited(_out.close());
  }
}

/// A channel message's text is "sender name: body" (BaseChatMesh.cpp ~523). Returns (name, body); name is null when the
/// text has no such prefix. The name ends at the FIRST ": ".
(String?, String) splitSenderPrefix(String text) {
  final i = text.indexOf(': ');
  if (i <= 0 || i > 32) return (null, text);
  return (text.substring(0, i), text.substring(i + 2));
}
