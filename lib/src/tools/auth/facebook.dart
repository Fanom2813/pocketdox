// Ported from: tools/auth/facebook.go
import 'auth.dart';
import 'base_provider.dart';

/// nameFacebook is the unique name of the Facebook provider.
const String nameFacebook = 'facebook';

/// Facebook allows authentication via Facebook OAuth2.
class Facebook extends BaseProvider implements Provider {
  /// Creates new Facebook provider instance with some defaults.
  Facebook()
    : super(
        order: 5,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" preserveAspectRatio="xMidYMid"><path fill="#1877f2" d="M256 128a128 128 0 1 0-148 126.4V165H75.5v-37H108V99.8c0-32 19.1-49.8 48.3-49.8 14 0 28.7 2.5 28.7 2.5V84h-16.1c-16 0-20.9 9.9-20.9 20v24h35.5l-5.7 37H148v89.4A128 128 0 0 0 256 128"/><path fill="#fff" d="m177.8 165 5.7-37H148v-24c0-10.1 5-20 20.9-20H185V52.5S170.4 50 156.3 50C127.1 50 108 67.7 108 99.8V128H75.5v37H108v89.4a129 129 0 0 0 40 0V165z"/></svg>''',
        displayName: 'Facebook',
        pkce: true,
        scopes: <String>['email'],
        authURL: 'https://www.facebook.com/v3.2/dialog/oauth',
        tokenURL: 'https://graph.facebook.com/v3.2/oauth/access_token',
        userInfoURL: 'https://graph.facebook.com/me?fields=name,email,picture.type(large)',
      );

  /// FetchAuthUser returns an AuthUser instance based on the Facebook's user api.
  ///
  /// API reference: https://developers.facebook.com/docs/graph-api/reference/user/
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    return AuthUser.fromToken(
      token,
      raw.map,
      id: raw.string('id'),
      name: raw.string('name'),
      email: raw.string('email'),
      avatarURL: raw.object('picture').object('data').string('url'),
    );
  }
}
