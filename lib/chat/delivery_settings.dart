// Delivery settings for direct messages, as the official MeshCore app has them on its Message settings page: Direct
// message attempts 0 to 10 and Flood attempts 0 to 10 (overhaul 12-13). Direct attempts go out on the route the radio
// holds; then ONE reset path; then the flood attempts. Flood attempts 0 = no flood fallback (there is no separate switch,
// as in the official app). Pure Dart; stored in the chat database's settings table.
//
// The try number goes to the radio as a whole byte (CMD_SEND_TXT_MSG); above 3 the radio appends it to the packet, so every
// try is a different packet (BaseChatMesh::composeMsgPacket). 10 + 10 tries fit easily.
import 'db/chat_database.dart';

class DeliverySettings {
  /// Direct message attempts: 0 to 10. The radio decides whether each goes direct or by flood.
  final int directTries;

  /// Flood attempts after the reset path: 0 to 10. 0 = no flood fallback.
  final int floodTries;

  const DeliverySettings({this.directTries = defaultDirectTries, this.floodTries = defaultFloodTries});

  static const int defaultDirectTries = 4;
  static const int defaultFloodTries = 4;
  static const int minDirectTries = 0;
  static const int maxDirectTries = 10;
  static const int minFloodTries = 0;
  static const int maxFloodTries = 10;

  /// 4 direct attempts, then one reset path, then 4 flood attempts.
  static const DeliverySettings defaults = DeliverySettings();

  /// The values a person can pick, kept inside their ranges.
  factory DeliverySettings.clamped({int? directTries, int? floodTries}) => DeliverySettings(
        directTries: (directTries ?? defaultDirectTries).clamp(minDirectTries, maxDirectTries),
        floodTries: (floodTries ?? defaultFloodTries).clamp(minFloodTries, maxFloodTries),
      );

  /// True when a reset path and flood attempts follow the direct ones.
  bool get floodFallback => floodTries > 0;

  /// Flood attempts that will really be made.
  int get effectiveFloodTries => floodTries;

  /// The "m" of "try n of m" for a new message (at least one: 0 + 0 still sends once).
  int get totalTries => directTries + floodTries < 1 ? 1 : directTries + floodTries;

  DeliverySettings copyWith({int? directTries, int? floodTries}) =>
      DeliverySettings.clamped(directTries: directTries ?? this.directTries, floodTries: floodTries ?? this.floodTries);

  @override
  bool operator ==(Object other) => other is DeliverySettings && other.directTries == directTries && other.floodTries == floodTries;

  @override
  int get hashCode => Object.hash(directTries, floodTries);

  @override
  String toString() => 'DeliverySettings(direct $directTries, flood $floodTries)';
}

/// Reads and writes [DeliverySettings] in the chat database (`settings` table). A new message takes the values of the
/// moment it is sent; a message already on its way keeps the plan it started with.
class DeliverySettingsStore {
  final ChatDatabase db;
  DeliverySettingsStore(this.db);

  static const String directKey = 'delivery.direct_tries';
  static const String floodKey = 'delivery.flood_tries';

  /// Before the overhaul a separate "Flood fallback" switch: a saved "off" reads as 0 flood attempts.
  static const String fallbackKey = 'delivery.flood_fallback';

  DeliverySettings load() {
    final fallbackOff = db.setting(fallbackKey) == '0';
    return DeliverySettings.clamped(
      directTries: int.tryParse(db.setting(directKey) ?? ''),
      floodTries: fallbackOff ? 0 : int.tryParse(db.setting(floodKey) ?? ''),
    );
  }

  void save(DeliverySettings s) {
    final c = DeliverySettings.clamped(directTries: s.directTries, floodTries: s.floodTries);
    db.transaction(() {
      db.putSetting(directKey, '${c.directTries}');
      db.putSetting(floodKey, '${c.floodTries}');
      db.putSetting(fallbackKey, '1'); // the old switch no longer exists: never let it zero the flood attempts again
    });
  }
}
