// Contracts between storage/sync (lib/core), radio (lib/radio) and UI (lib/ui).
// Pure Dart. Implementations live next to this file; the UI depends only on these abstract types,
// so it can be built and tested against fakes.
import 'dart:io';

import 'antenna_profile.dart';
import 'colour_palette.dart';
import 'drive_context_wire.dart' show ContextUploadResult, DriveContextBatch;
import 'driver_account.dart';
import 'driver_summary.dart' show DriverSummary;
import 'model.dart';
import 'map_links.dart';
import 'mqtt_contract.dart';
import 'plan_contract.dart';
import 'node_claim.dart';
import 'person_identity.dart';
import 'person_observers.dart';
import 'driver_settings.dart';
import 'privacy_zones.dart';
import 'repeater_reach.dart';
import 'region_lookup.dart';
import 'server_url.dart';
import 'time_format.dart';
import 'units.dart';
import 'report/report_model.dart' show DriveRoutes;

export 'mqtt_contract.dart';
export 'plan_contract.dart';

/// Per-session numbers for lists.
class SessionSummary {
  final DriveSession session;

  /// What the drive shows: pings sent and packets heard, without [noAnswerCount].
  final int pingCount;

  /// Nearby checks no repeater answered. They upload but are not shown or counted anywhere in the app, or the share of
  /// pings heard would read too low.
  final int noAnswerCount;

  /// tx pings only. Used for the heard-% guard: an all-rx (discovery/listen-only) drive has no tx pings at all, so
  /// "0% heard" would misread as a failed drive rather than a successful listen session (see [lib/ui/drive_stats.
  /// dart]'s `heardPercent`, which already guards on tx pings the same way). Defaults to [pingCount] when not given,
  /// matching every caller's old all-tx assumption.
  final int txCount;

  /// tx pings with at least one echo or a neighbor exchange.
  final int heardCount;

  /// Pings the server has confirmed (stored or duplicate).
  final int syncedCount;

  /// Pings the server rejected. They stay on the phone and in exports but are never re-sent, so they are not
  /// "waiting to upload".
  final int rejectedCount;

  /// Pings inside a privacy zone: kept on this phone (own log and stats), never uploaded, never retried.
  final int zoneHeldCount;

  /// The drive's details (e.g. its name) changed since the server last saw them; the next sync re-sends the session
  /// even if every ping is already uploaded.
  final bool sessionResendPending;
  const SessionSummary({
    required this.session,
    required this.pingCount,
    this.noAnswerCount = 0,
    int? txCount,
    required this.heardCount,
    required this.syncedCount,
    this.rejectedCount = 0,
    this.zoneHeldCount = 0,
    this.sessionResendPending = false,
  }) : txCount = txCount ?? pingCount;

  /// Everything recorded, shown or not.
  int get recordCount => pingCount + noAnswerCount;

  /// Records still waiting to upload (neither confirmed nor rejected).
  int get unsyncedCount {
    final n = recordCount - syncedCount - rejectedCount - zoneHeldCount;
    return n < 0 ? 0 : n;
  }

  /// Whether a sync of this drive would send anything.
  bool get hasSomethingToSync => unsyncedCount > 0 || sessionResendPending;
}

/// Local, crash-safe storage on the device. Every ping is written the moment it's captured.
/// A store that also hands out the nearby checks nobody answered, which [DriveStore.pings] leaves out (the map and the
/// lists show answered pings and floods; the drive report counts every ping).
abstract interface class AllPings {
  Future<List<DrivePing>> allPings(String sessionId);
}

abstract class DriveStore {
  Future<void> startSession(DriveSession session);

  /// Appends one ping durably (flushed before the future completes).
  Future<void> appendPing(String sessionId, DrivePing ping);
  Future<void> endSession(String sessionId, DateTime endedAt);

  /// Sets the drive's name (null or blank clears it), rewrites the stored session and marks it to be re-sent on the
  /// next sync so the server gets the new name too.
  Future<void> renameSession(String sessionId, String? label);
  Future<DriveSession?> session(String sessionId);

  /// Newest first.
  Future<List<SessionSummary>> sessions();
  Future<List<DrivePing>> pings(String sessionId);
  Future<List<DrivePing>> unsyncedPings(String sessionId);
  Future<void> markSynced(String sessionId, Iterable<String> pingIds);
  Future<void> deleteSession(String sessionId);

  /// Writes one Drive Format v1 file ({format, app, session, pings}) and returns it.
  Future<File> exportSession(String sessionId, AppInfo app, Directory outDir);
}

enum DriverKeyStatus { none, pending, approved, rejected, revoked, unknown }

class KeyRequestResult {
  final String driverId;
  final String key; // shown once by the server; store it
  final DriverKeyStatus status;
  final String display;

  /// The server already had this phone's sign-up key: the same driver came back, nothing new was made.
  final bool existing;
  const KeyRequestResult({required this.driverId, required this.key, required this.status, required this.display, this.existing = false});
}

class UploadResult {
  final int stored;
  final int duplicate;
  final int rejected;
  final List<String> rejectionReasons;
  const UploadResult({required this.stored, required this.duplicate, required this.rejected, this.rejectionReasons = const []});
}

/// Thrown by CmatClient with the server's reason (HTTP status kept for decisions, e.g. 403 = not approved).
class CmatException implements Exception {
  final int? status;
  final String message;

  /// The `status` word of a 403 body (`rejected`, `revoked`, `banned`, ...), when the server sent one.
  final String? serverStatus;

  /// The `Retry-After` of a 429 / 503, in seconds, when the server sent one.
  final int? retryAfterSec;

  /// The machine `code` of an error body (`no_such_challenge`, `not_owner`, `no_such_claim` ...), when the server sent one.
  final String? code;

  /// The decoded error body, when it was a JSON object.
  final Map<String, dynamic>? body;
  const CmatException(this.message, {this.status, this.serverStatus, this.retryAfterSec, this.code, this.body});
  @override
  String toString() => 'CmatException($status): $message';
}

/// Which MeshSonar region a server URL resolves to, from `GET /api/cmh/site-config`. There is no separate
/// human-readable region name on the wire; [url]'s host is the recognisable part to show.
class RegionInfo {
  final String slug;
  final String url;
  const RegionInfo({required this.slug, required this.url});
}

/// A region's suggested MeshCore radio/channel parameters (`GET /api/cmh/site-config`'s `radioPreset`).
/// Informational only: the app only ever reads the connected radio's own live RF parameters off the hardware
/// ([Radio] in model.dart) and never pushes a preset to it — this is a side-by-side comparison, not a control.
class RadioPreset {
  final String name;
  final double freqMhz;
  final double bwKhz;
  final int sf;
  final int cr;

  /// Where the numbers come from, when the server says (`published` = MeshCore's own list, `community-observed` =
  /// measured from observers on the open analyzers). Null = the server did not say.
  final String? basis;

  /// The evidence link for [basis], and a free-text note (e.g. which band, how many observers). Both optional.
  final String? source;
  final String? note;
  const RadioPreset(
      {required this.name, required this.freqMhz, required this.bwKhz, required this.sf, required this.cr, this.basis, this.source, this.note});

  /// Same numbers, with the provenance of [other] when this one has none (site-config carries the numbers, `/v1/regions`
  /// the provenance).
  RadioPreset withProvenance(RadioPreset? other) => other == null || other.freqMhz != freqMhz || other.sf != sf
      ? this
      : RadioPreset(
          name: name, freqMhz: freqMhz, bwKhz: bwKhz, sf: sf, cr: cr, basis: basis ?? other.basis, source: source ?? other.source, note: note ?? other.note);
}

/// Why a region has no radio preset on file, as the server stores it (`regions.settings.radio_preset_none`): a
/// researched country where a published frequency would be a guess or may be illegal. Shown as written.
class PresetNone {
  final String reason;
  final String? source;
  const PresetNone({required this.reason, this.source});

  static PresetNone? tryParse(Object? j) {
    if (j is! Map) return null;
    final reason = j['reason'];
    if (reason is! String || reason.trim().isEmpty) return null;
    final src = j['source'];
    return PresetNone(reason: reason.trim(), source: src is String && src.isNotEmpty ? src : null);
  }
}

/// `GET /api/cmh/site-config`'s region and radio-preset fields. (The endpoint also carries viewerGate,
/// driverRegistration and appLinks; not modeled here, the app doesn't use them.)
class SiteConfig {
  final RegionInfo region;

  /// Null when the region has no suggested preset configured — a real, expected state, not an error.
  final RadioPreset? radioPreset;

  /// Why there is no preset (`radioPresetNone`), when the server says. Only meaningful with a null [radioPreset].
  final PresetNone? radioPresetNone;

  /// The region's IANA time zone (`timezone`, e.g. `America/New_York`), when the server sends it. The server buckets a
  /// region's days in this zone.
  final String? timezone;

  /// What this server accepts beyond the basics (`site-config.capabilities`). Absent key = feature absent (an older
  /// server sends none). Only boolean `true` flags are kept here; the format lists are in [driveFormats] and
  /// [telemetryFormats].
  final Set<String> capabilities;

  /// Coverage v2 (`capabilities.coverageV2`): `/api/coverage/{tiles,cell,meta}` and `public-coverage?metric=mean`.
  bool get coverageV2 => capabilities.contains('coverageV2');

  /// The coverage v2 Heard layer (`capabilities.coverageHeard`, phone observer contract section 8.5).
  bool get coverageHeard => coverageV2 && capabilities.contains('coverageHeard');

  /// `capabilities.driveFormats`: the drive upload format ids this server accepts (e.g. `meshsonar.drive.v1.2`).
  /// Empty = not advertised (an older server): the app then sends the baseline format only.
  final List<String> driveFormats;

  /// `capabilities.telemetryFormats`.
  final List<String> telemetryFormats;
  const SiteConfig({
    required this.region,
    this.radioPreset,
    this.radioPresetNone,
    this.timezone,
    this.capabilities = const {},
    this.driveFormats = const [],
    this.telemetryFormats = const [],
  });

  /// The server looks up weather for uploaded drives and serves it (`capabilities.driveEnv`).
  bool get driveEnv => capabilities.contains('driveEnv');

  /// `DELETE /api/cmh/drive-context` exists (`capabilities.driveContextErase`).
  bool get driveContextErase => capabilities.contains('driveContextErase');

  /// The server accepts Drive Format v1.2 (drive context: sensors, radio health, device).
  bool get acceptsDriveV12 => driveFormats.contains(driveFormatV12);

  /// The server accepts Drive Format v1.3 (per-ping `window_ms` and `outcome`).
  bool get acceptsDriveV13 => driveFormats.contains(driveFormatV13);

  /// v1.3 uploads may carry outcome "no_answer" (`capabilities.noAnswer`, meshcore-insights 0211).
  bool get noAnswer => capabilities.contains('noAnswer') && acceptsDriveV13;

  /// GET wardrive-rules / POST wardrive-checkin (`capabilities.wardriveRules`, meshcore-insights 0210).
  bool get wardriveRules => capabilities.contains('wardriveRules');

  /// POST repeater-checks-due / repeater-checks (`capabilities.repeaterChecks`, meshcore-insights 0212).
  bool get repeaterChecks => capabilities.contains('repeaterChecks');

  /// POST repeater-readings (meshcore-insights 0238).
  bool get repeaterReadings => capabilities.contains('repeaterReadings');

  /// `GET/POST account-sync` (`capabilities.accountSync`, meshcore-insights 0300): stars and choices kept on the account.
  bool get accountSync => capabilities.contains('accountSync');

  /// `GET network-repeaters?updated_since=` (`capabilities.networkRepeatersDelta`).
  bool get networkRepeatersDelta => capabilities.contains('networkRepeatersDelta');

  /// `GET/POST driver-privacy` (`capabilities.driverPrivacy`): read and write this driver's privacy zones and trim distance.
  bool get driverPrivacy => capabilities.contains('driverPrivacy');

  /// `GET/POST driver-settings` (`capabilities.driverSettings`): callsign, display name, anonymous, leaderboard opt-in.
  bool get driverSettings => capabilities.contains('driverSettings');

  /// `POST driver-privacy/purge` (`capabilities.zonePurge`): remove what the server already holds inside given zones.
  bool get zonePurge => capabilities.contains('zonePurge');

  /// `GET driver-summary` (`capabilities.driverSummary`).
  bool get driverSummary => capabilities.contains('driverSummary');

  /// The account pages by driver key (`capabilities.driverAccount`): `driver-devices`, `driver-key-reveal`, `driver-key-rotate`,
  /// `driver-drive`, `driver-drive-update`, `driver-drive-delete`, `driver-reports`, `driver-export`.
  bool get driverAccount => capabilities.contains('driverAccount');

  /// `DELETE driver-delete` (`capabilities.driverDelete`): the driver deletes their own key and everything tied to it.
  bool get driverDelete => capabilities.contains('driverDelete');

  /// `GET network-leaderboard` (`capabilities.networkLeaderboard`): the all-regions leaderboard.
  bool get networkLeaderboard => capabilities.contains('networkLeaderboard');

  /// `repeater-reach` accepts `x-driver-key` (`capabilities.reachDriverKey`).
  bool get reachDriverKey => capabilities.contains('reachDriverKey');
  /// `cell-links` accepts `x-driver-key` (`capabilities.cellLinks`): the repeaters heard in one cell.
  bool get cellLinks => capabilities.contains('cellLinks');

  /// `claim-start kind=login` / `claim-complete attest`: claiming a repeater with a successful admin login alone (nothing on
  /// the repeater is changed).
  bool get nodeClaimsLogin => capabilities.contains('nodeClaimsLogin');

  /// Radio claims (`capabilities.nodeClaims`): `claim-start`, `claim-complete`, `claim-status`, `my-radios`, `claim`.
  /// A claim only manages a radio; it never decides whether its data counts.
  bool get nodeClaims => capabilities.contains('nodeClaims');
  /// `repeater-reach` can answer in H3 cells (`res=7..11`): the finest cells the server stores, one per hexagon.
  bool get reachH3 => capabilities.contains('reachH3');
  bool get rfWindow => capabilities.contains('rfWindow');
  bool get snrDaily => capabilities.contains('snrDaily');

  /// ID steps 2 and 3 (`capabilities.radioProof`, advertised only while the server's flag is on; OFF on production at build
  /// 73): radio proof at connect, `person-devices`, `person-notices`, `link-start`. Absent = the app keeps the old flow and
  /// makes none of those calls.
  bool get radioProof => capabilities.contains(kRadioProofCapability);
}

/// The non-empty list of format id strings under [key] of a `capabilities` object; malformed = empty.
List<String> parseCapabilityList(Object? raw, String key) {
  if (raw is! Map) return const [];
  final v = raw[key];
  if (v is! List) return const [];
  return [for (final e in v) if (e is String && e.isNotEmpty && e.length <= 64) e];
}

/// The true flags of a `capabilities` object; anything malformed counts as absent.
Set<String> parseCapabilities(Object? raw) => {
      if (raw is Map)
        for (final e in raw.entries)
          if (e.key is String && e.value == true) e.key as String,
    };

/// One measured coverage cell from `GET /api/cmh/public-coverage` — the same cells the website's `/coverage` map
/// draws, network-wide (every driver, not just this phone). A square or an H3 hexagon depending on
/// [PublicCoverage]'s grid. Mirrors meshcore-insights `CoverageCell` (`src/lib/platform/types.ts`) field for
/// field, minus `sources` (the per-source MeshSonar/MeshMapper split): the source filter is out of scope for this
/// pass, so it's left unparsed rather than modeled unused.
class CoverageCell {
  /// Centre of the cell (a square's centre, or an H3 hexagon's centre).
  final double lat;
  final double lon;
  final int pings;
  final int heard;
  final double? bestSnr;
  final double? medianSnr;
  final int repeaters;
  final String lastAt;

  /// Lower-case H3 hex id, present only on the hexagon grid.
  final String? h3;

  /// Mean noise floor (dBm) of the cell's attempts; null with no readings, absent from servers before migration
  /// 0025.
  final double? noiseFloor;

  /// Coverage v2 (`metric=mean`, res 11): the MEAN SNR of the successful results, how many succeeded / failed, and the band
  /// (0-6, lib/core/coverage_v2.dart). Null on an answer without `metric=mean`.
  final double? snrMean;
  final int? nOk, nFail, band;
  const CoverageCell({
    required this.lat,
    required this.lon,
    required this.pings,
    required this.heard,
    required this.bestSnr,
    required this.medianSnr,
    required this.repeaters,
    required this.lastAt,
    this.h3,
    this.noiseFloor,
    this.snrMean,
    this.nOk,
    this.nFail,
    this.band,
  });

  /// Attempts in the cell: n_ok + n_fail on a v2 answer, else the pings.
  int get attempts => nOk == null ? pings : nOk! + (nFail ?? 0);
}

/// Which grid [PublicCoverage.cells] sit on. Squares were the only grid before the H3 migration (still the
/// fallback for an older server); [res] (7, 8 or 9) and [pending] (pings not yet assigned an H3 id) are only
/// meaningful for the hexagon grid.
enum CoverageGridKind { square, h3 }

class CoverageGrid {
  final CoverageGridKind kind;

  /// Square side in degrees. Always set (even on the hexagon grid, where it mirrors the wire's legacy top-level
  /// `cellDeg`, unused for drawing) so callers never need a null check just to read it.
  final double cellDeg;

  /// H3 resolution; null on the square grid.
  final int? res;

  /// Pings still waiting for an H3 id; 0 on the square grid.
  final int pending;
  const CoverageGrid.square({required this.cellDeg}) : kind = CoverageGridKind.square, res = null, pending = 0;
  const CoverageGrid.h3({required this.res, required this.cellDeg, this.pending = 0}) : kind = CoverageGridKind.h3;
}

/// `GET /api/cmh/public-coverage` (public, no driver key): network-wide measured coverage cells, the same data the
/// website's `/coverage` page renders. The server also sends `totals` (headline stats); not modeled here, nothing
/// in the app reads it yet (the always-on map layer only needs the cells and the grid).
class PublicCoverage {
  final List<CoverageCell> cells;
  final String asOf;
  final CoverageGrid grid;
  const PublicCoverage({required this.cells, required this.asOf, required this.grid});
}

/// What the server's observers made of one uploaded ping (`GET drive-status` item). An observer is a fixed receiver that
/// heard the ping's packet on the air and reported it; `observers` counts distinct ones, `via` names up to three.
class PingObservation {
  final String id;

  /// The observer status code or word as the server sent it (0 DROP, 1 BIDIR, 2 TX, 3 DEAD, 5 RX, 6 DISC, 7 TRACE).
  final Object? status;

  /// The server has stopped waiting for more observer reports for this ping.
  final bool settled;
  final int observers;
  final bool lowConfidence;
  final List<String> via;
  const PingObservation(
      {required this.id, this.status, this.settled = false, this.observers = 0, this.lowConfidence = false, this.via = const []});

  static PingObservation? tryParse(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    final v = j['via'];
    final o = j['observers'];
    return PingObservation(
      id: j['id'] as String,
      status: j['status'],
      settled: j['settled'] == true,
      observers: o is num ? o.toInt() : (o is List ? o.length : 0),
      lowConfidence: j['lowConfidence'] == true,
      via: v is List ? [for (final e in v) if (e is String) e else if (e is Map && e['name'] is String) e['name'] as String] : const [],
    );
  }
}

/// HTTP client for CMAT's MeshSonar endpoints (docs/MESHSONAR_DRIVE_FORMAT.md). Base URL is configurable:
/// any community's server that implements the spec works.
abstract class CmatClient {
  Uri get baseUrl;
  /// `POST driver-request`. [key] is a key this phone made and saved BEFORE the call ([newDriverKey]): a server that knows it
  /// answers with the same driver (a retry, a race or a reinstall never makes a second one); an older server ignores it and
  /// returns a key of its own, which is the one to keep.
  /// [test]: why this phone is a test device (lib/platform/test_device.dart), or null for a real phone.
  Future<KeyRequestResult> requestKey({required String name, String? callsign, String? email, String? key, String? test});
  Future<({DriverKeyStatus status, String display})> status(String driverKey);
  Future<UploadResult> upload(String driverKey, DriveBatch batch);
  Future<List<RepeaterRef>> repeaters(String driverKey);

  /// Files a problem report. [body] is the exact JSON text the person reviewed; it is sent byte for byte.
  Future<ProblemReportResult> reportProblem(String driverKey, String body);

  /// The server's active region and its suggested radio preset (if any). Public: no driver key needed.
  Future<SiteConfig> siteConfig();

  /// Network-wide measured coverage cells (the website's `/coverage` map data). Public: no driver key needed.
  /// [res] (H3 7..11), [since] (only cells measured after it) and [source] (`all`, `meshsonar`, `meshmapper`) are the
  /// website's own layer filters ([until] = coverage as of that instant, exclusive); all optional, the server defaults apply when omitted.
  Future<PublicCoverage> publicCoverage({int? res, DateTime? since, DateTime? until, String? source, String? metric});

  /// Every MeshSonar region this server (or federation) knows about (`GET /api/cmh/regions-index`): code, slug,
  /// name, URL, bbox and boundary — used entirely on-device for live, local region awareness (lib/core/
  /// region_lookup.dart), never to decide a ping's region (the server already does that at upload time
  /// regardless of connectivity). Public: no driver key needed.
  ///
  /// [slugs] asks for just those regions at full outline detail (`?slug=a,b`); without it the whole list comes back with
  /// outlines thinned to about 300 m.
  Future<List<RegionIndexEntry>> regionsIndex({List<String>? slugs});

  /// `DELETE /api/cmh/drive-context?category=<id>` (`capabilities.driveContextErase`): erases the server's copy of one
  /// drive-context category (or `all`) for every drive of this driver. Idempotent. Throws [CmatException].
  Future<ContextEraseResult> deleteDriveContext(String driverKey, String category);

  /// `GET /api/cmh/drive-env?session=<uuid>` (`capabilities.driveEnv`): server-side weather for the driver's own
  /// drive. Throws [CmatException] (404 = the server does not know that drive).
  Future<DriveEnv> driveEnv(String driverKey, String sessionId);

  /// `POST /api/cmh/drive-context` (`capabilities.driveFormats` lists v1.2): context for a drive this driver already
  /// uploaded (per-ping `ctx`, `samples`). Same rules as a v1.2 upload. Throws [CmatException] (404 = the server does
  /// not know that drive).
  Future<ContextUploadResult> uploadDriveContext(String driverKey, DriveContextBatch batch);

  /// `GET /api/cmh/driver-privacy` (`capabilities.driverPrivacy`): this driver's privacy zones and trim distance. Throws
  /// [CmatException] (401 unknown key).
  Future<DriverPrivacy> driverPrivacy(String driverKey) => throw const CmatException('not supported by this client');

  /// `GET /api/cmh/driver-settings` (`capabilities.driverSettings`). Throws [CmatException].
  /// `POST driver-email`: puts [email] on this phone's key so the website offers "Link this phone" when that email signs in.
  Future<void> setDriverEmail(String driverKey, String email) => throw const CmatException('not supported by this client');

  /// `POST driver-link-start` (Dec 21 2026): a 10-minute code made from this phone's key. The app opens [PhoneLinkStart.path] on
  /// the website; whichever account signs in there (email, Apple, Google, Discord or GitHub) takes this phone. 404 = an older
  /// server without it.
  Future<PhoneLinkStart> driverLinkStart(String driverKey) => throw const CmatException('not supported by this client', status: 404);

  Future<DriverSettings> driverSettings(String driverKey) => throw const CmatException('not supported by this client');

  /// `POST /api/cmh/driver-settings`: sends only the fields in [fields] (keys: callsign, display, anonymous,
  /// leaderboardOptIn). The server applies all or none; 409 `needs_account` for a leaderboard change on a key with no account.
  Future<DriverSettings> setDriverSettings(String driverKey, Map<String, Object?> fields) =>
      throw const CmatException('not supported by this client');

  /// `POST /api/cmh/driver-privacy/purge` (`capabilities.zonePurge`): deletes what the server already stored for this person
  /// inside [zones] (or, with [dryRun], only counts it). Irreversible when [dryRun] is false. Throws [CmatException].
  Future<ZonePurgeResult> purgeZones(String driverKey, List<PrivacyZone> zones, {bool dryRun = false}) =>
      throw const CmatException('not supported by this client');

  /// `POST /api/cmh/driver-privacy`: replaces the zones and/or the trim distance. The server validates and rounds; a 400
  /// carries a plain-words `error` naming the zone. Throws [CmatException].
  Future<DriverPrivacy> setDriverPrivacy(String driverKey, {List<PrivacyZone>? zones, int? trimM}) =>
      throw const CmatException('not supported by this client');

  /// `GET /api/cmh/drive-status?session=` with the driver key: for each ping of this driver's own session the server holds,
  /// how many observers heard it. Pings not uploaded yet are simply absent. Throws [CmatException] (403 not an approved
  /// driver, 404 unknown session or an older server). Default: not supported.
  Future<List<PingObservation>> driveStatus(String driverKey, String sessionId) =>
      throw const CmatException('not supported by this client');

  /// `GET /api/cmh/driver-summary` (`capabilities.driverSummary`): the account's history across phones and installs.
  /// Throws [CmatException] (401 unknown key, 403 not allowed with [CmatException.serverStatus], 429 pause).
  Future<DriverSummary> driverSummary(String driverKey) => throw const CmatException('not supported by this client');

  /// `GET driver-devices` (`capabilities.driverAccount`): this key's record, the account's other phones and MeshMapper
  /// forward keys (never a key). Throws [CmatException] (401, 403, 429).
  Future<DriverDevices> driverDevices(String driverKey) => throw const CmatException('not supported by this client');

  /// `POST driver-key-reveal`: the key itself (kind `driver` or `mm`) when the server holds a viewable copy. Rate limited
  /// (10 an hour). Throws [CmatException] (404 not one of this account's live keys, 429).
  Future<RevealedKey> revealKey(String driverKey, {required String kind, required String id}) =>
      throw const CmatException('not supported by this client');

  /// `POST driver-key-rotate`: replaces THIS key by [newKey] (made on the phone, see [newDriverKey]); the old key stops
  /// working at once, the drives stay. Returns the hint (last four characters). Throws [CmatException] (400, 409, 429).
  Future<String> rotateKey(String driverKey, String newKey) => throw const CmatException('not supported by this client');

  /// `GET driver-drive?id=`: a drive of this account with every ping the server holds (owner view, untrimmed).
  Future<ServerDriveDetail> driverDrive(String driverKey, String sessionId) => throw const CmatException('not supported by this client');

  /// `GET driver-drive?id=&part=routes`: where the drive's floods went, by ping. Null from a server that does not know it.
  /// Asked apart from the drive because it takes the server seconds.
  Future<DriveRoutes?> driverDriveRoutes(String driverKey, String sessionId) => throw const CmatException('not supported by this client');

  /// `POST driver-drive-update`: rename ([label], empty clears it) and/or hide from the public maps ([hidden]).
  Future<void> updateServerDrive(String driverKey, String sessionId, {String? label, bool clearLabel = false, bool? hidden}) =>
      throw const CmatException('not supported by this client');

  /// `POST driver-drive-delete`: removes the drive and its pings from the server (not from this phone).
  Future<void> deleteServerDrive(String driverKey, String sessionId) => throw const CmatException('not supported by this client');

  /// `GET driver-reports`: the problem reports this account filed in the last 90 days, newest first.
  Future<List<ReportRow>> driverReports(String driverKey) => throw const CmatException('not supported by this client');

  /// `GET driver-export`: everything the server holds for this account, as the JSON file the server sends.
  Future<List<int>> exportAccount(String driverKey) => throw const CmatException('not supported by this client');

  /// `DELETE driver-delete` (`capabilities.driverDelete`): deletes this driver's key and all its data on the server. A key
  /// the server no longer knows (401) means it is already gone. Throws [CmatException] (401, 429).
  Future<DriverDeleteCounts> deleteDriver(String driverKey) => throw const CmatException('not supported by this client');

  /// `GET /api/cmh/repeater-reach?key=&lat=&lon=` with an approved driver key (`capabilities.reachDriverKey`): where
  /// all MeshSonar drivers (public drives, trimmed) heard one repeater. [lat]/[lon] are the REPEATER's position (never
  /// the phone's). Throws [CmatException] (401 unknown key, 403 not approved, 429 limit). Default: not supported.
  /// [h3] asks for the hexagon shape (`capabilities.reachH3`) at the finest resolution.
  Future<RepeaterReach> repeaterReach(String driverKey, String repeaterKey, {double? lat, double? lon, bool h3 = false}) =>
      throw const CmatException('not supported by this client');

  /// `GET /api/cmh/cell-links?h3=<id>` with an approved driver key (`capabilities.cellLinks`): the repeaters heard in
  /// one coverage cell (public drives, trimmed), with pings and SNR. Throws [CmatException] (401, 403, 429).
  /// Default: not supported.
  Future<CellLinks> cellLinks(String driverKey, String h3) => throw const CmatException('not supported by this client');

  /// `POST /api/cmh/claim-start` (`capabilities.nodeClaims`): asks for a challenge to claim [pubkey] (64 hex, lower
  /// case). kind sign: bytes for the radio to sign (2 min); kind advert: a short code for the repeater's name (15 min).
  /// Throws [CmatException] (409 someone else's pending claim, 400, 401, 403, 429). Default: not supported.
  Future<ClaimChallenge> claimStart(String driverKey, String pubkey, ClaimKind kind) =>
      throw const CmatException('not supported by this client');

  /// `POST /api/cmh/claim-complete` (sign challenges): the 128-hex Ed25519 signature. Throws [CmatException]
  /// (400 malformed, 410 expired or used, 422 signature does not match).
  Future<NodeClaim> claimComplete(String driverKey, String challengeId, String signatureHex) =>
      throw const CmatException('not supported by this client');

  /// `POST /api/cmh/claim-complete` for a login challenge (`capabilities.nodeClaimsLogin`): the app attests that this
  /// phone's radio logged in to the repeater as ADMIN. Nothing about the password is sent. 422 {code: not_admin} when
  /// [isAdmin] is false. Throws [CmatException].
  Future<NodeClaim> claimCompleteLogin(String driverKey, String challengeId,
          {required bool isAdmin, int? firmwareLevel, required DateTime loginAt, required String radioPubKey}) =>
      throw const CmatException('not supported by this client');

  /// `GET /api/cmh/claim-status?challengeId=`: whether the server has seen the code in an advert.
  Future<ClaimStatus> claimStatus(String driverKey, String challengeId) =>
      throw const CmatException('not supported by this client');

  /// `GET /api/cmh/my-radios`: the radios this driver key has claimed.
  Future<List<NodeClaim>> myRadios(String driverKey) => throw const CmatException('not supported by this client');

  /// `DELETE /api/cmh/claim?pubkey=`: gives the radio up (its data stays and keeps counting).
  Future<void> releaseClaim(String driverKey, String pubkey) => throw const CmatException('not supported by this client');

  /// `PATCH /api/cmh/claim`: changes only the keys in [changes] (`displayName`, `positionPublic`, `notes`); a null
  /// value clears that field. Returns the updated claim.
  Future<NodeClaim> updateClaim(String driverKey, String pubkey, Map<String, Object?> changes) =>
      throw const CmatException('not supported by this client');

  // ---------- Master Planner (release 0.38; lib/core/plan_contract.dart). Public, no driver key; the region is this
  // client's server (its Host), never a body field. Throws [CmatException] (400 bad input with a plain-words `error`,
  // 404/501 = this server does not offer it, 429 with `retryAfterSec`, 503 busy) or on a network failure (status null).

  // ---- ID steps 2 and 3 (capabilities.radioProof). Every call is `x-driver-key`; the server answers 404 while its flag is off. ----

  /// `POST radio-proof-start {pubkey}`: the text the connected radio must sign.
  Future<ProofStart> radioProofStart(String driverKey, String pubkey) => throw const CmatException('not supported by this client');

  /// `POST radio-proof-complete {proofId, signature}`. Throws [CmatException] (422 `bad_signature`, 410, 404, 429).
  Future<ProofResult> radioProofComplete(String driverKey, String proofId, String signatureHex) =>
      throw const CmatException('not supported by this client');

  /// `POST radio-proof-decide {proofId, decision: join|take}` after `owned_by_other`. Asking again while `join_pending` is a poll.
  Future<DecideResult> radioProofDecide(String driverKey, String proofId, {required bool join}) =>
      throw const CmatException('not supported by this client');

  /// `GET person-devices`.
  Future<List<PersonDevice>> personDevices(String driverKey) => throw const CmatException('not supported by this client');

  /// `POST person-device-rename {id, name}`; null name = the default name.
  Future<void> renameDevice(String driverKey, String id, String? name) => throw const CmatException('not supported by this client');

  /// `POST person-device-remove {id}`: the device's key is revoked; its drives stay.
  Future<void> removeDevice(String driverKey, String id) => throw const CmatException('not supported by this client');

  /// `POST link-start`: a one-time link to open in the browser to add this device to an account.
  Future<LinkStart> linkStart(String driverKey) => throw const CmatException('not supported by this client');

  /// `GET person-notices`.
  Future<PersonNotices> personNotices(String driverKey) => throw const CmatException('not supported by this client');

  /// `POST person-notice {id, action: read|approve|deny}`.
  Future<void> personNoticeAct(String driverKey, String id, String action) => throw const CmatException('not supported by this client');

  /// `POST person-prefs {askFirst}`.
  Future<bool> setAskFirst(String driverKey, bool askFirst) => throw const CmatException('not supported by this client');

  // ---- ID step 5 (capabilities.radioProof): the person's observers. A fixed observer's name and position use [updateClaim], its release [releaseClaim]. ----

  /// `GET person-observers`: the observers on the account and the offers waiting for a yes or no.
  Future<PersonObservers> personObservers(String driverKey) => throw const CmatException('not supported by this client');

  /// `POST person-observer-offer {key, action: accept|decline}`. Throws [CmatException] (409 code `owned`, 404 `not_found`, 400).
  Future<OfferOutcome> answerObserverOffer(String driverKey, String key, {required bool accept}) =>
      throw const CmatException('not supported by this client');

  /// `POST person-observer-pref {key, showRadioName}`. Throws [CmatException] (404 `not_found`).
  Future<void> setShowRadioName(String driverKey, String key, bool show) => throw const CmatException('not supported by this client');

  /// `POST /api/cmh/plan-link` (`capabilities['plan.link']`): profile, Fresnel clearance, tightest point and metres to
  /// raise, blocking ridge, terrain odds and verdict, and measured evidence for a pair of known nodes.
  Future<PlanLinkResult> planLink(PlanLinkRequest request) => throw const CmatException('not supported by this client');

  /// `POST /api/cmh/plan-verify` (`capabilities['plan.coverage']`): the modelled footprint of one site and what it adds
  /// to today's coverage.
  Future<PlanVerifyResult> planVerify(PlanVerifyRequest request) => throw const CmatException('not supported by this client');

  /// `POST /api/cmh/plan-suggest` (`capabilities['plan.suggest']`): ranked candidate sites for a goal inside a box.
  Future<PlanSuggestResult> planSuggest(PlanSuggestRequest request) => throw const CmatException('not supported by this client');

  /// `POST /api/cmh/plan-reach` (Planner round 6, My spot): the repeaters around one place, each judged by plan-link's
  /// model with the person's end swept 5-100 ft, plus what drives measured near the place.
  Future<PlanReachResult> planReach(PlanReachRequest request) => throw const CmatException('not supported by this client');

  /// `GET /api/cmh/mqtt-presets` (public read, ETag): the MQTT broker presets. [ifNoneMatch] = the ETag of the copy the
  /// app holds; the answer is then [MqttPresetFetch.notModified] when it did not change.
  Future<MqttPresetFetch> mqttPresets({String? ifNoneMatch}) => throw const CmatException('not supported by this client');
}

/// The server's answer to a drive-context erase.
class ContextEraseResult {
  final String category;
  final int sessions;
  final int pings;
  final int samples;
  const ContextEraseResult({required this.category, this.sessions = 0, this.pings = 0, this.samples = 0});
}

enum DriveEnvStatus { ready, pending, disabled, unavailable }

/// One hour of server-side weather for a drive (Open-Meteo, ~5 km model value, not a measurement at the driver).
/// Every value null = the source gave none.
class WeatherSnapshot {
  final DateTime at; // UTC hour
  final double? temperatureC;
  final double? humidityPct;
  final double? dewPointC;

  /// Station (surface) pressure, comparable to the phone barometer.
  final double? pressureHpa;
  final double? precipMm;
  final double? cloudPct;
  final double? windMs;
  final double? windDirDeg;
  const WeatherSnapshot({
    required this.at,
    this.temperatureC,
    this.humidityPct,
    this.dewPointC,
    this.pressureHpa,
    this.precipMm,
    this.cloudPct,
    this.windMs,
    this.windDirDeg,
  });
}

/// `GET drive-env`. [attribution] must be shown wherever the values are shown (CC BY 4.0).
class DriveEnv {
  final String session;
  final DriveEnvStatus status;
  final String attribution;
  final List<WeatherSnapshot> snapshots;
  const DriveEnv({required this.session, required this.status, required this.attribution, this.snapshots = const []});
}

/// The credit line Open-Meteo's licence requires wherever its data is shown (also in About).
const String openMeteoCredit = 'Weather data by Open-Meteo.com (CC BY 4.0)';

/// The server's answer to a filed problem report.
class ProblemReportResult {
  final String id;
  final String? status;
  const ProblemReportResult({required this.id, this.status});
}

class SyncReport {
  final int sessions;
  final int stored;
  final int duplicate;
  final int rejected;

  /// Pings left on the phone this sync because they are inside a privacy zone (never uploaded).
  final int zoneHeld;
  final String? error; // first error, if any session failed

  /// Drive context (Drive Format v1.2), counted separately from pings. Samples: newly stored / already on the server /
  /// refused by the server's validator. Pings: context attached to pings the server already had / pings whose context
  /// the server refused. [contextFallbacks] = drives whose v1.2 upload was refused as a whole and went up as the plain
  /// drive instead (the drive is never lost; its context is tried again next time).
  final int samplesStored;
  final int samplesDuplicate;
  final int samplesRejected;
  final int contextPingsUpdated;
  final int contextRejected;
  final int contextFallbacks;

  /// Set when the server asked the app to slow down (HTTP 429 / 503): seconds to wait, from `Retry-After` or a default.
  final int? retryAfterSec;
  const SyncReport({
    this.sessions = 0,
    this.stored = 0,
    this.duplicate = 0,
    this.rejected = 0,
    this.zoneHeld = 0,
    this.error,
    this.samplesStored = 0,
    this.samplesDuplicate = 0,
    this.samplesRejected = 0,
    this.contextPingsUpdated = 0,
    this.contextRejected = 0,
    this.contextFallbacks = 0,
    this.retryAfterSec,
  });

  /// True when anything about the drive context happened or went wrong in this sync.
  bool get hasContextActivity =>
      samplesStored + samplesDuplicate + samplesRejected + contextPingsUpdated + contextRejected + contextFallbacks > 0;
}

/// Uploads unsynced pings (≤5,000 per request), marks them synced only after the server confirms.
abstract class SyncService {
  Future<SyncReport> syncSession(String sessionId);
  Future<SyncReport> syncAll();
}

/// User settings, persisted as JSON on the device.
class Settings {
  final String serverUrl;
  final String? driverKey;

  /// A replacement key the phone made for `driver-key-rotate` and has not yet confirmed: kept so a lost answer cannot lock
  /// the phone out. Resolved at the next key check (the server knows exactly one of the two keys). Null normally.
  final String? pendingDriverKey;

  /// The key this phone made for its sign-up (`driver-request` with `key`), saved before the request goes out so every
  /// retry sends the same one and the server answers with the same driver. A copy also lives in the Keychain/Keystore
  /// (a reinstall that kept it gets its account back). Kept after the sign-up; cleared when the person removes the key.
  final String? signupKey;
  final DriverKeyStatus keyStatus;
  final String? display;
  final String channel;

  /// "Check every" (Settings > Driving): the shortest gap between two automatic zero-hop checks, one of [turnStops] (30 s to
  /// 2 min). Automatic pings take turns every [pingStepSec]: check, flood, check (Andy 2026-12-20). Ping now works any time.
  final int intervalSec;

  /// Skip an auto-ping if we haven't moved this far since the last one.
  final int minDistanceM;

  /// How long to collect echoes after each ping (4-20 s, default 7). Longer hears more distant repeaters; it also
  /// sets the shortest gap between two pings.
  final int listenWindowSec;

  /// The one antenna setting of MeshSonar 0.3.x. Kept in the file, read-only, to prefill each radio's first
  /// [antennaProfiles] entry; drives no longer use it.
  final Antenna antenna;

  /// How each radio's antenna is set up, keyed by the companion's public key (lower-case hex). Drives use the
  /// connected radio's profile.
  final Map<String, AntennaProfile> antennaProfiles;

  /// Radios (public key) whose antenna question was shown. Closed without an answer, it is not asked again.
  final Set<String> antennaAsked;

  /// Upload the drive when it ends (if the key is approved).
  final bool autoSync;

  /// Create a driver key by itself when this phone has none and the server issues keys openly. Turned off when the
  /// person removes their key, so it never comes back unasked; the request form turns it on again.
  final bool autoKey;

  /// Also upload during a drive, every [syncEveryMin] minutes (needs [autoSync]).
  final bool syncDuringDrive;
  final int syncEveryMin;

  /// Keep a repeater "live" in the heard panel/map for this many pings after it was last heard, then grey it out.
  final int heardHoldPings;

  /// Survey mode (wardriving plan v2): floods also on roads the map already shows, still capped by the region's budget. Off =
  /// Standard. Ignored while [discoveryMode] (Listen only) is on.
  final bool survey;

  /// Automatic #wardriving floods (Andy 2026-12-20: a driver who does not want to flood can turn it off). Off = zero-hop checks
  /// and listening only; Ping now then sends a check too. The region's rules can still forbid floods when this is on.
  final bool floodsOn;

  /// "Flood every" (Settings > Driving): the shortest gap between this driver's automatic floods, one of [turnStops] (default
  /// 30 s = two a minute, the most the server allows: 120 an hour). The region's budget can be slower.
  final int floodEverySec;

  /// The steps "Check every" and "Flood every" offer. Multiples of 30 s so checks and floods keep to their own 15 s turns.
  static const List<int> turnStops = [30, 60, 90, 120];

  /// Automatic pings take turns this far apart: check, 15 s, flood, 15 s, check (Andy 2026-12-20 17:49 UTC).
  static const int pingStepSec = 15;

  /// The nearest of [turnStops] at or above [v] (a saved 45 becomes 60).
  static int snapTurn(int v) => turnStops.firstWhere((t) => t >= v, orElse: () => turnStops.last);

  /// Discovery / listen-only mode: the next drive transmits nothing at all (not even the `MS:<tag>` ping) and only
  /// records what it overhears. Locked while a drive is active (the UI disables the switch rather than silently
  /// ignoring a mid-drive change) — see [WardriveConfig.listenOnly].
  final bool discoveryMode;

  /// The radio's cell type for the battery estimate: false = Li-ion / LiPo (most boards), true = LiFePO4.
  final bool lifepo4;

  /// Region the person picked in the switcher (code, e.g. DAY); null = follow the phone's GPS region.
  final String? regionManual;

  /// Last region the app viewed or detected, so a cold start offline shows it instead of a blank.
  final String? regionLast;

  /// Metric / imperial / auto (phone locale).
  final UnitsPreference units;

  /// 12 / 24-hour clock or the phone's choice; light / dark theme or the phone's (Settings > Units & display, like the site).
  final ClockPreference clock;
  final ThemePreference theme;

  /// Settings > Storage > Tester tools is shown (tap the version in About 7 times; overhaul 12-13).
  final bool testerTools;

  /// Per-quantity exceptions to [units] (distance, speed, height, temperature, pressure); empty = all follow it.
  final UnitOverrides unitOverrides;

  /// Which zone times are shown in: the phone's own (default) or UTC. See lib/core/time_format.dart.
  final TimeZonePreference timeZone;

  /// Share packet headers and radio metrics (never message content) to build the live packet feed. On by default;
  /// this is the opt-out. See lib/core/telemetry.dart.
  final bool telemetryEnabled;

  /// Phone observer location choice (contract section 6): false = "Approximate (~5 km)", the default (each packet carries
  /// the H3 res-7 cell the phone was in); true = "Region only" (no cell). Written only when true.
  final bool telemetryRegionOnly;

  /// Map: write each repeater's name next to its marker (the "Repeater names" map layer). On by default; the layers
  /// sheet switch persists here.
  final bool mapRepeaterLabels;

  /// Which colour set signal strength is drawn in (standard / colour-blind safe / high contrast). Default standard;
  /// written to settings.json only when changed, so an older file reads as standard.
  final ColourPalette colourPalette;

  /// Drive tab base map (lib/core/map_styles.dart id: chart / street / dark / topo). Default chart; written only when changed.
  final String baseMapStyle;

  /// Wardriving feedback when a ping finishes (Settings > Wardriving): a haptic tap (on by default, as before) and a short
  /// sound (off by default). Heard and not heard differ in both. Written only when not the default.
  final bool pingHaptics;
  final bool pingSound;

  /// UI haptics (selection, light, soft, success, warning, error: lib/ui/design/app_haptics.dart). On by default; written
  /// only when switched off. Separate from the ping feedback above.
  final bool haptics;

  /// Drive-context categories (lib/core/data_categories.dart ids) the person switched off. Every category is on by
  /// default (opt-out, Andy Oct 2026), so only the off ones are stored, under `collection_off`; ids this version does
  /// not know are kept as they are (a newer app's choice survives a downgrade). Packet headers stay on
  /// [telemetryEnabled].
  final Set<String> collectionOff;

  /// Whether the collection category [id] is switched on (packet headers: [telemetryEnabled]).
  /// Drive-context categories (or `all`) whose erase on the server was asked for but has not gone through yet (offline,
  /// rate limit). Retried automatically; written only when non-empty so a default settings.json is unchanged.
  final Set<String> contextErasePending;

  /// MQTT feeds to other MeshCore sites (Settings > Observer; lib/core/mqtt_contract.dart), at most [maxMqttSlots], in the
  /// order shown. Every slot is off until turned on; passwords are never here (Keychain). Written only when non-empty.
  final List<MqttSlotSettings> mqttSlots;

  /// How many MQTT feed slots there are.
  static const int maxMqttSlots = 10;

  /// MeshTrack (Settings > MeshTrack and the group list, `meshtrack.*`). Written only when not the default.
  final MeshTrackSettings meshtrack;

  bool collectionOn(String id) => id == 'packet_headers' ? telemetryEnabled : !collectionOff.contains(id);

  /// A copy with category [id] switched [on].
  Settings withCollection(String id, bool on) => id == 'packet_headers'
      ? copyWith(telemetryEnabled: on)
      : copyWith(collectionOff: on ? ({...collectionOff}..remove(id)) : {...collectionOff, id});

  /// Allowed ranges (UI sliders and clamping).
  /// The automatic ping is at least 30 s apart: repeaters answer 4 discovery requests per 2 minutes, shared by everyone
  /// (wardriving plan v2, Level 1 floor). Floods have their own gap, [floodEverySec] (wardrive_engine.dart floodMinGap).
  static const int minIntervalSec = 30, maxIntervalSec = 120;
  static const int minDistance = 15, maxDistance = 500;
  /// Default minimum distance between pings (0.26.1: 100 m held pings back at stops and in slow traffic).
  static const int defaultMinDistance = 15;
  static const int minListenSec = 4, maxListenSec = 20;

  /// The default listen window, seconds: 10, what MeshMapper uses, so the two apps' `heard` compare like for like.
  static const int defaultListenSec = 10;
  static const int minSyncEveryMin = 1, maxSyncEveryMin = 30;

  const Settings({
    this.serverUrl = defaultServerUrl,
    this.driverKey,
    this.pendingDriverKey,
    this.signupKey,
    this.keyStatus = DriverKeyStatus.none,
    this.display,
    this.channel = '#wardriving',
    this.intervalSec = 30,
    this.minDistanceM = defaultMinDistance,
    this.listenWindowSec = defaultListenSec,
    this.antenna = const Antenna(type: 'internal'),
    this.antennaProfiles = const {},
    this.antennaAsked = const {},
    this.autoSync = true,
    this.autoKey = true,
    this.syncDuringDrive = true,
    this.syncEveryMin = 5,
    this.heardHoldPings = 3,
    this.discoveryMode = false,
    this.survey = false,
    this.floodsOn = true,
    this.floodEverySec = 30,
    this.lifepo4 = false,
    this.regionManual,
    this.regionLast,
    this.units = UnitsPreference.auto,
    this.clock = ClockPreference.auto,
    this.theme = ThemePreference.auto,
    this.testerTools = false,
    this.unitOverrides = const UnitOverrides(),
    this.timeZone = TimeZonePreference.phone,
    this.telemetryEnabled = true,
    this.telemetryRegionOnly = false,
    this.mapRepeaterLabels = true,
    this.colourPalette = ColourPalette.standard,
    this.baseMapStyle = 'chart',
    this.pingHaptics = true,
    this.pingSound = false,
    this.haptics = true,
    this.collectionOff = const {},
    this.contextErasePending = const {},
    this.mqttSlots = const [],
    this.meshtrack = const MeshTrackSettings(),
  });

  Settings copyWith({
    String? serverUrl,
    String? driverKey,
    String? pendingDriverKey,
    bool clearPendingKey = false,
    String? signupKey,
    bool clearSignupKey = false,
    DriverKeyStatus? keyStatus,
    String? display,
    String? channel,
    int? intervalSec,
    int? minDistanceM,
    int? listenWindowSec,
    Map<String, AntennaProfile>? antennaProfiles,
    Set<String>? antennaAsked,
    bool? autoSync,
    bool? autoKey,
    bool? syncDuringDrive,
    int? syncEveryMin,
    int? heardHoldPings,
    bool? discoveryMode,
    bool? survey,
    bool? floodsOn,
    int? floodEverySec,
    bool? lifepo4,
    String? regionManual,
    bool clearRegionManual = false,
    String? regionLast,
    UnitsPreference? units,
    ClockPreference? clock,
    ThemePreference? theme,
    bool? testerTools,
    UnitOverrides? unitOverrides,
    TimeZonePreference? timeZone,
    bool? telemetryEnabled,
    bool? telemetryRegionOnly,
    bool? mapRepeaterLabels,
    ColourPalette? colourPalette,
    String? baseMapStyle,
    bool? pingHaptics,
    bool? pingSound,
    bool? haptics,
    Set<String>? collectionOff,
    Set<String>? contextErasePending,
    List<MqttSlotSettings>? mqttSlots,
    MeshTrackSettings? meshtrack,
    bool clearKey = false,
  }) =>
      Settings(
        serverUrl: serverUrl ?? this.serverUrl,
        driverKey: clearKey ? null : (driverKey ?? this.driverKey),
        pendingDriverKey: clearKey || clearPendingKey ? null : (pendingDriverKey ?? this.pendingDriverKey),
        signupKey: clearSignupKey ? null : (signupKey ?? this.signupKey),
        keyStatus: clearKey ? DriverKeyStatus.none : (keyStatus ?? this.keyStatus),
        display: clearKey ? null : (display ?? this.display),
        channel: channel ?? this.channel,
        intervalSec: snapTurn(intervalSec ?? this.intervalSec),
        minDistanceM: minDistanceM ?? this.minDistanceM,
        listenWindowSec: listenWindowSec ?? this.listenWindowSec,
        antenna: antenna, // the 0.3.x setting is read-only: always kept as loaded
        antennaProfiles: antennaProfiles ?? this.antennaProfiles,
        antennaAsked: antennaAsked ?? this.antennaAsked,
        autoSync: autoSync ?? this.autoSync,
        autoKey: autoKey ?? this.autoKey,
        syncDuringDrive: syncDuringDrive ?? this.syncDuringDrive,
        syncEveryMin: syncEveryMin ?? this.syncEveryMin,
        heardHoldPings: heardHoldPings ?? this.heardHoldPings,
        discoveryMode: discoveryMode ?? this.discoveryMode,
        survey: survey ?? this.survey,
        floodsOn: floodsOn ?? this.floodsOn,
        floodEverySec: snapTurn(floodEverySec ?? this.floodEverySec),
        lifepo4: lifepo4 ?? this.lifepo4,
        regionManual: clearRegionManual ? null : (regionManual ?? this.regionManual),
        regionLast: regionLast ?? this.regionLast,
        units: units ?? this.units,
        clock: clock ?? this.clock,
        theme: theme ?? this.theme,
        testerTools: testerTools ?? this.testerTools,
        unitOverrides: unitOverrides ?? this.unitOverrides,
        timeZone: timeZone ?? this.timeZone,
        telemetryEnabled: telemetryEnabled ?? this.telemetryEnabled,
        telemetryRegionOnly: telemetryRegionOnly ?? this.telemetryRegionOnly,
        mapRepeaterLabels: mapRepeaterLabels ?? this.mapRepeaterLabels,
        colourPalette: colourPalette ?? this.colourPalette,
        baseMapStyle: baseMapStyle ?? this.baseMapStyle,
        pingHaptics: pingHaptics ?? this.pingHaptics,
        pingSound: pingSound ?? this.pingSound,
        haptics: haptics ?? this.haptics,
        collectionOff: collectionOff ?? this.collectionOff,
        contextErasePending: contextErasePending ?? this.contextErasePending,
        mqttSlots: mqttSlots == null ? this.mqttSlots : _slotsCapped(mqttSlots),
        meshtrack: meshtrack ?? this.meshtrack,
      );

  Map<String, dynamic> toJson() => {
        'server_url': serverUrl,
        'driver_key': driverKey,
        if (pendingDriverKey != null) 'pending_driver_key': pendingDriverKey,
        if (signupKey != null) 'signup_key': signupKey,
        'key_status': keyStatus.name,
        'display': display,
        'channel': channel,
        'interval_sec': intervalSec,
        'min_distance_m': minDistanceM,
        'min_distance_default': defaultMinDistance, // marks a file written under the 15 m default
        if (listenWindowSec != defaultListenSec) 'listen_window_sec': listenWindowSec,
        'antenna': antenna.toJson(),
        'antenna_profiles': {for (final e in antennaProfiles.entries) e.key: e.value.toJson()},
        if (antennaAsked.isNotEmpty) 'antenna_asked': antennaAsked.toList()..sort(),
        'auto_sync': autoSync,
        'auto_key': autoKey,
        'sync_during_drive': syncDuringDrive,
        'sync_every_min': syncEveryMin,
        'heard_hold_pings': heardHoldPings,
        'discovery_mode': discoveryMode,
        if (survey) 'survey_mode': true,
        if (!floodsOn) 'wardrive_floods': false,
        if (floodEverySec != 30) 'flood_every_sec': floodEverySec,
        if (lifepo4) 'battery_lifepo4': true,
        if (regionManual != null) 'region_manual': regionManual,
        if (regionLast != null) 'region_last': regionLast,
        if (units != UnitsPreference.auto) 'units': units.name,
        if (clock != ClockPreference.auto) 'clock': clock.name,
        if (theme != ThemePreference.auto) 'theme': theme.name,
        if (testerTools) 'tester_tools': true,
        if (!unitOverrides.isEmpty) 'unit_overrides': unitOverrides.toJson(),
        if (timeZone != TimeZonePreference.phone) 'time_zone': timeZone.name,
        if (!telemetryEnabled) 'telemetry_enabled': false,
        if (telemetryRegionOnly) 'telemetry_location': 'region',
        if (!mapRepeaterLabels) 'map_repeater_labels': false,
        if (colourPalette != ColourPalette.standard) 'colour_palette': colourPalette.id,
        if (baseMapStyle != 'chart') 'base_map_style': baseMapStyle,
        if (!pingHaptics) 'ping_haptics': false,
        if (pingSound) 'ping_sound': true,
        if (!haptics) 'haptics': false,
        if (collectionOff.isNotEmpty) 'collection_off': collectionOff.toList()..sort(),
        if (contextErasePending.isNotEmpty) 'context_erase_pending': contextErasePending.toList()..sort(),
        if (mqttSlots.isNotEmpty) 'mqtt_slots': [for (final m in mqttSlots) m.toJson()],
        if (!meshtrack.isDefault) 'meshtrack': meshtrack.toJson(),
      };
  factory Settings.fromJson(Map<String, dynamic> j) => Settings(
        serverUrl: _str(j['server_url']) ?? defaultServerUrl,
        driverKey: _str(j['driver_key']),
        pendingDriverKey: _str(j['pending_driver_key']),
        signupKey: _str(j['signup_key']),
        keyStatus: DriverKeyStatus.values.firstWhere((s) => s.name == j['key_status'], orElse: () => DriverKeyStatus.none),
        display: _str(j['display']),
        channel: _str(j['channel']) ?? '#wardriving',
        // 0 used to mean "manual only"; auto-ping is now always 10–120 s (Ping now still works any time)
        intervalSec: snapTurn((_int(j['interval_sec']) ?? 30).clamp(minIntervalSec, maxIntervalSec)),
        // Files from before 0.26.1 hold the old 100 m default as an explicit value: move it to the new default once.
        minDistanceM: (j['min_distance_default'] == null && _int(j['min_distance_m']) == 100 ? defaultMinDistance : (_int(j['min_distance_m']) ?? defaultMinDistance))
            .clamp(minDistance, maxDistance),
        listenWindowSec: (_int(j['listen_window_sec']) ?? defaultListenSec).clamp(minListenSec, maxListenSec),
        antenna: _antennaFrom(j['antenna']),
        antennaProfiles: _profilesFrom(j['antenna_profiles']),
        antennaAsked: {for (final k in (j['antenna_asked'] is List ? j['antenna_asked'] as List : const [])) if (k is String) k},
        autoSync: j['auto_sync'] is bool ? j['auto_sync'] as bool : true,
        autoKey: j['auto_key'] is bool ? j['auto_key'] as bool : true,
        syncDuringDrive: j['sync_during_drive'] is bool ? j['sync_during_drive'] as bool : true,
        syncEveryMin: (_int(j['sync_every_min']) ?? 5).clamp(minSyncEveryMin, maxSyncEveryMin),
        heardHoldPings: (_int(j['heard_hold_pings']) ?? 3).clamp(1, 20),
        discoveryMode: j['discovery_mode'] is bool ? j['discovery_mode'] as bool : false,
        survey: j['survey_mode'] == true,
        floodsOn: j['wardrive_floods'] != false,
        // 1.0.24 saved "Floods a minute" (1 or 2): one a minute is a flood every 60 s.
        floodEverySec: snapTurn(_int(j['flood_every_sec']) ?? (_int(j['floods_per_minute']) == 1 ? 60 : 30)),
        lifepo4: j['battery_lifepo4'] == true,
        regionManual: _str(j['region_manual']),
        regionLast: _str(j['region_last']),
        units: UnitsPreference.parse(j['units']),
        clock: ClockPreference.parse(j['clock']),
        theme: ThemePreference.parse(j['theme']),
        testerTools: j['tester_tools'] == true,
        unitOverrides: UnitOverrides.fromJson(j['unit_overrides']),
        timeZone: TimeZonePreference.parse(j['time_zone']),
        telemetryEnabled: j['telemetry_enabled'] is bool ? j['telemetry_enabled'] as bool : true,
        telemetryRegionOnly: j['telemetry_location'] == 'region',
        // `home_observer` / `home_antenna` (the Home observer, removed in 0.38) are ignored on read and not written again.
        mapRepeaterLabels: j['map_repeater_labels'] is bool ? j['map_repeater_labels'] as bool : true,
        colourPalette: ColourPalette.parse(j['colour_palette']),
        baseMapStyle: _str(j['base_map_style']) ?? 'chart',
        pingHaptics: j['ping_haptics'] is bool ? j['ping_haptics'] as bool : true,
        pingSound: j['ping_sound'] is bool ? j['ping_sound'] as bool : false,
        haptics: j['haptics'] is bool ? j['haptics'] as bool : true,
        collectionOff: {
          if (j['collection_off'] case final List l)
            for (final v in l)
              if (v is String && v.isNotEmpty) v,
        },
        contextErasePending: {
          if (j['context_erase_pending'] case final List l)
            for (final v in l)
              if (v is String && v.isNotEmpty) v,
        },
        mqttSlots: _slotsCapped([
          if (j['mqtt_slots'] case final List l)
            for (final v in l) ?MqttSlotSettings.tryParse(v),
        ]),
        meshtrack: MeshTrackSettings.fromJson(j['meshtrack']),
      );

  /// Slots with a unique id, at most [maxMqttSlots] (the first ones win).
  static List<MqttSlotSettings> _slotsCapped(List<MqttSlotSettings> slots) {
    final seen = <String>{};
    return List.unmodifiable([
      for (final m in slots)
        if (seen.add(m.id)) m,
    ].take(maxMqttSlots));
  }

  /// A string field; anything else is null so the default applies.
  static String? _str(Object? v) => v is String ? v : null;

  /// Any JSON number (30 or 30.0) as an int; anything else (missing, text, NaN) is null so the default applies.
  static int? _int(Object? v) => (v is num && v.isFinite) ? v.round() : null;

  /// Antenna type is "internal" or "external"; anything older/unknown becomes internal (the default).
  static Antenna _antennaFrom(Object? raw) {
    Antenna a;
    try {
      a = Antenna.fromJson(raw is Map ? raw.cast<String, dynamic>() : const {});
    } catch (_) {
      a = const Antenna(); // odd values in one field never cost the rest of the settings
    }
    final t = a.type == 'external' ? 'external' : 'internal';
    return Antenna(type: t, gainDbi: a.gainDbi, heightM: a.heightM);
  }

  /// Saved radios with lower-case keys; a profile that doesn't parse is dropped on its own.
  static Map<String, AntennaProfile> _profilesFrom(Object? raw) {
    if (raw is! Map) return const {};
    return {
      for (final e in raw.entries)
        if ((e.key, AntennaProfile.tryParse(e.value)) case (final String key, final AntennaProfile p)) key.toLowerCase(): p,
    };
  }
}

/// MeshTrack's stored choices (meshtrack plan 5.7, 7 "Settings"). [groups] is the `meshtrack.groups` list: one JSON object
/// per group as the app wiring writes it (`MtGroupConfig.toJson` plus the wiring's `uid` and `rows`); kept as plain JSON so
/// this file does not depend on the MeshTrack core. Positions are never stored here.
class MeshTrackSettings {
  final List<Map<String, Object?>> groups;

  /// "Position friends see": false = Exact (the default), true = Approximate.
  final bool approximate;

  /// Rate: false = Smart (the default), true = Low traffic.
  final bool lowTraffic;

  /// Answer "Where are you?" while sharing (on by default).
  final bool answerRequests;

  /// The first-share intro was accepted ("Got it").
  final bool introSeen;

  /// Channel ids whose chat shows position messages (channel detail toggle, default off).
  final Set<int> showPositions;

  /// The Drive panel's "New" tag on the MeshTrack row: [MtPanelTag.notYet] until the first drive after the update,
  /// [MtPanelTag.show] from then until the person opens MeshTrack once, then [MtPanelTag.seen] for good.
  final MtPanelTag panelTag;

  const MeshTrackSettings({
    this.groups = const [],
    this.approximate = false,
    this.lowTraffic = false,
    this.answerRequests = true,
    this.introSeen = false,
    this.showPositions = const {},
    this.panelTag = MtPanelTag.notYet,
  });

  bool get isDefault =>
      groups.isEmpty && !approximate && !lowTraffic && answerRequests && !introSeen && showPositions.isEmpty && panelTag == MtPanelTag.notYet;

  MeshTrackSettings copyWith({
    List<Map<String, Object?>>? groups,
    bool? approximate,
    bool? lowTraffic,
    bool? answerRequests,
    bool? introSeen,
    Set<int>? showPositions,
    MtPanelTag? panelTag,
  }) =>
      MeshTrackSettings(
        groups: groups ?? this.groups,
        approximate: approximate ?? this.approximate,
        lowTraffic: lowTraffic ?? this.lowTraffic,
        answerRequests: answerRequests ?? this.answerRequests,
        introSeen: introSeen ?? this.introSeen,
        showPositions: showPositions ?? this.showPositions,
        panelTag: panelTag ?? this.panelTag,
      );

  Map<String, Object?> toJson() => {
        if (groups.isNotEmpty) 'groups': groups,
        if (approximate) 'position': 'approximate',
        if (lowTraffic) 'rate': 'low_traffic',
        if (!answerRequests) 'answer_requests': false,
        if (introSeen) 'intro_seen': true,
        if (showPositions.isNotEmpty) 'show_positions': showPositions.toList()..sort(),
        if (panelTag != MtPanelTag.notYet) 'panel_new': panelTag.name,
      };

  /// Anything odd falls back to the default for that field only.
  factory MeshTrackSettings.fromJson(Object? raw) {
    if (raw is! Map) return const MeshTrackSettings();
    return MeshTrackSettings(
      groups: [
        if (raw['groups'] case final List l)
          for (final g in l)
            if (g is Map) {for (final e in g.entries) '${e.key}': e.value},
      ],
      approximate: raw['position'] == 'approximate',
      lowTraffic: raw['rate'] == 'low_traffic',
      answerRequests: raw['answer_requests'] != false,
      introSeen: raw['intro_seen'] == true,
      showPositions: {
        if (raw['show_positions'] case final List l)
          for (final v in l)
            if (v is int) v,
      },
      panelTag: MtPanelTag.values.where((t) => t != MtPanelTag.notYet && t.name == raw['panel_new']).firstOrNull ?? MtPanelTag.notYet,
    );
  }
}

/// The Drive panel's once-per-install "New" tag on the MeshTrack row ([MeshTrackSettings.panelTag]).
enum MtPanelTag { notYet, show, seen }

/// The settings file exists but cannot be read right now (locked phone, I/O error). Not the same as "no settings yet".
class SettingsUnreadable implements Exception {
  final String message;
  const SettingsUnreadable(this.message);
  @override
  String toString() => 'Settings unreadable: $message';
}

abstract class SettingsStore {
  /// Throws [SettingsUnreadable] when the file is there but cannot be read; a missing file is plain defaults.
  Future<Settings> load();
  Future<void> save(Settings settings);
}

/// The answer of `driver-link-start`: open [path] on the website to link this phone to whichever account signs in there.
class PhoneLinkStart {
  final String code;
  final String path;
  final DateTime? expiresAt;
  const PhoneLinkStart({required this.code, required this.path, this.expiresAt});

  /// Throws [FormatException] unless the path is a page on the same site (starts with one "/").
  factory PhoneLinkStart.parse(Object? j) {
    if (j is! Map) throw const FormatException('not an object');
    final code = j['code'];
    final path = j['path'];
    if (code is! String || code.isEmpty || path is! String || !path.startsWith('/') || path.startsWith('//')) {
      throw const FormatException('no code or path');
    }
    final exp = j['expiresAt'];
    return PhoneLinkStart(code: code, path: path, expiresAt: exp is String ? DateTime.tryParse(exp) : null);
  }
}
