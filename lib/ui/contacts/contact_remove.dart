// Deleting contacts, one or many: the question, the optional "and the messages", and ten seconds of Undo before anything is
// sent to the radio (ContactManager.removeLater). Shared by the contact page, the swipe, Select and Clean up.
import 'package:flutter/widgets.dart';

import '../../chat/contact_manager.dart';
import '../../chat/models.dart';
import '../design/app_surfaces.dart';
import 'contacts_controller.dart';

String _conv(Contact c) => c.type == ContactType.room ? ConvKey.room(c.prefix) : ConvKey.dm(c.prefix);

/// "1 contact", "12 contacts".
String contactsCount(int n) => '$n ${n == 1 ? 'contact' : 'contacts'}';

/// Asks, then deletes [c]. True when it is on its way out.
Future<bool> removeContactFlow(BuildContext context, ContactsController controller, Contact c) async {
  final hasMessages = controller.chat.page(_conv(c), limit: 1).messages.isNotEmpty;
  final choice = await showAppActionSheet<int>(
    context,
    title: 'Delete ${c.displayName}?',
    message: c.onRadio ? 'It is deleted from your radio. Your nickname and note are kept.' : 'Your nickname and note are kept.',
    actions: [
      const AppAction('Delete contact', 1, destructive: true, key: Key('remove-confirm')),
      if (hasMessages) const AppAction('Delete contact and messages', 2, destructive: true, key: Key('remove-delete-messages')),
    ],
    cancelKey: const Key('remove-cancel'),
  );
  if (choice == null || !context.mounted) return false;
  return deleteWithUndo(context, controller, [c], messagesToo: choice == 2);
}

/// Takes [list] off the lists now and off the radio in ten seconds, unless Undo is pressed.
bool deleteWithUndo(BuildContext context, ContactsController controller, List<Contact> list, {bool messagesToo = false}) {
  final m = controller.manager;
  final chat = controller.chat;
  final d = m.removeLater([for (final c in list) c.publicKey], after: !messagesToo
      ? null
      : () {
          for (final c in list) {
            chat.deleteHistory(_conv(c));
          }
        });
  if (d == null) return false;
  final who = list.length == 1 ? list.first.displayName : contactsCount(d.contacts.length);
  showAppToast(
    context,
    '$who deleted.',
    duration: ContactManager.undoWindow,
    actionLabel: 'Undo',
    onAction: () => m.undoRemove(d),
  );
  return true;
}
