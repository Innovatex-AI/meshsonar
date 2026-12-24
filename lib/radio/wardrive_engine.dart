// DefaultWardriveEngine: pings a channel on a time/distance schedule and records which repeaters repeated each ping.
//
// Behaviour is modelled on the MeshMapper web client (MIT, © 2025 MrAlders0n), content/wardrive.js:
//  - ping text: "MS:" + a random 10-character tag (e.g. "MS:m3jnr7dan5"). PRIVACY: the text goes out on a public channel
//    that anyone can read, so it NEVER carries a position or anything about the driver (MeshMapper's "@[MapperBot] <lat>,
//    <lon>" does; we do not). The tag is random per ping, made from the secure random source, and is stored with the ping
//    (`wire_tag`) so a heard repeat can be matched to exactly this ping during analysis. Where the ping happened is
//    recorded on the phone from its GPS and uploaded with the drive; the site also joins observer receptions by packet
//    hash (Drive Format v1.1 pkt_hash), so the air needs no coordinates;
//  - sendPing(): read the noise floor (CMD_GET_STATS radio), take a GPS fix, send on the channel, then listen to the
//    RX log for the listen window (RX_LOG_LISTEN_WINDOW_MS); auto mode waits the interval after each ping and won't
//    ping too close to the last one (validateMinimumDistance, haversine);
//  - handleTxLogging(): an echo is a GRP_TXT on our channel whose decrypted text is our ping and whose path is not
//    empty; repeater id = first path hop; one entry per repeater, best SNR kept.
// See packet.dart for where we deliberately differ (transport-flood, multi-byte path hashes, MAC/timestamp check).
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../core/api.dart' show Settings;
import '../core/drive_health_sink.dart';
import '../core/drive_timing.dart';
import '../core/fix_window.dart';
import '../core/model.dart';
import 'companion_link.dart';
import 'ping_gate.dart';
import 'crypto.dart';
import 'inbound.dart' show FloodScope;
import 'packet.dart';
import 'protocol.dart';
import 'radio_api.dart';
import 'scope_guard.dart' show encodeSetFloodScope;

/// What every MeshSonar ping starts with on the channel.
const String pingPrefix = 'MS:';

const String _tagAlphabet = '0123456789abcdefghijklmnopqrstuvwxyz';

/// Length of the random part of a ping's tag.
const int pingTagLength = 10;

final math.Random _secureRandom = math.Random.secure();

/// A fresh random tag for one ping: [pingTagLength] characters of 0-9 a-z, from the secure random source, with no link to
/// the position, the time or the driver. Pass [random] only in tests.
String newPingTag({math.Random? random}) {
  final r = random ?? _secureRandom;
  return String.fromCharCodes([for (var i = 0; i < pingTagLength; i++) _tagAlphabet.codeUnitAt(r.nextInt(_tagAlphabet.length))]);
}

/// The text of a ping on the public channel: "MS:" and the ping's tag. It takes no position (and nothing else) on purpose:
/// nothing about where the driver is may go out on a channel anyone can read.
String formatPingText(String tag) => '$pingPrefix$tag';

/// The scope a flood carries, in words: '' = "unscoped", otherwise "scope #name" (the radio page writes regions the same way).
String floodScopeWords(String scope) => scope.isEmpty ? 'unscoped' : 'scope #$scope';

/// "1.0w", "0.3w", "2.0w" — MeshMapper's style. Small powers keep two decimals so they don't round to "0.0w".
String formatPowerW(double w) => '${w < 0.1 ? w.toStringAsFixed(2) : w.toStringAsFixed(1)}w';

/// Great-circle distance in metres (MeshMapper calculateHaversineDistance, R = 6371 km).
double haversineM(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLon = rad(lon2 - lon1);
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.sin(dLon / 2) * math.sin(dLon / 2);
  return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

class _Heard {
  final RxPacket rx;
  final DateTime arrived;
  _Heard(this.rx, this.arrived);
}

class _Waited {
  Duration d = Duration.zero;
}

class _Tail {
  final String id, tag, text;
  final int? ts;
  final DateTime sentAt;
  final Uint8List secret;
  final List<_Heard> frames = [];
  _Tail(this.id, this.tag, this.text, this.ts, this.sentAt, this.secret);
}

class _Ctl {
  final ControlPacket pkt;
  _Ctl(this.pkt);
}

// ------------------------------------------------------------------ discovery / listen-only (passive RX)
//
// Source: meshsonar-infra/docs/planning/meshmapper-teardown.md §3.3-3.4 (this project's own prior research, citing
// wiki.meshmapper.net and github.com/MeshMapper/MeshMapper_Flutter_App). MeshMapper's own "Passive" mode still
// transmits a zero-hop DISC request every 30 s — not fully silent. Its separate Passive RX logging pipeline is
// continuous and independent of transmission: it overhears GRP_TXT/ADVERT traffic, keys each sighting by the
// LAST-hop repeater (src/Mesh.cpp routeRecvPacket() appends each repeater's own hash to the END of the path before
// re-flooding, so the last path entry — not the first — is the repeater we actually, physically heard), keeps the
// best-SNR sighting per repeater, and flushes a batch every 25 m moved or 30 s elapsed, whichever comes first.
//
// This app's privacy stance is non-negotiable and stricter than MeshMapper's: listen-only means nothing goes out,
// not even a zero-hop ping. So we mirror the Passive RX pipeline (continuous overhearing, last-hop keying, 25 m /
// 30 s batching, best-SNR-per-repeater) but drop the DISC-every-30s transmission entirely.

/// How often a passive (listen-only) batch flushes, at most, even standing still.
const Duration passiveFlushInterval = Duration(seconds: 30);

/// After this long without any GPS fix the status tells the driver where to look (Location off, permission taken away).
const Duration noGpsHintAfter = Duration(seconds: 20);

/// The worst accuracy (metres) a ping is sent from: [pingAccuracyGateM] (100 m, see lib/core/fix_window.dart for why). A worse fix
/// (a cell-tower or Wi-Fi guess) would put the ping on the wrong street: the engine says "waiting for GPS" instead. Pings from a fix
/// worse than [pingAccuracyFlagM] (50 m) are flagged `low_acc` in the trace; their `gps_accuracy_m` is stored as measured.
const double maxPingAccuracyM = pingAccuracyGateM;

/// How far the phone must move since the last flush to force an early one.
const double passiveFlushDistanceM = 25;

class DefaultWardriveEngine implements WardriveEngine {
  /// The radio session. Replaced by [resumeOnLink] when the radio drops mid-drive and the app reconnects.
  CompanionLink link;
  final LocationSource location;
  final DateTime Function() _clock;
  final String Function() _newId;

  /// Also send a zero-hop NODE_DISCOVER_REQ after each ping and record the strongest repeater that answers as the
  /// ping's `neighbor` (a genuine two-way exchange: the repeater reports the SNR it heard us at; firmware v8+).
  /// Off by default: it adds airtime on every ping and repeaters rate-limit discovery to 4 per 2 minutes
  /// (examples/simple_repeater/MyMesh.cpp discover_limiter). Only used with a [MeshCoreCompanionLink].
  bool discoverNeighbors = false;

  /// Where the network map (or this drive) already has a good result from the last 3 days (the region's window):
  /// true = mapped, so an automatic ping is a zero-hop discovery request and never a #wardriving flood. False or null =
  /// unmapped: the automatic ping may flood, at most once per [floodMinGap]. Manual pings always flood.
  bool Function(double lat, double lon)? mappedHere;

  /// The shortest gap between one driver's automatic floods: the driver's Flood every (30 s by default, two a minute) or the region's
  /// slower budget (Andy 2026-12-20; one a minute since 12-18, every 3 minutes in 1.0.19). Never a flood every 15 s, never two back to
  /// back: with [turns] a check turn sits between every two flood turns. On
  /// mapped roads the automatic ping is a zero-hop check (radios that cannot discover stay quiet and listen), except right after a
  /// check nobody answered (see [_floodAfterMiss]). Manual pings count against it: an automatic flood waits [floodMinGap] after any
  /// flood. Null = floods off: the driver turned them off, the region forces zero-hop checks only, or its budget is 0
  /// (meshcore-insights wardrive-checkin); [floodsOffWhy] says which. The app sets it from the region's per-driver budget and the
  /// driver's own limit during a drive.
  Duration? floodMinGap = const Duration(seconds: 30);

  /// Why floods are off when [floodMinGap] is null, in words for the status line.
  String floodsOffWhy = 'This region has floods off';

  /// A flood due this close to its earliest time goes now: the 30 s cadence and the 30 s flood gap meet at the same moment, and a
  /// few hundred milliseconds of GPS or radio delay must not turn every other flood into a check.
  static const Duration floodSlack = Duration(seconds: 2);

  /// The last zero-hop check got no answer: the next automatic ping floods when the flood gap allows, on mapped roads too. A
  /// repeater answers 4 checks per 2 minutes for every sender together (simple_repeater discover_limiter(4, 120)), so with
  /// several drivers or other apps nearby a miss is often the limiter, not a dead spot. A flood is not rate limited by the
  /// repeater: it tells the two apart, and either way the map gets a result for the spot.
  bool _floodAfterMiss = false;

  /// Survey mode (plan v2 section 4): floods also on mapped roads, still never closer than [floodMinGap].
  bool survey = false;

  /// Non-null = transmit nothing now (the region forces listen only); the text is the status the driver sees.
  String? Function()? transmitHold;

  /// MeshSonar drivers active in this region, this one included (wardrive-checkin). Repeaters answer 4 zero-hop checks per
  /// 2 minutes for everyone together, so checks spread out by this factor (at most 4).
  int nearbyDrivers = 1;

  /// After an answered check, the next waits until the car is this far from it (new ground).
  double newGroundM = 250;

  /// Emit a "no answer" DrivePing for a check nobody answered (uploaded only to a server that stores it as its own result).
  bool emitNoAnswer = true;

  /// Level 0 (plan v2): listen to every flood the radio hears, and to other drivers' check answers, during every drive.
  bool listenAlways = true;

  /// The region scope floods carry (null = the radio's own default scope).
  FloodScope? floodScope;

  int _missRun = 0;
  ({double lat, double lon})? _lastAnsweredAt;
  Duration? _lastOverheardMono;
  final Set<int> _ownTags = {};
  StreamSubscription<ControlPacket>? _overhearSub;

  /// Other drivers' zero-hop check answers this phone overheard and recorded (Level 0).
  int overheardAnswers = 0;

  /// The gap between two zero-hop checks now: 30 s, spread by the drivers nearby. A miss does not slow the checks down (1.0.20
  /// doubled the gap after each miss, up to 8x, and so went nearly silent in dead spots): no repeater heard the request, so it
  /// cost nobody anything, and the next check on new ground is exactly the dead-spot data the map needs.
  Duration get discoverGap {
    final shared = discoverMinGap * nearbyDrivers.clamp(1, 4);
    final own = checkEvery < discoverMinGap ? discoverMinGap : checkEvery;
    return own > shared ? own : shared;
  }

  /// Misses in a row (shown in the trace; it no longer stretches [discoverGap]).
  int get missRun => _missRun;

  /// What the radio will put on a flood, in words ("unscoped", "scope #us-oh"), shown while a flood goes out. Empty = unknown.
  String floodScopeLabel = '';

  /// Repeaters answer at most 4 discovery requests per 2 minutes, shared by everyone (simple_repeater MyMesh.cpp
  /// discover_limiter), so discovery pings are at least this far apart.
  static const Duration discoverMinGap = Duration(seconds: 30);

  /// How long a discovery ping listens for answers (MeshMapper listens 7 s), or the base listen window if shorter.
  static const Duration discoverListen = Duration(seconds: 7);

  Duration? _lastDiscoverMono;
  Duration? _lastFloodMono;

  /// Turns (Andy 2026-12-20 17:49 UTC: "it does a discovery, waits 15s, does a flood, waits 15s, does a discovery"): the automatic
  /// steps (every [WardriveConfig.intervalSec], 15 s from the app) take turns, a zero-hop check turn then a flood turn. A check turn
  /// sends a check when [discoverGap] allows, else stays quiet. A flood turn floods where a flood is allowed (unmapped ground or right
  /// after a check nobody answered, and [floodMinGap] passed), else sends a check if one may go out, else stays quiet. With the
  /// defaults (check every 30 s, flood every 30 s) that is check, 15 s, flood, 15 s, check. Radios that cannot discover flood at the
  /// flood gap and listen in between. Off = the 1.0.24 rule: every step floods when allowed, else checks.
  bool turns = true;

  /// The next automatic step is a flood turn (see [turns]). A drive starts with a check.
  bool _floodTurn = false;

  /// The driver's "Check every" (Settings > Driving): the shortest gap between two of this phone's zero-hop checks, 30 s to 2 min.
  /// Never under [discoverMinGap]: repeaters answer 4 checks per 2 minutes for everyone together.
  Duration checkEvery = discoverMinGap;

  /// A check due this close to its earliest time goes now (the same reason as [floodSlack]).
  static const Duration checkSlack = Duration(seconds: 2);

  /// Floods this drive sent (automatic and manual).
  int floodPings = 0;

  /// Discovery pings this drive sent, and how many of those no repeater answered. A miss is "no answer" (plan v2 V6): it is
  /// never followed by a flood and never painted as a gap.
  int discoveryPings = 0, discoveryMisses = 0;

  /// Where discovery got no answer this drive, newest last (lat, lon, time). Kept on the phone only in Stage 1.
  final List<({double lat, double lon, DateTime at})> noAnswerSpots = [];

  /// Asked before every ping (the session's TxArbiter). The default always says go: the engine's own interval and
  /// distance rule alone decide, as before sessions existed. A skipped ping is not retried late: the cadence check simply
  /// asks again after [pingSkipRetry].
  PingGate pingGate = const AlwaysGoPingGate();

  /// Told the moment a ping is about to go on air (its send time), before the send command. The telemetry uploader holds
  /// packets heard from then for its echo window, so this ping's echoes can be marked own once its hash is known.
  void Function(DateTime sentAt)? onPingSent;

  /// How long after a skipped ping the engine waits before asking the gate again.
  Duration pingSkipRetry = const Duration(seconds: 2);

  /// Pings the gate refused during this drive, by reason.
  final Map<PingSkipReason, int> skippedPings = {};

  /// Receives one JSON-ready record per ping (and per skipped ping, and per late tail): every frame the radio reported
  /// around the ping with its arrival time and why it did or did not count. The app writes them to `trace.jsonl` beside
  /// the drive. Local only: never uploaded, never part of the drive format.
  void Function(Map<String, Object?> record)? onTrace;

  /// Keep listening past the window while repeats are still arriving (see [_listenAdaptive]). On by default; the
  /// window never grows past [maxListen] or past the time the next ping is due.
  bool adaptiveListen = true;

  /// Listen windows shorter than this are never extended.
  Duration minAdaptiveBase = const Duration(seconds: 5);

  /// Hard ceiling of an extended listen.
  Duration maxListen = const Duration(seconds: 15);

  /// An extended listen carries on while the newest repeat is younger than this.
  Duration extendGap = const Duration(seconds: 4);

  /// After a ping's window closes its late repeats are still noted in the trace (never in the ping) until this long
  /// after the send or the next ping, whichever is first.
  Duration traceTail = const Duration(seconds: 20);

  final _pings = StreamController<DrivePing>.broadcast();
  final _status = StreamController<EngineStatus>.broadcast();
  EngineStatus _current = const EngineStatus(EngineState.idle);

  WardriveConfig _config = const WardriveConfig();
  int? _channelIndex;
  Uint8List? _secret;
  StreamSubscription<RxPacket>? _rxSub;

  // Auto-ping cadence: a ping goes out once BOTH the interval since the last ping has passed AND we've moved
  // minDistanceM from where it was sent. Checked on every GPS fix and on a [tick] timer.
  final Duration tick;
  Timer? _autoTimer;
  Timer? _dueTimer; // fires exactly when the next ping is due, so the cadence is the interval, not the interval + a tick
  StreamSubscription<GeoFix>? _fixSub;
  DateTime? _nextPingAt; // wall time of [_dueMono], for the status line only (set when the due time changes, never recomputed per fix)

  // The cadence runs on a MONOTONIC clock ([_mono]): a wall-clock step (NTP, a manual change) or a busy UI isolate that fires a timer late
  // can never reorder or stretch it. Due times sit on a grid (previous due + interval), so a ping that went out 3 s late does not push
  // every later ping 3 s late.
  late final Duration Function() _mono;
  Duration? _dueMono; // earliest monotonic time the next auto ping may go out; null before the first
  Duration? _lastPingMono; // when the last ping (auto or manual) was sent
  Duration? _retryMono; // after a failed or skipped auto ping, don't retry before this
  bool _evaluating = false;
  Duration? _noFixTraceAt;
  Duration? _noFixSinceMono; // since when the drive has been waiting for a usable fix (permission off, Location Services off, no sky)
  String? _episode; // the hold-back episode in progress (`no_fix`, `distance`, ...), counted once
  String? _lastSkipReason; // the arbiter's last refusal, counted once per episode
  Duration? _lastCurrentAsk;
  final FixWindow _fixes = FixWindow();
  final StaleFixGuard _staleGuard = StaleFixGuard();

  /// How well the drive kept its schedule (see [DriveTiming]); read it at the end of the drive.
  final DriveTiming timing = DriveTiming();

  /// Where drive-health facts go (the app points this at the trace writer). Never awaited, never throws into a ping.
  DriveHealthSink health = const NullDriveHealthSink();

  /// The schedule summary so far (sent vs expected, gaps, lateness, held-back episodes).
  DriveTimingSummary timingSummary() => timing.summary(_mono());
  Duration? _clockSkew; // see EngineStatus.clockSkew
  int _skewRun = 0;
  Duration? _skewLast;
  PingWait? _waitingFor;
  PingDecision? _lastSkip;
  double? _metresToGo;
  bool _running = false;
  bool _stopping = false;
  bool _busy = false;
  Future<void> _pingChain = Future.value();
  Future<void>? _inFlight;
  void Function(RxPacket rx)? _collector;
  ({double lat, double lon})? _lastPingAt;
  GeoFix? _lastFix;
  final _rng = math.Random();

  // Passive (listen-only) pipeline state: best echo seen per repeater since the last flush, the position the
  // current window started at, and when it must flush at the latest.
  final Map<String, Echo> _passiveBest = {};
  ({double lat, double lon})? _passiveOrigin;
  DateTime? _passiveFlushDeadline;
  Timer? _passiveTimer;
  StreamSubscription<GeoFix>? _passiveFixSub;

  /// [monotonic] is the clock cadence and fix ages run on. Left out it follows [clock] when one is given (tests drive both from one fake
  /// clock) and a Stopwatch otherwise, which never jumps.
  DefaultWardriveEngine({
    required this.link,
    required this.location,
    DateTime Function()? clock,
    String Function()? newId,
    this.tick = const Duration(seconds: 1),
    Duration Function()? monotonic,
  })  : _clock = clock ?? DateTime.now,
        _newId = newId ?? const Uuid().v4 {
    if (monotonic != null) {
      _mono = monotonic;
    } else if (clock != null) {
      final origin = clock();
      _mono = () => clock().difference(origin);
    } else {
      final sw = Stopwatch()..start();
      _mono = () => sw.elapsed;
    }
  }

  @override
  Stream<DrivePing> get pings => _pings.stream;
  @override
  Stream<EngineStatus> get status => _status.stream;
  @override
  EngineStatus get current => _current;

  int? _heardSoFar;

  void _setStatus(EngineState s, [String? message]) {
    // Listen-only never pings, so a countdown / "move N m" / waiting-for-GPS status is meaningless in this mode.
    final auto = _running && !_config.listenOnly && _config.intervalSec > 0;
    _current = EngineStatus(
      s,
      message: message,
      lastFix: _lastFix,
      nextPingAt: auto ? _nextPingAt : null,
      waitingFor: auto ? _waitingFor : null,
      metresToGo: auto ? _metresToGo : null,
      clockSkew: _clockSkew,
      heardSoFar: s == EngineState.pinging ? _heardSoFar : null,
    );
    if (!_status.isClosed) _status.add(_current);
  }

  /// The engine's own floor for the cadence grid. The app never asks for less than [Settings.minIntervalSec] (30 s), and
  /// what goes on the air is held apart anyway: zero-hop discovery by [discoverMinGap], floods by [floodMinGap].
  static const int minCadenceSec = 10;

  /// Keeps config values inside the ranges the engine allows: never hammer the mesh. intervalSec ≤ 0 stays 0 (manual only).
  static WardriveConfig clampConfig(WardriveConfig c) => WardriveConfig(
        channel: c.channel,
        intervalSec: c.intervalSec <= 0 ? 0 : c.intervalSec.clamp(minCadenceSec, Settings.maxIntervalSec),
        minDistanceM: c.minDistanceM.clamp(Settings.minDistance, Settings.maxDistance),
        listenWindow: c.listenWindow,
        txPowerW: c.txPowerW,
        txDbm: c.txDbm,
        listenOnly: c.listenOnly,
      );

  /// The listen window of a ping: the configured one, but never so long that it eats the interval (a 10 s interval with
  /// the default 10 s window would make every ping late): at most the interval less a second, and at least 7 s.
  Duration get _window {
    final w = _config.listenWindow;
    if (_config.intervalSec <= 0) return w;
    final room = Duration(seconds: math.max(7, _config.intervalSec - 1));
    return w < room ? w : room;
  }

  /// Shortest time between two auto pings: the interval, and never less than one listen window.
  Duration get _minGap {
    final i = Duration(seconds: _config.intervalSec);
    return i < _window ? _window : i;
  }

  /// Keeps the state, updates the message.
  void _note(String message) => _setStatus(_current.state, message);

  @override
  Future<void> start(WardriveConfig config) async {
    if (_running || _current.state == EngineState.starting) throw StateError('already driving');
    _config = clampConfig(config);
    config = _config;
    _lastPingAt = null;
    _lastPingMono = null;
    _floodTurn = false;
    _dueMono = null;
    _retryMono = null;
    _waitingFor = null;
    _metresToGo = null;
    _nextPingAt = null;
    _noFixSinceMono = null;
    _episode = null;
    _lastCurrentAsk = null;
    _fixes.clear();
    _staleGuard.reset();
    _lastFix = null;
    _clockSkew = null;
    _skewRun = 0;
    _skewLast = null;
    _stopping = false;
    _setStatus(EngineState.starting, 'Joining ${config.channel}');
    try {
      await _bindLink();
    } catch (e) {
      _setStatus(EngineState.error, _describe(e));
      rethrow;
    }
    _running = true;
    timing.begin(_mono(), config.listenOnly ? 0 : config.intervalSec);
    _noFixSinceMono = _mono();
    if (_config.listenOnly) {
      _setStatus(EngineState.driving, 'Listening');
      _startPassive();
    } else {
      _setStatus(EngineState.driving, config.intervalSec > 0 ? 'Driving' : 'Ready (manual pings)');
      _startAuto();
      if (listenAlways) _startPassive(collect: false);
    }
  }

  /// Joins the channel on the current [link], learns its key and starts listening to what the radio hears.
  Future<void> _bindLink() async {
    if (!link.isConnected) throw StateError('Radio not connected');
    final idx = await link.ensureChannel(_config.channel);
    Uint8List? secret;
    final l = link;
    if (l is MeshCoreCompanionLink) secret = l.channelSecret(idx);
    secret ??= wellKnownChannelSecret(_config.channel);
    if (secret == null) {
      // Without the key we can't tell our echoes apart, and every ping would look like "heard nothing".
      throw StateError('Cannot recognize echoes on ${_config.channel}: channel key unknown');
    }
    _channelIndex = idx;
    _secret = secret;
    await _rxSub?.cancel();
    final bound = l;
    _rxSub = l.rxPackets.listen((rx) {
      _collector?.call(rx);
      // Level 0: every drive listens. Not while a ping of ours is on the air or its late repeats may still arrive (those are its echoes).
      if (_passiveActive && !_config.listenOnly && !_busy && _tail == null) _onPassiveHeard(rx);
    }, onDone: () {
      if (identical(link, bound)) _onRadioLost(); // a late "done" from a link we already replaced is not a new drop
    });
    await _overhearSub?.cancel();
    _overhearSub = l is MeshCoreCompanionLink && listenAlways ? l.controlPackets.listen(_onControl) : null;
  }

  /// Level 0: another driver's zero-hop check answered by a repeater in range reaches this radio too. It proves the repeater
  /// is here (the phone heard it directly) and that the shared answer budget was just used, so our own check waits.
  void _onControl(ControlPacket c) {
    if (!_running || c.pathLen != 0) return;
    final d = DiscoverResponse.tryParse(c.payload);
    if (d == null || d.nodeType != 2 /* ADV_TYPE_REPEATER */ || _ownTags.contains(d.tag)) return;
    _lastOverheardMono = _mono();
    overheardAnswers++;
    final key = toHex(d.publicKey);
    final snr = _inRange(c.snrDb, -40, 40);
    final prev = _passiveBest[key];
    if (prev != null && (prev.snrDb ?? double.negativeInfinity) >= (snr ?? double.negativeInfinity)) return;
    _passiveBest[key] = Echo(repeater: key, snrDb: snr, rssiDbm: _inRange(c.rssiDbm.toDouble(), -160, 0), hops: 1);
  }

  @override
  Future<void> resumeOnLink(CompanionLink newLink) async {
    if (_stopping) throw StateError('The drive is stopping');
    if (_running && identical(link, newLink) && newLink.isConnected) return;
    if (_current.state != EngineState.error && !_running) throw StateError('Not driving: start() first');
    if (_running) _onRadioLost(); // the old radio is being replaced: wind it down the same way as a drop
    // A ping that was on the air ends at once (its listen window sees the radio gone); wait for it.
    final inflight = _inFlight;
    if (inflight != null) await inflight;
    link = newLink;
    _setStatus(EngineState.starting, 'Rejoining ${_config.channel}');
    try {
      await _bindLink();
    } catch (e) {
      _setStatus(EngineState.error, _describe(e));
      rethrow;
    }
    if (_stopping) return;
    _retryMono = null;
    _running = true;
    // _lastPingMono / _dueMono / _lastPingAt are kept: the cadence carries on as if the radio had never dropped.
    if (_config.listenOnly) {
      _setStatus(EngineState.driving, 'Listening');
      _startPassive();
    } else {
      _setStatus(EngineState.driving, _config.intervalSec > 0 ? 'Driving' : 'Ready (manual pings)');
      _startAuto();
      if (listenAlways && !_passiveActive) _startPassive(collect: false);
    }
  }

  @override
  void updateConfig(WardriveConfig config) {
    if (!_running || _stopping) return;
    final c = clampConfig(config);
    _config = WardriveConfig(
      channel: _config.channel, // can't switch channel mid-drive
      intervalSec: c.intervalSec,
      minDistanceM: c.minDistanceM,
      listenWindow: c.listenWindow,
      txPowerW: c.txPowerW,
      txDbm: c.txDbm,
      listenOnly: _config.listenOnly, // can't switch mid-drive either, same as the channel
    );
    if (_config.listenOnly) return; // interval/distance don't apply; the passive pipeline is already running
    timing.intervalChanged(_mono(), _config.intervalSec);
    // A new interval re-anchors the next due time to it (counted from the last ping), as it always has.
    final last = _lastPingMono;
    if (last != null && _config.intervalSec > 0) _setDue(last + _minGap);
    _startAuto();
    if (_config.intervalSec <= 0 && !_busy) _setStatus(EngineState.driving, 'Ready (manual pings)');
  }

  void _onRadioLost() {
    if (!_running) return;
    if (!_busy) _closeTail();
    _running = false;
    _stopAuto();
    if (_passiveActive) _stopPassive();
    _setStatus(EngineState.error, 'Radio disconnected');
  }

  /// True (and the drop handled) when the radio has gone away without any stream telling us.
  bool _radioGone() {
    if (!_running || link.isConnected) return false;
    _onRadioLost();
    return true;
  }

  // ------------------------------------------------------------------ passive (listen-only) pipeline

  bool _passiveActive = false;

  void _startPassive({bool collect = true}) {
    _passiveActive = true;
    _passiveBest.clear();
    _passiveOrigin = _lastFix == null ? null : (lat: _lastFix!.lat, lon: _lastFix!.lon);
    _passiveFlushDeadline = _clock().add(passiveFlushInterval);
    if (collect) _collector = _onPassiveHeard;
    _passiveTimer = Timer.periodic(tick, (_) {
      if (_radioGone()) return;
      final deadline = _passiveFlushDeadline;
      if (deadline != null && !_clock().isBefore(deadline)) _flushPassive();
    });
    try {
      // In a drive that sends pings the cadence already takes every fix into the window: here only the 25 m flush rule.
      _passiveFixSub = location.fixes.listen((f) {
        final e = collect ? _ingest(f) : f;
        if (e != null) _onPassiveFix(e);
      }, onError: (Object _) {});
    } catch (_) {
      _passiveFixSub = null; // no stream: the timer still flushes on elapsed time
    }
    // Don't wait on the GPS stream's own cadence for a starting position: ask once up front too, same helper the
    // ping flows use, so a batch heard before the stream's first fix still has somewhere to land.
    if (_passiveOrigin == null && collect) {
      unawaited(_selectFix(first: false).then((p) {
        final f = p?.fix;
        if (f != null && _passiveOrigin == null && _running) _passiveOrigin = (lat: f.lat, lon: f.lon);
      }));
    }
  }

  void _onPassiveFix(GeoFix f) {
    final origin = _passiveOrigin;
    if (origin == null) {
      _passiveOrigin = (lat: f.lat, lon: f.lon);
      return;
    }
    if (haversineM(origin.lat, origin.lon, f.lat, f.lon) >= passiveFlushDistanceM) _flushPassive();
  }

  /// Called for every packet the radio hears while listen-only is active (the whole drive, not a short window
  /// after a ping — there is no ping). Filters to flood GRP_TXT with a non-empty path, decryptable on the
  /// channel's own secret; keys the sighting by the LAST path hop (the repeater we actually, physically heard —
  /// see the pipeline note above), keeping the best SNR per repeater since the last flush.
  void _onPassiveHeard(RxPacket rx) {
    final pkt = MeshPacket.tryParse(rx.raw);
    if (pkt == null) return;
    // Level 0 (plan v2): a repeater is heard passively when it repeats anyone's flood traffic, whatever the packet is.
    if (!pkt.isFlood || pkt.path.isEmpty) return;
    final repeater = pkt.pathHex.last;
    final snr = _inRange(rx.snrDb, -40, 40);
    final prev = _passiveBest[repeater];
    if (prev != null && (prev.snrDb ?? double.negativeInfinity) >= (snr ?? double.negativeInfinity)) return;
    _passiveBest[repeater] = Echo(
      repeater: repeater,
      snrDb: snr,
      rssiDbm: _inRange(rx.rssiDbm, -160, 0),
      hops: 1, // the last-hop repeater is always a direct hear, whatever the packet's total hop count was
      path: pkt.pathHex,
    );
  }

  /// The automatic pings have asked for a usable fix for [noGpsHintAfter] and got none: where the car is now is not known.
  /// (A listen-only or manual drive does not ask, so it cannot tell.)
  bool get _positionLost {
    final since = _noFixSinceMono;
    return !_config.listenOnly && _config.intervalSec > 0 && since != null && _mono() - since >= noGpsHintAfter;
  }

  /// Emits one rx-kind [DrivePing] per repeater heard since the last flush, then resets the window. Called at
  /// [passiveFlushInterval] elapsed, [passiveFlushDistanceM] moved, or when listen-only stops (so a partial batch
  /// is never silently lost).
  void _flushPassive() {
    if (_positionLost) {
      // A tunnel or Location switched off: these packets would be put on the map at the last known spot, maybe miles back.
      _passiveBest.clear();
      _passiveOrigin = null;
      _passiveFlushDeadline = _clock().add(passiveFlushInterval);
      return;
    }
    final fix = _lastFix;
    final origin = _passiveOrigin ?? (fix == null ? null : (lat: fix.lat, lon: fix.lon));
    if (_passiveBest.isNotEmpty && origin != null) {
      final now = _clock();
      for (final echo in _passiveBest.values) {
        final ping = DrivePing(
          id: _newId(),
          ts: now.toUtc(),
          lat: origin.lat,
          lon: origin.lon,
          gpsAccuracyM: _inRange(fix?.accuracyM, 0, 10000),
          speedMps: _inRange(fix?.speedMps, 0, 150),
          kind: PingKind.rx,
          echoes: [echo],
        );
        if (!_pings.isClosed) _pings.add(ping);
      }
    }
    _passiveBest.clear();
    _passiveOrigin = fix == null ? null : (lat: fix.lat, lon: fix.lon);
    _passiveFlushDeadline = _clock().add(passiveFlushInterval);
  }

  void _stopPassive() {
    final listenOnly = _config.listenOnly;
    _passiveActive = false;
    _passiveTimer?.cancel();
    _passiveTimer = null;
    final sub = _passiveFixSub;
    _passiveFixSub = null;
    if (sub != null) unawaited(sub.cancel());
    _flushPassive(); // save whatever's pending rather than drop it
    _passiveFlushDeadline = null;
    if (listenOnly) _collector = null;
  }

  // ------------------------------------------------------------------ auto pinging

  /// (Re)starts or stops the cadence checks for the current config.
  void _startAuto() {
    if (!_running || _stopping || _config.intervalSec <= 0) {
      // Manual-only: no cadence, but the fix window still fills so a manual ping has a fix to take.
      final keep = _running && !_stopping && !_config.listenOnly;
      _stopAuto(keepFixes: keep);
      if (keep) _ensureFixListener();
      return;
    }
    _autoTimer ??= Timer.periodic(tick, (_) => _evaluate());
    _ensureFixListener();
    scheduleMicrotask(_evaluate);
  }

  /// One subscription to the position stream for the whole run. Its handler is cheap: a window insert and a cadence check, no status
  /// fan-out, nothing awaited.
  void _ensureFixListener() {
    if (_fixSub != null) return;
    try {
      _fixSub = location.fixes.listen((f) {
        final e = _ingest(f);
        if (e != null && _config.intervalSec > 0 && !_config.listenOnly) unawaited(_evaluate());
      }, onError: (Object _) {});
    } catch (_) {
      _fixSub = null; // no stream: the tick still asks the platform
    }
  }

  /// Puts a fix into the window (refusing a cached one). Returns the enriched fix, or null when refused.
  GeoFix? _ingest(GeoFix f) {
    final now = _clock();
    final stale = _staleGuard.isStale(f.at, now);
    _watchClock(f);
    final e = _fixes.add(f, _mono(), stale: stale);
    if (e == null) {
      timing.fixesRefused++;
      health.record('fix_drop', {'why': 'cached', 'age_ms': now.difference(f.at).inMilliseconds, 'acc': f.accuracyM});
      return null;
    }
    if ((e.accuracyM ?? 0) > pingAccuracyGateM) timing.fixesRefused++;
    _lastFix = e;
    return e;
  }

  /// Compares a fresh GPS fix with the phone clock. A cached fix is late by an ever-changing amount, a wrong clock is
  /// off by the same amount every time, so only a steady difference over three fixes counts.
  void _watchClock(GeoFix f) {
    final skew = f.at.difference(_clock());
    final last = _skewLast;
    _skewLast = skew;
    if (skew.abs() <= clockSkewWarnAfter) {
      _skewRun = 0;
      if (_clockSkew != null) {
        _clockSkew = null;
        if (_running) _setStatus(_current.state, _current.message);
      }
      return;
    }
    _skewRun = last != null && (skew - last).abs() < const Duration(seconds: 30) ? _skewRun + 1 : 1;
    if (_skewRun >= 3 && _clockSkew == null && _running) {
      _clockSkew = skew;
      _setStatus(_current.state, _current.message);
    }
  }

  void _stopAuto({bool keepFixes = false}) {
    _autoTimer?.cancel();
    _autoTimer = null;
    if (!keepFixes) {
      final sub = _fixSub;
      _fixSub = null;
      if (sub != null) unawaited(sub.cancel());
    }
    _dueTimer?.cancel();
    _dueTimer = null;
    _nextPingAt = null;
    _waitingFor = null;
    _metresToGo = null;
  }

  double? _metresLeft(GeoFix? fix) {
    final last = _lastPingAt;
    if (last == null) return 0;
    if (fix == null) return null;
    final moved = haversineM(last.lat, last.lon, fix.lat, fix.lon);
    return math.max(0, _config.minDistanceM - moved).toDouble();
  }

  /// Publishes what we're waiting for, only when something the UI shows has changed.
  void _wait(PingWait? w, double? togo, {String? message}) {
    final rounded = togo?.roundToDouble();
    final msg = message ?? _current.message;
    if (_current.state == EngineState.driving &&
        _waitingFor == w &&
        _metresToGo == rounded &&
        _current.nextPingAt == _nextPingAt &&
        _current.message == msg) {
      return;
    }
    _waitingFor = w;
    _metresToGo = rounded;
    if (!_busy) _setStatus(EngineState.driving, msg);
  }

  void _armDue(Duration d) {
    _dueTimer?.cancel();
    _dueTimer = Timer(d + const Duration(milliseconds: 1), () {
      _dueTimer = null;
      unawaited(_evaluate());
    });
  }

  /// Sets the next due time (monotonic) and the wall time the status shows for it.
  void _setDue(Duration due) {
    _dueMono = due;
    _nextPingAt = _clock().add(due - _mono());
  }

  /// The next due time after a ping sent at [sent] that was due at [due]: the next point on the grid (due + interval), so a ping that
  /// went out a little late does not delay the ones after it. After a long wait (more than half an interval late, e.g. a GPS outage) the
  /// grid restarts from the send so the next ping is not squeezed in right behind it.
  Duration _nextDue(Duration? due, Duration sent, {required bool manual}) {
    final gap = _minGap;
    if (manual || due == null) return sent + gap;
    final late = sent - due;
    if (late > gap ~/ 2) return sent + gap;
    return due + gap;
  }

  /// Counts a hold-back once per episode, however many checks it spans.
  void _hold(String? reason) {
    if (reason == _episode) return;
    _episode = reason;
    if (reason != null) timing.skipped(reason);
  }

  /// One cadence check: pings now if both the interval and the distance are met. Cheap when nothing is due: no await, no status churn.
  Future<void> _evaluate() async {
    if (!_running || _stopping || _busy || _evaluating || _config.intervalSec <= 0) return;
    if (_radioGone()) return;
    final now = _mono();
    if (_dueMono == null) _setDue(now); // the first ping is due as soon as there is a fix
    final due = _dueMono!;
    if (now < due) {
      _wait(PingWait.time, _metresLeft(_lastFix));
      _armDue(due - now);
      return;
    }
    final retry = _retryMono;
    if (retry != null && now < retry) {
      _armDue(retry - now);
      return;
    }
    _evaluating = true;
    try {
      final pick = await _selectFix(first: _lastPingAt == null);
      if (!_running || _stopping || _busy || _config.intervalSec <= 0) return;
      if (pick == null) {
        _noFixSinceMono ??= now;
        final since = _mono() - _noFixSinceMono!;
        final newest = _fixes.newest;
        final poor = newest != null && (newest.fix.accuracyM ?? 0) > (_lastPingAt == null && since < firstPingRelaxAfter ? firstPingAccuracyM : pingAccuracyGateM)
            ? newest.fix.accuracyM
            : null;
        final first = _lastPingAt == null;
        _hold(first ? 'first_fix' : (poor != null ? 'gate' : 'no_fix'));
        final lt = _noFixTraceAt;
        if (lt == null || _mono() - lt >= const Duration(seconds: 10)) {
          _noFixTraceAt = _mono();
          _emitTrace({
            'v': 1,
            'no_fix': true,
            'at': _clock().toUtc().toIso8601String(),
            'since_ms': since.inMilliseconds,
            'why': first ? 'first_fix' : (poor != null ? 'gate' : 'no_fix'),
            'acc': poor,
          });
        }
        final long = since >= noGpsHintAfter;
        _wait(PingWait.gps, null,
            message: _lastPingAt == null
                ? 'Waiting for GPS (${since.inSeconds} s)${poor != null ? ': best so far ±${poor.round()} m' : ''}'
                : poor != null
                    ? 'GPS is not accurate enough (±${poor.round()} m): waiting to ping'
                    : long
                        ? 'No GPS fix. Check that Location is on and allowed for MeshSonar.'
                        : 'No GPS fix: waiting to ping');
        return;
      }
      _noFixSinceMono = null;
      final togo = _metresLeft(pick.fix)!;
      if (togo > 0) {
        _hold('distance');
        _wait(PingWait.distance, togo, message: 'Move ${math.max(1, togo.round())} m more to ping');
        return;
      }
      // A flood only where the map has no good result in the region's window (3 days), and at most one per [floodMinGap];
      // everywhere else zero-hop discovery; a radio that cannot discover sends nothing then and keeps listening.
      final held = transmitHold?.call();
      if (held != null) {
        _hold('region_listen');
        _wait(PingWait.time, null, message: held);
        _retryMono = _mono() + const Duration(seconds: 5);
        return;
      }
      final mapped = !survey && (mappedHere?.call(pick.fix.lat, pick.fix.lon) ?? false);
      final lastFlood = _lastFloodMono;
      final gap = floodMinGap;
      var floodWait = gap == null ? null : (lastFlood == null ? Duration.zero : lastFlood + gap - _mono());
      if (floodWait != null && floodWait <= floodSlack) floodWait = Duration.zero;
      // What would hold a zero-hop check back now (null = a check may go out).
      ({String hold, PingWait wait, String message, Duration retry})? checkHeld;
      if (_canDiscover) {
        final last = _lastDiscoverMono;
        final dg = discoverGap;
        final heard = _lastOverheardMono;
        final at = _lastAnsweredAt;
        if (last != null && _mono() - last < dg - checkSlack) {
          checkHeld = (hold: 'discover_gap', wait: PingWait.time, message: 'Next check of nearby repeaters in ${_secs(last + dg - _mono())}', retry: last + dg);
        } else if (heard != null && _mono() - heard < discoverMinGap) {
          checkHeld = (hold: 'overheard', wait: PingWait.time, message: 'Heard another driver\'s check here: listening instead', retry: heard + discoverMinGap);
        } else if (at != null && haversineM(at.lat, at.lon, pick.fix.lat, pick.fix.lon) < newGroundM) {
          checkHeld = (hold: 'same_ground', wait: PingWait.distance, message: 'Checked here: next check on new ground', retry: _mono() + const Duration(seconds: 5));
        }
      }
      final floodOk = (!mapped || _floodAfterMiss) && floodWait != null && floodWait <= Duration.zero;
      // Turns: check, 15 s, flood, 15 s, check. Without turns (or on a radio that cannot discover) a step floods when allowed.
      final floodTurn = !turns || !_canDiscover || _floodTurn;
      final flood = floodTurn && floodOk;
      if (!flood) {
        final h = _canDiscover ? checkHeld : null;
        if (!_canDiscover || h != null) {
          final String message;
          if (h != null) {
            message = !turns || !floodTurn
                ? h.message
                : mapped
                    ? 'Mapped here: no flood needed. ${h.message}'
                    : floodWait == null
                        ? 'Listening. $floodsOffWhy'
                        : 'Next flood allowed in ${_secs(floodWait)} (one every ${_secs(gap!)} at most)';
          } else {
            message = mapped
                ? 'Mapped here: listening, no flood needed'
                : floodWait == null
                    ? 'Listening. $floodsOffWhy'
                    : 'Listening. Next flood allowed in ${_secs(floodWait)} (one every ${_secs(gap!)} at most)';
          }
          _hold(h?.hold ?? (mapped ? 'mapped' : 'flood_cap'));
          _wait(h?.wait ?? PingWait.time, null, message: message);
          if (turns && _canDiscover) {
            // A quiet turn: the next turn is one step on, on the grid.
            _floodTurn = !_floodTurn;
            _setDue(_nextDue(due, _mono(), manual: false));
            _retryMono = null;
          } else {
            _retryMono = h?.retry ?? _mono() + (mapped || floodWait == null ? const Duration(seconds: 5) : floodWait);
          }
          return;
        }
      }
      _hold(null);
      _waitingFor = null;
      _metresToGo = null;
      // The first ping is due when the first usable fix is in hand: the wait for GPS is reported as time-to-first-ping and "Waiting for
      // GPS", not as lateness, and it does not squeeze the second ping toward the first.
      var dueNow = due;
      if (_lastPingAt == null) {
        dueNow = _mono();
        _setDue(dueNow);
      }
      await _serial(() async {
        if (!_running || _stopping || _config.intervalSec <= 0) return null;
        // A manual ping may have gone out while we waited: it moved the due time on and reset the anchor.
        if (_dueMono != dueNow) return null;
        if ((_metresLeft(pick.fix) ?? 1) > 0) return null;
        // A missed discovery is "no answer": never a flood after it (plan v2 Stage 1 item 2).
        if (!flood) {
          final r = await _discoverPing(pick, due: dueNow);
          if (r.sent) _floodTurn = !_floodTurn;
          return r.ping;
        }
        final p = await _ping(pick, due: dueNow);
        if (p != null) {
          _floodTurn = false;
          _floodAfterMiss = false;
        }
        return p;
      });
    } catch (_) {
      // status already reported by _ping; don't hammer a failing radio
      _retryMono = _mono() + const Duration(seconds: 5);
    } finally {
      _evaluating = false;
    }
  }

  // ------------------------------------------------------------------ manual

  @override
  Future<DrivePing> pingNow() async {
    if (!_running || _stopping) throw StateError('Not driving: start() first');
    if (_config.listenOnly) throw StateError('Listen-only: this drive transmits nothing, including manual pings');
    final held = transmitHold?.call();
    if (held != null) throw StateError(held);
    if (floodMinGap == null) {
      // Floods off (the driver's setting or the region's rules): Ping now is a zero-hop check where the radio can send one.
      if (!_canDiscover) throw StateError('$floodsOffWhy: nothing to send');
      return _serial(() async {
        if (!_running || _stopping) throw StateError('Not driving');
        final pick = await _selectFix(first: false);
        if (pick == null) {
          _note('No GPS fix: can\'t ping');
          throw StateError('No GPS fix');
        }
        final r = await _discoverPing(pick);
        final p = r.ping;
        if (p != null) return p;
        throw StateError(r.sent ? 'No answer from nearby repeaters' : 'Check did not complete');
      });
    }
    return _serial(() async {
      if (!_running || _stopping) throw StateError('Not driving');
      final pick = await _selectFix(first: false);
      if (pick == null) {
        _note('No GPS fix: can\'t ping');
        throw StateError('No GPS fix');
      }
      _lastSkip = null;
      final p = await _ping(pick, manual: true);
      final skip = _lastSkip;
      if (p == null && skip != null) throw PingSkippedException(skip);
      if (p == null) throw StateError('Ping did not complete');
      return p;
    });
  }

  /// Runs pings one at a time (the radio is half-duplex and echoes are matched per ping).
  Future<T> _serial<T>(Future<T> Function() body) {
    final result = _pingChain.then((_) => body());
    final done = result.then((_) {}, onError: (_) {});
    _pingChain = done;
    _inFlight = done;
    return result;
  }

  /// How long the engine waits for the platform's "current position" when the window holds nothing usable. Short on purpose: the
  /// position stream keeps filling the window, so a slow platform call costs only the wait, never a ping (the Oct 31 drive saw it sit
  /// 15 s). It is asked at most once every 3 s.
  Duration fixTimeout = const Duration(seconds: 2);

  /// The fix to ping from, chosen from the last 8 s of the stream (see lib/core/fix_window.dart for the rules). Answers at once when the
  /// window has one; only an empty or all-poor window falls back to the platform, briefly.
  Future<FixPick?> _selectFix({required bool first}) async {
    Duration waited() => _noFixSinceMono == null ? Duration.zero : _mono() - _noFixSinceMono!;
    var pick = _fixes.pick(_mono(), first: first, waited: waited());
    if (pick != null) return pick;
    final ask = _lastCurrentAsk;
    if (ask == null || _mono() - ask >= const Duration(seconds: 3)) {
      _lastCurrentAsk = _mono();
      GeoFix? f;
      try {
        f = await location.current().timeout(fixTimeout);
      } catch (_) {
        f = null;
      }
      if (f != null) _ingest(f);
      pick = _fixes.pick(_mono(), first: first, waited: waited());
    }
    return pick;
  }

  // ------------------------------------------------------------------ one ping

  /// Sends one ping at [fix], listens, emits it. Returns null if the ping couldn't be sent or was cut short with
  /// nothing heard (a truncated listen is not evidence of "heard nothing").
  ///
  /// Order matters for latency: the send goes out FIRST; the noise floor is read while the window runs (it is the
  /// background level, the same a moment later), so the ping leaves one radio round trip sooner than it did.
  Future<DrivePing?> _ping(FixPick pick, {bool manual = false, Duration? due}) async {
    final fix = pick.fix;
    _busy = true;
    _closeTail();
    final idx = _channelIndex!;
    final secret = _secret!;
    final pingTag = newPingTag();
    final text = formatPingText(pingTag); // "MS:" and the tag, nothing else (plan v2 Stage 1 item 1)
    final txDbm = _inRange(_config.txDbm, -10, 40); // the power this ping goes out at, before any mid-listen change
    final heard = <_Heard>[];
    final ctl = <_Ctl>[];
    StreamSubscription<ControlPacket>? ctlSub;
    DateTime? sentAt;
    int? sentTs;
    final waited = _Waited(); // listening time so far; the window's own length is counted in our waits
    Duration? lastEchoAt; // when the newest repeat arrived, as time since the send
    var cutShort = false;
    int? ackMs;
    Duration sendMono = Duration.zero;
    var lateMs = 0;
    final id = _newId();
    final liveRepeaters = <String>{};
    _heardSoFar = null;
    try {
      final asked = pingGate.requestPing(manual: manual);
      final decision = asked is Future<PingDecision> ? await asked : asked;
      if (!decision.go) {
        // Skipped, never queued late: the cadence check asks again in a moment, at the then-current position.
        _lastSkip = decision;
        skippedPings[decision.reason!] = (skippedPings[decision.reason!] ?? 0) + 1;
        if (_lastSkipReason != decision.reason!.name) timing.skipped(decision.reason!.name); // one count per episode
        _lastSkipReason = decision.reason!.name;
        _retryMono = _mono() + pingSkipRetry;
        _emitTrace({'v': 1, 'skipped': decision.reason!.name, 'at': _clock().toUtc().toIso8601String(), 'manual': manual});
        if (_running && !_stopping) _setStatus(EngineState.driving, decision.message);
        return null;
      }
      if (!_running) return null;

      _collector = (rx) {
        final now = _clock();
        heard.add(_Heard(rx, now));
        final ts = sentTs;
        if (ts != null) {
          final pkt = MeshPacket.tryParse(rx.raw);
          final m = pkt == null ? null : matchEcho(pkt, secret, text, timestamp: ts);
          if (m != null) {
            lastEchoAt = now.difference(sentAt!);
            if (liveRepeaters.add(m.repeater) && _running && !_stopping) {
              _heardSoFar = liveRepeaters.length;
              _setStatus(EngineState.pinging,
                  'Heard ${liveRepeaters.length} repeater${liveRepeaters.length == 1 ? '' : 's'} so far');
            }
          }
        }
      };
      sentAt = _clock();
      sendMono = _mono();
      onPingSent?.call(sentAt);
      // The command is issued BEFORE anything that tells the UI (status fan-out runs in microtasks once we yield).
      final lk = link;
      final sending = lk is MeshCoreCompanionLink && floodScope != null
          ? lk.sendChannelText(idx, text, scope: floodScope)
          : link.sendChannelText(idx, text);
      _setStatus(EngineState.pinging, floodScopeLabel.isEmpty ? 'Pinging' : 'Pinging ${_config.channel}, $floodScopeLabel');
      await sending;
      ackMs = _clock().difference(sentAt).inMilliseconds; // command queued + written + the radio's OK
      pingGate.pingSent();
      _lastFloodMono = sendMono;
      floodPings++;
      _lastPingAt = (lat: fix.lat, lon: fix.lon);
      // The next due time sits on the grid of the previous one (see [_nextDue]), so a slow fix, a send that waited behind other commands
      // or a UI isolate that ran a timer late never stretches the cadence.
      _lastPingMono = sendMono;
      _setDue(_nextDue(due, sendMono, manual: manual));
      _retryMono = null;
      _lastSkipReason = null;
      lateMs = due == null || manual ? 0 : math.max(0, (sendMono - due).inMilliseconds);
      timing.sent(sendMono, late: Duration(milliseconds: lateMs), lowAccuracy: pick.lowAccuracy);
      final l = link;
      sentTs = l is MeshCoreCompanionLink ? l.lastSentTimestamp : null;

      int? tag;
      if (discoverNeighbors && l is MeshCoreCompanionLink && (l.firmwareVerCode ?? 0) >= 8) {
        tag = _rng.nextInt(0x7fffffff) + 1;
        ctlSub = l.controlPackets.listen((c) => ctl.add(_Ctl(c)));
        try {
          await l.sendDiscoverRequest(tag);
        } catch (_) {
          tag = null;
        }
      }

      _note('Listening for repeaters');
      double? noise;
      unawaited(link.noiseFloor().then<void>((v) => noise = v, onError: (Object _) {}));
      final base = _window;
      cutShort = !await _listenAdaptive(waited, base, () => lastEchoAt, (_dueMono ?? sendMono + _minGap) - sendMono);
      final windowMs = waited.d.inMilliseconds;
      _heardSoFar = null;
      _collector = null;

      final echoes = _buildEchoes(heard, secret, text, sentTs, sentAt);
      final pktHash = _packetHash(heard, secret, text, sentTs, l is MeshCoreCompanionLink ? l.selfInfo?.name : null);
      final neighbor = tag == null ? null : _bestNeighbor(ctl, tag);
      if (cutShort && echoes.isEmpty && neighbor == null) {
        _emitTrace({'v': 1, 'ping': id, 'tag': pingTag, 'cut_short': true, 'at': sentAt.toUtc().toIso8601String()});
        return null;
      }
      final ping = DrivePing(
        id: id,
        ts: sentAt.toUtc(),
        lat: fix.lat,
        lon: fix.lon,
        gpsAccuracyM: _inRange(fix.accuracyM, 0, 10000),
        speedMps: _inRange(fix.speedMps, 0, 150),
        kind: PingKind.tx,
        noiseFloorDbm: _inRange(noise, -160, 0),
        echoes: echoes,
        neighbor: neighbor,
        pktHash: pktHash,
        txEpochS: sentTs,
        wireTag: pingTag,
        txDbm: txDbm,
        windowMs: windowMs,
      );
      _emitTrace({
        'v': 1,
        'ping': id,
        'tag': pingTag,
        'at': sentAt.toUtc().toIso8601String(),
        'tx_epoch_s': sentTs,
        'ack_ms': ackMs,
        'pkt_hash': pktHash,
        'manual': manual,
        // The fix policy and the schedule, per ping (lib/core/fix_window.dart): how old the fix was, how good, which rule chose it, and how
        // late the ping went against its due time. `low_acc` = worse than 50 m (the number itself is in the ping's gps_accuracy_m).
        'fix_age_ms': pick.age.inMilliseconds,
        'acc': fix.accuracyM,
        'low_acc': pick.lowAccuracy,
        'fix_rule': pick.first ? 'first' : (pick.notNewest ? 'best_in_window' : 'newest'),
        'cands': pick.candidates,
        'refused_poor': pick.refusedPoor,
        'speed_src': pick.speedSource.name,
        'late_ms': lateMs,
        'mono_ms': sendMono.inMilliseconds,
        'base_ms': base.inMilliseconds,
        'window_ms': windowMs,
        'echoes': echoes.length,
        'frames': _traceFrames(heard, secret, text, sentTs, sentAt),
      });
      _openTail(id, pingTag, text, sentTs, sentAt, secret);
      if (!_pings.isClosed) _pings.add(ping);
      if (_running && !_stopping) {
        if (_config.intervalSec > 0) {
          _waitingFor = PingWait.time;
          _metresToGo = _config.minDistanceM.toDouble();
        }
        _setStatus(
            EngineState.driving,
            echoes.isEmpty
                ? 'Heard nothing'
                : 'Heard ${echoes.length} repeater${echoes.length == 1 ? '' : 's'}');
      }
      return ping;
    } catch (e) {
      if (_tail == null) _collector = null;
      _emitTrace({'v': 1, 'ping': id, 'tag': pingTag, 'failed': _describe(e), 'at': (sentAt ?? _clock()).toUtc().toIso8601String()});
      if (!link.isConnected) {
        _onRadioLost();
      } else if (_running && !_stopping) {
        _setStatus(EngineState.driving, 'Ping failed: ${_describe(e)}');
      }
      rethrow;
    } finally {
      if (_tail == null) _collector = null;
      await ctlSub?.cancel();
      _busy = false;
      if (_running && !_stopping && _config.intervalSec > 0) scheduleMicrotask(_evaluate);
    }
  }

  bool get _canDiscover {
    final l = link;
    return l is MeshCoreCompanionLink && (l.firmwareVerCode ?? 0) >= 8;
  }

  /// Hybrid: one zero-hop discovery request instead of a flood. [sent] false = the gate held it (nothing went out);
  /// a null ping after a send = no repeater answered, and the caller floods. An answered one is recorded as a tx ping
  /// with one hop-1 echo per answering repeater and the strongest answer as its `neighbor` (the server's DISC status).
  /// 1.0.9 to 1.0.11 sent it with no echoes, so it was stored as "no reply"; the server (site migration 0200) repairs those.
  Future<({DrivePing? ping, bool sent})> _discoverPing(FixPick pick, {Duration? due}) async {
    final l = link;
    if (l is! MeshCoreCompanionLink) return (ping: null, sent: true);
    final fix = pick.fix;
    _busy = true;
    _closeTail();
    final ctl = <_Ctl>[];
    StreamSubscription<ControlPacket>? sub;
    final id = _newId();
    try {
      // About 40 bytes on air: far shorter than a channel ping.
      final asked = pingGate.requestPing(airtimeMs: 60);
      final decision = asked is Future<PingDecision> ? await asked : asked;
      if (!decision.go) {
        _lastSkip = decision;
        skippedPings[decision.reason!] = (skippedPings[decision.reason!] ?? 0) + 1;
        _retryMono = _mono() + pingSkipRetry;
        if (_running && !_stopping) _setStatus(EngineState.driving, decision.message);
        return (ping: null, sent: false);
      }
      final tag = _rng.nextInt(0x7fffffff) + 1;
      _ownTags.add(tag);
      if (_ownTags.length > 64) _ownTags.remove(_ownTags.first);
      sub = l.controlPackets.listen((c) => ctl.add(_Ctl(c)));
      final sentAt = _clock();
      final sendMono = _mono();
      _lastDiscoverMono = sendMono;
      discoveryPings++;
      _setStatus(EngineState.pinging, 'Checking nearby repeaters (zero hop, no flood)');
      await l.sendDiscoverRequest(tag);
      pingGate.pingSent(airtimeMs: 60);
      double? noise;
      unawaited(link.noiseFloor().then<void>((v) => noise = v, onError: (Object _) {}));
      final w = _window < discoverListen ? _window : discoverListen;
      if (!await _listen(w)) return (ping: null, sent: false);
      final answers = _discoverAnswers(ctl, tag);
      final neighbor = answers.isEmpty ? null : answers.first;
      // Sent either way: the schedule moves on from this request, answered or not.
      final lateMs = due == null ? 0 : math.max(0, (sendMono - due).inMilliseconds);
      timing.sent(sendMono, late: Duration(milliseconds: lateMs), lowAccuracy: pick.lowAccuracy);
      _lastPingAt = (lat: fix.lat, lon: fix.lon);
      _lastPingMono = sendMono;
      _setDue(_nextDue(due, sendMono, manual: false));
      _retryMono = null;
      _lastSkipReason = null;
      if (neighbor == null) {
        // "No answer" (plan v2 V6): the repeaters' shared limiter may be spent, or none is in range. Not a gap, no flood.
        discoveryMisses++;
        _missRun++;
        _floodAfterMiss = true;
        noAnswerSpots.add((lat: fix.lat, lon: fix.lon, at: sentAt.toUtc()));
        if (emitNoAnswer && !_pings.isClosed) {
          _pings.add(DrivePing(
            id: id,
            ts: sentAt.toUtc(),
            lat: fix.lat,
            lon: fix.lon,
            gpsAccuracyM: _inRange(fix.accuracyM, 0, 10000),
            speedMps: _inRange(fix.speedMps, 0, 150),
            noiseFloorDbm: _inRange(noise, -160, 0),
            txDbm: _inRange(_config.txDbm, -10, 40),
            windowMs: w.inMilliseconds,
            noAnswer: true,
          ));
        }
        _emitTrace({'v': 1, 'discover': id, 'answered': false, 'no_answer': true, 'at': sentAt.toUtc().toIso8601String()});
        if (_running && !_stopping) {
          if (_config.intervalSec > 0) {
            _waitingFor = PingWait.time;
            _metresToGo = _config.minDistanceM.toDouble();
          }
          _setStatus(EngineState.driving, 'No answer from nearby repeaters (not marked as a gap)');
        }
        return (ping: null, sent: true);
      }
      final ping = DrivePing(
        id: id,
        ts: sentAt.toUtc(),
        lat: fix.lat,
        lon: fix.lon,
        gpsAccuracyM: _inRange(fix.accuracyM, 0, 10000),
        speedMps: _inRange(fix.speedMps, 0, 150),
        kind: PingKind.tx,
        noiseFloorDbm: _inRange(noise, -160, 0),
        // Every repeater that answered heard this phone directly: each is a one-hop echo, so the ping counts as heard here,
        // on the server (outcome 'echo') and in coverage, the same way MeshMapper stores an answered DISC.
        echoes: [for (final a in answers) Echo(repeater: a.repeater, snrDb: a.localSnrDb, rssiDbm: a.localRssiDbm, hops: 1)],
        neighbor: neighbor,
        txDbm: _inRange(_config.txDbm, -10, 40),
        windowMs: w.inMilliseconds,
      );
      _missRun = 0;
      _floodAfterMiss = false;
      _lastAnsweredAt = (lat: fix.lat, lon: fix.lon);
      _emitTrace({'v': 1, 'discover': id, 'answered': true, 'rep': neighbor.repeater, 'n': answers.length, 'at': sentAt.toUtc().toIso8601String()});
      if (!_pings.isClosed) _pings.add(ping);
      if (_running && !_stopping) {
        if (_config.intervalSec > 0) {
          _waitingFor = PingWait.time;
          _metresToGo = _config.minDistanceM.toDouble();
        }
        _setStatus(EngineState.driving, 'Nearby repeaters answered (no flood)');
      }
      return (ping: ping, sent: true);
    } catch (e) {
      if (!link.isConnected) _onRadioLost();
      return (ping: null, sent: false);
    } finally {
      await sub?.cancel();
      _busy = false;
      if (_running && !_stopping && _config.intervalSec > 0) scheduleMicrotask(_evaluate);
    }
  }

  void _emitTrace(Map<String, Object?> record) {
    final sink = onTrace;
    if (sink == null) return;
    try {
      sink(record);
    } catch (_) {
      // a failing trace writer must never touch the ping
    }
  }

  /// Max frames kept per ping in the trace (a busy channel can report hundreds of other drivers' pings).
  static const int traceFrameCap = 80;

  List<Map<String, Object?>> _traceFrames(List<_Heard> heard, Uint8List secret, String text, int? ts, DateTime sentAt) {
    final out = <Map<String, Object?>>[];
    final seen = <String>{};
    var dropped = 0;
    for (final h in heard) {
      final pkt = MeshPacket.tryParse(h.rx.raw);
      final c = classifyEcho(pkt, secret, text, timestamp: ts);
      var verdict = switch (c.verdict) {
        EchoVerdict.echo => 'echo',
        EchoVerdict.notGroupText => 'not-group-text',
        EchoVerdict.emptyPath => 'own-tx-no-repeater',
        EchoVerdict.otherChannel => 'other-channel',
        EchoVerdict.otherTimestamp => 'other-timestamp',
        EchoVerdict.otherText => 'other-text',
        EchoVerdict.unparsed => 'unparsed',
      };
      final m = c.match;
      if (m != null && !seen.add(m.repeater)) verdict = 'echo-repeat';
      // Chatter from other drivers/adverts is counted, not listed one by one, once the cap is reached.
      if (out.length >= traceFrameCap && m == null) {
        dropped++;
        continue;
      }
      out.add({
        't': h.arrived.difference(sentAt).inMilliseconds,
        'v': verdict,
        'snr': _inRange(h.rx.snrDb, -40, 40),
        'rssi': _inRange(h.rx.rssiDbm, -160, 0),
        if (pkt != null) 'type': pkt.payloadType,
        if (pkt != null) 'route': pkt.routeType,
        if (m != null) 'rep': m.repeater,
        if (m != null) 'hops': m.hops,
        if (pkt != null && pkt.path.isNotEmpty) 'path': pkt.pathHex,
      });
    }
    if (dropped > 0) out.add({'v': 'omitted', 'n': dropped});
    return out;
  }

  // Late tail: frames after a ping's window, kept for the trace only until the next ping or [traceTail].
  _Tail? _tail;
  Timer? _tailTimer;

  void _openTail(String id, String tag, String text, int? ts, DateTime sentAt, Uint8List secret) {
    _tail = _Tail(id, tag, text, ts, sentAt, secret);
    _collector = (rx) {
      final t = _tail;
      if (t != null && t.frames.length < traceFrameCap * 2) t.frames.add(_Heard(rx, _clock()));
    };
    _tailTimer?.cancel();
    _tailTimer = Timer(traceTail, _closeTail);
  }

  void _closeTail() {
    _tailTimer?.cancel();
    _tailTimer = null;
    final t = _tail;
    if (t == null) return;
    _tail = null;
    _collector = null;
    if (t.frames.isEmpty) return;
    final frames = _traceFrames(t.frames, t.secret, t.text, t.ts, t.sentAt)
        .where((f) => f['v'] == 'echo' || f['v'] == 'echo-repeat' || f['v'] == 'other-timestamp')
        .toList();
    if (frames.isEmpty) return;
    _emitTrace({'v': 1, 'late_for': t.id, 'tag': t.tag, 'frames': frames});
  }

  /// Waits [base] after the send; then, while repeats of THIS ping are still arriving (the newest less than [extendGap]
  /// old), keeps listening, up to [maxListen] and never into the time the next ping is due. A quiet mesh closes at
  /// [base] exactly. Returns false if the radio went away first.
  Future<bool> _listenAdaptive(_Waited waited, Duration base, Duration? Function() lastEcho, Duration untilNext) async {
    if (!await _listen(base)) return false;
    waited.d = base;
    // Only a real listen window extends (tests use windows of a few milliseconds, which stay exactly as set).
    if (!adaptiveListen || base < minAdaptiveBase) return true;
    var ceiling = maxListen;
    if (_config.intervalSec > 0) {
      final room = untilNext - const Duration(seconds: 1); // never into the time the next ping is due
      if (room < ceiling) ceiling = room;
    }
    if (ceiling < base) ceiling = base;
    while (true) {
      final last = lastEcho();
      if (last == null || waited.d >= ceiling || waited.d - last >= extendGap) return true;
      final left = ceiling - waited.d;
      final step = left < const Duration(milliseconds: 500) ? left : const Duration(milliseconds: 500);
      if (!await _listen(step)) return false;
      waited.d += step;
    }
  }

  /// Waits for [window]. Returns false if the radio went away first.
  Future<bool> _listen(Duration window) {
    final c = Completer<bool>();
    final t = Timer(window, () {
      if (!c.isCompleted) c.complete(true);
    });
    void check() {
      if (!c.isCompleted && (!link.isConnected || !_running)) {
        t.cancel();
        c.complete(false);
      }
    }

    // Poll for disconnects without depending on a connection-state stream (CompanionLink has none).
    final poll = Timer.periodic(const Duration(milliseconds: 250), (_) => check());
    return c.future.whenComplete(poll.cancel);
  }

  /// The echo-building step on its own, for tests: [heard] are the packets the radio reported (with arrival times).
  static List<Echo> echoesFor(List<(RxPacket, DateTime)> heard, Uint8List secret, String text, int? sentTs, DateTime sentAt) =>
      _buildEchoes([for (final h in heard) _Heard(h.$1, h.$2)], secret, text, sentTs, sentAt);

  /// For tests.
  static double? inRangeForTest(double? v, double lo, double hi) => _inRange(v, lo, hi);

  static List<Echo> _buildEchoes(List<_Heard> heard, Uint8List secret, String text, int? sentTs, DateTime sentAt) {
    final best = <String, ({Echo echo, int hops, double snr})>{};
    final order = <String>[];
    for (final h in heard) {
      final pkt = MeshPacket.tryParse(h.rx.raw);
      if (pkt == null) continue;
      final m = matchEcho(pkt, secret, text, timestamp: sentTs);
      if (m == null) continue;
      final delay = h.arrived.difference(sentAt).inMilliseconds;
      final echo = Echo(
        repeater: m.repeater,
        snrDb: _inRange(h.rx.snrDb, -40, 40),
        rssiDbm: _inRange(h.rx.rssiDbm, -160, 0),
        hops: m.hops,
        path: m.path,
        delayMs: delay < 0 ? 0 : delay,
      );
      final snr = echo.snrDb ?? double.negativeInfinity;
      final prev = best[m.repeater];
      if (prev == null) {
        order.add(m.repeater);
        best[m.repeater] = (echo: echo, hops: m.hops, snr: snr);
      } else if (m.hops < prev.hops || (m.hops == prev.hops && snr > prev.snr)) {
        // Prefer the copy that reached us most directly: only a 1-hop echo's SNR/RSSI describe the link to this
        // repeater. Among equal hop counts keep the best SNR (MeshMapper's rule).
        best[m.repeater] = (echo: echo, hops: m.hops, snr: snr);
      }
    }
    return [for (final r in order) best[r]!.echo];
  }

  /// Drive Format v1.1 `pkt_hash`: the MeshCore packet hash of what we sent (Packet::calculatePacketHash).
  ///
  /// The channel send reply is a bare RESP_CODE_OK (companion MyMesh.cpp CMD_SEND_CHANNEL_TXT_MSG): the companion
  /// reports no hash or packet for a channel message. But the GRP_TXT it builds is deterministic, so:
  ///  1. a heard repeat of this exact send (matched by MAC, timestamp and text) carries the on-air payload, and its
  ///     hash is the truth (repeats change only the path, which isn't hashed);
  ///  2. otherwise the payload is rebuilt from the timestamp we put in the command, the companion's node name and
  ///     the text (BaseChatMesh::sendGroupMessage). Checked against 301 of 301 #wardriving copies an observer heard
  ///     on Oct 17 (test/radio/packet_hash_test.dart).
  /// Null without the send timestamp (non-companion links) or, with nothing heard, without the node name.
  static String? _packetHash(List<_Heard> heard, Uint8List secret, String text, int? sentTs, String? nodeName) {
    if (sentTs == null) return null;
    for (final h in heard) {
      final pkt = MeshPacket.tryParse(h.rx.raw);
      if (pkt == null || matchEcho(pkt, secret, text, timestamp: sentTs) == null) continue;
      return pkt.hashHex;
    }
    if (nodeName == null) return null;
    return groupTextPacketHashHex(secret, sentTs, nodeName, text);
  }

  /// Every repeater that answered discovery request [tag] directly, strongest first, one entry per repeater (its best answer).
  List<Neighbor> _discoverAnswers(List<_Ctl> ctl, int tag) {
    final byKey = <String, Neighbor>{};
    for (final c in ctl) {
      if (c.pkt.pathLen != 0) continue;
      final d = DiscoverResponse.tryParse(c.pkt.payload);
      if (d == null || d.tag != tag || d.nodeType != 2 /* ADV_TYPE_REPEATER */) continue;
      final n = Neighbor(
        repeater: toHex(d.publicKey),
        localSnrDb: _inRange(c.pkt.snrDb, -40, 40),
        localRssiDbm: _inRange(c.pkt.rssiDbm.toDouble(), -160, 0),
        remoteSnrDb: _inRange(d.remoteSnrDb, -40, 40),
      );
      final had = byKey[n.repeater];
      if (had == null || (n.localSnrDb ?? -99) > (had.localSnrDb ?? -99)) byKey[n.repeater] = n;
    }
    return byKey.values.toList()..sort((a, b) => (b.localSnrDb ?? -99).compareTo(a.localSnrDb ?? -99));
  }

  Neighbor? _bestNeighbor(List<_Ctl> ctl, int tag) {
    Neighbor? best;
    for (final c in ctl) {
      if (c.pkt.pathLen != 0) continue;
      final d = DiscoverResponse.tryParse(c.pkt.payload);
      if (d == null || d.tag != tag || d.nodeType != 2 /* ADV_TYPE_REPEATER */) continue;
      final n = Neighbor(
        repeater: toHex(d.publicKey),
        localSnrDb: _inRange(c.pkt.snrDb, -40, 40),
        localRssiDbm: _inRange(c.pkt.rssiDbm.toDouble(), -160, 0),
        remoteSnrDb: _inRange(d.remoteSnrDb, -40, 40),
      );
      if (best == null || (n.localSnrDb ?? -99) > (best.localSnrDb ?? -99)) best = n;
    }
    return best;
  }

  /// "45 s" / "2 min 10 s".
  static String _secs(Duration d) {
    final t = d.inSeconds < 1 ? 1 : d.inSeconds;
    return t < 60 ? '$t s' : '${t ~/ 60} min${t % 60 == 0 ? '' : ' ${t % 60} s'}';
  }

  static double? _inRange(double? v, double lo, double hi) => (v == null || v.isNaN || v < lo || v > hi) ? null : v;

  static String _describe(Object e) {
    if (e is StateError) return e.message;
    if (e is CompanionException) return e.message;
    if (e is TimeoutException) return 'Radio did not answer';
    return e.toString();
  }

  // ------------------------------------------------------------------ stop

  @override
  Future<void> stop() async {
    if (!_running && _current.state != EngineState.error && _current.state != EngineState.starting) {
      if (_current.state != EngineState.idle) _setStatus(EngineState.idle);
      return;
    }
    final wasRunning = _running;
    _stopping = true;
    if (wasRunning) _setStatus(EngineState.stopping, 'Stopping');
    _stopAuto();
    if (_passiveActive) _stopPassive(); // flushes whatever's pending rather than dropping it
    // Let a ping that is already on the air finish its listen window so its data isn't lost.
    final inflight = _inFlight;
    if (inflight != null) {
      await inflight;
    }
    _running = false;
    _stopAuto();
    _closeTail();
    final summary = timing.summary(_mono());
    health.record('timing', summary.toJson());
    await _rxSub?.cancel();
    _rxSub = null;
    await _overhearSub?.cancel();
    _overhearSub = null;
    _collector = null;
    await _clearDriveScope();
    _stopping = false;
    _setStatus(EngineState.idle, 'Stopped');
  }

  /// The region the drive put on the radio stays in its memory until it reboots, for whatever app sends next. Taken off
  /// here; the guard is reset first, so a message queued at the same moment sets its own region again.
  Future<void> _clearDriveScope() async {
    final lk = link;
    if (floodScope == null || lk is! MeshCoreCompanionLink || !lk.isConnected || !lk.scopeGuard.supported) return;
    lk.scopeGuard.reset();
    try {
      await lk.sendToolCommand(encodeSetFloodScope(FloodScope.radioDefault));
    } catch (_) {
      // the link dropped: the first send of the next one clears it
    }
  }
}
