// Dart only: the parts of golang.org/x/oauth2 that PocketBase uses.
import 'dart:convert';
import 'dart:typed_data';

import '../cast.dart';
import '../errors.dart';
import '../http_client.dart';

/// How long one request to a provider can wait for data.
const Duration requestTimeout = Duration(seconds: 30);

/// An additional parameter for an authorization or token request.
typedef AuthCodeOption = MapEntry<String, String>;

const AuthCodeOption accessTypeOnline = AuthCodeOption('access_type', 'online');
const AuthCodeOption accessTypeOffline = AuthCodeOption('access_type', 'offline');
const AuthCodeOption approvalForce = AuthCodeOption('prompt', 'consent');

AuthCodeOption setAuthURLParam(String key, String value) => AuthCodeOption(key, value);

/// Token represents the credentials used to authorize
/// the requests to access protected resources on the OAuth 2.0
/// provider's backend.
class Token {
  Token({
    this.accessToken = '',
    this.tokenType = '',
    this.refreshToken = '',
    this.expiry,
    this.expiresIn = 0,
    this._raw = const <String, Object?>{},
  }) : _isForm = false;

  Token._form(Map<String, String> values, this.expiry)
    : accessToken = values['access_token'] ?? '',
      tokenType = values['token_type'] ?? '',
      refreshToken = values['refresh_token'] ?? '',
      expiresIn = 0,
      _raw = values,
      _isForm = true;

  String accessToken;
  String tokenType;
  String refreshToken;

  /// Null when the token never expires.
  DateTime? expiry;
  int expiresIn;

  final Map<String, Object?> _raw;
  final bool _isForm;

  /// Type returns t.TokenType if non-empty, else "Bearer".
  String type() => switch (tokenType.toLowerCase()) {
    '' || 'bearer' => 'Bearer',
    'mac' => 'MAC',
    'basic' => 'Basic',
    _ => tokenType,
  };

  /// Extra returns an extra field.
  /// Extra fields are key-value pairs returned by the server as a
  /// part of the token retrieval response.
  Object? extra(String key) {
    final Object? v = _raw[key];
    if (!_isForm) return v;
    final String s = (v as String?) ?? '';
    final String trimmed = s.trim();
    return parseInt(trimmed) ?? ('.'.allMatches(trimmed).length == 1 ? parseFloat(trimmed) : null) ?? s;
  }

  /// Valid reports whether t is non-nil, has an AccessToken, and is not expired.
  bool valid() =>
      accessToken != '' && (expiry == null || !expiry!.isBefore(DateTime.now().add(const Duration(seconds: 10))));

  Map<String, Object?> toJson() => <String, Object?>{
    'access_token': accessToken,
    if (tokenType != '') 'token_type': tokenType,
    if (refreshToken != '') 'refresh_token': refreshToken,
    if (expiry != null) 'expiry': expiry!.toUtc().toIso8601String(),
    if (expiresIn != 0) 'expires_in': expiresIn,
  };
}

/// RetrieveException is the error returned when the token endpoint returns a
/// non-2XX HTTP status code or populates RFC 6749's 'error' parameter.
class RetrieveException implements Exception {
  const RetrieveException(
    this.statusCode,
    this.body, {
    this.errorCode = '',
    this.errorDescription = '',
    this.errorURI = '',
  });

  final int statusCode;
  final String body;
  final String errorCode;
  final String errorDescription;
  final String errorURI;

  @override
  String toString() => errorCode == ''
      ? 'oauth2: cannot fetch token: $statusCode\nResponse: $body'
      : 'oauth2: ${<String>[errorCode, errorDescription, errorURI].where((String s) => s != '').map(goQuote).join(' ')}';
}

/// Config describes a typical 3-legged OAuth2 flow, with both the
/// client application information and the server's endpoint URLs.
class Config {
  const Config({
    this.clientID = '',
    this.clientSecret = '',
    this.redirectURL = '',
    this.authURL = '',
    this.tokenURL = '',
    this.scopes = const <String>[],
    this.httpClient,
  });

  final String clientID;
  final String clientSecret;
  final String redirectURL;
  final String authURL;
  final String tokenURL;
  final List<String> scopes;

  /// The client for the requests; [defaultClient] when null.
  final HTTPClient? httpClient;

  /// AuthCodeURL returns a URL to OAuth 2.0 provider's consent page
  /// that asks for permissions for the required scopes explicitly.
  String authCodeURL(String state, [List<AuthCodeOption> opts = const <AuthCodeOption>[]]) {
    final String query = _encode(<String, String>{
      'response_type': 'code',
      'client_id': clientID,
      if (redirectURL != '') 'redirect_uri': redirectURL,
      if (scopes.isNotEmpty) 'scope': scopes.join(' '),
      if (state != '') 'state': state,
      for (final AuthCodeOption o in opts) o.key: o.value,
    });
    return '$authURL${authURL.contains('?') ? '&' : '?'}$query';
  }

  /// Exchange converts an authorization code into a token.
  Future<Token> exchange(String code, [List<AuthCodeOption> opts = const <AuthCodeOption>[]]) =>
      _retrieveToken(<String, String>{
        'grant_type': 'authorization_code',
        'code': code,
        if (redirectURL != '') 'redirect_uri': redirectURL,
        for (final AuthCodeOption o in opts) o.key: o.value,
      });

  /// Client returns an HTTP client using the provided token.
  /// The token will auto-refresh as necessary.
  HTTPClient client(Token token) => _TokenClient(this, token);

  Future<Token> _refresh(Token token) async {
    if (token.refreshToken == '') {
      throw const MessageException('oauth2: token expired and refresh token is not set');
    }
    final Token t = await _retrieveToken(<String, String>{
      'grant_type': 'refresh_token',
      'refresh_token': token.refreshToken,
    });
    if (t.refreshToken == '') t.refreshToken = token.refreshToken;
    return t;
  }

  /// There is no standard for how the client credentials are sent, so
  /// first the header is tried and then the body (like in Go).
  Future<Token> _retrieveToken(Map<String, String> values) async {
    try {
      return await _roundTrip(values, <String, String>{
        'authorization': 'Basic ${base64.encode(ascii.encode('${_escape(clientID)}:${_escape(clientSecret)}'))}',
      });
    } on Exception {
      return _roundTrip(<String, String>{
        ...values,
        if (clientID != '') 'client_id': clientID,
        if (clientSecret != '') 'client_secret': clientSecret,
      }, const <String, String>{});
    }
  }

  Future<Token> _roundTrip(Map<String, String> values, Map<String, String> headers) async {
    final Response res = await (httpClient ?? defaultClient).send(
      Request(
        'POST',
        Uri.parse(tokenURL),
        headers: <String, String>{...headers, 'content-type': 'application/x-www-form-urlencoded'},
        body: ascii.encode(_encode(values)),
        timeout: requestTimeout,
      ),
    );
    final String body = await _readLimited(res.body, 1 << 20);
    final bool failed = res.statusCode < 200 || res.statusCode > 299;

    final Token token;
    final String Function(String key) field;
    switch (res.header('content-type').split(';').first.trim().toLowerCase()) {
      case 'application/x-www-form-urlencoded' || 'text/plain':
        final Map<String, String> form;
        try {
          form = _parseQuery(body);
        } on Object catch (e) {
          if (failed) throw RetrieveException(res.statusCode, body);
          throw MessageException('oauth2: cannot parse response: $e', e);
        }
        token = Token._form(form, _expiry(atoi(form['expires_in'] ?? '') ?? 0));
        field = (String key) => form[key] ?? '';
      default:
        final JSONObject json;
        try {
          json = JSONObject.parse(body);
          field = json.string;
          final int expires = _expiresIn(json.map['expires_in']);
          token = Token(
            accessToken: json.string('access_token'),
            tokenType: json.string('token_type'),
            refreshToken: json.string('refresh_token'),
            expiry: _expiry(expires),
            expiresIn: expires,
            raw: json.map,
          );
          for (final String key in const <String>['error', 'error_description', 'error_uri']) {
            json.string(key);
          }
        } on Exception catch (e) {
          if (failed) throw RetrieveException(res.statusCode, body);
          throw MessageException('oauth2: cannot parse json: $e', e);
        }
    }

    // according to spec, servers should respond status 400 in error case
    // https://www.rfc-editor.org/rfc/rfc6749#section-5.2
    // but some unorthodox servers respond 200 in error case
    if (failed || field('error') != '') {
      throw RetrieveException(
        res.statusCode,
        body,
        errorCode: field('error'),
        errorDescription: field('error_description'),
        errorURI: field('error_uri'),
      );
    }
    if (token.accessToken == '') {
      throw const MessageException('oauth2: server response missing access_token');
    }
    return token;
  }
}

class _TokenClient implements HTTPClient {
  _TokenClient(this._config, this._token);

  final Config _config;
  Token _token;

  @override
  Future<Response> send(Request req) async {
    if (!_token.valid()) _token = await _config._refresh(_token);
    return (_config.httpClient ?? defaultClient).send(
      Request(
        req.method,
        req.url,
        headers: <String, String>{...req.headers, 'authorization': '${_token.type()} ${_token.accessToken}'},
        body: req.body,
        timeout: req.timeout ?? requestTimeout,
      ),
    );
  }
}

/// The fields of a decoded JSON object, with the rules of Go's `json.Unmarshal` into a struct:
/// a missing field is the zero value and a value of another type is an error.
extension type const JSONObject(Map<String, Object?> map) {
  factory JSONObject.parse(String body) => switch (jsonDecode(body)) {
    final Map<String, Object?> m => JSONObject(m),
    null => const JSONObject(<String, Object?>{}),
    _ => throw const FormatException('cannot unmarshal JSON: expected an object'),
  };

  String string(String key) => _get(key, '');
  int integer(String key) => _get(key, 0);
  bool boolean(String key) => _get(key, false);
  JSONObject object(String key) => JSONObject(_get(key, const <String, Object?>{}));
  List<JSONObject> objects(String key) => jsonObjects(_get(key, const <Object?>[]));
  List<String> strings(String key) => <String>[
    for (final Object? v in _get(key, const <Object?>[]))
      v is String? ? v ?? '' : throw FormatException('cannot unmarshal JSON value of "$key" into string'),
  ];

  T _get<T extends Object>(String key, T zero) => switch (map[key]) {
    null => zero,
    final T v => v,
    _ => throw FormatException('cannot unmarshal JSON value of "$key" into $T'),
  };
}

/// Like [JSONObject], for an array of objects.
List<JSONObject> jsonObjects(Object? list) => <JSONObject>[
  for (final Object? v in switch (list) {
    null => const <Object?>[],
    final List<Object?> l => l,
    _ => throw const FormatException('cannot unmarshal JSON: expected an array'),
  })
    switch (v) {
      null => const JSONObject(<String, Object?>{}),
      final Map<String, Object?> m => JSONObject(m),
      _ => throw const FormatException('cannot unmarshal JSON: expected an object'),
    },
];

/// Some servers (like PayPal) send the number as a string.
int _expiresIn(Object? v) {
  final int? n = switch (v) {
    null => 0,
    final int n => n,
    final String s => parseInt(s),
    _ => null,
  };
  if (n == null) throw FormatException('invalid expires_in: $v');
  return n > 0x7FFFFFFF ? 0x7FFFFFFF : n;
}

DateTime? _expiry(int seconds) => seconds == 0 ? null : DateTime.now().add(Duration(seconds: seconds));

Future<String> _readLimited(Stream<List<int>> body, int max) async {
  final BytesBuilder out = BytesBuilder(copy: false);
  await for (final List<int> chunk in body) {
    out.add(chunk);
    if (out.length >= max) break;
  }
  return utf8.decode(out.takeBytes(), allowMalformed: true);
}

Map<String, String> _parseQuery(String query) {
  final Map<String, String> out = <String, String>{};
  for (final String part in query.split('&')) {
    if (part == '') continue;
    final int eq = part.indexOf('=');
    final String key = Uri.decodeQueryComponent(eq < 0 ? part : part.substring(0, eq));
    out.putIfAbsent(key, () => eq < 0 ? '' : Uri.decodeQueryComponent(part.substring(eq + 1)));
  }
  return out;
}

String _escape(String s) => Uri.encodeQueryComponent(s);

/// Go's url.Values.Encode: the keys are sorted.
String _encode(Map<String, String> values) =>
    (values.keys.toList()..sort()).map((String k) => '${_escape(k)}=${_escape(values[k]!)}').join('&');
