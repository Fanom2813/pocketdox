// Ported from: tools/auth/bitbucket.go
import '../errors.dart';
import '../http_client.dart';
import 'auth.dart';
import 'base_provider.dart';

/// nameBitbucket is the unique name of the Bitbucket provider.
const String nameBitbucket = 'bitbucket';

/// Bitbucket is an auth provider for Bitbucket.
class Bitbucket extends BaseProvider implements Provider {
  /// Creates a new Bitbucket provider instance with some defaults.
  Bitbucket()
    : super(
        order: 9,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" width="2500" height="2256" preserveAspectRatio="xMidYMid" viewBox="-1 -0.6 257.9 230.8"><linearGradient id="a" x1="108.6%" x2="46.9%" y1="13.8%" y2="78.8%"><stop offset=".2" stop-color="#0052cc"/><stop offset="1" stop-color="#2684ff"/></linearGradient><g fill="none"><path d="M101 153h54l13-76H87z"/><path fill="#2684ff" d="M8 0a8 8 0 0 0-8 10l35 211a11 11 0 0 0 11 9h167a8 8 0 0 0 8-7l35-213a8 8 0 0 0-8-10zm147 153h-53L87 77h81z"/><path fill="url(#a)" d="M245 77h-77l-13 76h-53l-63 74 7 3h167a8 8 0 0 0 8-7z"/></g></svg>''',
        displayName: 'Bitbucket',
        pkce: false,
        scopes: <String>['account'],
        authURL: 'https://bitbucket.org/site/oauth2/authorize',
        tokenURL: 'https://bitbucket.org/site/oauth2/access_token',
        userInfoURL: 'https://api.bitbucket.org/2.0/user',
      );

  /// FetchAuthUser returns an AuthUser instance based on the Bitbucket's user API.
  ///
  /// API reference: https://developer.atlassian.com/cloud/bitbucket/rest/api-group-users/#api-user-get
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    if (raw.string('account_status') != 'active') {
      throw const MessageException('the Bitbucket user is not active');
    }
    return AuthUser.fromToken(
      token,
      raw.map,
      id: raw.string('uuid'),
      name: raw.string('display_name'),
      username: raw.string('username'),
      avatarURL: raw.object('links').object('avatar').string('href'),
      email: await _fetchPrimaryEmail(token),
    );
  }

  /// fetchPrimaryEmail sends an API request to retrieve the first
  /// verified primary email.
  ///
  /// NB! This method can succeed and still return an empty email.
  /// Error responses that are result of insufficient scopes permissions are ignored.
  Future<String> _fetchPrimaryEmail(Token token) async {
    final Response res = await client(token).send(Request('GET', Uri.parse('${userInfoURL()}/emails')));
    // ignore common http errors caused by insufficient scope permissions
    // (the email field is optional, aka. return the auth user without it)
    if (res.statusCode >= 400) {
      await res.close();
      return '';
    }
    for (final JSONObject v in JSONObject.parse(await res.text()).objects('values')) {
      if (v.boolean('is_primary') && v.boolean('is_confirmed')) {
        return v.string('email');
      }
    }
    return '';
  }
}
