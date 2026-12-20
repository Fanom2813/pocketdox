// Ported from: tools/auth/yandex.go
import 'auth.dart';
import 'base_provider.dart';

/// nameYandex is the unique name of the Yandex provider.
const String nameYandex = 'yandex';

/// Yandex allows authentication via Yandex OAuth2.
class Yandex extends BaseProvider implements Provider {
  /// Creates new Yandex provider instance with some defaults.
  ///
  /// Docs: https://yandex.ru/dev/id/doc/en/
  Yandex()
    : super(
        order: 4,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" width="44" height="44" fill="none"><rect width="44" height="44" fill="#fc3f1d" rx="22"/><path fill="#fff" d="M25.2 12.3H23c-3.8 0-5.7 2-5.7 4.8 0 3.2 1.3 4.8 4.1 6.7l2.3 1.6-6.4 9.8h-5.1l6-8.9c-3.5-2.5-5.4-4.8-5.4-8.9 0-5 3.5-8.6 10.2-8.6h6.7v26.4h-4.5z"/></svg>''',
        displayName: 'Yandex',
        pkce: true,
        scopes: <String>['login:email', 'login:avatar', 'login:info'],
        authURL: 'https://oauth.yandex.com/authorize',
        tokenURL: 'https://oauth.yandex.com/token',
        userInfoURL: 'https://login.yandex.ru/info',
      );

  /// FetchAuthUser returns an AuthUser instance based on Yandex's user api.
  ///
  /// API reference: https://yandex.ru/dev/id/doc/en/user-information#response-format
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    final AuthUser user = AuthUser.fromToken(
      token,
      raw.map,
      id: raw.string('id'),
      name: raw.string('real_name'),
      username: raw.string('login'),
      email: raw.string('default_email'),
    );
    if (!raw.boolean('is_avatar_empty')) {
      user.avatarURL = 'https://avatars.yandex.net/get-yapic/${raw.string('default_avatar_id')}/islands-200';
    }
    return user;
  }
}
