// Ported from: tools/auth/gitee.go
import '../validation/is.dart' as is_;
import 'auth.dart';
import 'base_provider.dart';

/// nameGitee is the unique name of the Gitee provider.
const String nameGitee = 'gitee';

/// Gitee allows authentication via Gitee OAuth2.
class Gitee extends BaseProvider implements Provider {
  /// Creates new Gitee provider instance with some defaults.
  Gitee()
    : super(
        order: 10,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="120 13 72 72"><g fill="none" fill-rule="evenodd"><path d="M0 0h312v100H0z"/><path fill="#c71d23" d="M156 85a36 36 0 1 1 0-72 36 36 0 0 1 0 72m18.2-40h-20.4q-1.7.1-1.8 1.8v4.4q.2 1.6 1.8 1.8h12.4q1.7.1 1.8 1.8v.9c0 3-2.4 5.3-5.3 5.3h-17q-1.6-.1-1.7-1.8V42.3c0-3 2.4-5.3 5.3-5.3h25q1.5-.1 1.7-1.8v-4.4a2 2 0 0 0-1.8-1.8h-24.9C142 29 136 35 136 42.3v25q.2 1.5 1.8 1.7H164a12 12 0 0 0 12-12V46.8q-.2-1.6-1.8-1.8"/></g></svg>''',
        displayName: 'Gitee',
        pkce: true,
        scopes: <String>['user_info', 'emails'],
        authURL: 'https://gitee.com/oauth/authorize',
        tokenURL: 'https://gitee.com/oauth/token',
        userInfoURL: 'https://gitee.com/api/v5/user',
      );

  /// FetchAuthUser returns an AuthUser instance based the Gitee's user api.
  ///
  /// API reference: https://gitee.com/api/v5/swagger#/getV5User
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    String email = raw.string('email');
    // send an additional optional request to retrieve the email
    if (!_isEmail(email)) email = await _fetchPrimaryEmail(token);
    return AuthUser.fromToken(
      token,
      raw.map,
      id: '${raw.integer('id')}',
      name: raw.string('name'),
      username: raw.string('login'),
      avatarURL: raw.string('avatar_url'),
      email: email,
    );
  }

  static bool _isEmail(String v) => v != '' && is_.isEmail(v);

  /// fetchPrimaryEmail sends an API request to retrieve the verified primary email,
  /// in case the user hasn't set "Public email address" or has unchecked
  /// the "Access your emails data" permission during authentication.
  ///
  /// NB! This method can succeed and still return an empty email.
  /// Error responses that are result of insufficient scopes permissions are ignored.
  ///
  /// API reference: https://gitee.com/api/v5/swagger#/getV5Emails
  Future<String> _fetchPrimaryEmail(Token token) async {
    try {
      for (final JSONObject email in jsonObjects(await fetchEmails(token, 'https://gitee.com/api/v5/emails'))) {
        // extract the first verified primary email
        final bool isPrimary = email.string('state') == 'confirmed' && email.strings('scope').contains('primary');
        if (isPrimary && _isEmail(email.string('email'))) {
          return email.string('email');
        }
      }
    } on FormatException {
      // ignore unmarshal error in case "Keep my email address private"
      // was set because response.Body will be something like:
      // {"email":"12285415+test@user.noreply.gitee.com"}
    }
    return '';
  }
}
