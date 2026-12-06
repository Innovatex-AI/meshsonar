// The room join bar (chat plan 4.2 / 4.9; replaced the old RoomJoinHeader). One thin bar above a room's conversation:
//   not joined -> [Log in to post]  opens the login sheet (the same sheet as a repeater's)
//   joined     -> "Joined" / "Joined as admin" / "Joined, read only" and, for an admin, [Manage]
// A room only pushes its posts to radios that logged in, so the bar says so in one line. Joining is the room login (the room then
// pushes the last unseen posts); the password goes to the radio only, and is never logged.
// Build 90: opening a room you logged in to before logs in again by itself with the saved password (as a standard MeshCore
// companion does), so its posts come in without a tap. Only when the password can be read without a Face ID prompt;
// otherwise, or when it fails, the bar offers [Log in to post] as before.
import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator, CupertinoButton;
import 'package:flutter/material.dart';

import '../../../radio/claim_radio.dart';
import '../../../radio/login_outcome.dart';
import '../../../radio/protocol.dart' show AdvType;
import '../../app.dart';
import '../../design/app_symbols.dart';
import '../../design/tokens.dart';
import '../admin_launcher.dart';
import '../repeater_admin/login_sheet.dart';
import 'room_joins.dart';

class RoomJoinBar extends StatefulWidget {
  final String keyHex;
  final String name;

  /// Test seam: builds the model instead of using the connected radio.
  final LoginSheetModel Function(BuildContext context)? modelBuilder;

  /// Test seam: the silent login with a saved password (null result = nothing saved or it failed). Null = the real one
  /// over the connected radio, or none when [modelBuilder] is set.
  final Future<RemoteLogin?> Function()? autoJoin;
  const RoomJoinBar({super.key, required this.keyHex, required this.name, this.modelBuilder, this.autoJoin});

  @override
  State<RoomJoinBar> createState() => _RoomJoinBarState();
}

class _RoomJoinBarState extends State<RoomJoinBar> {
  String get keyHex => widget.keyHex;
  String get name => widget.name;
  bool _autoJoining = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_tryAutoJoin()));
  }

  Future<void> _tryAutoJoin() async {
    if (!mounted || RoomJoins.of(keyHex) != null) return;
    final join = widget.autoJoin ?? (widget.modelBuilder == null ? _savedPasswordJoin(context) : null);
    if (join == null) return;
    setState(() => _autoJoining = true);
    RemoteLogin? r;
    try {
      r = await join();
    } catch (_) {
      r = null;
    }
    if (r != null) RoomJoins.set(keyHex, r);
    if (mounted) setState(() => _autoJoining = false);
  }

  /// Logs in with the password saved for this room on this radio, when one can be read without asking for Face ID.
  Future<RemoteLogin?> Function()? _savedPasswordJoin(BuildContext context) {
    final s = AppScope.of(context).radioSession;
    if (s == null || !s.isConnected) return null;
    return () async {
      final vault = adminVault()..radioId = radioIdOf(s.selfPublicKey);
      if (await vault.faceIdOn()) return null; // never a Face ID prompt the person did not ask for
      final admin = await vault.hasSaved(keyHex) ? await vault.recall(keyHex) : null;
      final password = admin ?? (await vault.hasSaved(keyHex, guest: true) ? await vault.recall(keyHex, guest: true) : null);
      if (password == null || !s.isConnected) return null;
      await s.ensureContact(keyHex, nodeType: AdvType.room, name: name);
      return s.login(keyHex, password);
    };
  }

  LoginSheetModel _model(BuildContext context) {
    final s = AppScope.of(context).radioSession;
    final vault = adminVault()..radioId = radioIdOf(s?.selfPublicKey);
    return LoginSheetModel(
      title: name.isEmpty ? 'Room' : name,
      keyHex: keyHex,
      isRoom: true,
      vault: vault,
      attempt: (pw, {required guest, required route}) async {
        if (s == null || !s.isConnected) return const LoginOutcome(LoginKind.notConnected);
        try {
          final password = guest ? (await vault.recall(keyHex, guest: true) ?? 'hello') : pw;
          await s.ensureContact(keyHex, nodeType: AdvType.room, name: name);
          final RemoteLogin r = await s.login(keyHex, password);
          RoomJoins.set(keyHex, r);
          await vault.keep(keyHex, password, guest: !r.isAdmin);
          return LoginOutcome(r.isAdmin ? LoginKind.admin : LoginKind.guest);
        } catch (e) {
          return classifyLoginError(e);
        }
      },
      resetRoute: s == null ? null : () async => s.resetContactPath(keyHex).then((_) {}),
    );
  }

  Future<void> _login(BuildContext context) async {
    final model = (widget.modelBuilder ?? _model)(context);
    await model.load();
    if (!context.mounted) return;
    await showLoginSheet(context, model: model);
    model.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = AppColors.of(context);
    return ValueListenableBuilder<int>(
      valueListenable: RoomJoins.changes,
      builder: (context, _, _) {
        final joined = RoomJoins.of(keyHex);
        if (joined != null) {
          return Padding(
            key: const Key('room-bar-joined'),
            padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.s, 0),
            child: Row(children: [
              AppSymbolIcon(AppSymbols.checkmarkCircleFill, size: 18, color: c.ok),
              const SizedBox(width: Gap.s),
              Expanded(child: Text(RoomJoins.label(keyHex)!, key: const Key('room-joined'), style: t.textTheme.bodyMedium)),
              if (joined.isAdmin)
                CupertinoButton(
                  key: const Key('room-manage-chat'),
                  minimumSize: const Size(Hit.min, Hit.min),
                  onPressed: () => openRepeaterAdmin(context, keyHex: keyHex, name: name, isRoom: true),
                  child: const Text('Manage'),
                ),
            ]),
          );
        }
        if (_autoJoining) {
          return Padding(
            key: const Key('room-bar-auto'),
            padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.s, Gap.xs),
            child: Row(children: [
              const SizedBox(width: 18, height: 18, child: CupertinoActivityIndicator(radius: 8)),
              const SizedBox(width: Gap.s),
              Expanded(child: Text('Logging in with your saved password…', style: t.textTheme.bodyMedium)),
            ]),
          );
        }
        // Build 76: the whole bar is the button (it was only the words on the right), with a lock so it reads as "locked".
        return Container(
          key: const Key('room-bar-login'),
          margin: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.l, 0),
          decoration: BoxDecoration(color: t.colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(Corners.chip)),
          clipBehavior: Clip.antiAlias,
          child: GestureDetector(
            key: const Key('room-bar-tap'),
            behavior: HitTestBehavior.opaque,
            onTap: () => _login(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.m),
              child: Row(children: [
            ExcludeSemantics(child: AppSymbolIcon(AppSymbols.lock, size: 16, color: t.colorScheme.onSecondaryContainer)),
            const SizedBox(width: Gap.s),
            Expanded(child: Text('Log in to read and post here.', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSecondaryContainer))),
            CupertinoButton(
              key: const Key('room-log-in'),
              minimumSize: const Size(Hit.min, Hit.min),
              padding: const EdgeInsets.symmetric(horizontal: Gap.s),
              onPressed: () => _login(context),
              child: const Text('Log in to post'),
            ),
              ]),
            ),
          ),
        );
      },
    );
  }
}

/// First 12 hex of the phone's own radio key (the vault's per-radio namespace), or 'unknown'.
String radioIdOf(String? selfPublicKey) => selfPublicKey == null || selfPublicKey.length < 12 ? 'unknown' : selfPublicKey.substring(0, 12).toLowerCase();
