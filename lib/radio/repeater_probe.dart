// Repeater health while driving (wardriving plan v2 section 6, Stage 5): MeshCore's two anonymous requests, zero hop, no login.
//   "regions": which region scopes the repeater carries ([clock u32]["*,cmh"]).
//   "basic":   its clock, and whether repeat is off (features bit 0x80).
// Only to a repeater that just answered a zero-hop discovery (it is in direct range), only when the server says nobody asked
// it in the last 3 days (lib/core/wardrive_api.dart checksDue), and always zero hop: a repeater the radio already knows with a
// multi-hop or unknown route is skipped (an unknown route would make the radio flood the request). Firmware code 13 and later
// asks a repeater that is no contact by itself; older firmware needs a contact, which is added just for the request and removed
// again (written down first, radio_leftovers.dart, so a crash cannot leave it), and never on a full list, where the radio
// could drop somebody else for it. Repeaters answer 4 of these per 3 minutes to
// everybody together; the server's 3-day claim keeps MeshSonar far below that.
import 'dart:typed_data';

import 'companion_link.dart';
import 'crypto.dart' show fromHex;
import 'protocol.dart';
import 'radio_leftovers.dart';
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

  /// Where a temporary contact is written down, and the radio (its public key) it is on.
  final RadioLeftovers leftovers;
  final String radio;
  RepeaterProbe(this.link, {required this.leftovers, required this.radio, this.timeout = const Duration(seconds: 6)});

  /// CMD_SEND_ANON_REQ to a key that is no contact works from this firmware code on (MyMesh.cpp, a transient slot).
  static const int noContactNeeded = 13;

  Future<bool> _room() async {
    final max = link.deviceInfo?.maxContacts;
    if (max == null) return false;
    try {
      // A `since` in the far future: the radio answers with its total and no contacts.
      return (await link.getContacts(since: 0xFFFFFFFF)).totalOnRadio < max;
    } catch (_) {
      return false;
    }
  }

  /// Asks [keyHex] (64 hex) the requested questions. Returns null when the repeater cannot be reached zero hop from here
  /// (known to the radio with another route), so nothing was sent.
  Future<ProbeAnswer?> ask(String keyHex, {bool regions = true, bool basic = true}) async {
    if (!regions && !basic) return const ProbeAnswer();
    final key = fromHex(keyHex);
    final have = await link.sendToolCommand(encodeGetContactByKey(key));
    var added = false;
    if (have is ContactFrame && have.type != 0) {
      if (have.outPathLen != 0) return null; // a multi-hop or unknown route: not zero hop
    } else if (have is ContactFrame || (have is ErrFrame && have.code == ErrCode.notFound && (link.firmwareVerCode ?? 0) >= noContactNeeded)) {
      // Not a saved contact (type 0 is the radio's own temporary entry from an earlier request): ask it directly.
    } else if (have is ErrFrame && have.code == ErrCode.notFound) {
      // Firmware before code 13 needs a contact for this.
      if (!await _room()) return null;
      leftovers.contactAdding(radio, keyHex);
      added = true;
      Frame? add;
      try {
        add = await link.sendToolCommand(encodeAddUpdateContact(key, type: 2 /* repeater */, name: '', outPathLen: 0));
      } catch (_) {} // no answer: it may be there
      if (add is! OkFrame) {
        await _remove(key, keyHex);
        return null;
      }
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
      if (added) await _remove(key, keyHex);
    }
    return ProbeAnswer(regions: regs, clock: clk, regionsAsked: regions, basicAsked: basic);
  }

  /// Without an answer it stays written down and goes at the next connect.
  Future<void> _remove(Uint8List key, String keyHex) async {
    try {
      final r = await link.sendToolCommand(encodeRemoveContact(key));
      if (r is OkFrame || (r is ErrFrame && r.code == ErrCode.notFound)) leftovers.contactGone(radio, keyHex);
    } catch (_) {}
  }
}
