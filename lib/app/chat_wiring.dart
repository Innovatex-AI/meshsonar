// Chat wiring: the one place that connects the chat layer (lib/chat, lib/app/chat_controller.dart) to AppState and the
// shell. Call [ChatWiring.attach] once at startup (main.dart). Chat uses only the local database and the radio: no key, no
// server.
//
//   * opens the chat store and builds ChatService + ChatController (retention applied at startup);
//   * follows the radio session: on connect it binds the adapter (which also starts the message log's link side), syncs
//     channel slots, drains the radio's queue; on a drop it unbinds and the outbox keeps waiting; a reconnect (a new
//     session object) binds again and resumes;
//   * counts the pings this phone sent on the System (wardrive) channel row;
//   * publishes the controller in [ChatWiring.controller] and, through lib/ui/chat/chat_tab_provider.dart, the Chat tab
//     in [ChatTabHost.provider].
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../chat/tip_store.dart';
import '../ui/design/app_widgets.dart' show appTipStore;
import '../alerts/alerts_runtime.dart';
import '../chat/channel_secret.dart' show hashtagSecret16;
import '../chat/chat_service.dart';
import '../chat/events.dart' show ChatEvent, ChatEventKind;
import '../chat/private_channel_keys.dart';
import '../chat/models.dart' show ChannelKind;
import '../core/model.dart' show PingKind;
import '../ui/chat/chat_tab_provider.dart';
import '../ui/chat/conversation_screen.dart';
import '../ui/shell/chat_tab_host.dart';
import 'app_state.dart';
import 'chat_controller.dart';
import 'nicknames.dart';
import 'people_radio.dart';
import 'room_sessions.dart';
import '../radio/tools/advert_tool.dart' show AdvertSendStatus;
import '../ui/msradio/ms_radio_host.dart' show MsRadioHost;
import '../ui/tools/tools_host.dart' show AppStateToolsHost;
import '../radio/session.dart' show RadioSession;
import '../ui/radios/rooms/room_bar.dart' show reloginRooms;

class ChatWiring {
  ChatWiring._();

  /// The live controller; null until the store is open (or when the build has no chat store, as in tests).
  static final ValueNotifier<ChatController?> controller = ValueNotifier<ChatController?>(null);

  static StreamSubscription<dynamic>? _sessions;
  static StreamSubscription<ChatEvent>? _channelEvents;
  static PrivateChannelKeys? _privateKeys;
  static AppState? _app;
  static ChatTabProviderImpl? _provider;

  /// Opens chat for [app]. Safe to call once; returns the controller (null when this build has no chat store).
  static Future<ChatController?> attach(AppState app) async {
    final open = app.services.openChatStore;
    if (open == null) return null;
    if (controller.value != null) return controller.value;
    final store = await open();
    final sink = SwitchableSink();
    // Nullable, not late: the service asks for the name while the controller is still being built (its first unread
    // count), and there is no name before a radio connects anyway.
    ChatController? built;
    final service = ChatService(
      store: store,
      sink: sink,
      selfName: () => built?.selfName,
      nowMs: () => app.services.clock().millisecondsSinceEpoch,
      // A full contact download holds the radio's command queue for its whole length: not while pings are going out.
      deferContactSync: () => app.driving,
    );
    final ctl = ChatController(
      store: store,
      service: service,
      sink: sink,
      wardriveChannelName: () => app.settings.channel,
      now: app.services.clock,
    );
    built = ctl;
    appTipStore = ChatDbTipStore(store); // one-time tips are remembered across launches
    service.start();
    service.applyRetention();
    _app = app;
    // Telemetry may share a group packet's header only for a channel anyone can read: Public (AppState knows it) and the #
    // channels on this radio, whose keys come from their names. Private channels are never offered here.
    app.hashtagChannelKeys = () {
      final id = ctl.radioId;
      if (id == null) return const [];
      return [for (final c in store.channels.list(id)) if (c.kind == ChannelKind.hashtag) hashtagSecret16(c.name)];
    };
    // The same # channels by name: a packet proven under one may carry its raw bytes (telemetry v2 `channel`).
    app.hashtagChannelNames = () {
      final id = ctl.radioId;
      if (id == null) return const [];
      return [for (final c in store.channels.list(id)) if (c.kind == ChannelKind.hashtag) c.name];
    };
    // The private channel keys (MeshTrack groups and every other private channel), for the observer's third gate: a group
    // packet proven under one never reaches an MQTT feed or the upload. Never part of the shareable set above.
    final privateKeys = PrivateChannelKeys(
      channels: () {
        final id = ctl.radioId;
        return id == null ? const [] : store.channels.list(id);
      },
      secretOf: store.channels.secretOf,
    );
    _privateKeys = privateKeys;
    app.privateChannelKeys = privateKeys.keysFor;
    _channelEvents = service.events.listen((e) {
      if (e.kind == ChatEventKind.channelsChanged) unawaited(privateKeys.refresh());
    });
    unawaited(privateKeys.refresh());

    app.onTxPing = (ping) {
      if (ping.kind != PingKind.tx) return;
      final id = ctl.radioId;
      if (id == null) return;
      for (final c in store.channels.systemChannels(id)) {
        if (c.slot != null) {
          service.recordOwnPing(id, c.slot!);
          break;
        }
      }
    };

    // A drive's own channel: its messages get their row the moment it is on the radio, and the row lets go of the slot when
    // it comes off. A person who joins the same channel keeps it.
    app.onDriveChannelAdded = ctl.admin.wardriveAdded;
    app.onDriveChannelRemoved = ctl.admin.syncFromRadio;
    app.onContactRulesChanged = service.contacts.loadPolicy;
    ctl.admin.onJoined = app.leftovers.keepChannel;

    // Rooms logged in on a radio are logged in again when the link to it returns (messaging plan r2, 4.7 rule 3).
    RoomSessions.instance.relogin = (session, keys) async {
      if (session is RadioSession) await reloginRooms(RoomSessions.instance, session, keys);
    };
    Future<void> session(RadioSession? s) async {
      await ctl.onSession(s, arbiter: app.radioSessions.arbiter);
      if (s != null && identical(s, app.radioSession)) await _bindPeople(app, service);
    }

    _sessions = app.radioSessions.sessions.listen((s) => unawaited(session(s)));
    if (app.radioSession != null) unawaited(session(app.radioSession));
    // Somebody just added can read a first message only once their radio has our key: our advert goes ahead of it. One sent
    // a moment ago (the radio tools allow one in five minutes) did that already.
    service.sendOwnAdvert = () async {
      final tools = AppStateToolsHost.of(app).tools;
      if (tools == null) return false;
      final r = await tools.adverts.send(flood: true);
      return r.status == AdvertSendStatus.sent || r.status == AdvertSendStatus.cooldown;
    };

    // Alerts (M3): notifications and banners come from this service's events; a tap opens the conversation.
    final alerts = AlertsHost.runtime.value;
    if (alerts != null) {
      alerts.bindChat(service);
      ctl.onActiveConversationChanged = alerts.coordinator.setVisibleConversation;
    }
    ChatTabHost.openConversation = (context, convKey) => ConversationScreen.open(context,
        controller: ctl, convKey: convKey, title: service.conversation(convKey)?.title);

    service.knownRepeater = (prefix) => app.knownRepeaters.any((r) => r.key.startsWith(prefix));
    shownPersonName = service.shownSender;
    knownOwnName = (key) {
      final id = ctl.radioId;
      return id == null ? null : store.contacts.get(id, key)?.name;
    };
    void names() => setNicknames(service.people.nicknames());
    ctl.addListener(names);
    names();
    controller.value = ctl;
    _provider = ChatTabProviderImpl(ctl);
    ChatTabHost.provider.value = _provider;
    return ctl;
  }

  /// Nicknames, notes and blocks of the connected radio: from the radio itself when it has MeshSonar Firmware, else on the
  /// phone. Then what it heard while the phone was away.
  static Future<void> _bindPeople(AppState app, ChatService service) async {
    final link = app.radioSessions.link;
    final id = service.contacts.radioId;
    if (link == null || id == null) return;
    try {
      await service.contacts.people.attach(id, MsPeopleRadio.of(link, wifi: () => MsRadioHost.instance.wifiApiOf(link)));
      await service.contacts.refreshHeard();
    } catch (_) {
      // The radio did not answer: the phone's copy stands, and the next connect asks again.
    }
  }

  /// Tears the wiring down (tests, or a wipe of chat data).
  static Future<void> detach() async {
    await _sessions?.cancel();
    _sessions = null;
    await _channelEvents?.cancel();
    _channelEvents = null;
    _privateKeys?.clear();
    _privateKeys = null;
    _app?.privateChannelKeys = null;
    _app
      ?..onTxPing = null
      ..onContactRulesChanged = null
      ..onDriveChannelAdded = null
      ..onDriveChannelRemoved = null;
    _app = null;
    shownPersonName = (name) => name;
    knownOwnName = (key) => null;
    setNicknames(const {});
    ChatTabHost.provider.value = null;
    ChatTabHost.openConversation = null;
    _provider?.dispose();
    _provider = null;
    final c = controller.value;
    controller.value = null;
    c?.dispose();
  }
}
