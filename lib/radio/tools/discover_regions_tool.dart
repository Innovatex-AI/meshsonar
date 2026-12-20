// Discover regions (the official app's tool): asks the repeaters your radio hears directly which regions they serve,
// with MeshCore's anonymous regions request (no login; repeater_wire.dart anonRegionsRequest, MyMesh.cpp REQ_TYPE
// regions). Each repeater answers "[clock u32]*,cmh,cmh-north": the regions it does not deny. One repeater at a time,
// at most [maxAsked], so the airtime stays small; a repeater allows 4 anonymous requests per 3 minutes.
import 'dart:async';
import 'dart:typed_data';

import '../command_queue.dart';
import '../inbound.dart';
import '../protocol.dart';
import '../repeater_wire.dart' show anonRegionsRequest, encodeSendAnonReq, parseAnonRegions;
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

enum RegionsState { idle, asking, done }

class DiscoverRegionsTool {
  static const int maxAsked = 8;
  static const Duration minWait = Duration(seconds: 6);

  final ToolsRadio radio;

  /// Called with each answer as it comes (also a clear "no answer"), e.g. to send it to the server. It must not block:
  /// the tool does not wait for it, and an error in it is ignored.
  final void Function(RegionAnswer answer)? onAnswer;
  DiscoverRegionsTool(this.radio, {this.onAnswer});

  final _changed = StreamController<void>.broadcast();
  Stream<void> get changed => _changed.stream;

  RegionsState state = RegionsState.idle;
  final List<RegionAnswer> answers = [];
  int asking = 0, total = 0;

  /// Repeaters heard directly (a zero-hop path), most recently heard first.
  static List<RadioContact> candidates(List<RadioContact> contacts) {
    final l = [for (final c in contacts) if (c.type == AdvType.repeater && c.outPathLen == 0) c];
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

  Future<void> run() async {
    if (state == RegionsState.asking) return;
    answers.clear();
    state = RegionsState.asking;
    _changed.add(null);
    final List<RadioContact> list;
    try {
      list = candidates(await radio.contacts());
    } catch (_) {
      state = RegionsState.done;
      _changed.add(null);
      return;
    }
    total = list.length;
    for (var i = 0; i < list.length; i++) {
      asking = i + 1;
      _changed.add(null);
      final c = list[i];
      final (:sent, :regions) = await _ask(c.publicKeyHex);
      final answer = RegionAnswer(c.publicKeyHex, c.name.isEmpty ? c.publicKeyHex.substring(0, 8) : c.name, regions, sent: sent);
      answers.add(answer);
      _changed.add(null);
      // Only an answer, or silence after the question really went out (and the radio stayed connected), says anything.
      if (sent && (regions != null || radio.isConnected)) {
        try {
          onAnswer?.call(answer);
        } catch (_) {}
      }
      if (!radio.isConnected) break;
    }
    state = RegionsState.done;
    _changed.add(null);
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
      final key = Uint8List.fromList([for (var i = 0; i < 64; i += 2) int.parse(keyHex.substring(i, i + 2), radix: 16)]);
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

  void dispose() => _changed.close();
}
