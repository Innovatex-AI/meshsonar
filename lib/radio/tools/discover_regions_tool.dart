// Discover regions (the official app's tool): looks for the repeaters in direct range (one node discovery, discover_tool.dart),
// then asks them which regions they serve with MeshCore's anonymous regions request (no login; repeater_wire.dart anonRegionsRequest, MyMesh.cpp REQ_TYPE
// regions). Each repeater answers "[clock u32]*,cmh,cmh-north": the regions it does not deny. One repeater at a time,
// at most [maxAsked], so the airtime stays small; a repeater allows 4 anonymous requests per 3 minutes.
//
// A repeater answers only a request that came DIRECT (simple_repeater MyMesh.cpp onAnonDataRecv). The radio sends direct when
// it is no contact (zero hops, firmware code 13+) or a contact with a stored path; a contact with no path would flood and get
// no answer, so its path is set to "direct" for the one question and then put back to unknown.
import 'dart:async';
import 'dart:typed_data';

import '../command_queue.dart';
import '../crypto.dart' show fromHex;
import '../inbound.dart';
import '../path_tools.dart' show unnamedLabel;
import '../protocol.dart';
import '../repeater_wire.dart' show anonRegionsRequest, encodeSendAnonReq, parseAnonRegions;
import 'discover_tool.dart';
import 'tools_radio.dart';

class RegionAnswer {
  final String keyHex;
  final String name;

  /// Null = the repeater did not answer.
  final List<String>? regions;

  /// The question went out on air (false: the radio refused it or dropped the link, so a null [regions] says nothing
  /// about the repeater).
  final bool sent;
  const RegionAnswer(this.keyHex, this.name, this.regions, {this.sent = true});
}

enum RegionsState { idle, finding, asking, done }

/// A repeater to ask: its key and name, and the contact when the radio has it.
typedef _Target = ({String keyHex, String name, RadioContact? contact});

class DiscoverRegionsTool {
  static const int maxAsked = 8;
  static const Duration minWait = Duration(seconds: 6);

  /// How long the node discovery listens. Repeaters answer within a few seconds.
  static const Duration findFor = Duration(seconds: 8);

  /// Companion firmware that can ask a node that is not a contact (MyMesh.cpp CMD_SEND_ANON_REQ).
  static const int nonContactVerCode = 13;

  final ToolsRadio radio;

  /// Finds the repeaters in range first. Null: only the contacts with a zero-hop path are asked.
  final DiscoverTool? discover;

  /// Called with each answer as it comes (also a clear "no answer"), e.g. to send it to the server. It must not block:
  /// the tool does not wait for it, and an error in it is ignored.
  final void Function(RegionAnswer answer)? onAnswer;
  DiscoverRegionsTool(this.radio, {this.onAnswer, this.discover});

  final _changed = StreamController<void>.broadcast();
  Stream<void> get changed => _changed.stream;
  bool _closed = false;

  RegionsState state = RegionsState.idle;
  final List<RegionAnswer> answers = [];
  int asking = 0, total = 0;

  /// The radio went away before everyone was asked.
  bool cutShort = false;

  void _notify([RegionsState? s]) {
    if (s != null) state = s;
    if (!_closed) _changed.add(null);
  }

  /// Contacts that are repeaters heard directly (a zero-hop path), most recently heard first.
  static List<RadioContact> candidates(List<RadioContact> contacts) {
    final l = [for (final c in contacts) if (c.type == AdvType.repeater && c.pathKnown && c.outPathLen & 63 == 0) c];
    l.sort((a, b) => b.lastAdvert.compareTo(a.lastAdvert));
    return l.take(maxAsked).toList();
  }

  /// Every region heard, with the repeaters that serve it. The wildcard "*" (every region) is left out.
  Map<String, List<String>> get byRegion {
    final m = <String, List<String>>{};
    for (final a in answers) {
      for (final r in a.regions ?? const <String>[]) {
        if (r == '*') continue;
        (m[r] ??= []).add(a.name);
      }
    }
    return Map.fromEntries(m.entries.toList()..sort((a, b) => b.value.length.compareTo(a.value.length)));
  }

  /// The repeaters that just answered a discovery (strongest first), then the contacts with a zero-hop path.
  Future<List<_Target>> _targets() async {
    final contacts = await radio.contacts();
    final byKey = {for (final c in contacts) c.publicKeyHex.toLowerCase(): c};
    final out = <String, _Target>{};
    final d = discover;
    if (d != null) {
      d.setContacts(contacts);
      _notify(RegionsState.finding);
      // The limit (4 in 2 minutes) is the repeaters' own: over it, the last scan's results do.
      if (d.cooldown() == null) await d.scan(types: const [AdvType.repeater], listen: findFor);
      for (final n in d.results) {
        if (n.nodeType != AdvType.repeater || !n.hasFullKey) continue;
        final key = n.keyHex.toLowerCase();
        final c = byKey[key];
        if (c == null && (radio.firmwareVerCode ?? 0) < nonContactVerCode) continue;
        out[key] = (keyHex: key, name: n.displayName, contact: c);
      }
    }
    for (final c in candidates(contacts)) {
      final key = c.publicKeyHex.toLowerCase();
      out[key] ??= (keyHex: key, name: c.name.isEmpty ? unnamedLabel(key, 'Repeater') : c.name, contact: c);
    }
    return out.values.take(maxAsked).toList();
  }

  Future<void> run() async {
    if (state == RegionsState.finding || state == RegionsState.asking) return;
    answers.clear();
    asking = total = 0;
    cutShort = false;
    _notify(discover == null ? RegionsState.asking : RegionsState.finding);
    final List<_Target> list;
    try {
      list = await _targets();
    } catch (_) {
      cutShort = true;
      _notify(RegionsState.done);
      return;
    }
    total = list.length;
    for (var i = 0; i < list.length && !_closed; i++) {
      asking = i + 1;
      _notify(RegionsState.asking);
      final c = list[i];
      final (:sent, :regions) = await _askDirect(c);
      final answer = RegionAnswer(c.keyHex, c.name, regions, sent: sent);
      answers.add(answer);
      _notify();
      // Only an answer, or silence after the question really went out (and the radio stayed connected), says anything.
      if (sent && (regions != null || radio.isConnected)) {
        try {
          onAnswer?.call(answer);
        } catch (_) {}
      }
      if (!radio.isConnected) {
        cutShort = i < list.length - 1 || regions == null;
        break;
      }
    }
    if (list.isEmpty && !radio.isConnected) cutShort = true;
    _notify(RegionsState.done);
  }

  /// Asks [t] on a direct route, whatever the radio has stored for it, and leaves the stored path as it was.
  Future<({bool sent, List<String>? regions})> _askDirect(_Target t) async {
    final c = t.contact;
    if (c == null || c.pathKnown) return _ask(t.keyHex);
    try {
      await radio.addContact(RadioContact(
          publicKeyHex: c.publicKeyHex,
          type: c.type,
          flags: c.flags,
          outPathLen: 0,
          outPath: Uint8List(0),
          name: c.name,
          lastAdvert: c.lastAdvert,
          lat: c.lat,
          lon: c.lon,
          lastMod: c.lastMod));
    } catch (_) {
      return (sent: false, regions: null);
    }
    try {
      return await _ask(t.keyHex);
    } finally {
      try {
        await radio.send(encodeResetPath(fromHex(c.publicKeyHex)), priority: CommandPriority.user);
      } catch (_) {
        // The link dropped: the radio keeps "direct" for a repeater that just answered directly.
      }
    }
  }

  Future<({bool sent, List<String>? regions})> _ask(String keyHex) async {
    final early = <BinaryResponsePush>[];
    int? tag;
    final done = Completer<Uint8List?>();
    final sub = radio.pushes.listen((raw) {
      Frame f;
      try {
        f = decodeFrame(raw);
      } catch (_) {
        return;
      }
      if (f is! BinaryResponsePush) return;
      if (tag == null) {
        early.add(f);
      } else if (f.tag == tag && !done.isCompleted) {
        done.complete(f.data);
      }
    });
    try {
      final key = fromHex(keyHex);
      final sent = await radio.send(encodeSendAnonReq(key, anonRegionsRequest), priority: CommandPriority.user);
      if (sent is! SentFrame) return (sent: false, regions: null);
      tag = sent.tag;
      for (final a in early) {
        if (a.tag == tag && !done.isCompleted) done.complete(a.data);
      }
      final wait = Duration(milliseconds: sent.estTimeoutMs) * 1.5;
      final data = await done.future.timeout(wait < minWait ? minWait : wait, onTimeout: () => null);
      return (sent: true, regions: data == null ? null : parseAnonRegions(data));
    } on TimeoutException {
      return (sent: tag != null, regions: null);
    } on StateError {
      return (sent: false, regions: null);
    } finally {
      await sub.cancel();
    }
  }

  /// Leaving the screen: the question on air is finished, no further repeater is asked.
  void dispose() {
    _closed = true;
    _changed.close();
  }
}
