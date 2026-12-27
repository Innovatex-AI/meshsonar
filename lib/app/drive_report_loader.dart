// Reads one drive for its report: from this phone, from the server, or both. The phone's copy comes first, so the report
// opens at once and works without a connection. The server's answer then adds names, weather and new map cells, and its
// second answer the routes of the floods (lib/core/report/report_source.dart puts them together).
import '../core/api.dart';
import '../core/drive_context.dart';
import '../core/driver_account.dart';
import '../core/model.dart';
import '../core/report/report_model.dart';
import '../core/report/report_source.dart';
import 'app_state.dart';
import 'drive_context_hook.dart' show contextLedgerOf;

typedef LocalDrive = ({
  DriveSession session,
  List<DrivePing> pings,
  Map<String, double> altM,
  List<DriveSample> samples,
  SessionContext? context,
  List<EarlierDrive> earlier,
});

/// Every ping of a drive on this phone, with the nearby checks nobody answered when the store keeps them.
Future<List<DrivePing>> allPingsOf(DriveStore store, String id) => switch (store) { final AllPings s => s.allPings(id), _ => store.pings(id) };

/// The drive as this phone recorded it; null when it is not on this phone.
Future<LocalDrive?> readLocalDrive(AppState s, String id) async {
  final store = s.services.store, session = await store.session(id);
  if (session == null) return null;
  final ledger = contextLedgerOf(s.services);
  Future<T?> quiet<T>(Future<T>? f) async {
    try {
      return await f;
    } catch (_) {
      return null; // what the drive recorded beside its pings is extra: the report leaves those lines out
    }
  }

  final contexts = await quiet(ledger?.pingContexts(id)) ?? const <String, PingContext>{};
  return (
    session: session,
    pings: await allPingsOf(store, id),
    altM: {for (final e in contexts.entries) if (e.value.altM != null) e.key: e.value.altM!},
    samples: await quiet(ledger?.samples(id)) ?? const <DriveSample>[],
    context: await quiet(ledger?.sessionContext(id)),
    earlier: earlierOnPhone(await store.sessions(), session.startedAt),
  );
}

/// What the report knows so far. It grows: the phone's copy, the server's, the routes.
class DriveReportSource {
  final LocalDrive? local;
  final ServerDriveDetail? server;

  /// Null until the server has answered; `ready` false when it holds no packets of these floods.
  final DriveRoutes? routes;
  final RoutesState routesState;
  const DriveReportSource({this.local, this.server, this.routes, this.routesState = RoutesState.unavailable});

  ReportData? data(AppState s) => local == null && server == null ? null : reportDataOf(lookup: s.lookup, local: local, server: server, routes: routes);
  String? get label => local?.session.label ?? server?.drive.label;
  DateTime? get startedAt => local?.session.startedAt ?? server?.drive.startedAt;
}

enum RoutesState {
  /// No account on this phone, an older server, or a drive that was never sent.
  unavailable,
  loading,
  failed,
  ready,
}

/// Neither this phone nor the server has the drive.
class DriveGone implements Exception {
  const DriveGone();
}

/// Reads drive [id] and calls [on] each time more is known. Fails only when nothing at all can be shown.
Future<void> loadDriveReport(AppState s, String id, void Function(DriveReportSource x) on) async {
  final local = await readLocalDrive(s, id);
  // A practice drive never leaves the phone, so the server is not asked about it.
  final ask = s.accountAvailable && local?.session.isSimulated != true;
  if (local != null) on(DriveReportSource(local: local, routesState: ask ? RoutesState.loading : RoutesState.unavailable));
  if (!ask) {
    if (local == null) throw const DriveGone();
    return;
  }
  final ServerDriveDetail server;
  try {
    server = await s.loadServerDrive(id);
  } catch (e) {
    final gone = e is CmatException && e.status == 404;
    if (local == null) throw gone ? const DriveGone() : e;
    on(DriveReportSource(local: local, routesState: gone ? RoutesState.unavailable : RoutesState.failed)); // not sent yet, or no connection
    return;
  }
  // An older server sends no details, and then it does not know the routes either.
  if (server.details == null || !server.pings.any((p) => p.flood)) {
    on(DriveReportSource(local: local, server: server));
    return;
  }
  on(DriveReportSource(local: local, server: server, routesState: RoutesState.loading));
  try {
    final routes = await s.loadServerDriveRoutes(id);
    on(DriveReportSource(local: local, server: server, routes: routes, routesState: routes == null ? RoutesState.unavailable : RoutesState.ready));
  } catch (_) {
    on(DriveReportSource(local: local, server: server, routesState: RoutesState.failed));
  }
}
