// Ported from: tools/auth/strava.go
import 'auth.dart';
import 'base_provider.dart';

/// nameStrava is the unique name of the Strava provider.
const String nameStrava = 'strava';

/// Strava allows authentication via Strava OAuth2.
class Strava extends BaseProvider implements Provider {
  /// Creates new Strava provider instance with some defaults.
  Strava()
    : super(
        order: 25,
        logo: '''<svg viewBox="0 0 16 16" xmlns="http://www.w3.org/2000/svg" width="2500" height="2500"><path d="M0 0h16v16H0z" fill="#fc4c02"/><g fill="#fff" fill-rule="evenodd"><path d="M6.9 8.8l2.5 4.5 2.4-4.5h-1.5l-.9 1.7-1-1.7z" opacity=".6"/><path d="M7.2 2.5l3.1 6.3H4zm0 3.8l1.2 2.5H5.9z"/></g></svg>''',
        displayName: 'Strava',
        pkce: true,
        scopes: <String>['profile:read_all'],
        authURL: 'https://www.strava.com/oauth/authorize',
        tokenURL: 'https://www.strava.com/api/v3/oauth/token',
        userInfoURL: 'https://www.strava.com/api/v3/athlete',
      );

  /// FetchAuthUser returns an AuthUser instance based on the Strava's user api.
  ///
  /// API reference: https://developers.strava.com/docs/authentication/
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    final int id = raw.integer('id');
    return AuthUser.fromToken(
      token,
      raw.map,
      id: id == 0 ? '' : '$id',
      name: '${raw.string('firstname')} ${raw.string('lastname')}',
      username: raw.string('username'),
      avatarURL: raw.string('profile'),
    );
  }
}
