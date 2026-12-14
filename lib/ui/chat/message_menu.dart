// The per-bubble menu (chat plan 4.2). Long-press opens the iOS context menu with the bubble itself as the preview (spike
// S6); where that is not available (non-Apple platforms, or [MessageMenu.useContextMenu] off) the same entries open as an
// action sheet. Replaces the old message_sheets.dart. Also: the failed-bubble action sheet and the small shared helpers
// (copy, delete confirmation).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chat/chat_service.dart' show ChatService;
import '../../chat/models.dart' show ChatMessage, ConvKind, MessageState;
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../../core/private_photo.dart' show parsePrivatePhotoLink;
import 'message_format.dart';

enum MessageMenuId { react, reply, copy, openLink, viewPhoto, savePhoto, sharePhoto, reportPhoto, deletePhoto, pathMap, details, retry, resend, cancel, select, delete }

class MessageMenuEntry {
  final MessageMenuId id;
  final String label;
  final AppSymbol symbol;
  final bool destructive;

  /// The link for [MessageMenuId.openLink] and the photo link of the photo entries.
  final String? link;

  /// 0 = actions, 1 = destructive group (the menu draws a divider between groups).
  final int group;
  const MessageMenuEntry(this.id, this.label, this.symbol, {this.destructive = false, this.link, this.group = 0});
}

abstract final class MessageMenu {
  /// Test/escape-hatch seam: false = long-press opens the action-sheet fallback (spike S6).
  static bool useContextMenu = true;

  static bool apple(BuildContext context) {
    final p = Theme.of(context).platform;
    return p == TargetPlatform.iOS || p == TargetPlatform.macOS;
  }

  /// The links the menu offers to open. With [photos] on, photo links are left out (they get the photo entries instead).
  static List<String> linksOf(ChatMessage m, {bool photos = false}) => [
    for (final p in splitMessage(m.text))
      if (p.kind == PartKind.url || p.kind == PartKind.meshLink || (!photos && isPhotoKind(p.kind))) p.text,
  ];

  /// Copy, Open link(s), Route on map (when a hop of its path has a known position, [hasMap]), Full details, Try Again
  /// (failed), Cancel sending (pending), Select (several messages at once), Delete (last, destructive; on every message,
  /// a message still being tried included: like the official app v1.44 it stops trying, then goes). The info card above the menu (CR4) is
  /// the summary; Full details is the whole story.
  /// With [photos] on, each photo link adds View photo, Save to Photos, Share photo, Report photo and, for an own upload
  /// ([isOwnPhoto]), Delete photo (destructive group).
  static List<MessageMenuEntry> entries(
    ChatMessage m, {
    bool hasMap = false,
    bool canResend = false,
    bool? canCancel,
    bool photos = false,
    bool Function(String url)? isOwnPhoto,
  }) {
    // A message still being tried can be stopped: waiting to go, or (build 77) a direct message that was sent and is
    // waiting for its confirmation with tries left ([canCancel] from the delivery engine).
    final cancel = canCancel ?? m.isPending;
    final shots = photos ? photoLinksOf(m.text) : const <String>[];
    final many = shots.length > 1;
    String n(int i) => many ? ' ${i + 1}' : '';
    // React and Reply only on a message that reached the mesh (or came from it): reactions name it by its sender
    // timestamp, which a message still waiting to go may not keep.
    final settled = !m.isOutgoing || m.state == MessageState.sent || m.state == MessageState.acked;
    return [
      if (settled && m.text.isNotEmpty) const MessageMenuEntry(MessageMenuId.react, 'React', AppSymbols.faceSmiling),
      if (settled && !m.isOutgoing && m.convKind != ConvKind.dm && (m.senderName ?? '').isNotEmpty)
        const MessageMenuEntry(MessageMenuId.reply, 'Reply', AppSymbols.arrowshapeTurnUpLeft),
      const MessageMenuEntry(MessageMenuId.copy, 'Copy', AppSymbols.docOnDoc),
      for (var i = 0; i < shots.length; i++) ...[
        MessageMenuEntry(MessageMenuId.viewPhoto, 'View photo${n(i)}', AppSymbols.photo, link: shots[i]),
        MessageMenuEntry(MessageMenuId.savePhoto, 'Save to Photos${n(i)}', AppSymbols.squareAndArrowDown, link: shots[i]),
        MessageMenuEntry(MessageMenuId.sharePhoto, parsePrivatePhotoLink(shots[i]) != null ? 'Share private link${n(i)}' : 'Share photo${n(i)}', AppSymbols.squareAndArrowUp, link: shots[i]),
        MessageMenuEntry(MessageMenuId.reportPhoto, 'Report photo${n(i)}', AppSymbols.flag, link: shots[i]),
      ],
      for (final l in linksOf(m, photos: photos))
        MessageMenuEntry(MessageMenuId.openLink, l.length > 36 ? 'Open ${l.substring(0, 33)}…' : 'Open $l', AppSymbols.globe, link: l),
      if (hasMap) const MessageMenuEntry(MessageMenuId.pathMap, 'Route on map', AppSymbols.map),
      const MessageMenuEntry(MessageMenuId.details, 'Full details', AppSymbols.infoCircle),
      if (m.state == MessageState.failed) const MessageMenuEntry(MessageMenuId.retry, 'Send again', AppSymbols.arrowUpCircleFill),
      if (canResend) const MessageMenuEntry(MessageMenuId.resend, 'Send again', AppSymbols.arrowUpCircleFill),
      if (cancel) const MessageMenuEntry(MessageMenuId.cancel, 'Cancel sending', AppSymbols.xmarkCircleFill),
      for (var i = 0; i < shots.length; i++)
        if (isOwnPhoto?.call(shots[i]) ?? false)
          MessageMenuEntry(MessageMenuId.deletePhoto, 'Delete photo${n(i)}', AppSymbols.trash, destructive: true, link: shots[i], group: 1),
      const MessageMenuEntry(MessageMenuId.select, 'Select', AppSymbols.checkmarkCircleFill),
      const MessageMenuEntry(MessageMenuId.delete, 'Delete', AppSymbols.trash, destructive: true, group: 1),
    ];
  }

  static String keyName(MessageMenuId id) => id.name;

  /// The action-sheet form of the menu; returns the chosen entry.
  static Future<MessageMenuEntry?> showSheet(
    BuildContext context,
    ChatMessage m, {
    bool hasMap = false,
    bool canResend = false,
    bool? canCancel,
    bool photos = false,
    bool Function(String url)? isOwnPhoto,
  }) {
    return showAppActionSheet<MessageMenuEntry>(
      context,
      actions: [
        for (final e in entries(m, hasMap: hasMap, canResend: canResend, canCancel: canCancel, photos: photos, isOwnPhoto: isOwnPhoto))
          AppAction<MessageMenuEntry>(e.label, e, destructive: e.destructive, symbol: e.symbol, key: Key('act-${keyName(e.id)}')),
      ],
    );
  }
}

enum FailedChoice { retry, details, delete }

/// Tap on a failed bubble or its red glyph: Try Again, Details, Delete, Cancel (iMessage pattern).
Future<FailedChoice?> showFailedSheet(BuildContext context) {
  return showAppActionSheet<FailedChoice>(
    context,
    sheetKey: const Key('failed-sheet'),
    title: 'Not delivered',
    actions: const [
      AppAction('Send again', FailedChoice.retry, isDefault: true, symbol: AppSymbols.arrowUpCircleFill, key: Key('failed-retry')),
      AppAction('Details', FailedChoice.details, symbol: AppSymbols.infoCircle, key: Key('failed-details')),
      AppAction('Delete', FailedChoice.delete, destructive: true, symbol: AppSymbols.trash, key: Key('failed-delete')),
    ],
  );
}

Future<void> copyText(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) {
    showAppToast(context, 'Copied', kind: AppToastKind.success);
  }
}

/// Deletes the message from this phone now and offers Undo (people it was sent to keep their copy either way).
void deleteMessageWithUndo(BuildContext context, ChatService service, String messageId) => deleteMessagesWithUndo(context, service, [messageId]);

/// What the toast says after deleting [n] messages from this phone.
String deletedToast(int n) => n == 1 ? 'Message deleted from this phone.' : '$n messages deleted from this phone.';

/// Deletes [ids] from this phone now and offers Undo. Returns how many were deleted.
int deleteMessagesWithUndo(BuildContext context, ChatService service, Iterable<String> ids) {
  final kept = [for (final id in ids) ?service.store.messages.get(id)];
  if (kept.isEmpty) return 0;
  final n = service.deleteMessages(kept.map((m) => m.id));
  if (n > 0) showAppToast(context, deletedToast(n), actionLabel: 'Undo', onAction: () => service.restoreMessages(kept));
  return n;
}

/// Asks before deleting several messages (one goes at once, with Undo). True = delete.
Future<bool> confirmDeleteMessages(BuildContext context, int n) async {
  if (n <= 1) return true;
  final ok = await showAppActionSheet<bool>(
    context,
    sheetKey: const Key('delete-selected-sheet'),
    title: 'Delete $n messages?',
    message: 'They are removed from this phone. People who got them keep their copy.',
    actions: [AppAction('Delete $n messages', true, destructive: true, symbol: AppSymbols.trash, key: const Key('delete-selected-confirm'))],
  );
  return ok == true;
}
