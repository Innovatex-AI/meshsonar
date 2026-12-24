// HTTP for tests that work the real app against the real server: reads go through, every other request is refused with
// 503 before it leaves the phone and noted in [refused].
import 'dart:async';
import 'dart:convert';
import 'dart:io';

class ReadOnlyHttp extends HttpOverrides {
  final List<String> refused;

  /// A made-up account, answered here: with this on, every request about an account (making it, reading it, deleting it)
  /// gets an answer on the phone and never reaches the server, so the walk can press "Delete my account" too.
  static bool madeUpAccount = false;
  ReadOnlyHttp(this.refused);
  @override
  HttpClient createHttpClient(SecurityContext? context) => _ReadOnlyClient(super.createHttpClient(context), refused);
}

final _asks = RegExp(r'^/api/cmh/plan-(reach|link|verify|suggest)$');

final _account = RegExp(r'/(driver-[\w-]+(/\w+)?|telemetry|drive-context|observer-[\w-]+|observations|person-[\w-]+)$');

/// What the made-up account answers.
Map<String, Object?> _made(String method, String path) {
  final name = path.split('/').last;
  return switch (name) {
    'driver-request' => {'driverId': 'made-up', 'status': 'approved', 'display': 'Test driver', 'existing': false},
    'driver-status' => {'status': 'approved', 'display': 'Test driver'},
    'driver-delete' => {'deleted': {'sessions': 2, 'pings': 40, 'samples': 0, 'reports': 1, 'telemetry': 0, 'weather': 0}},
    'driver-devices' => {'devices': <Object?>[]},
    _ => {'ok': true, 'deleted': <String, Object?>{}},
  };
}

class _MadeResponse extends Stream<List<int>> implements HttpClientResponse {
  final List<int> _body;
  _MadeResponse(this._body);
  @override
  int get statusCode => 200;
  @override
  String get reasonPhrase => 'OK';
  @override
  int get contentLength => _body.length;
  @override
  bool get isRedirect => false;
  @override
  bool get persistentConnection => false;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;
  @override
  HttpHeaders get headers => _MadeHeaders();
  @override
  StreamSubscription<List<int>> listen(void Function(List<int>)? onData, {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      Stream<List<int>>.value(_body).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _MadeHeaders implements HttpHeaders {
  @override
  void forEach(void Function(String name, List<String> values) action) => action('content-type', ['application/json']);
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _MadeRequest implements HttpClientRequest {
  @override
  final String method;
  @override
  final Uri uri;
  _MadeRequest(this.method, this.uri);
  @override
  bool followRedirects = true;
  @override
  int maxRedirects = 5, contentLength = -1;
  @override
  bool persistentConnection = false, bufferOutput = true;
  @override
  Encoding encoding = utf8;
  @override
  HttpHeaders get headers => _MadeHeaders();
  @override
  void add(List<int> data) {}
  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.drain<void>();
  @override
  Future<void> flush() async {}
  @override
  Future<HttpClientResponse> close() async => _MadeResponse(utf8.encode(jsonEncode(_made(method, uri.path))));
  @override
  Future<HttpClientResponse> get done => close();
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _ReadOnlyClient implements HttpClient {
  final HttpClient _in;
  final List<String> _refused;
  _ReadOnlyClient(this._in, this._refused);

  Future<HttpClientRequest> _open(String method, Uri url) {
    final m = method.toUpperCase();
    if (ReadOnlyHttp.madeUpAccount && _account.hasMatch(url.path)) return Future.value(_MadeRequest(m, url));
    // The planner's questions are POSTs that only work out an answer; nobody's data changes.
    if (m == 'GET' || m == 'HEAD' || (m == 'POST' && _asks.hasMatch(url.path))) return _in.openUrl(method, url);
    _refused.add('$m ${url.path}');
    throw const SocketException('This walk only reads');
  }

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _open(method, url);
  @override
  Future<HttpClientRequest> open(String method, String host, int port, String path) async => _open(method, Uri(scheme: 'http', host: host, port: port, path: path));
  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
  @override
  Future<HttpClientRequest> headUrl(Uri url) => openUrl('HEAD', url);
  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) => openUrl('PATCH', url);
  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => openUrl('DELETE', url);
  @override
  Future<HttpClientRequest> get(String host, int port, String path) => open('GET', host, port, path);
  @override
  Future<HttpClientRequest> head(String host, int port, String path) => open('HEAD', host, port, path);
  @override
  Future<HttpClientRequest> post(String host, int port, String path) => open('POST', host, port, path);
  @override
  Future<HttpClientRequest> put(String host, int port, String path) => open('PUT', host, port, path);
  @override
  Future<HttpClientRequest> patch(String host, int port, String path) => open('PATCH', host, port, path);
  @override
  Future<HttpClientRequest> delete(String host, int port, String path) => open('DELETE', host, port, path);

  @override
  bool get autoUncompress => _in.autoUncompress;
  @override
  set autoUncompress(bool v) => _in.autoUncompress = v;
  @override
  Duration? get connectionTimeout => _in.connectionTimeout;
  @override
  set connectionTimeout(Duration? v) => _in.connectionTimeout = v;
  @override
  Duration get idleTimeout => _in.idleTimeout;
  @override
  set idleTimeout(Duration v) => _in.idleTimeout = v;
  @override
  int? get maxConnectionsPerHost => _in.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? v) => _in.maxConnectionsPerHost = v;
  @override
  String? get userAgent => _in.userAgent;
  @override
  set userAgent(String? v) => _in.userAgent = v;
  @override
  void addCredentials(Uri url, String realm, HttpClientCredentials credentials) => _in.addCredentials(url, realm, credentials);
  @override
  void addProxyCredentials(String host, int port, String realm, HttpClientCredentials credentials) => _in.addProxyCredentials(host, port, realm, credentials);
  @override
  set authenticate(Future<bool> Function(Uri url, String scheme, String? realm)? f) => _in.authenticate = f;
  @override
  set authenticateProxy(Future<bool> Function(String host, int port, String scheme, String? realm)? f) => _in.authenticateProxy = f;
  @override
  set badCertificateCallback(bool Function(X509Certificate cert, String host, int port)? callback) => _in.badCertificateCallback = callback;
  @override
  set connectionFactory(Future<ConnectionTask<Socket>> Function(Uri url, String? proxyHost, int? proxyPort)? f) => _in.connectionFactory = f;
  @override
  set findProxy(String Function(Uri url)? f) => _in.findProxy = f;
  @override
  set keyLog(Function(String line)? callback) => _in.keyLog = callback;
  @override
  void close({bool force = false}) => _in.close(force: force);
}
