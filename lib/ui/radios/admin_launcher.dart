// Opens the repeater admin or room screens for a key, from Chat > Radio, the node actions (ui/nodes/node_actions.dart:
// "Administer" on every repeater and room surface) or a contact profile. Builds the session
// over the connected radio, the contact lookups, and the password vault. Says plainly why it cannot when there is no radio.
import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../../chat/secret_store.dart' show SecretStore;
import '../../platform/secure_storage.dart' show KeychainSecretStore;
import '../../radio/admin_password_vault.dart';
import '../../radio/inbound.dart';
import '../../radio/protocol.dart' show AdvType;
import '../../radio/radio_session_impl.dart';
import '../../radio/repeater_admin.dart';
import '../../app/chat_wiring.dart' show ChatWiring;
import '../../platform/biometric_gate.dart';
import '../app.dart';
import '../chat/conversation_screen.dart' show ConversationScreen;
import '../../chat/models.dart' show ConvKey;
import '../design/app_surfaces.dart';
import 'repeater_admin/admin_controller.dart';
import 'repeater_admin/repeater_dashboard_screen.dart';
import 'rooms/room_bar.dart' show radioIdOf;
import '../chat/hop_names.dart';
import '../contacts/path_manager_screen.dart';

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

class _Lookup {
  final List<RadioContact> contacts;
  const _Lookup(this.contacts);

  String? name(String prefixHex) {
    final p = prefixHex.toLowerCase();
    final hits = [for (final c in contacts) if (c.publicKeyHex.startsWith(p)) c];
    return hits.length == 1 ? hits.single.name : null;
  }

  String? fullKey(String prefixHex) {
    final p = prefixHex.toLowerCase();
    final hits = [for (final c in contacts) if (c.publicKeyHex.startsWith(p)) c];
    return hits.length == 1 ? hits.single.publicKeyHex : null;
  }
}

Future<_Lookup> _contacts(LinkRadioSession s) async {
  try {
    final l = await s.getContacts();
    return _Lookup(l.contacts);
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
  final session = app.radioSession!;
  final lookup = await _contacts(session);
  final contact = [for (final c in lookup.contacts) if (c.publicKeyHex == keyHex.toLowerCase()) c].firstOrNull;
  if (!context.mounted) return;
  final hops = appHopResolver(context);
  String nameOf(String hash) => lookup.name(hash) ?? hops.resolve(hash).label;
  final controller = RepeaterAdminController(
    // The radio's one shared remote-request queue (the firmware has a single pending slot for these requests, so the Tools'
    // telemetry and this page must take turns), and one retry on silence instead of two: a lost read costs one more wait, not
    // two, and the person's Refresh is the next try, as in the official MeshCore app.
    session: RepeaterAdminSession(
        radio: session,
        keyHex: keyHex,
        nodeType: isRoom ? AdvType.room : AdvType.repeater,
        contactName: name,
        queue: session.remoteQueue,
        readRetries: 1),
    title: name,
    isRoom: isRoom,
    regionPreset: app.viewingPreset,
    nameForPrefix: (p) => lookup.name(p) ?? hops.resolve(p).name,
    fullKeyForPrefix: lookup.fullKey,
    lastAdvertEpoch: contact?.lastAdvert,
    vault: adminVault()..radioId = radioIdOf(session.selfPublicKey),
    historyRepo: ChatWiring.controller.value?.store.statsHistory,
    readings: app.repeaterReadings,
    gateByFirmware: true,
  );
  final key = keyHex.toLowerCase();
  final chat = ChatWiring.controller.value;
  // The route is read from the radio's own contact (a local read over the link, no airtime), on open and after a login or reset.
  Future<String?> readRoute() async {
    final l = await _contacts(session);
    final c = [for (final c in l.contacts) if (c.publicKeyHex == key) c].firstOrNull;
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
              await session.resetContactPath(key);
            },
            openRoute: contact == null || chat == null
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
