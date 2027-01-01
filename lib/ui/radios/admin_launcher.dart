// Opens the repeater admin or room screens for a key, from Chat > Radio, the node actions (ui/nodes/node_actions.dart:
// "Administer" on every repeater and room surface) or a contact profile. Builds the session
// over the connected radio, the contact lookups, and the password vault. Says plainly why it cannot when there is no radio.
import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../../app/nicknames.dart';
import '../../chat/secret_store.dart' show SecretStore;
import '../../platform/secure_storage.dart' show KeychainSecretStore;
import '../../radio/admin_password_vault.dart';
import '../../radio/inbound.dart';
import '../../radio/protocol.dart' show AdvType;
import '../../radio/radio_session_impl.dart';
import '../../radio/repeater_admin.dart';
import '../../radio/repeater_cli.dart' show redactCommand;
import '../../app/chat_wiring.dart' show ChatWiring;
import '../../platform/biometric_gate.dart';
import '../app.dart';
import '../chat/conversation_screen.dart' show ConversationScreen;
import '../../chat/models.dart' show Contact, ContactType, ConvKey;
import '../design/app_surfaces.dart';
import 'repeater_admin/admin_controller.dart';
import 'repeater_admin/repeater_dashboard_screen.dart';
import 'rooms/room_bar.dart' show radioIdOf;
import '../../radio/path_tools.dart' show PathRoute;
import '../chat/chat_navigation.dart' show ChatNavigator;
import '../chat/hop_names.dart';
import '../contacts/path_manager_screen.dart';
import '../saved_radios_screen.dart' show openSavedRadios;

/// The one vault of the app run: passwords in memory, and in the Keychain only if the person opts in.
AdminPasswordVault? _vault;
AdminPasswordVault adminVault() {
  if (_vault != null) return _vault!;
  SecretStore? store;
  try {
    if (Platform.isIOS || Platform.isAndroid || Platform.isMacOS) store = KeychainSecretStore();
  } catch (_) {
    store = null;
  }
  return _vault = AdminPasswordVault(store: store, authenticate: authenticateWithDevice);
}

/// For tests: replace the vault.
void setAdminVaultForTest(AdminPasswordVault? v) => _vault = v;

/// Names and full keys of the contacts, by the first bytes of a key.
class _Lookup {
  final List<({String key, String name, bool person})> contacts;
  const _Lookup(this.contacts);

  ({String key, String name, bool person})? _only(String prefixHex) {
    final p = prefixHex.toLowerCase();
    final hits = [for (final c in contacts) if (c.key.startsWith(p)) c];
    return hits.length == 1 ? hits.single : null;
  }

  String? name(String prefixHex) => _only(prefixHex)?.name;
  String? fullKey(String prefixHex) => _only(prefixHex)?.key;
}

/// The contacts this phone keeps of the radio. The radio is asked for its whole list only when there are none yet: over Bluetooth that
/// takes seconds, and the page used to stay shut for as long.
Future<_Lookup> _contacts(LinkRadioSession s) async {
  final chat = ChatWiring.controller.value, id = chat?.radioId;
  final kept = chat == null || id == null ? const <Contact>[] : chat.store.contacts.list(id);
  if (kept.isNotEmpty) return _Lookup([for (final c in kept) (key: c.publicKey, name: c.displayName, person: c.type == ContactType.companion)]);
  try {
    final l = await s.getContacts();
    return _Lookup([for (final c in l.contacts) (key: c.publicKeyHex, name: c.name, person: c.type == AdvType.chat)]);
  } catch (_) {
    return const _Lookup([]);
  }
}

/// Why admin cannot start, or null when it can.
String? adminUnavailableReason(BuildContext context) {
  final s = AppScope.maybeOf(context)?.radioSession;
  if (s == null || !s.isConnected) return 'Connect your radio first. Repeaters are administered through it.';
  if (!s.supportsRepeaterAdmin) return 'This radio connection cannot administer repeaters (the built-in Simulator has no repeaters).';
  return null;
}

Future<void> openRepeaterAdmin(BuildContext context, {required String keyHex, required String name, bool isRoom = false}) async {
  final app = AppScope.of(context);
  final why = adminUnavailableReason(context);
  if (why != null) {
    showAppToast(context, why, kind: AppToastKind.error);
    return;
  }
  final session = app.radioSession!, self = session.selfPublicKey;
  // The same radio after a drop has a new session: the open page goes on with that one.
  LinkRadioSession live() {
    final now = app.radioSession;
    return now != null && now.isConnected && now.selfPublicKey == self ? now : session;
  }

  final lookup = await _contacts(session);
  final key = keyHex.toLowerCase();
  // The radio's own copy of this one contact: its route, and whether the radio has it at all.
  Future<RadioContact?> own() => live().getContact(key).timeout(const Duration(seconds: 3)).then<RadioContact?>((c) => c, onError: (_) => null);
  final contact = await own();
  if (!context.mounted) return;
  final hops = appHopResolver(context);
  String nameOf(String hash) => lookup.name(hash) ?? hops.resolve(hash).label;
  final roster = rosterOf(context);
  KnownPlace placeOf(String p) {
    final at = hops.resolve(p), hits = [for (final r in roster) if (r.key.toLowerCase().startsWith(p.toLowerCase())) r];
    return (key: lookup.fullKey(p) ?? (hits.length == 1 ? hits.single.key.toLowerCase() : null), lat: at.lat, lon: at.lon);
  }

  final book = ChatWiring.controller.value;
  final controller = RepeaterAdminController(
    // The radio's one shared remote-request queue (the firmware has a single pending slot for these requests, so the Tools'
    // telemetry and this page must take turns). A read has three tries: along the saved path, along a path found again, by flood.
    session: RepeaterAdminSession(
        radio: session,
        liveRadio: live,
        keyHex: keyHex,
        nodeType: isRoom ? AdvType.room : AdvType.repeater,
        contactName: nameForRadio(keyHex, name),
        queue: session.remoteQueue,
        readRetries: 2,
        forgetRoute: () => live().resetContactPath(key)),
    title: name,
    isRoom: isRoom,
    regionPreset: app.viewingPreset,
    nameForPrefix: (p) => lookup.name(p) ?? hops.resolve(p).name,
    fullKeyForPrefix: lookup.fullKey,
    placeForPrefix: placeOf,
    people: [for (final c in lookup.contacts) if (c.person) (key: c.key, name: c.name)]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
    addContact: book == null ? null : (k, n) => book.service.contacts.addByKey(k, name: n, type: isRoom ? ContactType.room : ContactType.repeater).then((_) {}),
    earlier: book == null || isRoom ? const [] : [
      for (final m in book.store.messages.page(ConvKey.dm(key.substring(0, 12))).messages.reversed)
        CommandLine(redactCommand(m.text.startsWith('> ') ? m.text.substring(2) : m.text), m.isOutgoing ? CommandLineKind.sent : CommandLineKind.reply, DateTime.fromMillisecondsSinceEpoch(m.tsLocalMs)),
    ],
    lastAdvertEpoch: contact?.lastAdvert,
    vault: adminVault()..radioId = radioIdOf(session.selfPublicKey),
    historyRepo: ChatWiring.controller.value?.store.statsHistory,
    readings: app.repeaterReadings,
    gateByFirmware: true,
    radioChanges: app,
    connectRadio: openSavedRadios,
  );
  final chat = ChatWiring.controller.value;
  final inBook = chat?.radioId != null && chat!.store.contacts.get(chat.radioId!, key) != null;
  // The route is read again after a login or a reset (a local read over the link, no airtime).
  Future<String?> readRoute() async {
    final c = await own();
    return c == null ? null : routeLineOf(c.outPathLen, c.outPath, nameOf: nameOf);
  }

  await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => RepeaterDashboardScreen(
            controller: controller,
            keyHex: key,
            routeLine: contact == null ? null : routeLineOf(contact.outPathLen, contact.outPath, nameOf: nameOf),
            readRoute: readRoute,
            // CMD_RESET_PATH: the next request floods and the radio learns a new route from the answer (official app "Reset path").
            resetRoute: () async {
              await live().resetContactPath(key);
            },
            goDirect: chat == null || !inBook ? null : () => chat.service.contacts.setRoute(key, PathRoute(1, const [])),
            openDetails: chat == null || !inBook
                ? null
                : (context) async {
                    final nav = ChatNavigator(chat);
                    await nav.openProfile(context, chat.store.contacts.get(chat.radioId!, key)!);
                    nav.dispose();
                  },
            openRoute: chat == null || contact == null && !inBook
                ? null
                : (context) async {
                    await chat.service.contacts.refreshOne(key);
                    if (context.mounted) await PathManagerScreen.open(context, manager: chat.service.contacts, publicKey: key, changes: chat);
                  },
          )));
}

/// The radio's saved route as MeshCore apps show it: "Direct", or its repeaters by name ("2 hops · Scooter › Ridge"). Null when the radio has no route (requests flood). [outPathLen] packs the hop count in its low 6 bits and
/// the hash size minus one in the top 2 (MeshCore 1.14+); 0xFF or negative = no route.
String? routeLineOf(int? outPathLen, List<int>? outPath, {required String Function(String hash) nameOf}) {
  final len = outPathLen;
  if (len == null || len < 0 || len == 0xFF) return null;
  final hops = len & 63;
  if (hops == 0) return 'Direct';
  final size = ((len >> 6) & 3) + 1;
  final bytes = outPath ?? const <int>[];
  final names = <String>[
    for (var i = 0; i < hops && (i + 1) * size <= bytes.length; i++)
      [for (var j = 0; j < size; j++) bytes[i * size + j].toRadixString(16).padLeft(2, '0')].join(),
  ];
  final word = '$hops ${hops == 1 ? 'hop' : 'hops'}';
  return names.length == hops ? '$word · ${names.map(nameOf).join(' › ')}' : word;
}

/// A room is a conversation: its thread carries the login bar (messaging plan r2, 4.7). The old stand-alone room screen is gone.
Future<void> openRoom(BuildContext context, {required String keyHex, required String name}) async {
  final chat = ChatWiring.controller.value;
  if (chat == null) {
    showAppToast(context, 'Chat is not ready yet. Try again in a moment.', kind: AppToastKind.error);
    return;
  }
  await ConversationScreen.open(
    context,
    controller: chat,
    convKey: ConvKey.room(keyHex.toLowerCase().substring(0, 12)),
    title: name,
  );
}
