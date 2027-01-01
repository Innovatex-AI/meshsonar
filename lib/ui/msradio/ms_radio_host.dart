// Build 78 (builder A): who owns the MeshSonar radio controller (lib/core/msradio/ms_controller.dart).
//
// One controller per connected radio key, made the first time More > Radio is shown with a MeshSonar radio connected, and
// kept while that radio is away (a drop, a restart), so an open page works again once it is back; disposed when another radio
// connects. With a stock MeshCore radio nothing is made: the caps
// gate (RadioCaps.isMeshSonar) runs before any of lib/core/msradio is constructed, so no request goes to any local address.
//
// The app's Simulator (lib/app/build_flags.dart simulatorAvailable, RadioKind.simulator): the simulated MeshSonar radio's
// Wi-Fi side is a FakeMsRadio inside the app (no sockets), signing over the simulated Bluetooth link with the same key.
import 'dart:async';

import 'package:flutter/foundation.dart' show TargetPlatform, Uint8List, defaultTargetPlatform;
import 'package:flutter/widgets.dart';

import '../../app/app_state.dart' show AppState, RadioKind;
import '../../app/build_flags.dart' show simulatorAvailable;
import '../../core/msradio/msradio.dart';
import '../../platform/ms_service_browser.dart' show BonsoirMsServiceBrowser;
import '../../platform/secure_storage.dart' show KeychainMsSecretKv;
import '../../radio/caps.dart';
import '../../radio/companion_link.dart' show MeshCoreCompanionLink;
import '../../radio/radio_bt_api.dart' show RadioBtApi;
import '../app.dart' show AppScope;

/// What the host needs to know about the connected radio.
class MsRadioLink {
  final RadioCaps caps;

  /// The radio's public key (lower-case 64 hex) from SELF_INFO; null before it is known.
  final String? key;

  /// CMD_SIGN_* over Bluetooth.
  final MsSigner? sign;

  /// The radio's own settings over Bluetooth (MsBtClient); null = over Wi-Fi only.
  final RadioBtApi? bluetooth;

  /// The app's Simulator radio.
  final bool simulator;

  /// The Bluetooth link itself: another one after every reconnect.
  final Object? session;
  const MsRadioLink({required this.caps, this.key, this.sign, this.bluetooth, this.simulator = false, this.session});

  /// The connected radio, or null when none is connected (or the link is not a MeshCore companion link).
  static MsRadioLink? of(AppState s) {
    final link = s.radioSessions.link;
    if (link is! MeshCoreCompanionLink || !link.isConnected) return null;
    return MsRadioLink(
      caps: link.radioCaps,
      key: link.selfPublicKey,
      sign: link.sign,
      bluetooth: link.settingsApi,
      simulator: simulatorAvailable && s.radioKind == RadioKind.simulator,
      session: link,
    );
  }
}

class MsRadioHost {
  MsRadioHost._();
  static final MsRadioHost instance = MsRadioHost._();

  /// Tests: the connected radio instead of the app state's link.
  static MsRadioLink? Function(BuildContext context)? debugLink;

  /// Tests: builds the controller (only ever called for a MeshSonar radio with a key).
  static MsRadioController? Function(MsRadioLink link)? debugMake;

  /// How many controllers were made (tests: none for a stock radio).
  int made = 0;

  MsRadioController? _c;
  String? _key;

  /// The connected radio's link now; null while it is away.
  MsRadioLink? _live;
  AppState? _watched;

  /// The controller of the connected MeshSonar radio, or null (stock radio, no radio, no key yet).
  MsRadioController? of(BuildContext context) {
    final test = debugLink;
    final AppState? s = test == null ? AppScope.maybeOf(context) : null;
    final link = test != null ? test(context) : (s == null ? null : MsRadioLink.of(s));
    final key = link?.key?.toLowerCase();
    if (test == null) linkChanged(link);
    if (link == null || !link.caps.isMeshSonar || key == null) return null;
    if (_c != null && _key == key) return _c;
    _drop();
    _live = link;
    final c = (debugMake ?? _make)(link);
    if (c == null) return null;
    made++;
    _c = c;
    _key = key;
    if (s != null) {
      _watched = s;
      s.addListener(_check);
    }
    return c;
  }

  static MsRadioController? _make(MsRadioLink link) {
    if (link.simulator) {
      final radio = FakeMsRadio(name: 'MeshSonar Sim')..latency = const Duration(milliseconds: 250);
      return MsRadioController.forCaps(link.caps,
          radioKey: link.key, sign: link.sign, client: radio.client, bluetooth: radio.bluetoothClient(), browser: radio.browser, secrets: InMemoryMsSecretKv());
    }
    return MsRadioController.forCaps(link.caps,
        radioKey: link.key, sign: link.sign == null ? null : _sign, bluetooth: link.bluetooth == null ? null : MsBtClient(liveBluetooth), secrets: KeychainMsSecretKv(), browser: const BonsoirMsServiceBrowser(),
        // The name the radio shows when it asks to allow this app, and in its paired-apps list.
        appName: defaultTargetPlatform == TargetPlatform.android ? 'MeshSonar Android' : 'MeshSonar iOS');
  }

  /// The Bluetooth link of the radio as it is now (MsBtClient).
  static RadioBtApi? liveBluetooth() => instance._live?.bluetooth;

  static Future<Uint8List> _sign(Uint8List data) {
    final sign = instance._live?.sign;
    if (sign == null) throw StateError('radio disconnected');
    return sign(data);
  }

  /// The radio [link] over Wi-Fi, when this app found it there and is paired with it; null otherwise.
  MsRadioApi? wifiApiOf(Object link) {
    final c = _c;
    if (c == null || !identical(_live?.session, link) || !c.state.paired || c.state.overBluetooth) return null;
    return c.api;
  }

  void _check() {
    final s = _watched;
    if (s != null) linkChanged(MsRadioLink.of(s));
  }

  /// The radio went away, came back or another one connected. A radio that is back is asked again over its new link, so the
  /// open pages carry on.
  void linkChanged(MsRadioLink? link) {
    final c = _c;
    if (c == null) return;
    if (link == null) {
      if (_live != null) c.linkGone();
      _live = null;
      return;
    }
    final key = link.key?.toLowerCase();
    if (key == null) return; // the connect is still under way
    if (key != _key) return _drop();
    if (!link.caps.isMeshSonar || identical(_live?.session, link.session) && _live != null) return;
    _live = link;
    if (link.caps.meshSonar?.msVersion != c.fw.msVersion) {
      // Updated: the next page gets a controller with the new version; an open page keeps this one.
      _c = null;
      _key = null;
      return;
    }
    if (c.state.overBluetooth) unawaited(c.connect());
  }

  void _drop() {
    _watched?.removeListener(_check);
    _watched = null;
    _c?.dispose();
    _c = null;
    _key = null;
    _live = null;
  }

  /// Tests.
  void debugReset() {
    _drop();
    made = 0;
    debugLink = null;
    debugMake = null;
  }
}
