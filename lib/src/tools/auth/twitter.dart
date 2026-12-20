// Ported from: tools/auth/twitter.go
import 'auth.dart';
import 'base_provider.dart';

/// nameTwitter is the unique name of the Twitter provider.
const String nameTwitter = 'twitter';

/// Twitter allows authentication via Twitter OAuth2.
class Twitter extends BaseProvider implements Provider {
  /// Creates new Twitter provider instance with some defaults.
  Twitter()
    : super(
        order: 13,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" width="300" height="300.3"><path d="M179 127 290 0h-26l-97 110L89 0H0l117 167L0 300h26l103-116 82 116h89M36 20h41l187 262h-41"/></svg>''',
        displayName: 'X/Twitter',
        pkce: true,
        scopes: <String>['users.read', 'users.email', 'tweet.read'],
        authURL: 'https://x.com/i/oauth2/authorize',
        tokenURL: 'https://api.x.com/2/oauth2/token',
        userInfoURL: 'https://api.x.com/2/users/me?user.fields=id,name,username,profile_image_url,confirmed_email',
      );

  /// FetchAuthUser returns an AuthUser instance based on the Twitter's user api.
  ///
  /// API reference: https://docs.x.com/x-api/users/user-lookup-me
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    final JSONObject data = raw.object('data');
    return AuthUser.fromToken(
      token,
      raw.map,
      id: data.string('id'),
      name: data.string('name'),
      username: data.string('username'),
      email: data.string('confirmed_email'),
      avatarURL: data.string('profile_image_url'),
    );
  }
}
