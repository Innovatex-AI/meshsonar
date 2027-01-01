// Which quick-action tiles a contact profile shows (chat plan 4.6) and when each is available. Pure Dart apart from the
// symbol constants, so the matrix (type x radio connected x firmware) is a plain unit test.
//
// Rules:
//  * On top, for everybody: what one opens the page for (Message, Open room, Log in, Telemetry), Favorite, Nickname, Show on map
//    ([topTiles]). What is left of [profileTiles] stands under it as rows ([moreTiles]).
//  * Person: Message, Ping, Path, Stats. Repeater: Log in, Ping, Path. Room: Open room, Ping, Path.
//    Sensor: Telemetry, Ping, Path.
//  * A tile whose feature has not landed yet is shown and opens a sheet that says it is coming (never a dead button).
//    Today that is Stats and Telemetry. Route always works: its sheet holds the real "Always search" switch and "Reset route".
//  * A tile that works but needs the radio right now is shown dimmed with a one-line reason.
import '../../chat/models.dart';
import '../../radio/caps.dart';
import '../design/app_symbols.dart';

enum ProfileTileId { message, openRoom, dashboard, telemetry, ping, route, stats, favourite, nickname, map }

class ProfileTile {
  final ProfileTileId id;
  final String label;
  final AppSymbol symbol;

  /// False = drawn dimmed; [reason] says why (one short line).
  final bool enabled;
  final String? reason;

  /// True for a tile whose feature is not built yet; it opens a "coming" sheet.
  final bool comingSoon;

  /// True when a long press (and a VoiceOver custom action) offers more choices (Ping: Direct only, hash size).
  final bool hasOptions;
  const ProfileTile(this.id, this.label, this.symbol, {this.enabled = true, this.reason, this.comingSoon = false, this.hasOptions = false});

  @override
  String toString() => '${id.name}${enabled ? '' : '(off: $reason)'}${comingSoon ? '(soon)' : ''}';
}

const _first = {ProfileTileId.message, ProfileTileId.openRoom, ProfileTileId.dashboard, ProfileTileId.telemetry};

/// The four tiles on top of the page: the main thing to do from [tiles], then Favorite, Nickname, Show on map.
List<ProfileTile> topTiles(Contact c, List<ProfileTile> tiles) => [
      ...tiles.where((t) => _first.contains(t.id)).take(1),
      ProfileTile(ProfileTileId.favourite, c.favourite ? 'Unfavorite' : 'Favorite', c.favourite ? AppSymbols.starFill : AppSymbols.star),
      const ProfileTile(ProfileTileId.nickname, 'Nickname', AppSymbols.squareAndPencil),
      ProfileTile(ProfileTileId.map, 'Map', AppSymbols.map, enabled: c.hasPosition, reason: c.hasPosition ? null : '${c.displayName} shares no position.'),
    ];

/// The other things to do, as rows.
List<ProfileTile> moreTiles(List<ProfileTile> tiles) {
  final top = tiles.where((t) => _first.contains(t.id)).take(1).toSet();
  return [for (final t in tiles) if (!top.contains(t)) t];
}

/// What can be done with [c], in display order.
///
/// [canMessage] / [canAdmin] say whether the host wired a conversation / the remote-admin screen; [connected] is the radio
/// link; [caps] the radio's firmware capabilities.
List<ProfileTile> profileTiles(
  Contact c, {
  required bool connected,
  required RadioCaps caps,
  required bool canMessage,
  required bool canAdmin,
}) {
  const needRadio = 'Connect your radio to use this.';
  final out = <ProfileTile>[];

  ProfileTile ping() {
    // A person is pinged by route discovery (CMD 52); everything else by a trace (works on every firmware).
    final person = c.type == ContactType.companion;
    final fwOk = !person || caps.hasPathDiscovery;
    return ProfileTile(
      ProfileTileId.ping,
      'Ping',
      AppSymbols.antenna,
      enabled: connected && fwOk,
      reason: !connected ? needRadio : (!fwOk ? 'This radio\'s firmware cannot search for paths.' : null),
      hasOptions: !person,
    );
  }

  const route = ProfileTile(ProfileTileId.route, 'Path', AppSymbols.route);

  switch (c.type) {
    case ContactType.companion:
      if (canMessage) out.add(const ProfileTile(ProfileTileId.message, 'Message', AppSymbols.messageFill));
      out.add(ping());
      out.add(route);
      out.add(ProfileTile(ProfileTileId.stats, 'Stats', AppSymbols.chartBar,
          enabled: connected, reason: connected ? null : needRadio, comingSoon: true));
    case ContactType.repeater:
      if (canAdmin) {
        out.add(ProfileTile(ProfileTileId.dashboard, 'Log in', AppSymbols.key,
            enabled: connected, reason: connected ? null : 'Connect your radio to log in.'));
      }
      out.add(ping());
      out.add(route);
    case ContactType.room:
      if (canMessage) out.add(const ProfileTile(ProfileTileId.openRoom, 'Open room', AppSymbols.bubbles));
      out.add(ping());
      out.add(route);
    case ContactType.sensor:
      out.add(ProfileTile(ProfileTileId.telemetry, 'Telemetry', AppSymbols.thermometer,
          enabled: connected, reason: connected ? null : needRadio, comingSoon: true));
      out.add(ping());
      out.add(route);
  }
  return out;
}
