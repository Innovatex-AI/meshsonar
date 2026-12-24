// Repeater health while driving (wardriving plan v2 section 6, Stage 5): MeshCore's two anonymous requests, zero hop, no login.
//   "regions": which region scopes the repeater carries ([clock u32]["*,cmh"]).
//   "basic":   its clock, and whether repeat is off (features bit 0x80).
// Only to a repeater that just answered a zero-hop discovery (it is in direct range), only when the server says nobody asked
// it in the last 3 days (lib/core/wardrive_api.dart checksDue), and always zero hop: a repeater the radio already knows with a
// multi-hop or unknown route is skipped (an unknown route would make the radio flood the request). Firmware ver 13 and up asks a
// node that is not a contact by itself, zero hop, so nothing is added. Older firmware needs a contact, which is removed again;
// when that radio drops its oldest contact to make room, nothing is asked: the driver's contact list is left as it was. Repeaters answer 4 of these per 3 minutes to
// everybody together; the server's 3-day claim keeps MeshSonar far below that.
import 'dart:typed_data';

import 'companion_link.dart';
import 'crypto.dart' show fromHex;
import 'protocol.dart';
import 'repeater_wire.dart';

class ProbeAnswer {
  final List<String>? regions; // null = not asked or no answer
  final AnonClock? clock;
  final bool regionsAsked, basicAsked;
  const ProbeAnswer({this.regions, this.clock, this.regionsAsked = false, this.basicAsked = false});
}

class RepeaterProbe {
  final MeshCoreCompanionLink link;
  final Duration timeout;
  RepeaterProbe(this.link, {this.timeout = const Duration(seconds: 6)});

  /// Asks [keyHex] (64 hex) the requested questions. Returns null when the repeater cannot be reached zero hop from here
  /// (known to the radio with another route), so nothing was sent.
  Future<ProbeAnswer?> ask(String keyHex, {bool regions = true, bool basic = true}) async {
    if (!regions && !basic) return const ProbeAnswer();
    final key = fromHex(keyHex);
    final have = await link.sendToolCommand(encodeGetContactByKey(key));
    var added = false;
    if (have is ContactFrame && have.type != 0) {
      if (have.outPathLen != 0) return null; // a multi-hop or unknown route: not zero hop
    } else if (have is ContactFrame || (have is ErrFrame && have.code == ErrCode.notFound && (link.firmwareVerCode ?? 0) >= 13)) {
      // Not a saved contact (type 0 is the radio's own temporary entry from an earlier request): ask it directly.
    } else if (have is ErrFrame && have.code == ErrCode.notFound) {
      final cfg = await link.sendToolCommand(encodeGetAutoAddConfig());
      if (cfg is AutoAddConfigFrame && cfg.config & 1 != 0) return null;
      final add = await link.sendToolCommand(encodeAddUpdateContact(key, type: 2 /* repeater */, name: '', outPathLen: 0));
      if (add is! OkFrame) return null;
      added = true;
    } else {
      return null;
    }
    List<String>? regs;
    AnonClock? clk;
    try {
      if (regions) {
        try {
          regs = parseAnonRegions(await link.anonRequest(keyHex, anonRegionsRequest, timeout: timeout));
        } catch (_) {}
      }
      if (basic) {
        try {
          clk = AnonClock.parse(Uint8List.fromList(await link.anonRequest(keyHex, anonBasicRequest, timeout: timeout)));
        } catch (_) {}
      }
    } finally {
      if (added) {
        try {
          await link.removeContact(keyHex);
        } catch (_) {}
      }
    }
    return ProbeAnswer(regions: regs, clock: clk, regionsAsked: regions, basicAsked: basic);
  }
}
