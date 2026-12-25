// The MeshSonar radio API (ms_api.dart) carried over Bluetooth: an http client whose requests go to the connected radio as
// companion frames (lib/radio/radio_bt_api.dart), so every screen reads and writes the same way with no Wi-Fi. Files (map
// packs, firmware, the log) do not go this way: the Bluetooth transfer page sends them (radio_file_transfer.dart).
import 'package:http/http.dart' as http;

import '../../radio/radio_bt_api.dart';
import 'ms_api.dart' show kMsApiPrefix;

class MsBtClient extends http.BaseClient {
  /// The link to the radio as it is now: a new one after every reconnect, null while the radio is away.
  final RadioBtApi? Function() link;
  MsBtClient(this.link);

  /// The base address of the requests; only its path is used.
  static final Uri base = Uri.parse('http://bluetooth');

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final u = request.url;
    if (request is! http.Request || !u.path.startsWith('$kMsApiPrefix/')) {
      throw http.ClientException('files go over the Bluetooth transfer page', u);
    }
    final api = link();
    if (api == null) throw http.ClientException('radio disconnected', u);
    try {
      final path = u.path.substring(kMsApiPrefix.length);
      final (status, body) = await api.call(request.method, u.hasQuery ? '$path?${u.query}' : path, request.body);
      return http.StreamedResponse(Stream.value(body), status, contentLength: body.length, request: request);
    } on RadioBtApiRefused {
      throw http.ClientException('this radio has no settings over Bluetooth', u);
    } on StateError {
      throw http.ClientException('radio disconnected', u);
    }
  }
}
