// No upstream file: the client part of golang.org/x/crypto/acme (RFC 8555) that PocketBase uses through autocert.
// Only the http-01 challenge: Dox has no way to answer the tls-alpn-01 one, which Go tries first.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;

import '../security/jwt_keys.dart';
import 'x509.dart';

const String letsEncryptURL = 'https://acme-v02.api.letsencrypt.org/directory';

class AcmeError implements Exception {
  const AcmeError(this.message, {this.type = '', this.name = ''});

  final String message;

  /// The last part of the type of the server, eg. "rateLimited".
  final String type;

  /// The host name that the server could not verify, if that is the reason.
  final String name;

  @override
  String toString() => 'acme: $message${type == '' ? '' : ' ($type)'}';
}

typedef _Answer = ({int status, HttpHeaders headers, String body});

class AcmeClient {
  AcmeClient(this.directoryURL, this.accountKey);

  final String directoryURL;
  final BigInt accountKey;

  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 30)
    ..userAgent = 'pocketdox';

  late final Map<String, Object?> _directory;
  String _account = '';
  final List<String> _nonces = <String>[];

  late final Map<String, String> _jwk = () {
    final (List<int> x, List<int> y) = ecPublicKey(accountKey);
    // (the names must be in this order for the thumbprint)
    return <String, String>{'crv': 'P-256', 'kty': 'EC', 'x': _encode(x), 'y': _encode(y)};
  }();

  /// Gets a certificate chain (PEM) of [names] for [certificateKey].
  ///
  /// The server asks each name on port 80 for /.well-known/acme-challenge/TOKEN. The answer must be the text that
  /// [publish] gets.
  Future<String> obtain(
    List<String> names,
    BigInt certificateKey, {
    required void Function(String token, String answer) publish,
  }) async {
    _directory = _json(await _request('GET', directoryURL));
    final _Answer account = await _post(_url('newAccount'), <String, Object?>{'termsOfServiceAgreed': true});
    _account = account.headers.value('location') ?? (throw const AcmeError('the server gave no account'));

    final _Answer created = await _post(_url('newOrder'), <String, Object?>{
      'identifiers': <Object?>[
        for (final String n in names) <String, String>{'type': 'dns', 'value': n},
      ],
    });
    final String orderURL = created.headers.value('location') ?? (throw const AcmeError('the server gave no order'));
    Map<String, Object?> order = _json(created);

    for (final Object? url in order['authorizations'] as List<Object?>? ?? const <Object?>[]) {
      await _authorize('$url', publish);
    }

    order = await _poll(orderURL, const <String>{'pending'});
    if (order['status'] == 'ready') {
      await _post('${order['finalize']}', <String, Object?>{
        'csr': _encode(createCertificateRequest(names, certificateKey)),
      });
      order = await _poll(orderURL, const <String>{'pending', 'ready', 'processing'});
    }
    if (order['status'] != 'valid') throw AcmeError('the order is ${order['status']}: ${_detail(order['error'])}');
    return (await _post('${order['certificate']}', null)).body;
  }

  void close() => _http.close(force: true);

  Future<void> _authorize(String url, void Function(String token, String answer) publish) async {
    Map<String, Object?> authorization = _json(await _post(url, null));
    final String name = '${(authorization['identifier'] as Map<String, Object?>?)?['value']}';
    if (authorization['status'] == 'valid') return;

    Map<String, Object?>? http01() {
      for (final Object? c in authorization['challenges'] as List<Object?>? ?? const <Object?>[]) {
        if (c is Map<String, Object?> && c['type'] == 'http-01') return c;
      }
      return null;
    }

    final Map<String, Object?> challenge =
        http01() ?? (throw AcmeError('the server has no http-01 challenge for $name', name: name));
    final String token = '${challenge['token']}';
    publish(token, '$token.${_encode(sha256.convert(utf8.encode(jsonEncode(_jwk))).bytes)}');
    await _post('${challenge['url']}', const <String, Object?>{});

    authorization = await _poll(url, const <String>{'pending', 'processing'});
    if (authorization['status'] != 'valid') {
      throw AcmeError('$name could not be verified: ${_detail(http01()?['error'])}', name: name);
    }
  }

  /// Asks for [url] until its status is not in [waiting] any more.
  Future<Map<String, Object?>> _poll(String url, Set<String> waiting) async {
    final Stopwatch w = Stopwatch()..start();
    for (int attempt = 0; ; attempt++) {
      final _Answer a = await _post(url, null);
      final Map<String, Object?> data = _json(a);
      if (!waiting.contains(data['status'])) return data;
      if (w.elapsed > const Duration(minutes: 5)) throw const AcmeError('the server took too long');
      final int? seconds = int.tryParse(a.headers.value('retry-after') ?? '');
      await Future<void>.delayed(
        seconds != null ? Duration(seconds: seconds.clamp(1, 60)) : Duration(milliseconds: 250 << attempt.clamp(0, 5)),
      );
    }
  }

  String _url(String name) => _directory[name] as String? ?? (throw AcmeError('the server has no $name'));

  /// A signed request. Without a [payload] it only reads [url].
  Future<_Answer> _post(String url, Map<String, Object?>? payload) async {
    for (int attempt = 1; ; attempt++) {
      if (_nonces.isEmpty) await _request('HEAD', _url('newNonce'));
      if (_nonces.isEmpty) throw const AcmeError('the server gave no nonce');
      final String protected = _encodeJson(<String, Object?>{
        'alg': 'ES256',
        if (_account == '') 'jwk': _jwk else 'kid': _account,
        'nonce': _nonces.removeLast(),
        'url': url,
      });
      final String body = payload == null ? '' : _encodeJson(payload);
      final (BigInt r, BigInt s) = signECDSA(ascii.encode('$protected.$body'), accountKey);
      try {
        return await _request(
          'POST',
          url,
          jsonEncode(<String, String>{
            'protected': protected,
            'payload': body,
            'signature': _encode(<int>[...bigIntToBytes(r, 32), ...bigIntToBytes(s, 32)]),
          }),
        );
      } on AcmeError catch (e) {
        // RFC 8555, section 6.5: try again with the new nonce of this answer
        if (e.type != 'badNonce' || attempt == 5) rethrow;
      }
    }
  }

  Future<_Answer> _request(String method, String url, [String? body]) =>
      _send(method, url, body).timeout(const Duration(seconds: 60));

  Future<_Answer> _send(String method, String url, String? body) async {
    final HttpClientRequest req = await _http.openUrl(method, Uri.parse(url));
    if (body != null) {
      req.headers.set('content-type', 'application/jose+json');
      req.write(body);
    }
    final HttpClientResponse res = await req.close();
    final String text = await res.transform(utf8.decoder).join();
    final String? nonce = res.headers.value('replay-nonce');
    if (nonce != null) _nonces.add(nonce);
    if (res.statusCode >= 400) {
      Object? problem;
      try {
        problem = jsonDecode(text);
      } on FormatException {
        // the status is enough
      }
      final String type = problem is Map<String, Object?> ? '${problem['type'] ?? ''}'.split(':').last : '';
      throw AcmeError('$method $url: ${res.statusCode} ${_detail(problem)}', type: type);
    }
    return (status: res.statusCode, headers: res.headers, body: text);
  }
}

String _detail(Object? problem) => problem is Map<String, Object?> ? '${problem['detail'] ?? ''}' : '';

Map<String, Object?> _json(_Answer a) {
  try {
    if (jsonDecode(a.body) case final Map<String, Object?> data) return data;
  } on FormatException {
    // see below
  }
  throw const AcmeError('the server gave no valid JSON');
}

String _encode(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

String _encodeJson(Map<String, Object?> data) => _encode(utf8.encode(jsonEncode(data)));
