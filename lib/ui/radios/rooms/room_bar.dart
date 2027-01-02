// The bottom of a room thread (messaging plan r2, 4.7; MeshCore One RoomConversationView). It is exactly one of:
//
//   not logged in            a bar "Not logged in. Tap to log in." that opens the login sheet
//   logged in, can post      the composer
//   logged in, read only     a bar "View only. Log in as a member to post." that opens the login sheet
//
// It is part of the thread, so it is there however the room was opened (list, notification, banner, search, a link).
// Login state belongs to one radio and one link (lib/app/room_sessions.dart). Opening a room logs in by itself with the
// password saved for it, when that needs no Face ID prompt (MeshSonar keeps this; MeshCore One asks for a tap). While the
// room is on screen and logged in, a keep-alive goes every 90 seconds asking for posts newer than the newest one held;
// two misses in a row mark it logged out (MeshCore One RemoteNodeService+RoomKeepAlive, KeepAliveRetryPolicy).
import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';

import '../../../app/nicknames.dart';
import '../../../app/room_sessions.dart';
import '../../../radio/claim_radio.dart';
import '../../../radio/login_outcome.dart';
import '../../../radio/protocol.dart' show AdvType;
import '../../../radio/repeater_radio.dart';
import '../../../radio/session.dart';
import '../../app.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import '../admin_launcher.dart';
import '../repeater_admin/login_sheet.dart';

/// How often the keep-alive goes while a room is on screen.
const Duration roomKeepAliveEvery = Duration(seconds: 90);

/// Misses in a row that mark a room logged out.
const int roomKeepAliveMisses = 2;

/// The three bottoms of a room thread.
enum RoomBottomState { notLoggedIn, canPost, viewOnly }

RoomBottomState roomBottomState(RoomSessions rooms, String keyHex) {
  if (!rooms.isLoggedIn(keyHex)) return RoomBottomState.notLoggedIn;
  return rooms.canPost(keyHex) ? RoomBottomState.canPost : RoomBottomState.viewOnly;
}

class RoomBottom extends StatefulWidget {
  final String keyHex;
  final String name;
  final RoomSessions rooms;

  /// The composer, shown only when posting is allowed.
  final Widget Function(BuildContext context) composer;

  /// The newest post time held (unix seconds), for the keep-alive.
  final int Function() newestPostSecs;

  /// The radio holds a direct route to the room (a keep-alive is skipped while it only reaches it by flood).
  final bool Function() routeKnown;

  /// Test seam: builds the login sheet model instead of using the connected radio.
  final LoginSheetModel Function(BuildContext context)? modelBuilder;

  /// Test seam: the silent login with a saved password (null result = nothing saved or it failed). Null = the real one
  /// over the connected radio, or none when [modelBuilder] is set.
  final Future<RemoteLogin?> Function()? autoJoin;

  /// Test seam: the keep-alive (throws on a miss). Null = the connected radio's.
  final Future<void> Function(int syncSince)? keepAlive;

  const RoomBottom({
    super.key,
    required this.keyHex,
    required this.name,
    required this.rooms,
    required this.composer,
    required this.newestPostSecs,
    required this.routeKnown,
    this.modelBuilder,
    this.autoJoin,
    this.keepAlive,
  });

  @override
  State<RoomBottom> createState() => _RoomBottomState();
}

class _RoomBottomState extends State<RoomBottom> {
  String get keyHex => widget.keyHex;
  bool _autoJoining = false;
  Timer? _keepAlive;
  int _misses = 0;

  @override
  void initState() {
    super.initState();
    widget.rooms.addListener(_onRooms);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_tryAutoJoin()));
    _armKeepAlive();
  }

  @override
  void dispose() {
    widget.rooms.removeListener(_onRooms);
    _keepAlive?.cancel();
    super.dispose();
  }

  void _onRooms() {
    if (!mounted) return;
    _armKeepAlive();
    setState(() {});
  }

  void _armKeepAlive() {
    if (!widget.rooms.isLoggedIn(keyHex)) {
      _keepAlive?.cancel();
      _keepAlive = null;
      _misses = 0;
      return;
    }
    _keepAlive ??= Timer.periodic(roomKeepAliveEvery, (_) => unawaited(_sendKeepAlive()));
  }

  RadioSession? get _session => AppScope.maybeOf(context)?.radioSession;

  Future<void> _sendKeepAlive() async {
    if (!mounted || !widget.rooms.isLoggedIn(keyHex)) return;
    final send = widget.keepAlive ?? _radioKeepAlive();
    if (send == null) return;
    if (!widget.routeKnown()) return; // MeshCore One skips a flood-routed room: it answers keep-alives only along a direct path
    try {
      await send(widget.newestPostSecs());
      _misses = 0;
    } catch (_) {
      if (++_misses >= roomKeepAliveMisses) {
        _misses = 0;
        widget.rooms.loggedOut(keyHex);
      }
    }
  }

  Future<void> Function(int)? _radioKeepAlive() {
    final s = _session;
    if (s == null || s is! RepeaterAdminRadio) return null;
    final radio = s as RepeaterAdminRadio;
    return (since) async {
      if (!s.isConnected) throw const ClaimRadioException(ClaimRadioError.notConnected, 'radio not connected');
      await radio.roomKeepAlive(keyHex, since);
    };
  }

  Future<void> _tryAutoJoin() async {
    if (!mounted || widget.rooms.isLoggedIn(keyHex)) return;
    final join = widget.autoJoin ?? (widget.modelBuilder == null ? _savedPasswordJoin() : null);
    if (join == null) return;
    setState(() => _autoJoining = true);
    RemoteLogin? r;
    try {
      r = await join();
    } catch (_) {
      r = null;
    }
    if (r != null) widget.rooms.set(keyHex, r);
    if (mounted) setState(() => _autoJoining = false);
  }

  /// Logs in with the password saved for this room on this radio, when one can be read without asking for Face ID.
  Future<RemoteLogin?> Function()? _savedPasswordJoin() {
    final s = _session;
    if (s == null || !s.isConnected) return null;
    return () => savedPasswordRoomLogin(s, keyHex, name: widget.name);
  }

  LoginSheetModel _model(BuildContext context) {
    final s = _session;
    final vault = adminVault()..radioId = radioIdOf(s?.selfPublicKey);
    return LoginSheetModel(
      title: widget.name.isEmpty ? 'Room' : widget.name,
      keyHex: keyHex,
      isRoom: true,
      vault: vault,
      attempt: (pw, {required guest, required route}) async {
        if (s == null || !s.isConnected) return const LoginOutcome(LoginKind.notConnected);
        try {
          final password = guest ? (await vault.recall(keyHex, guest: true) ?? 'hello') : pw;
          await s.ensureContact(keyHex, nodeType: AdvType.room, name: nameForRadio(keyHex, widget.name));
          final RemoteLogin r = await s.login(keyHex, password);
          widget.rooms.set(keyHex, r);
          await vault.keep(keyHex, password, guest: !r.isAdmin);
          return LoginOutcome(r.isAdmin ? LoginKind.admin : LoginKind.guest);
        } catch (e) {
          return classifyLoginError(e);
        }
      },
      resetRoute: s == null ? null : () async => s.resetContactPath(keyHex).then((_) {}),
    );
  }

  Future<void> _login() async {
    final model = (widget.modelBuilder ?? _model)(context);
    await model.load();
    if (!mounted) return;
    await showLoginSheet(context, model: model);
    model.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = roomBottomState(widget.rooms, keyHex);
    switch (state) {
      case RoomBottomState.canPost:
        return KeyedSubtree(key: const Key('room-bottom-composer'), child: widget.composer(context));
      case RoomBottomState.notLoggedIn:
        if (_autoJoining) {
          return _Bar(key: const Key('room-bottom-auto'), busy: true, text: 'Logging in with your saved password…', onTap: null);
        }
        return _Bar(key: const Key('room-bottom-login'), text: 'Not logged in. Tap to log in.', onTap: _login);
      case RoomBottomState.viewOnly:
        return _Bar(key: const Key('room-bottom-viewonly'), text: 'View only. Log in as a member to post.', onTap: _login);
    }
  }
}

/// The bar that takes the composer's place.
class _Bar extends StatelessWidget {
  final String text;
  final VoidCallback? onTap;
  final bool busy;
  const _Bar({super.key, required this.text, required this.onTap, this.busy = false});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      decoration: BoxDecoration(color: c.surface, border: Border(top: BorderSide(color: c.outline.withValues(alpha: 0.35), width: 0.5))),
      child: SafeArea(
        top: false,
        child: Semantics(
          button: onTap != null,
          label: text,
          excludeSemantics: true,
          onTap: onTap,
          child: GestureDetector(
            key: const Key('room-bottom-tap'),
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              constraints: BoxConstraints(minHeight: Hit.of(context) + Gap.s),
              padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.s),
              child: Row(children: [
                if (busy)
                  const SizedBox(width: 18, height: 18, child: CupertinoActivityIndicator(radius: 8))
                else
                  AppSymbolIcon(AppSymbols.lock, size: 18, color: c.accent),
                const SizedBox(width: Gap.s),
                Expanded(child: Text(text, style: AppType.subhead.copyWith(color: c.textPrimary))),
                if (onTap != null) AppSymbolIcon(AppSymbols.chevronRight, size: 14, color: c.textMuted),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Logs in to room [keyHex] on [s] with the password saved for it, when it can be read without a Face ID prompt. Null when
/// nothing is saved or the radio is gone; throws when the login failed.
Future<RemoteLogin?> savedPasswordRoomLogin(RadioSession s, String keyHex, {String name = ''}) async {
  final vault = adminVault()..radioId = radioIdOf(s.selfPublicKey);
  if (await vault.faceIdOn()) return null; // never a Face ID prompt the person did not ask for
  final admin = await vault.hasSaved(keyHex) ? await vault.recall(keyHex) : null;
  final password = admin ?? (await vault.hasSaved(keyHex, guest: true) ? await vault.recall(keyHex, guest: true) : null);
  if (password == null || !s.isConnected) return null;
  await s.ensureContact(keyHex, nodeType: AdvType.room, name: nameForRadio(keyHex, name));
  return s.login(keyHex, password);
}

/// The app wiring's [RoomSessions.relogin]: after the link to a radio returns, every room logged in on it before is logged
/// in again with its saved password (MeshCore One RemoteNodeService+Reconnection). A room whose login fails stays logged
/// out; its thread offers the login bar.
Future<void> reloginRooms(RoomSessions rooms, RadioSession s, List<String> keys) async {
  for (final k in keys) {
    if (!s.isConnected) return;
    try {
      final r = await savedPasswordRoomLogin(s, k);
      if (r != null) rooms.set(k, r);
    } catch (_) {}
  }
}

/// First 12 hex of the phone's own radio key (the vault's per-radio namespace), or 'unknown'.
String radioIdOf(String? selfPublicKey) => selfPublicKey == null || selfPublicKey.length < 12 ? 'unknown' : selfPublicKey.substring(0, 12).toLowerCase();
