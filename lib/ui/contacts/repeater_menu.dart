// The menu at the end of a repeater's row, as in the official MeshCore app: Details, the maps, Share, Set path, Reset path, Ping, Trace path, Favorite,
// Remove contact. A tap on the row itself opens the login.
import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:share_plus/share_plus.dart';

import '../../chat/contact_manager.dart';
import '../../chat/contact_port.dart' show RadioUnavailable;
import '../../chat/models.dart';
import '../design/app_haptics.dart';
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/tokens.dart';
import '../repeaters/network_maps.dart' show RepeaterNetworkMaps;
import '../tools/contact_ref.dart';
import '../tools/ping_result_sheet.dart' show showPingSheet;
import '../tools/trace_screen.dart';
import 'contact_remove.dart';
import 'contacts_controller.dart';
import 'profile_sheets.dart';
import 'route_edit_screen.dart';

typedef ShareText = Future<void> Function(String text, {String? subject});
typedef ShareFile = Future<void> Function(String fileName, String text);

Future<void> shareTextWithSystem(String text, {String? subject}) async {
  await SharePlus.instance.share(ShareParams(text: text, subject: subject));
}

Future<void> shareFileWithSystem(String fileName, String text) async {
  final dir = await Directory.systemTemp.createTemp('meshsonar_contact');
  final f = File('${dir.path}${Platform.pathSeparator}$fileName');
  await f.writeAsString(text);
  await SharePlus.instance.share(ShareParams(files: [XFile(f.path)]));
}

/// The share sheet of a contact: QR, link, key, radios nearby, file.
Future<void> shareContact(BuildContext context, {required ContactManager manager, required Contact contact, ShareText shareText = shareTextWithSystem, ShareFile shareFile = shareFileWithSystem}) {
  final link = manager.linkFor(contact);
  void say(String m) {
    if (context.mounted) showAppToast(context, m);
  }

  Future<void> copy(String text, String done) async {
    AppHaptics.selection();
    await Clipboard.setData(ClipboardData(text: text));
    say(done);
  }

  return showContactShareSheet(
    context,
    contact: contact,
    link: link,
    connected: manager.connected,
    onCopyLink: () => copy(link, 'Link copied'),
    onCopyKey: () => copy(contact.publicKey, 'Key copied'),
    onShare: () => shareText(link, subject: 'MeshCore contact ${contact.displayName}'),
    onNearby: () async {
      try {
        final ok = await manager.shareToNearbyRadios(contact.publicKey);
        say(ok ? 'Sent to radios in direct range.' : 'Your radio cannot send this contact. Share the link or QR code instead.');
      } on RadioUnavailable {
        say('The radio is not connected. Connect it and try again.');
      } catch (_) {
        say('The radio did not answer. Try again in a moment.');
      }
    },
    onExportFile: () => shareFile('${contact.displayName.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}.meshcore.txt', link),
  );
}

class RepeaterMenuButton extends StatelessWidget {
  final Contact contact;
  final ContactsController controller;
  final VoidCallback onDetails;
  const RepeaterMenuButton({super.key, required this.contact, required this.controller, required this.onDetails});

  @override
  Widget build(BuildContext context) {
    final c = contact;
    return AppMenuAnchor<String>(
      actions: [
        const AppAction('Details', 'details', symbol: AppSymbols.infoCircle, key: Key('repeater-details')),
        const AppAction('Neighbors and paths', 'maps', symbol: AppSymbols.map, key: Key('repeater-maps')),
        const AppAction('Share', 'share', symbol: AppSymbols.squareAndArrowUp, key: Key('repeater-share')),
        const AppAction('Set path', 'set', symbol: AppSymbols.route, key: Key('repeater-set-path')),
        const AppAction('Reset path', 'reset', symbol: AppSymbols.xmark, key: Key('repeater-reset-path')),
        const AppAction('Ping', 'ping', symbol: AppSymbols.antenna, key: Key('repeater-ping')),
        const AppAction('Trace path', 'trace', symbol: AppSymbols.waveform, key: Key('repeater-trace')),
        AppAction(c.favourite ? 'Remove from favorites' : 'Favorite', 'favourite', symbol: c.favourite ? AppSymbols.starFill : AppSymbols.star, key: const Key('repeater-favourite')),
        const AppAction('Remove contact', 'remove', symbol: AppSymbols.trash, destructive: true, key: Key('repeater-remove')),
      ],
      onSelected: (v) => unawaited(_do(context, v)),
      builder: (context, open) => Semantics(
        label: 'Options for ${c.displayName}',
        button: true,
        excludeSemantics: true,
        onTap: open,
        child: CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: const Size(Hit.minAndroid, Hit.minAndroid),
          onPressed: open,
          child: AppSymbolIcon(AppSymbols.ellipsis, size: 20, color: AppColors.of(context).textMuted),
        ),
      ),
    );
  }

  Future<void> _do(BuildContext context, String v) async {
    final m = controller.manager, c = contact;
    if (const {'set', 'reset', 'ping', 'trace'}.contains(v) && !m.connected) return showAppToast(context, 'Connect your radio first.', kind: AppToastKind.error);
    switch (v) {
      case 'details':
        onDetails();
      case 'maps':
        await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => Scaffold(
                  appBar: AppBar(title: Text(c.displayName)),
                  body: SafeArea(
                    child: PageColumn(
                      child: SingleChildScrollView(padding: const EdgeInsets.all(Layout.screenMargin), child: RepeaterNetworkMaps(nodeKey: c.publicKey, name: c.displayName, lat: c.lat, lon: c.lon)),
                    ),
                  ),
                )));
      case 'share':
        await shareContact(context, manager: m, contact: c);
      case 'set':
        await RouteEditScreen.open(context, manager: m, contact: c);
      case 'reset':
        try {
          await m.resetPath(c.publicKey);
          if (context.mounted) showAppToast(context, 'Path reset. The next request floods.', kind: AppToastKind.success);
        } catch (_) {
          if (context.mounted) showAppToast(context, 'Your radio did not reset the path. Try again.', kind: AppToastKind.error);
        }
      case 'ping':
        await showPingSheet(context, contact: c, manager: m);
      case 'trace':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TraceScreen(contact: ContactRef.of(c))));
      case 'favourite':
        AppHaptics.selection();
        m.setFavourite(c.publicKey, !c.favourite);
      case 'remove':
        await removeContactFlow(context, controller, c);
    }
  }
}
