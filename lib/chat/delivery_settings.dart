// Delivery settings for direct messages, as MeshCore One has them (DMSendBudget.swift): "Attempts on Path" 1 to 4, "Fall
// Back to Flood" on or off, "Flood Attempts" 1 to 4 (messaging plan r2, 4.4 rule 1). The direct attempts go out on the route
// the radio holds; then ONE reset path; then the flood attempts. At most 4 + 4 = 8 tries: the radio remembers 8
// confirmation codes (MyMesh.h expected_ack_table), so more could never be matched. Pure Dart; stored in the chat
// database's settings table.
import 'db/chat_database.dart';

class DeliverySettings {
  /// Attempts on the path: 1 to 4. The radio decides whether each goes direct or by flood.
  final int directTries;

  /// Flood attempts after the reset path: 1 to 4. Used only when [floodFallback] is on.
  final int floodTries;

  /// Fall back to flood after the attempts on the path.
  final bool floodFallback;

  const DeliverySettings({this.directTries = defaultDirectTries, this.floodTries = defaultFloodTries, this.floodFallback = true});

  static const int defaultDirectTries = 4;
  static const int defaultFloodTries = 4;
  static const int minDirectTries = 1;
  static const int maxDirectTries = 4;
  static const int minFloodTries = 1;
  static const int maxFloodTries = 4;

  /// 4 attempts on the path, then one reset path, then 4 flood attempts.
  static const DeliverySettings defaults = DeliverySettings();

  /// The values a person can pick, kept inside MeshCore One's ranges. A flood count of 0 (how builds before 1.0.19 stored
  /// "no flood") turns the fallback off and keeps the default count for when it is turned on again.
  factory DeliverySettings.clamped({int? directTries, int? floodTries, bool? floodFallback}) {
    final f = floodTries ?? defaultFloodTries;
    return DeliverySettings(
      directTries: (directTries ?? defaultDirectTries).clamp(minDirectTries, maxDirectTries),
      floodTries: f <= 0 ? defaultFloodTries : f.clamp(minFloodTries, maxFloodTries),
      floodFallback: (floodFallback ?? true) && f > 0,
    );
  }

  /// Flood attempts that will really be made.
  int get effectiveFloodTries => floodFallback ? floodTries.clamp(0, maxFloodTries) : 0;

  /// The "m" of "try n of m" for a new message.
  int get totalTries {
    final t = directTries.clamp(minDirectTries, maxDirectTries) + effectiveFloodTries;
    return t < 1 ? 1 : t;
  }

  DeliverySettings copyWith({int? directTries, int? floodTries, bool? floodFallback}) => DeliverySettings.clamped(
      directTries: directTries ?? this.directTries, floodTries: floodTries ?? this.floodTries, floodFallback: floodFallback ?? this.floodFallback);

  @override
  bool operator ==(Object other) =>
      other is DeliverySettings && other.directTries == directTries && other.floodTries == floodTries && other.floodFallback == floodFallback;

  @override
  int get hashCode => Object.hash(directTries, floodTries, floodFallback);

  @override
  String toString() => 'DeliverySettings(on path $directTries, flood ${floodFallback ? floodTries : 'off'})';
}

/// Reads and writes [DeliverySettings] in the chat database (`settings` table). A new message takes the values of the
/// moment it is sent; a message already on its way keeps the plan it started with. Values saved by older builds (0 to 10)
/// load clamped into 1 to 4.
class DeliverySettingsStore {
  final ChatDatabase db;
  DeliverySettingsStore(this.db);

  static const String directKey = 'delivery.direct_tries';
  static const String floodKey = 'delivery.flood_tries';
  static const String fallbackKey = 'delivery.flood_fallback';

  DeliverySettings load() {
    final fallbackOff = db.setting(fallbackKey) == '0';
    final flood = int.tryParse(db.setting(floodKey) ?? '');
    return DeliverySettings.clamped(
      directTries: int.tryParse(db.setting(directKey) ?? ''),
      floodTries: flood,
      floodFallback: !fallbackOff,
    );
  }

  void save(DeliverySettings s) {
    final c = DeliverySettings.clamped(directTries: s.directTries, floodTries: s.floodTries, floodFallback: s.floodFallback);
    db.transaction(() {
      db.putSetting(directKey, '${c.directTries}');
      db.putSetting(floodKey, '${c.floodTries}');
      db.putSetting(fallbackKey, c.floodFallback ? '1' : '0');
    });
  }
}
