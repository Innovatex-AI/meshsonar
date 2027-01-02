// ContactsController: what the Contacts screens read and call. One per Chat tab. It owns no state the store does not have
// (search text and the filter chip aside); every list is computed from ChatStore through ChatService.contacts.
import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../chat/chat_service.dart';
import '../../chat/contact_manager.dart';
import '../../chat/events.dart';
import '../../chat/models.dart';
import '../../core/drive_stats.dart' show haversineM;

/// Opens the conversation for [contact] (agent 2A's shared conversation screen). A DM contact opens `ConvKey.dm(prefix)`, a
/// room `ConvKey.room(prefix)`. Wired once where the Chat tab provider is built.
typedef OpenConversation = void Function(BuildContext context, Contact contact);

/// Opens the remote-admin screen of a repeater or room server (agent 2D). Null = the button is not shown.
typedef OpenAdmin = void Function(BuildContext context, Contact contact);

enum ContactFilter { all, favourites, people, repeaters, rooms, sensors }

enum ContactSort {
  heard('Last heard'),
  name('Name'),
  distance('Distance'),
  hops('Hops');

  final String label;
  const ContactSort(this.label);
}

extension ContactFilterLabel on ContactFilter {
  String get label => switch (this) {
        ContactFilter.all => 'All',
        ContactFilter.favourites => 'Favorites',
        ContactFilter.people => 'People',
        ContactFilter.repeaters => 'Repeaters',
        ContactFilter.rooms => 'Rooms',
        ContactFilter.sensors => 'Sensors',
      };
}

/// One line of the contact list.
class ContactRow {
  final Contact contact;

  /// Metres from this phone; null when either place is unknown.
  final double? distanceM;

  /// Last message of the conversation with this contact (DM or room), if any.
  final String? preview;
  final int? lastMessageMs;
  final int unread;
  const ContactRow(this.contact, {this.distanceM, this.preview, this.lastMessageMs, this.unread = 0});
}

class ContactsController extends ChangeNotifier {
  final ChatService chat;
  final OpenConversation? openConversation;
  final OpenAdmin? openAdmin;

  /// A room server can be opened as a conversation. Off until room login exists in the conversation screen (a post to a room
  /// you have not logged in to goes nowhere); then ContactsTab turns it on.
  final bool canOpenRooms;
  final int Function() nowMs;

  ContactFilter _filter = ContactFilter.all;
  late ContactSort _sort;
  ({double lat, double lon})? _here;
  String _query = '';
  StreamSubscription<ChatEvent>? _evSub;
  StreamSubscription<ContactSyncState>? _stSub;
  bool _dirty = true;
  bool _scheduled = false;
  List<ContactRow> _rows = const [];
  List<ContactRow> _phoneOnly = const [];
  List<AdvertSeen> _nearby = const [];
  int _total = 0;
  int _onRadio = 0;
  bool _disposed = false;

  ContactsController({required this.chat, this.openConversation, this.openAdmin, this.canOpenRooms = false, int Function()? nowMs})
      : nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch) {
    _sort = ContactSort.values.asNameMap()[chat.store.db.setting(_kSort)] ?? ContactSort.heard;
    _evSub = chat.events.listen((e) {
      switch (e.kind) {
        case ChatEventKind.contactsChanged:
        case ChatEventKind.messageAdded:
        case ChatEventKind.messageUpdated:
        case ChatEventKind.conversationChanged:
        case ChatEventKind.historyDeleted:
          _invalidate();
        case ChatEventKind.channelsChanged:
        case ChatEventKind.systemChanged:
        case ChatEventKind.nodeDiscovered:
          break;
      }
    });
    _stSub = manager.states.listen((_) => _invalidate());
  }

  ContactManager get manager => chat.contacts;
  ContactSyncState get sync => manager.state;
  bool get connected => manager.connected;

  ContactFilter get filter => _filter;
  String get query => _query;

  void setFilter(ContactFilter f) {
    if (f == _filter) return;
    _filter = f;
    _invalidate();
  }

  static const _kSort = 'contacts.sort';
  ContactSort get sort => _sort;

  /// Remembered for the next time.
  void setSort(ContactSort s) {
    if (s == _sort) return;
    _sort = s;
    chat.store.db.putSetting(_kSort, s.name);
    _invalidate();
  }

  /// Where the phone is, for distances. Set while building: the lists of this frame already use it.
  set here(({double lat, double lon})? at) {
    final was = _here;
    // A few steps do not change a list of distances in kilometres.
    if (was == at || (was != null && at != null && haversineM(was.lat, was.lon, at.lat, at.lon) < 50)) return;
    _here = at;
    _dirty = true;
  }

  double? distanceTo(double? lat, double? lon) {
    final h = _here;
    return h == null || lat == null || lon == null ? null : haversineM(h.lat, h.lon, lat, lon);
  }

  void setQuery(String q) {
    if (q == _query) return;
    _query = q;
    _invalidate();
  }

  /// Contacts on the radio after the filter chip and the search text, sorted.
  List<ContactRow> get rows {
    _recompute();
    return _rows;
  }

  /// The same for contacts that are only on this phone: not on the radio yet, or not any more.
  List<ContactRow> get phoneOnly {
    _recompute();
    return _phoneOnly;
  }

  /// Contacts in the book whatever the filter says (0 = show the "no contacts yet" state, not "nothing matches").
  int get totalContacts {
    _recompute();
    return _total;
  }

  /// Contacts on the radio whatever the filter says: the N of "N of 350".
  int get onRadio {
    _recompute();
    return _onRadio;
  }

  /// "New nodes nearby".
  List<AdvertSeen> get nearby {
    _recompute();
    return _nearby;
  }

  Contact? contact(String publicKey) {
    final id = manager.radioId;
    return id == null ? null : chat.store.contacts.get(id, publicKey);
  }

  /// How the DM conversation with [c] stands, for the detail screen.
  ConversationSummary? conversationOf(Contact c) =>
      chat.conversation(c.type == ContactType.room ? ConvKey.room(c.prefix) : ConvKey.dm(c.prefix));

  void _invalidate() {
    _dirty = true;
    if (_disposed || _scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      if (!_disposed) notifyListeners();
    });
  }

  void _recompute() {
    if (!_dirty) return;
    _dirty = false;
    final id = manager.radioId;
    if (id == null) {
      _rows = const [];
      _phoneOnly = const [];
      _nearby = const [];
      _total = 0;
      _onRadio = 0;
      return;
    }
    final all = [for (final c in chat.store.contacts.list(id)) if (!manager.isDeleting(c.publicKey)) c];
    _total = all.length;
    _onRadio = all.where((c) => c.onRadio).length;
    final convs = <String, ConversationSummary>{
      for (final s in chat.conversations(radioId: id))
        if (s.key.startsWith('d:') || s.key.startsWith('r:')) ConvKey.body(s.key): s,
    };
    // "<a1b2" searches by key, as in the official app's contact search.
    var q = _query.trim().toLowerCase();
    final keyOnly = q.startsWith('<');
    if (keyOnly) q = q.substring(1);
    bool matches(Contact c) {
      if (keyOnly) return c.publicKey.startsWith(q);
      if (q.isEmpty) return true;
      return c.displayName.toLowerCase().contains(q) || c.name.toLowerCase().contains(q) || c.publicKey.startsWith(q) || c.notes.toLowerCase().contains(q);
    }

    bool inFilter(Contact c) => switch (_filter) {
          ContactFilter.all => true,
          ContactFilter.favourites => c.favourite,
          ContactFilter.people => c.type == ContactType.companion,
          ContactFilter.repeaters => c.type == ContactType.repeater,
          ContactFilter.rooms => c.type == ContactType.room,
          ContactFilter.sensors => c.type == ContactType.sensor,
        };
    final rows = [
      for (final c in all)
        if (inFilter(c) && matches(c))
          ContactRow(c,
              distanceM: distanceTo(c.lat, c.lon),
              preview: convs[c.prefix]?.lastPreview,
              lastMessageMs: convs[c.prefix]?.lastTsMs,
              unread: convs[c.prefix]?.unread ?? 0),
    ]..sort(_compare);
    _rows = [for (final r in rows) if (r.contact.onRadio) r];
    _phoneOnly = [for (final r in rows) if (!r.contact.onRadio) r];
    _nearby = q.isEmpty
        ? manager.nearby()
        : [
            for (final a in manager.nearby())
              if (a.name.toLowerCase().contains(q) || a.publicKey.startsWith(q)) a
          ];
  }

  static num? _newest(Contact c) => c.heardAtMs == null || c.heardAtMs! <= 0 ? null : -c.heardAtMs!;

  /// What is unknown goes last; equals stand by name.
  int _compare(ContactRow a, ContactRow b) {
    int last<T extends Comparable<T>>(T? x, T? y) => x == null ? (y == null ? 0 : 1) : (y == null ? -1 : x.compareTo(y));
    final n = switch (_sort) {
      ContactSort.name => 0,
      ContactSort.heard => last<num>(_newest(a.contact), _newest(b.contact)),
      ContactSort.distance => last<num>(a.distanceM, b.distanceM),
      ContactSort.hops => last<num>(a.contact.pathHops, b.contact.pathHops),
    };
    if (n != 0) return n;
    return a.contact.displayName.toLowerCase().compareTo(b.contact.displayName.toLowerCase());
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_evSub?.cancel());
    unawaited(_stSub?.cancel());
    super.dispose();
  }
}
