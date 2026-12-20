// Ported from: tools/auth/base_provider.go
//
// Not ported: Context, SetContext; use setHTTPClient.
//
// Every request has a timeout of 30 seconds, which apis/ sets with the context in Go.
import 'dart:convert';
import 'dart:typed_data';

import '../errors.dart';
import '../http_client.dart';
import 'auth.dart';

/// BaseProvider defines common fields and methods used by OAuth2 client providers.
class BaseProvider {
  BaseProvider({
    this._order = 0,
    this._logo = '',
    this._displayName = '',
    this._pkce = false,
    this._scopes = const <String>[],
    this._clientId = '',
    this._clientSecret = '',
    this._redirectURL = '',
    this._authURL = '',
    this._tokenURL = '',
    this._userInfoURL = '',
    this._extra = const <String, Object?>{},
  });

  final int _order;
  final String _logo;
  String _displayName;
  bool _pkce;
  List<String> _scopes;
  String _clientId;
  String _clientSecret;
  String _redirectURL;
  String _authURL;
  String _tokenURL;
  String _userInfoURL;
  Map<String, Object?> _extra;
  HTTPClient? _httpClient;

  int order() => _order;
  String logo() => _logo;

  HTTPClient httpClient() => _httpClient ?? defaultClient;
  void setHTTPClient(HTTPClient client) => _httpClient = client;

  bool pkce() => _pkce;
  void setPKCE(bool enable) => _pkce = enable;

  String displayName() => _displayName;
  void setDisplayName(String displayName) => _displayName = displayName;

  List<String> scopes() => _scopes;
  void setScopes(List<String> scopes) => _scopes = scopes;

  String clientId() => _clientId;
  void setClientId(String clientId) => _clientId = clientId;

  String clientSecret() => _clientSecret;
  void setClientSecret(String secret) => _clientSecret = secret;

  String redirectURL() => _redirectURL;
  void setRedirectURL(String url) => _redirectURL = url;

  String authURL() => _authURL;
  void setAuthURL(String url) => _authURL = url;

  String tokenURL() => _tokenURL;
  void setTokenURL(String url) => _tokenURL = url;

  String userInfoURL() => _userInfoURL;
  void setUserInfoURL(String url) => _userInfoURL = url;

  Map<String, Object?> extra() => <String, Object?>{..._extra};
  void setExtra(Map<String, Object?> data) => _extra = data;

  String buildAuthURL(String state, [List<AuthCodeOption> opts = const <AuthCodeOption>[]]) =>
      oauth2Config().authCodeURL(state, opts);

  Future<Token> fetchToken(String code, [List<AuthCodeOption> opts = const <AuthCodeOption>[]]) =>
      oauth2Config().exchange(code, opts);

  HTTPClient client(Token token) => oauth2Config().client(token);

  Future<Uint8List> fetchRawUserInfo(Token token) =>
      sendRawUserInfoRequest(Request('GET', Uri.parse(_userInfoURL)), token);

  /// sendRawUserInfoRequest sends the specified user info request and return its raw response body.
  Future<Uint8List> sendRawUserInfoRequest(Request req, Token token) async {
    final Response res = await client(token).send(req);
    final Uint8List result = await res.bytes();
    if (res.statusCode >= 400) {
      throw MessageException(
        'failed to fetch OAuth2 user profile via $_userInfoURL (${res.statusCode}):\n'
        '${utf8.decode(result, allowMalformed: true)}',
      );
    }
    return result;
  }

  /// [fetchRawUserInfo] as a JSON object.
  Future<JSONObject> fetchRawUser(Token token) async => JSONObject.parse(utf8.decode(await fetchRawUserInfo(token)));

  /// The list of emails at [url]; null when the user gave no access to it.
  Future<Object?> fetchEmails(Token token, String url) async {
    final Response res = await client(token).send(Request('GET', Uri.parse(url)));
    // ignore common http errors caused by insufficient scope permissions
    // (the email field is optional, aka. return the auth user without it)
    if (const <int>{401, 403, 404}.contains(res.statusCode)) {
      await res.close();
      return null;
    }
    return jsonDecode(await res.text());
  }

  /// oauth2Config constructs a [Config] instance based on the provider settings.
  Config oauth2Config() => Config(
    redirectURL: _redirectURL,
    clientID: _clientId,
    clientSecret: _clientSecret,
    scopes: _scopes,
    authURL: _authURL,
    tokenURL: _tokenURL,
    httpClient: _httpClient,
  );
}
