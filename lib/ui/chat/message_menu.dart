// The message sheet (messaging plan r2, 4.6): a long-press on a bubble opens a bottom sheet, on iOS and Android, with the
// items of MeshCore One's message actions minus reactions and translate:
//
//   item                                   DM sent   DM received   channel/room sent
//   Reply (inserts @[Name])                 no        yes           no
//   Send again                              yes       no            yes
//   Cancel sending (only while sending)     yes       no            no
//   Copy                                    yes       yes           yes
//   Details                                 yes       yes           yes
//   Delete                                  yes       yes           yes
//
// A message somebody else wrote in a channel or room has its own sheet, about its sender too (sender_sheet.dart).
//
// Also the small shared helpers (copy, delete with Undo). The retry arrow on a failed bubble is not a sheet item.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chat/chat_service.dart' show ChatService;
import '../../chat/delivery_state.dart' show StatusWords;
import '../../chat/models.dart' show ChatMessage, ConvKind, MessageState;
import '../../chat/reactions.dart' show replyPrefix;
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';

enum MessageMenuId { reply, sendAgain, cancel, copy, details, delete }

class MessageMenuEntry {
  final MessageMenuId id;
  final String label;
  final AppSymbol symbol;
  final bool destructive;
  const MessageMenuEntry(this.id, this.label, this.symbol, {this.destructive = false});
}

abstract final class MessageMenu {
  /// The items for [m]. [canCancel]: the delivery engine says it is still being tried (a direct message or room post).
  static List<MessageMenuEntry> entries(ChatMessage m, {bool canCancel = false}) {
    final received = !m.isOutgoing;
    final hasSender = (m.senderName ?? '').trim().isNotEmpty;
    return [
      if (received && hasSender) const MessageMenuEntry(MessageMenuId.reply, 'Reply', AppSymbols.arrowshapeTurnUpLeft),
      if (settledOwn(m) && !canCancel) const MessageMenuEntry(MessageMenuId.sendAgain, StatusWords.sendAgain, AppSymbols.arrowUpCircleFill),
      if (!received && m.convKind != ConvKind.channel && canCancel) const MessageMenuEntry(MessageMenuId.cancel, StatusWords.cancelSending, AppSymbols.xmarkCircleFill),
      if (m.text.isNotEmpty) const MessageMenuEntry(MessageMenuId.copy, 'Copy', AppSymbols.docOnDoc),
      const MessageMenuEntry(MessageMenuId.details, 'Details', AppSymbols.infoCircle),
      const MessageMenuEntry(MessageMenuId.delete, 'Delete', AppSymbols.trash, destructive: true),
    ];
  }

  static String keyName(MessageMenuId id) => id.name;

  /// Opens the sheet; returns the chosen entry.
  static Future<MessageMenuEntry?> showSheet(BuildContext context, ChatMessage m, {bool canCancel = false}) {
    return showAppActionSheet<MessageMenuEntry>(
      context,
      sheetKey: const Key('message-sheet'),
      actions: [
        for (final e in entries(m, canCancel: canCancel))
          AppAction<MessageMenuEntry>(e.label, e, destructive: e.destructive, symbol: e.symbol, key: Key('act-${keyName(e.id)}')),
      ],
    );
  }
}

/// An own message that is no longer being tried (it can be sent again).
bool settledOwn(ChatMessage m) => m.isOutgoing && !m.isPending && m.state != MessageState.sending;

Future<void> copyText(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) {
    showAppToast(context, 'Copied', kind: AppToastKind.success);
  }
}

/// Reply: a mention of the sender and the first words of what they wrote, so a busy channel sees what is answered.
String replyQuote(ChatMessage m) {
  final words = m.text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (words.isEmpty) return replyPrefix(m);
  final cut = words.characters.length <= 24 ? words : '${words.characters.take(24)}…';
  return '${replyPrefix(m)}“$cut” ';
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
