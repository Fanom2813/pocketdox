// Ported from: tools/auth/patreon.go
import 'auth.dart';
import 'base_provider.dart';

/// namePatreon is the unique name of the Patreon provider.
const String namePatreon = 'patreon';

/// Patreon allows authentication via Patreon OAuth2.
class Patreon extends BaseProvider implements Provider {
  /// Creates new Patreon provider instance with some defaults.
  Patreon()
    : super(
        order: 24,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" xml:space="preserve" viewBox="0 0 1080 1080"><path d="M1033 324c0-137-108-250-234-291a746 746 0 0 0-512 27C106 145 49 333 47 519c-2 154 14 558 242 561 169 2 194-216 273-321 56-75 127-96 216-118a320 320 0 0 0 255-317"/></svg>''',
        displayName: 'Patreon',
        pkce: true,
        scopes: <String>['identity', 'identity[email]'],
        authURL: 'https://www.patreon.com/oauth2/authorize',
        tokenURL: 'https://www.patreon.com/api/oauth2/token',
        userInfoURL: 'https://www.patreon.com/api/oauth2/v2/identity?fields%5Buser%5D=full_name,email,vanity,image_url,is_email_verified',
      );

  /// FetchAuthUser returns an AuthUser instance based on the Patreons's identity api.
  ///
  /// API reference:
  /// https://docs.patreon.com/#get-api-oauth2-v2-identity
  /// https://docs.patreon.com/#user-v2
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    final JSONObject data = raw.object('data');
    final JSONObject attributes = data.object('attributes');
    final AuthUser user = AuthUser.fromToken(
      token,
      raw.map,
      id: data.string('id'),
      name: attributes.string('full_name'),
      username: attributes.string('vanity'),
      avatarURL: attributes.string('image_url'),
    );
    if (attributes.boolean('is_email_verified')) {
      user.email = attributes.string('email');
    }
    return user;
  }
}
