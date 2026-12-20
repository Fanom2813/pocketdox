// Ported from: tools/auth/box.go
import '../cast.dart';
import '../errors.dart';
import 'auth.dart';
import 'base_provider.dart';

/// nameBox is the unique name of the Box provider.
const String nameBox = 'box';

/// Box is an auth provider for Box.
class Box extends BaseProvider implements Provider {
  /// Creates a new Box provider instance with some defaults.
  Box()
    : super(
        order: 20,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 21.6"><path fill="#0061d5" d="M39.7 19.2q.7 1.2-.2 2.1-1.2.7-2.2-.2l-3.5-4.5-3.4 4.4c-.5.7-1.5.7-2.2.2q-1-.9-.3-2.1l4-5.2-4-5.2c-.5-.7-.3-1.7.3-2.2s1.7-.3 2.2.3l3.4 4.5L37.3 7q.9-1 2.2-.3 1 1 .2 2.2L35.8 14zm-18.2-.6c-2.6 0-4.7-2-4.7-4.6s2.1-4.6 4.7-4.6 4.7 2.1 4.7 4.6a4.7 4.7 0 0 1-4.7 4.6m-13.8 0c-2.6 0-4.7-2-4.7-4.6s2.1-4.6 4.7-4.6 4.7 2.1 4.7 4.6c0 2.6-2.1 4.6-4.7 4.6M21.5 6.4a8 8 0 0 0-6.8 4 8 8 0 0 0-6.9-4q-2.7 0-4.7 1.5V1.5Q3 .2 1.6 0 .1.1 0 1.5v12.6a7.7 7.7 0 0 0 7.7 7.5c3 0 5.6-1.7 6.9-4.1a8 8 0 0 0 6.8 4.1c4.3 0 7.8-3.4 7.8-7.7a7.5 7.5 0 0 0-7.7-7.5"/></svg>''',
        displayName: 'Box',
        pkce: true,
        scopes: <String>['root_readonly'],
        authURL: 'https://account.box.com/api/oauth2/authorize',
        tokenURL: 'https://api.box.com/oauth2/token',
        userInfoURL: 'https://api.box.com/2.0/users/me',
      );

  /// FetchAuthUser returns an AuthUser instance based on the Box's user API.
  ///
  /// API reference: https://developer.box.com/reference/get-users-me/
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    if (raw.string('status') != 'active') {
      throw MessageException('Box user account is not active (status: ${goQuote(raw.string('status'))})');
    }
    return AuthUser.fromToken(
      token,
      raw.map,
      id: raw.string('id'),
      name: raw.string('name'),
      avatarURL: raw.string('avatar_url'),
      email: raw.string('login'),
    );
  }
}
