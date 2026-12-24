// The searchable index of Settings: every section and every setting row, with the words a person might type to find
// it. Section widgets take their titles from here, so a result always names the row exactly as it is shown.
// Adding a row to Settings = add a [SettingsEntry] here and wrap the row in a SettingsAnchor with the same id
// (test/ui/settings_search_test.dart fails for an entry without a row). The Privacy and Observer sections keep their
// entries in their own files (privacySettingsEntries, observerSettingsEntries), spread in here in display order, so the
// work on those sections never edits this file.
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kDebugMode, visibleForTesting;
import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../msradio/ms_radio_host.dart' show MsRadioLink;
import 'battery_section.dart' show batterySettingsEntries;
import 'meshtrack_section.dart' show meshTrackAvailable, meshTrackSettingsEntries;
import 'observer_section.dart' show observerSettingsEntries;
import 'privacy_profile_rows.dart' show profileRowsAvailable;
import 'privacy_section.dart' show privacySettingsEntries;

class SettingsSectionInfo {
  final String id;
  final String title;
  final IconData icon;

  /// A section that only exists in some builds says so; null = always shown.
  final bool Function(AppState s)? available;
  const SettingsSectionInfo(this.id, this.title, this.icon, {this.available});

  bool isAvailable(AppState s) => available?.call(s) ?? true;
}

/// One short line under a section's row on the phone's first Settings level (build 83).
String settingsSectionSummary(String id) => switch (id) {
      'radio' => 'Set up, auto-connect, saved radios, antenna',
      'notifications' => 'Delivery, alerts, chat',
      'wardriving' => 'Pings, uploads, battery',
      'display' => 'Region, map, units, colors',
      'privacy' => 'What you share, privacy zones',
      'driver' => 'This phone, profile, my radios',
      'storage' => 'Space used, diagnostics',
      _ => 'Help, map legend, version',
    };

/// Display order, top to bottom (phone) / the left pane (wide screens). Build 76: eight sections. The ids
/// are the pre-76 ids of the sections that kept their place; the sections that were merged away are [settingsSectionAliases].
/// Build 77: "Notifications" is "Messages" (id kept): delivery and the chat rows come first, then the alerts.
const List<SettingsSectionInfo> settingsSections = [
  // Build 83: the radio first and messages second, as in a MeshCore companion; the account near the end.
  SettingsSectionInfo('radio', 'Radio', Icons.settings_input_antenna),
  SettingsSectionInfo('notifications', 'Messages', Icons.forum_outlined),
  SettingsSectionInfo('wardriving', 'Driving', Icons.directions_car_outlined),
  SettingsSectionInfo('display', 'Map & display', Icons.map_outlined),
  SettingsSectionInfo('privacy', 'Sharing & privacy', Icons.privacy_tip_outlined),
  SettingsSectionInfo('driver', 'Account', Icons.badge_outlined),
  SettingsSectionInfo('storage', 'Storage & diagnostics', Icons.storage_outlined),
  SettingsSectionInfo('about-section', 'Help & about', Icons.help_outline),
];

/// A page one level down from a section: the rare and expert rows of that section. Its row on the first level has the
/// anchor id `page-<id>`.
class SettingsPageInfo {
  final String id;
  final String section;
  final String title;
  final IconData icon;

  /// One short line under the title when the row has nothing live to say.
  final String summary;
  final bool Function(AppState s)? available;

  /// The page's title before build 77, so a search for it still finds the page's rows ("Advanced").
  final String? was;
  const SettingsPageInfo(this.id, this.section, this.title, this.icon, this.summary, {this.available, this.was});

  bool isAvailable(AppState s) => available?.call(s) ?? true;
}

const List<SettingsPageInfo> settingsPages = [
  SettingsPageInfo('profile', 'driver', 'How you appear', Icons.person_outline, 'Callsign, display name, anonymous, leaderboard.',
      available: profileRowsAvailable),
  SettingsPageInfo('claims', 'driver', 'My radios', Icons.verified_user_outlined, 'Your repeaters, observers and companion radios, and claiming one.'),
  SettingsPageInfo('account-advanced', 'driver', 'Advanced', Icons.tune, 'This phone\'s upload key, the other phones on your account, and the server.'),
  SettingsPageInfo('uploads', 'wardriving', 'Uploads', Icons.cloud_upload_outlined, 'When drives go to the server.'),
  SettingsPageInfo('battery', 'wardriving', 'Advanced battery settings', Icons.tune, 'Every power setting on its own, and what is running now.'),
  SettingsPageInfo('driving-advanced', 'wardriving', 'Ping details', Icons.science_outlined,
      'Channel, listen window, keep repeaters lit, what goes on the air, airtime, this drive.', was: 'Advanced'),
  SettingsPageInfo('units', 'display', 'Units per quantity', Icons.straighten, 'A different unit for distance, speed, height, temperature or pressure.'),
  SettingsPageInfo('observer', 'privacy', 'Sharing details', Icons.sensors, 'Status, location, feeds to other sites.',
      was: 'Observer and MQTT feeds, Sharing status and other sites'),
  SettingsPageInfo('sharing', 'privacy', 'Drive data', Icons.fact_check_outlined, 'A switch for each kind of drive data.', was: 'What is shared'),
  SettingsPageInfo('meshtrack', 'privacy', 'MeshTrack', Icons.people_alt_outlined, 'Friends on the map: groups, position, rate.',
      available: meshTrackAvailable),
  SettingsPageInfo('alert-types', 'notifications', 'Alert options', Icons.notifications_outlined, 'What alerts you, sound, quiet hours, message text.',
      was: 'What alerts you'),
  SettingsPageInfo('chat-options', 'notifications', 'Chat options', Icons.tune, 'Oldest unread, drafts, previews, hops, link previews.'),
  SettingsPageInfo('delivery', 'notifications', 'Message delivery', Icons.send_outlined, 'Attempts on the path, flood fallback, direct message acks.'),
  SettingsPageInfo('storage-items', 'storage', 'Storage on this phone', Icons.storage_outlined, 'Drives, saved region data, repeater names.'),
  SettingsPageInfo('diagnostics-advanced', 'storage', 'Tester tools', Icons.science_outlined, 'Bluetooth test, map health overlay, power counters.',
      was: 'Advanced', available: _testerTools),
];

/// Tester tools show only after 7 taps on the version in About (or in a debug build).
bool _testerTools(AppState s) => testerToolsAlwaysShown || s.settings.testerTools;

/// Debug builds always show Tester tools; a test sets this false to see what a TestFlight / Play user sees.
@visibleForTesting
bool testerToolsAlwaysShown = kDebugMode;

SettingsPageInfo settingsPage(String id) => settingsPages.firstWhere((p) => p.id == id);

/// The anchor of the first-level row a page opens from: its own row `page-<id>`, except the units page, which opens
/// from a button in the Units row.
String settingsPageRowAnchor(String pageId) => pageId == 'units' ? 'units-tile' : 'page-$pageId';

/// Sections that existed before build 76 and were merged into another one. A link that still names one (More > Observer,
/// More > My radios, a test, an old deep link) lands where its rows went: the section, and the page when they are
/// one level down. (old id) -> (section, page, the old title for search).
const Map<String, (String, String?, String)> settingsSectionAliases = {
  'region': ('display', null, 'Region'),
  'maps': ('display', null, 'Map'),
  'my-radios-section': ('driver', 'claims', 'My radios'),
  'meshtrack': ('privacy', 'meshtrack', 'MeshTrack'),
  'battery': ('wardriving', 'battery', 'Battery'),
  'drives': ('wardriving', 'uploads', 'Drives & uploads'),
  'observer': ('privacy', 'observer', 'Observer'),
  'diagnostics': ('storage', null, 'Diagnostics'),
  'chat': ('notifications', null, 'Chat settings'), // More > Chat settings until build 77
};

/// Rows that were merged into another row keep their id as a second anchor on it.
const Map<String, String> settingsEntryAliases = {
  'observer-share': 'telemetry-toggle', // "Share with MeshSonar" was under Privacy and under Observer: one switch now
  'privacy-zones-website': 'privacy-zones', // the website link is on the Privacy zones page
  // Build 77 (redesign round 5):
  'site-radio-preset': 'region-preset', // Server (advanced) no longer repeats the preset comparison
  // App overhaul (Dec 13): three radio pages became Radio settings; each saved radio's antenna is set on it or in Saved radios.
  'radio-setup': 'radio-settings',
  'device-settings': 'radio-settings',
  'radio-tab': 'region-preset',
  'antenna': 'radio-settings',
  'sync-during-drive': 'auto-sync', // one Upload choice in place of two switches
  'chat-haptics': 'ui-haptics', // More > Chat's "Vibrate on taps" was the Haptics switch
};

/// Where a link into Settings lands.
class SettingsTarget {
  final String section;
  final String? page;

  /// The row to scroll to and tint; null for a whole section or page.
  final String? anchor;
  const SettingsTarget(this.section, {this.page, this.anchor});
}

/// Resolves a section id (current or pre-76), a page id or a row id; null when nothing has that id.
SettingsTarget? resolveSettingsTarget(String id) {
  if (settingsSections.any((s) => s.id == id)) return SettingsTarget(id);
  final old = settingsSectionAliases[id];
  if (old != null) return SettingsTarget(old.$1, page: old.$2);
  for (final p in settingsPages) {
    if (p.id == id) return SettingsTarget(p.section, page: p.id);
  }
  final rowId = settingsEntryAliases[id] ?? id;
  for (final e in settingsEntries) {
    if (e.id == rowId) return SettingsTarget(e.section, page: e.page, anchor: id);
  }
  return null;
}

/// The section with this id; a pre-76 id gives the section its rows moved to.
SettingsSectionInfo sectionInfo(String id) {
  final real = settingsSectionAliases[id]?.$1 ?? id;
  return settingsSections.firstWhere((s) => s.id == real);
}

/// The sections this build shows, in display order.
List<SettingsSectionInfo> visibleSettingsSections(AppState s) => [for (final x in settingsSections) if (x.isAvailable(s)) x];

class SettingsEntry {
  /// The anchor id; also the row's widget key where the row had one before (tests and deep links rely on those).
  final String id;
  final String section;

  /// The page of [section] the row is on (settingsPages); null = on the first level.
  final String? page;
  final String title;

  /// One line: what it does and what changing it means.
  final String summary;
  final List<String> keywords;

  /// The title of the section this row was in before build 76, so a search for the old name still finds it.
  final String? was;

  /// Rows that only exist in some states (a server answer, a key on the phone) say so, so search never offers a row
  /// that is not on screen.
  final bool Function(AppState s)? available;

  /// A row that only shows information (a status, a read-only comparison) and has nothing to tap by design. Every other
  /// row is actionable, or says why not and how to make it so (SettingsWhyNot).
  final bool info;

  /// A row that moved out of Settings (build 77): where it is now ("More > Help"). A search for it still finds it and the
  /// result opens that place (SettingsScreen); it has no row and no anchor in Settings.
  final String? elsewhere;
  const SettingsEntry(this.id, this.section, this.title, this.summary,
      {this.page, this.was, this.keywords = const [], this.available, this.info = false, this.elsewhere});

  bool isAvailable(AppState s) => (available?.call(s) ?? true) && (page == null || settingsPage(page!).isAvailable(s));

  /// "Driving > Battery details": where the row is, for a search result.
  String get where =>
      elsewhere ?? (page == null ? sectionInfo(section).title : '${sectionInfo(section).title} > ${settingsPage(page!).title}');
}

bool _isAndroid(AppState s) => defaultTargetPlatform == TargetPlatform.android;

bool _msRadioConnected(AppState s) => MsRadioLink.of(s)?.caps.isMeshSonar ?? false;

/// The phone itself has the alert sound and quiet hours on iPhone (lib/alerts/alert_prefs.dart systemSoundAndQuiet).
bool _appHasSoundAndQuiet(AppState s) => defaultTargetPlatform != TargetPlatform.iOS;
bool _hasSiteConfig(AppState s) => s.siteConfig != null;
bool _hasDirectory(AppState s) => s.services.directory != null;
bool _hasSavedReport(AppState s) => s.savedReport != null;

const List<SettingsEntry> settingsEntries = [
  // Account & driver key
  SettingsEntry('driver-key', 'driver', 'This phone',
      'Whether this phone uploads its drives, and Link to my account to see them on meshsonar.com.',
      was: 'Account & driver key',
      keywords: ['account', 'link', 'link to my account', 'email', 'website', 'sign in', 'login', 'devices', 'phone', 'upload']),
  SettingsEntry('account-key', 'driver', 'Key for this phone',
      'This phone\'s key: show or copy it, use a different key (scan the QR from the website), or remove it.',
      page: 'account-advanced', was: 'Driver key',
      keywords: ['key', 'driver key', 'create', 'paste', 'scan', 'qr', 'remove key', 'devices and keys', 'other phones', 'meshmapper']),
  SettingsEntry('server-url', 'driver', 'Server URL',
      'Where drives upload. Keys belong to the server that issued them, so moving to another server removes yours.',
      page: 'account-advanced', was: 'Account & driver key', keywords: ['server', 'url', 'address', 'host', 'website']),
  // Region
  SettingsEntry('region-pick', 'display', 'Region',
      'Which region the app shows. It follows your location unless you pick one. Never changes your radio.',
      was: 'Region', keywords: ['area', 'city', 'columbus', 'dayton', 'switch', 'location']),
  SettingsEntry('site-region', 'driver', 'Connected to', 'The region your server answers for.',
      page: 'account-advanced', was: 'Region', keywords: ['site', 'host', 'server region'], available: _hasSiteConfig, info: true),
  // Units & display
  SettingsEntry('units-tile', 'display', 'Units',
      'Distances, speeds, heights, temperature and pressure everywhere in the app. Stored data is unchanged.',
      was: 'Units & display', keywords: ['metric', 'imperial', 'miles', 'feet', 'kilometers', 'kilometres', 'km', 'mph', 'auto', 'locale']),
  SettingsEntry('time-zone', 'display', 'Time zone',
      'Show times in your phone\'s time or in UTC. Server daily totals, the diagnostics log and exports stay UTC.',
      was: 'Units & display', keywords: ['utc', 'local', 'clock', 'time', 'timezone', 'gmt']),
  SettingsEntry('clock', 'display', 'Clock', 'Times in 12-hour or 24-hour form, or as your phone shows them. Same choice as on the website.',
      was: 'Units & display', keywords: ['clock', '12 hour', '24 hour', 'am', 'pm', 'military time', 'time format']),
  SettingsEntry('theme', 'display', 'Theme', 'Light or dark, or follow your phone. Same choice as on the website.',
      was: 'Units & display', keywords: ['theme', 'dark', 'light', 'dark mode', 'night', 'appearance']),
  SettingsEntry('unit-distance', 'display', 'Distance',
      'Drive distance, GPS accuracy and minimum distance: km and m, or miles and feet.',
      page: 'units', was: 'Units & display', keywords: ['distance', 'miles', 'km', 'kilometres', 'feet', 'metres', 'mi', 'ft', 'units']),
  SettingsEntry('unit-speed', 'display', 'Speed', 'Driving speed in reports and ping details: km/h or mph.',
      page: 'units', was: 'Units & display', keywords: ['speed', 'mph', 'km/h', 'kph', 'units']),
  SettingsEntry('unit-height', 'display', 'Height and altitude', 'Antenna height and altitude: meters or feet.',
      page: 'units', was: 'Units & display', keywords: ['height', 'altitude', 'elevation', 'antenna', 'feet', 'metres', 'units']),
  SettingsEntry('unit-temperature', 'display', 'Temperature', 'Temperature readings: °C or °F.',
      page: 'units', was: 'Units & display', keywords: ['temperature', 'celsius', 'fahrenheit', 'c', 'f', 'degrees', 'units']),
  SettingsEntry('unit-pressure', 'display', 'Air pressure', 'Barometer readings: hPa, inHg or mmHg.',
      page: 'units', was: 'Units & display', keywords: ['pressure', 'barometer', 'hpa', 'inhg', 'mmhg', 'millibar', 'mbar', 'units']),
  SettingsEntry('colour-palette', 'display', 'Color palette',
      'The colors for signal strength on every map and chart.',
      was: 'Units & display', keywords: ['colour', 'color', 'colorblind', 'color blind', 'colour blind', 'deuteranopia', 'protanopia', 'tritanopia', 'contrast', 'accessibility', 'palette', 'theme', 'red green']),
  SettingsEntry('ui-haptics', 'display', 'Haptics',
      'Small taps when you toggle a switch, pick from a list, send a message or something succeeds or fails.',
      was: 'Units & display', keywords: ['haptic', 'haptics', 'vibration', 'vibrate', 'taps', 'feedback', 'buzz']),

  // Map
  SettingsEntry('map-follow-options', 'display', 'Follow and direction',
      'Heading-up or north-up map, re-center by itself after you move the map, and zoom out a little at highway speed.',
      was: 'Map', keywords: ['follow', 'heading', 'north up', 'rotate', 'recenter', 're-center', 'zoom', 'speed', 'compass', 'direction']),
  // Privacy & data sharing: the entries live next to their rows (lib/ui/settings/privacy_section.dart).
  ...privacySettingsEntries,
  // Observer: the entries live next to their rows (lib/ui/settings/observer_section.dart).
  ...observerSettingsEntries,
  // Radio
  // App overhaul (Dec 13): Set up my radio, Device settings and Compare with region preset are one page, Radio settings,
  // laid out like the official MeshCore app. The antenna of each radio is on it too.
  SettingsEntry('radio-settings', 'radio', 'Radio settings',
      'Name, position, frequency, TX power, antenna, repeat mode, contacts, telemetry, PIN, backup and restart of the connected radio.',
      was: 'Radio',
      keywords: ['radio setup', 'set up my radio', 'device settings', 'name', 'node name', 'position', 'tx power', 'power', 'frequency', 'lora',
        'preset', 'region preset', 'compare', 'spreading factor', 'sf', 'bandwidth', 'coding rate', 'cr', 'mhz', 'antenna', 'gain', 'dbi',
        'height', 'mount', 'repeat', 'repeat mode', 'contacts', 'auto add', 'add new contacts', 'manual add', 'max hops', 'telemetry',
        'privacy', 'share position', 'announce', 'advert', 'location', 'bluetooth pin', 'pin', 'backup', 'export', 'import', 'restore',
        'reboot', 'restart', 'factory reset', 'path hash', 'console', 'cli', 'firmware', 'battery', 'public key']),
  SettingsEntry('region-preset', 'radio', 'Region preset',
      'The frequency settings the repeaters of the region you view use, where they come from, and whether your radio matches.',
      was: 'Radio',
      keywords: ['region preset', 'radio preset', 'preset', 'compare', 'check my radio', 'radio details', 'frequency', 'bandwidth',
        'spreading factor', 'sf', 'cr', 'mhz', 'lora'],
      info: true),
  // Only while a radio on MeshSonar Firmware is connected (MsRadioEntryRow shows nothing for a stock MeshCore radio).
  SettingsEntry('ms-radio', 'radio', 'MeshSonar radio', 'Pairing, firmware and sharing of a MeshSonar radio.',
      keywords: ['meshsonar radio', 'meshsonar firmware', 'wifi radio', 'hand off'], was: 'Radio', available: _msRadioConnected),
  SettingsEntry('auto-connect', 'radio', 'Auto-connect',
      'On: MeshSonar connects to your auto-connect radio by itself, at launch and when you come back to the app. Off: tap a radio to connect.',
      was: 'Radio', keywords: ['auto connect', 'autoconnect', 'reconnect', 'automatic', 'launch', 'startup', 'bluetooth', 'connect', 'off']),
  SettingsEntry('saved-radios', 'radio', 'Saved radios',
      'Every radio you have connected to: tap to connect, give it a nickname, star the auto-connect radio, or forget it.',
      was: 'Radio', keywords: ['saved', 'radios', 'devices', 'nickname', 'forget', 'star', 'favourite', 'favorite', 'bluetooth', 'paired', 'remembered', 'connect']),
  // Wardriving
  SettingsEntry('channel', 'wardriving', 'Wardrive channel',
      'The channel pings are sent on (default #wardriving). The key comes from the name in lower case.',
      page: 'driving-advanced', was: 'Wardriving', keywords: ['channel', 'wardriving', 'hashtag', '#', 'publish', 'message', 'ping channel']),
  SettingsEntry('send-pings', 'wardriving', 'Wardriving mode',
      'Listen only (nothing transmitted), Standard (zero-hop checks, a flood a minute at most on unmapped roads and dead spots) or Survey (floods also on mapped roads).',
      was: 'Wardriving', keywords: ['listen', 'passive', 'silent', 'no transmit', 'receive only', 'discovery', 'publish', 'message', 'observer', 'transmit', 'send pings', 'survey', 'standard', 'mode']),
  SettingsEntry('ping-message', 'wardriving', 'What goes on the air',
      'The ping text: MS: and ten random characters. No position, nothing about you.',
      page: 'driving-advanced', was: 'Wardriving', keywords: ['message', 'text', 'format', 'privacy', 'MS:', 'tag', 'scope', 'flood'], info: true),
  SettingsEntry('ping-airtime', 'wardriving', 'Airtime per flood',
      'How long one flood occupies the air at your radio\'s settings, and the most share of time at your floods a minute.',
      page: 'driving-advanced', was: 'Wardriving', keywords: ['airtime', 'duty cycle', 'time on air', 'budget', 'sf', 'bandwidth'], info: true),
  SettingsEntry('floods-on', 'wardriving', 'Floods to #wardriving',
      'Turn automatic floods off to send zero-hop checks only. Applies at once, also during a drive.',
      was: 'Wardriving', keywords: ['flood', 'floods', 'channel', 'wardriving channel', 'off', 'no flood', 'zero hop only', 'airtime', 'quiet']),
  SettingsEntry('floods-per-minute', 'wardriving', 'Flood every',
      'The shortest gap between your automatic floods: 30 s (default), 1, 1.5 or 2 min. The region\'s limit can be slower.',
      was: 'Floods a minute, at most', keywords: ['flood rate', 'floods per minute', 'flood every', 'how many floods', 'flood limit', 'flood interval', 'one a minute', 'two a minute', 'airtime']),
  SettingsEntry('interval', 'wardriving', 'Check every',
      'The shortest gap between zero-hop checks: 30 s (default), 1, 1.5 or 2 min. Checks and floods take turns 15 s apart.',
      was: 'Automatic ping', keywords: ['interval', 'seconds', 'cadence', 'frequency', 'how often', 'timer', 'ping interval', 'ping rate', 'auto-ping', 'check every', 'discovery interval']),
  SettingsEntry('min-distance', 'wardriving', 'Minimum distance',
      'How far you must move before the next automatic ping.',
      was: 'Wardriving', keywords: ['distance', 'metres', 'feet', 'moved', 'stopped', 'lights', 'ping distance', 'min distance', 'how far apart']),
  SettingsEntry('ping-rule', 'wardriving', 'How automatic pings work',
      'A check and a flood take turns 15 s apart. Floods only where the map has no result from the last 3 days, or after a check nobody answered.',
      was: 'Wardriving', keywords: ['smart', 'smart pinging', 'hybrid', 'flood', 'zero hop', 'discovery', 'covered', 'mapped', 'airtime', 'two a minute', 'dead spots', 'no answer', 'quiet'], info: true),
  SettingsEntry('region-rules', 'wardriving', 'Rules in this region',
      'The region\'s flood limit per driver, scope, freshness and any quiet mode its admins set, and how many drivers are out now.',
      was: 'Wardriving', keywords: ['region', 'rules', 'budget', 'admin', 'drivers', 'scope', 'listen only', 'quiet', 'floods off'], info: true),
  SettingsEntry('flood-scope', 'wardriving', 'Flood scope',
      'The region a #wardriving flood carries: the radio\'s default scope, or unscoped.',
      page: 'driving-advanced', was: 'Wardriving', keywords: ['scope', 'region', 'unscoped', 'transport code', 'flood', 'default scope'], info: true),
  SettingsEntry('listen-window', 'wardriving', 'Listen window',
      'How long each ping waits for repeaters to answer, and the shortest gap between pings.',
      page: 'driving-advanced', was: 'Wardriving', keywords: ['listen', 'window', 'echo', 'wait', 'seconds', 'timeout', 'hear', 'ping duration']),
  SettingsEntry('ping-feedback', 'wardriving', 'Ping feedback',
      'A haptic tap and an optional sound when a ping finishes: one way for heard, another for heard nothing. Sound is off by default.',
      was: 'Wardriving', keywords: ['sound', 'haptic', 'vibrate', 'vibration', 'beep', 'tone', 'audio', 'tap', 'heard', 'feedback', 'click']),
  SettingsEntry('heard-hold', 'wardriving', 'Keep repeaters lit',
      'How long a repeater stays bright in the heard list after it was last heard.',
      page: 'driving-advanced', was: 'Units & display', keywords: ['heard', 'heard list hold', 'hold', 'repeaters', 'list', 'grey', 'stale', 'pings']),
  SettingsEntry('wardrive-counters', 'wardriving', 'This drive',
      'Pings sent, repeaters that heard them and observers that confirmed them, for the drive in progress.',
      page: 'driving-advanced', was: 'Wardriving', keywords: ['counter', 'observer', 'confirmed', 'heard', 'repeaters', 'hop', 'intake', 'pings sent'], info: true),
  // My radios (server ownership claims; the website's name too)
  SettingsEntry('my-radios', 'driver', 'My radios',
      'The radios you manage: change a name, hide a position, give one up. Managing never changes whether a radio\'s data counts.',
      page: 'claims', was: 'Radio claims', keywords: ['claimed', 'claim', 'own', 'owner', 'repeater', 'observer', 'manage', 'radios', 'release', 'position', 'hide']),
  SettingsEntry('claim-my-radio', 'driver', 'Claim my radio',
      'Prove the connected radio is yours: it signs a message from the server with its own key. No password, nothing over the air.',
      page: 'claims', was: 'Radio claims', keywords: ['claimed', 'claim', 'own', 'verify', 'sign', 'companion', 'prove', 'key']),
  SettingsEntry('claim-repeater', 'driver', 'Claim a repeater',
      'Prove a repeater is yours with its admin password, through your radio. The password never leaves your phone.',
      page: 'claims', was: 'Radio claims', keywords: ['claimed', 'claim', 'own', 'repeater', 'admin password', 'login', 'verify', 'observer', 'name', 'code']),
  // Drives & uploads
  SettingsEntry('auto-sync', 'wardriving', 'Upload',
      'When drives go to the server: while driving, when the drive ends, or only when you tap Upload.',
      page: 'uploads', was: 'Drives & uploads',
      keywords: ['upload', 'sync', 'automatic', 'auto sync', 'stop', 'end of drive', 'during', 'while driving', 'live', 'manual',
        'upload at end of drive', 'upload during the drive']),
  SettingsEntry('sync-every', 'wardriving', 'Upload interval', 'How often pings upload while driving.',
      page: 'uploads', was: 'Drives & uploads', keywords: ['upload', 'period', 'minutes', 'every', 'sync']),
  SettingsEntry('last-upload', 'wardriving', 'Last upload', 'When the last upload happened, or why it failed.',
      page: 'uploads', was: 'Drives & uploads', keywords: ['upload', 'status', 'error', 'failed', 'sync'], info: true),
  // Data & storage
  SettingsEntry('storage-drives', 'storage', 'Drives on this phone',
      'Space drives use. Remove uploaded drives; drives not fully uploaded always stay.',
      page: 'storage-items', was: 'Data & storage', keywords: ['space', 'storage', 'delete', 'remove', 'free up', 'drives', 'disk']),
  SettingsEntry('storage-region', 'storage', 'Saved region data',
      'Coverage and region pages kept for use with no signal. Downloads again after clearing.',
      page: 'storage-items', was: 'Data & storage', keywords: ['cache', 'region', 'coverage', 'clear', 'space', 'offline']),
  SettingsEntry('refresh-repeaters', 'storage', 'Repeater names',
      'Names of repeaters kept for use with no signal. Refresh downloads them again.',
      page: 'storage-items', was: 'Data & storage', keywords: ['repeaters', 'names', 'refresh', 'update', 'cache', 'clear']),
  SettingsEntry('storage-node-map', 'storage', 'Public node map',
      'Repeater names and positions from map.meshcore.io near where you drive.',
      page: 'storage-items', was: 'Data & storage', keywords: ['meshcore map', 'directory', 'nodes', 'cache', 'clear', 'space'], available: _hasDirectory),
  SettingsEntry('storage-report-draft', 'storage', 'Unsent problem report',
      'A problem report that was not sent yet, kept so nothing you wrote is lost.',
      page: 'storage-items', was: 'Data & storage', keywords: ['report', 'draft', 'discard'], available: _hasSavedReport),
  // Messages (build 77: the Notifications section, with delivery and the chat rows first)
  SettingsEntry('delivery-direct', 'notifications', 'Attempts on path',
      'How many times a direct message is sent the way your radio knows, 1 to 4.',
      page: 'delivery', was: 'Notifications', keywords: ['delivery', 'retry', 'retries', 'tries', 'attempts', 'direct', 'route', 'send', 'message']),
  SettingsEntry('delivery-fallback', 'notifications', 'Fall back to flood',
      'After the attempts on the path, reset the route and send to every repeater in range.',
      page: 'delivery', was: 'Notifications', keywords: ['delivery', 'flood', 'fallback', 'reset path', 'message']),
  SettingsEntry('delivery-flood', 'notifications', 'Flood attempts',
      'How many flood attempts follow, 1 to 4, when Fall back to flood is on.',
      page: 'delivery', was: 'Notifications', keywords: ['delivery', 'flood', 'fallback', 'reset path', 'retry', 'retries', 'tries', 'attempts', 'message']),
  SettingsEntry('delivery-confirm-twice', 'notifications', 'Direct message acks',
      'How many delivery confirmations your radio sends for each direct message it gets: 1 or 2. A setting of the radio itself.',
      page: 'delivery', was: 'Notifications', keywords: ['ack', 'acks', 'multi ack', 'confirm', 'delivery', 'twice']),
  SettingsEntry('chat-quick-replies', 'notifications', 'Quick messages',
      'Short messages you pick from the + button in a chat.',
      was: 'Chat settings', keywords: ['chat', 'quick', 'replies', 'canned', 'templates', 'shortcut', 'message', 'quick replies']),
  SettingsEntry('chat-keep-screen-on', 'notifications', 'Keep screen on in chats',
      'The screen stays on while a chat is open.',
      was: 'Chat settings', keywords: ['chat', 'screen on', 'screen', 'awake', 'sleep', 'dim', 'wakelock', 'display']),
  SettingsEntry('chat-jump-unread', 'notifications', 'Jump to oldest unread',
      'Open a chat at the first message you have not read, instead of the newest.',
      page: 'chat-options', was: 'Chat settings', keywords: ['chat', 'unread', 'oldest', 'scroll', 'jump', 'first unread']),
  SettingsEntry('chat-save-drafts', 'notifications', 'Save drafts',
      'Keep what you typed in each chat when you leave it.',
      page: 'chat-options', was: 'Chat settings', keywords: ['chat', 'draft', 'drafts', 'typed', 'unsent']),
  SettingsEntry('chat-previews', 'notifications', 'Show chat previews',
      'The last message under each chat in the Chats list.',
      page: 'chat-options', was: 'Chat settings', keywords: ['chat', 'preview', 'previews', 'last message', 'list', 'privacy']),
  SettingsEntry('chat-show-hops', 'notifications', 'Show hops on channel messages',
      'A small "Direct" or "2 hops" chip on channel and room messages. Off by default.',
      page: 'chat-options', was: 'Chat settings', keywords: ['hops', 'repeaters', 'path', 'channel', 'via', 'direct']),
  SettingsEntry('chat-show-hash-size', 'notifications', 'Show path hash size',
      'A small chip with the path hash size (1, 2 or 3 bytes) on channel and room messages. Off by default.',
      page: 'chat-options', was: 'Chat settings', keywords: ['path hash', 'hash size', 'bytes', 'path', 'channel']),
  SettingsEntry('chat-link-previews', 'notifications', 'Show link previews',
      'A card with the title and picture of a link in a message. Off by default. Fetched over your phone\'s internet.',
      page: 'chat-options', was: 'Chat settings', keywords: ['link', 'links', 'preview', 'previews', 'url', 'web', 'card', 'privacy', 'data']),
  SettingsEntry('chat-link-previews-dm', 'notifications', 'In direct messages',
      'Link previews load by themselves in direct messages. Off: tap to load each one.',
      page: 'chat-options', was: 'Chat settings', keywords: ['link', 'preview', 'direct message']),
  SettingsEntry('chat-link-previews-channels', 'notifications', 'In channels',
      'Link previews load by themselves in channels. Off: tap to load each one.',
      page: 'chat-options', was: 'Chat settings', keywords: ['link', 'preview', 'channel']),
  SettingsEntry('notif-enabled', 'notifications', 'Message alerts',
      'The master switch for notifications and in-app banners. Messages are still saved when it is off.',
      was: 'Notifications', keywords: ['notifications', 'alerts', 'push', 'badge', 'turn off']),
  SettingsEntry('notif-contact-msgs', 'notifications', 'Contact messages', 'Alert for direct messages from your contacts.',
      page: 'alert-types', was: 'Notifications', keywords: ['direct', 'dm', 'contact', 'private message', 'alert']),
  SettingsEntry('notif-channel-msgs', 'notifications', 'Channel messages', 'Alert for messages on your channels.',
      page: 'alert-types', was: 'Notifications', keywords: ['channel', 'group', 'public', 'hashtag', 'alert']),
  SettingsEntry('notif-room-msgs', 'notifications', 'Room messages', 'Alert for messages in room servers.',
      page: 'alert-types', was: 'Notifications', keywords: ['room', 'room server', 'bbs', 'alert']),
  SettingsEntry('notif-new-nodes', 'notifications', 'New node nearby', 'Alert when a node you never heard before announces itself.',
      page: 'alert-types', was: 'Notifications', keywords: ['new contact', 'discovered', 'announce', 'advert', 'node', 'nearby']),
  SettingsEntry('notif-disconnected', 'notifications', 'Radio disconnected', 'Alert when the radio drops while the app is in the background.',
      page: 'alert-types', was: 'Notifications', keywords: ['disconnect', 'bluetooth', 'link lost', 'connection', 'radio']),
  SettingsEntry('notif-contacts-full', 'notifications', 'Contact list full', 'Alert when your radio has no room for a new contact.',
      page: 'alert-types', was: 'Notifications', keywords: ['contacts full', 'full', 'no room', 'contact list', 'limit']),
  SettingsEntry('notif-radio-battery', 'notifications', 'Radio battery low', 'Alert when the battery of the connected radio is low.',
      page: 'alert-types', was: 'Notifications', keywords: ['battery', 'low', 'charge', 'radio', 'power']),
  SettingsEntry('notif-sound', 'notifications', 'Sound', 'Play the system sound with an alert.',
      page: 'alert-types', was: 'Notifications', keywords: ['notification sound', 'silent', 'beep', 'ding'], available: _appHasSoundAndQuiet),
  SettingsEntry('notif-vibrate', 'notifications', 'Vibrate', 'Vibrate with an alert (Android).',
      page: 'alert-types', was: 'Notifications', keywords: ['haptic', 'vibration', 'buzz'], available: _isAndroid),
  SettingsEntry('notif-previews', 'notifications', 'Message text in alerts',
      'Off by default: alerts say "New message" so a locked screen does not show your chats.',
      page: 'alert-types', was: 'Notifications', keywords: ['preview', 'lock screen', 'privacy', 'hide text', 'content', 'show message text']),
  SettingsEntry('notif-quiet', 'notifications', 'Quiet hours',
      'Between the hours you pick, alerts arrive without sound.',
      page: 'alert-types', was: 'Notifications', keywords: ['night', 'sleep', 'do not disturb', 'dnd', 'silent', 'schedule', 'focus'], available: _appHasSoundAndQuiet),
  SettingsEntry('notif-conversations', 'notifications', 'Alerts per conversation',
      'Mute a conversation for a while or for good, or hear only when you are mentioned.',
      was: 'Notifications', keywords: ['mute', 'mentions', 'channel', 'contact', 'unmute']),
  SettingsEntry('notif-test', 'notifications', 'Send a test notification',
      'Shows one alert in 3 seconds so you can check sound and what the lock screen shows.',
      was: 'Notifications', keywords: ['test', 'try', 'check']),
  // MeshTrack: the entries live next to their rows (lib/ui/settings/meshtrack_section.dart).
  ...meshTrackSettingsEntries,
  // Battery: the entries live next to their rows (lib/ui/settings/battery_section.dart).
  ...batterySettingsEntries,
  // Diagnostics
  SettingsEntry('diagnostics-log', 'storage', 'Diagnostic log',
      'Recent app events to help explain a problem. Secrets hidden, positions rounded when copied.',
      was: 'Diagnostics', keywords: ['log', 'debug', 'copy', 'events', 'support', 'troubleshoot']),
  SettingsEntry('message-log', 'storage', 'Message log',
      'What the phone and the radio said about delivering messages. No message text; secrets hidden when copied; times in UTC.',
      was: 'Diagnostics', keywords: ['log', 'message', 'delivery', 'debug', 'copy', 'share', 'ack', 'retry', 'support', 'troubleshoot']),
  SettingsEntry('diagnostics-ble', 'storage', 'Background Bluetooth test',
      'A log of the radio link while the app is in the background, closed or restarted, for testing alerts.',
      page: 'diagnostics-advanced', was: 'Diagnostics', keywords: ['bluetooth', 'background', 'alerts', 'notifications', 'test', 'restore', 'suspend', 'log']),
  SettingsEntry('map-health-overlay', 'storage', 'Map health overlay',
      'Shows frame times, GPS update rate, camera mode and map source over the map. Samples are saved with each drive either way.',
      page: 'diagnostics-advanced', was: 'Diagnostics', keywords: ['map', 'gps', 'fps', 'frame', 'jank', 'smooth', 'performance', 'overlay', 'health', 'debug', 'advanced']),
  SettingsEntry('diagnostics-power-counters', 'storage', 'Power counters',
      'What used power since the app started: GPS, screen, compass and map minutes, radio commands and uploads per hour.',
      page: 'diagnostics-advanced', was: 'Diagnostics', keywords: ['battery', 'power', 'counters', 'energy', 'drain', 'gps', 'screen on', 'compass', 'ble', 'per hour'],
      info: true),
  SettingsEntry('report-problem', 'storage', 'Report a problem',
      'Send a report to your server\'s operators. You see exactly what is sent first.',
      was: 'Diagnostics', keywords: ['bug', 'feedback', 'support', 'issue', 'help', 'contact']),
  // About
  SettingsEntry('about', 'about-section', 'About MeshSonar', 'Version, license and credits.',
      was: 'About', keywords: ['version', 'licence', 'license', 'gpl', 'credits', 'open source', 'open-meteo', 'attribution']),
  SettingsEntry('map-legend', 'about-section', 'Map legend',
      'What every color and symbol on the maps means.',
      was: 'About', keywords: ['legend', 'colour legend', 'color legend', 'colours', 'colors', 'key', 'hexagon', 'snr', 'grey', 'no reply', 'link lines', 'help', 'info'],
      elsewhere: 'Help & about > Help'),
  SettingsEntry('terms-of-service-link', 'about-section', 'Terms of service', 'Use of MeshSonar, photos and chat, reports. On the website.',
      was: 'Privacy & data sharing', keywords: ['terms', 'tos', 'legal', 'rules', 'conditions'],
      elsewhere: 'Help & about > Help'),
  // Build 77: one name, one place. The Settings row is gone; search still finds it and opens Help.
  SettingsEntry('help', 'about-section', 'Help', 'What to do when something goes wrong, how it works, the map legend, report a problem.',
      keywords: ['help', 'how it works', 'method', 'report a problem', 'bug', 'support', 'privacy policy', 'faq', 'wrong', 'fix', 'not working', 'message not delivered', 'does anyone hear me', 'won\'t connect', 'troubleshoot'], was: 'More'),
  SettingsEntry('show-intro', 'about-section', 'Show the intro again', 'The intro pages from first launch.',
      was: 'About', keywords: ['intro', 'onboarding', 'tour', 'welcome', 'show the welcome tour'], elsewhere: 'Help & about > Help'),
];

SettingsEntry settingsEntry(String id) {
  final real = settingsEntryAliases[id] ?? id;
  return settingsEntries.firstWhere((e) => e.id == real);
}

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9#]+'), ' ').trim();

/// The rows matching [query] (every word must appear in the title, the explanation, the keywords, the section or page
/// name, or the name of the section the row was in before build 76), best first: title matches, then keyword matches,
/// then the rest, each in display order. Rows not on screen in [state] are left out. An empty query matches nothing.
List<SettingsEntry> searchSettings(String query, {AppState? state, List<SettingsEntry> entries = settingsEntries}) {
  final words = _norm(query).split(' ').where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return const [];
  final scored = <(int, int, SettingsEntry)>[];
  for (var i = 0; i < entries.length; i++) {
    final e = entries[i];
    if (state != null && !e.isAvailable(state)) continue;
    final title = _norm(e.title);
    final keys = _norm(e.keywords.join(' '));
    final pageWas = e.page == null ? '' : _norm(settingsPage(e.page!).was ?? '');
    final hay = '$title ${_norm(e.summary)} $keys ${_norm(e.where)} ${_norm(e.was ?? '')} $pageWas';
    if (!words.every(hay.contains)) continue;
    final rank = words.every(title.contains) ? 0 : (words.every(keys.contains) ? 1 : 2);
    scored.add((rank, i, e));
  }
  scored.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  return [for (final s in scored) s.$3];
}
