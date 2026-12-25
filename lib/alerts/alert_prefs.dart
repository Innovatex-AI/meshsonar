// The person's notification choices, and how the app brings the radio link back (auto-connect, the iOS wake keeper
// experiment), kept in one small JSON file (never in the chat database: a backup/restore of chat
// must not change how this phone alerts). Per-conversation modes live on the conversation (ChatService.setNotifyMode),
// not here.
//
// Defaults, with the reason:
//  * enabled = true: the intent. The OS permission is a separate thing and is only asked at a moment the person chooses.
//  * sound = true, vibrate = true (Android only; iOS haptics follow the system).
//  * showText = false: a lock screen is a public place. A notification then reads "Alex: New message" (who and where
//    help triage; the words stay private). Turn it on to see the text. We choose the safe side and say so in Settings.
//  * quiet hours off. When on, alerts still arrive and count, silently.
//  * Per type, as the official MeshCore app's notification settings (overhaul, build 117): contact, channel and room
//    messages on; "Radio disconnected" on (only while the app is in the background: on screen the app already says so);
//    "Contact list full" on; "New node nearby" off (a busy mesh would buzz all day).
//  * autoConnect = on (always): the behaviour before the setting existed (reconnect at launch and on coming back to the
//    front). Mid-drive reconnect is not governed by it and always runs. Build 77 (redesign round 5, decision 5): one
//    on/off switch; a file saved with the old "At launch only" reads as On.
//  * Build 77 (round 5, decision 6): on iPhone the alert sound and quiet hours belong to the phone (Settings >
//    Notifications > MeshSonar > Sounds, and Focus), so [systemSoundAndQuiet] is true there: [sound] reads true and
//    [quiet] reads off, whatever an older build saved. The saved values are kept, so Android keeps its own switches.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

class QuietHours {
  final bool enabled;

  /// Minutes after local midnight. The window may cross midnight (22:00 to 07:00).
  final int startMinute;
  final int endMinute;
  const QuietHours({this.enabled = false, this.startMinute = 22 * 60, this.endMinute = 7 * 60});

  bool contains(DateTime t) {
    if (!enabled || startMinute == endMinute) return false;
    final m = t.hour * 60 + t.minute;
    return startMinute < endMinute ? (m >= startMinute && m < endMinute) : (m >= startMinute || m < endMinute);
  }

  QuietHours copyWith({bool? enabled, int? startMinute, int? endMinute}) =>
      QuietHours(enabled: enabled ?? this.enabled, startMinute: startMinute ?? this.startMinute, endMinute: endMinute ?? this.endMinute);

  Map<String, Object?> toJson() => {'enabled': enabled, 'start': startMinute, 'end': endMinute};
  static QuietHours fromJson(Object? j) {
    if (j is! Map) return const QuietHours();
    int clampMin(Object? v, int d) => v is int && v >= 0 && v < 1440 ? v : d;
    return QuietHours(enabled: j['enabled'] == true, startMinute: clampMin(j['start'], 22 * 60), endMinute: clampMin(j['end'], 7 * 60));
  }
}

/// Settings > Radio > Auto-connect: whether the app connects to the starred saved radio by itself. One switch (build 77);
/// the "At launch only" choice of build 76 reads as [always].
enum AutoConnectMode {
  /// At launch and every time the app comes back to the front with the link gone (default).
  always('always', 'On', 'When the app opens, when you come back to it, and when the link drops.'),

  /// Never by itself: tap a radio to connect.
  off('off', 'Off', 'Never by itself. Tap a radio to connect.');

  final String id;
  final String label;
  final String summary;
  const AutoConnectMode(this.id, this.label, this.summary);

  bool get atLaunch => this != off;
  bool get onForeground => this == always;

  /// Anything but 'off' is On: 'always', build 76's 'launch', a missing or damaged value.
  static AutoConnectMode fromId(Object? id) => id == off.id ? off : always;
}

class AlertPrefs extends ChangeNotifier {
  final File? _file;
  bool _enabled = true;
  bool _sound = true;
  bool _vibrate = true;
  bool _showText = false;
  bool _asked = false;
  bool _prePromptSeen = false;
  bool _keepAliveIos = false;
  AutoConnectMode _autoConnect = AutoConnectMode.always;
  QuietHours _quiet = const QuietHours();
  bool _contactMsgs = true;
  bool _channelMsgs = true;
  bool _roomMsgs = true;
  bool _newNodes = false;
  bool _disconnected = true;
  bool _contactsFull = true;
  bool _radioBattery = true;
  List<String> _lowBatteryRadios = const [];
  bool _limitNoticeClosed = false;

  /// True where the phone itself decides the alert sound and quiet hours (iPhone: per-app Sounds and Focus). Then Settings
  /// shows no Sound or Quiet hours rows, [sound] is true and [quiet] is off. Tests pass it; the app passes
  /// `defaultTargetPlatform == TargetPlatform.iOS`.
  final bool systemSoundAndQuiet;

  AlertPrefs([this._file, bool? systemSoundAndQuiet])
      : systemSoundAndQuiet = systemSoundAndQuiet ?? (defaultTargetPlatform == TargetPlatform.iOS);

  /// Global switch. Off = nothing is shown, in the app or outside. Messages are still stored and counted.
  bool get enabled => _enabled;
  bool get sound => systemSoundAndQuiet || _sound;
  bool get vibrate => _vibrate;

  /// Message text in notifications. Default false (see the file header).
  bool get showText => _showText;
  QuietHours get quiet => systemSoundAndQuiet ? const QuietHours() : _quiet;

  /// Messages from a contact (direct messages).
  bool get contactMessages => _contactMsgs;

  /// Messages on a channel.
  bool get channelMessages => _channelMsgs;

  /// Messages in a room server.
  bool get roomMessages => _roomMsgs;

  /// A node the phone has never heard before announced itself.
  bool get newNodes => _newNodes;

  /// The radio link dropped while the app was in the background.
  bool get disconnected => _disconnected;

  /// The radio refused a new contact because its contact list is full.
  bool get contactsFull => _contactsFull;

  /// The connected radio's own battery is low (lib/alerts/radio_battery_watch.dart).
  bool get radioBattery => _radioBattery;

  /// Radios already announced as low in this discharge (public keys). Not a choice: kept so a restart does not repeat it.
  List<String> get lowBatteryRadios => _lowBatteryRadios;

  /// Android: the person closed the "Keep your radio connected" notice.
  bool get limitNoticeClosed => _limitNoticeClosed;

  /// We showed the system prompt once. On iOS this is the only way to tell "denied" from "never asked".
  bool get asked => _asked;

  /// The person saw our explanation (pre-prompt) once and chose not now / later; do not nag on every send.
  bool get prePromptSeen => _prePromptSeen;

  /// EXPERIMENT (iOS, off by default): hold a second Bluetooth link so iOS can wake the app again after it closed it.
  /// Not proven to work; see docs/BACKGROUND_BLE_SPIKE.md. Surfaced only in Diagnostics.
  bool get iosWakeKeeper => _keepAliveIos;

  /// Settings > Radio > Auto-connect. Default [AutoConnectMode.always].
  AutoConnectMode get autoConnect => _autoConnect;

  Future<void> load() async {
    final f = _file;
    if (f == null) return;
    try {
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return;
      _enabled = j['enabled'] != false;
      _sound = j['sound'] != false;
      _vibrate = j['vibrate'] != false;
      _showText = j['showText'] == true;
      _asked = j['asked'] == true;
      _prePromptSeen = j['prePromptSeen'] == true;
      _keepAliveIos = j['iosWakeKeeper'] == true;
      _autoConnect = AutoConnectMode.fromId(j['autoConnect']);
      _quiet = QuietHours.fromJson(j['quiet']);
      _contactMsgs = j['contactMessages'] != false;
      _channelMsgs = j['channelMessages'] != false;
      _roomMsgs = j['roomMessages'] != false;
      _newNodes = j['newNodes'] == true;
      _disconnected = j['disconnected'] != false;
      _contactsFull = j['contactsFull'] != false;
      _radioBattery = j['radioBattery'] != false;
      final low = j['lowBatteryRadios'];
      _lowBatteryRadios = low is List ? [for (final k in low) if (k is String) k] : const [];
      _limitNoticeClosed = j['limitNoticeClosed'] == true;
      notifyListeners();
    } catch (_) {
      // a damaged file costs the choices, never the app: defaults apply
    }
  }

  Future<void> _save() async {
    notifyListeners();
    final f = _file;
    if (f == null) return;
    try {
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(
          jsonEncode({
            'enabled': _enabled,
            'sound': _sound,
            'vibrate': _vibrate,
            'showText': _showText,
            'asked': _asked,
            'prePromptSeen': _prePromptSeen,
            'iosWakeKeeper': _keepAliveIos,
            'autoConnect': _autoConnect.id,
            'quiet': _quiet.toJson(),
            'contactMessages': _contactMsgs,
            'channelMessages': _channelMsgs,
            'roomMessages': _roomMsgs,
            'newNodes': _newNodes,
            'disconnected': _disconnected,
            'contactsFull': _contactsFull,
            'radioBattery': _radioBattery,
            if (_lowBatteryRadios.isNotEmpty) 'lowBatteryRadios': _lowBatteryRadios,
            if (_limitNoticeClosed) 'limitNoticeClosed': true,
          }),
          flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }

  Future<void> setEnabled(bool v) async {
    _enabled = v;
    await _save();
  }

  Future<void> setSound(bool v) async {
    _sound = v;
    await _save();
  }

  Future<void> setVibrate(bool v) async {
    _vibrate = v;
    await _save();
  }

  Future<void> setShowText(bool v) async {
    _showText = v;
    await _save();
  }

  Future<void> setQuiet(QuietHours q) async {
    _quiet = q;
    await _save();
  }

  Future<void> markAsked() async {
    _asked = true;
    await _save();
  }

  Future<void> markPrePromptSeen() async {
    _prePromptSeen = true;
    await _save();
  }

  Future<void> setIosWakeKeeper(bool v) async {
    _keepAliveIos = v;
    await _save();
  }

  Future<void> setAutoConnect(AutoConnectMode m) async {
    _autoConnect = m;
    await _save();
  }

  Future<void> setContactMessages(bool v) async {
    _contactMsgs = v;
    await _save();
  }

  Future<void> setChannelMessages(bool v) async {
    _channelMsgs = v;
    await _save();
  }

  Future<void> setRoomMessages(bool v) async {
    _roomMsgs = v;
    await _save();
  }

  Future<void> setNewNodes(bool v) async {
    _newNodes = v;
    await _save();
  }

  Future<void> setDisconnected(bool v) async {
    _disconnected = v;
    await _save();
  }

  Future<void> setContactsFull(bool v) async {
    _contactsFull = v;
    await _save();
  }

  Future<void> setRadioBattery(bool v) async {
    _radioBattery = v;
    await _save();
  }

  Future<void> setLowBatteryRadios(List<String> keys) async {
    _lowBatteryRadios = List.unmodifiable(keys);
    await _save();
  }

  Future<void> closeLimitNotice() async {
    _limitNoticeClosed = true;
    await _save();
  }

  /// Whether messages of [kind] alert at all (the per-conversation mode still applies on top).
  bool messagesOf(MessageAlertKind kind) => switch (kind) {
        MessageAlertKind.contact => _contactMsgs,
        MessageAlertKind.channel => _channelMsgs,
        MessageAlertKind.room => _roomMsgs,
      };
}

enum MessageAlertKind { contact, channel, room }
