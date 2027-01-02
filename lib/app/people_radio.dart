// The people records and the heard list of a radio with MeshSonar Firmware, for lib/chat/people.dart: the radio's own API
// over the Bluetooth link, and over Wi-Fi when that is already paired and the link cannot.
import '../chat/models.dart' show ContactType;
import '../chat/people.dart';
import '../core/msradio/msradio.dart';
import '../radio/companion_link.dart' show MeshCoreCompanionLink;

class MsPeopleRadio implements PeopleRadio {
  final MsRadioApi? Function() api;

  /// The link said it does not know these requests at all.
  final bool Function() refused;

  /// The same radio over Wi-Fi, when this app is paired with it.
  final MsRadioApi? Function()? wifi;
  MsPeopleRadio({required this.api, required this.refused, this.wifi});

  /// Null for a radio without MeshSonar Firmware: it keeps no such records.
  static MsPeopleRadio? of(Object? link, {MsRadioApi? Function()? wifi}) {
    if (link is! MeshCoreCompanionLink || !link.radioCaps.isMeshSonar) return null;
    final bt = link.settingsApi;
    final api = MsRadioApi(baseUrl: MsBtClient.base, client: MsBtClient(() => link.isConnected ? bt : null), timeout: const Duration(seconds: 40));
    return MsPeopleRadio(api: () => api, refused: () => bt.refused, wifi: wifi);
  }

  Future<T> _run<T>(Future<T> Function(MsRadioApi a) call) async {
    final a = api();
    if (a == null) throw StateError('radio disconnected');
    try {
      return await call(a);
    } on MsRadioError catch (e) {
      if (e.kind == MsErrorKind.notFound) throw const PeopleUnsupported();
      if (!refused()) rethrow;
    }
    final w = wifi?.call();
    if (w == null) throw const PeopleUnsupported();
    try {
      return await call(w);
    } on MsRadioError catch (e) {
      if (e.kind == MsErrorKind.notFound) throw const PeopleUnsupported();
      rethrow;
    }
  }

  static RadioPerson _person(MsPerson p) => RadioPerson(key12: p.key12, nick: p.nick, note: p.note, blocked: p.blocked);

  @override
  Future<List<RadioPerson>> people() async => [for (final p in await _run((a) => a.people())) _person(p)];

  @override
  Future<RadioPerson> savePerson(String key, {String? nick, String? note, bool? blocked}) async =>
      _person(await _run((a) => a.savePerson(key, nick: nick, note: note, blocked: blocked)));

  @override
  Future<List<RadioHeard>> heard({String? name}) async => [
        for (final h in await _run((a) => a.heard(name: name)))
          RadioHeard(
              publicKey: h.key,
              name: h.name,
              type: ContactType.fromCode(h.type),
              lastSecs: h.last,
              hops: h.hops,
              lat: h.lat,
              lon: h.lon,
              isContact: h.contact),
      ];
}
