// Ported from: tools/auth/github.go
import 'auth.dart';
import 'base_provider.dart';

/// nameGithub is the unique name of the Github provider.
const String nameGithub = 'github';

/// Github allows authentication via Github OAuth2.
class Github extends BaseProvider implements Provider {
  /// Creates new Github provider instance with some defaults.
  Github()
    : super(
        order: 7,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" width="256" height="250" preserveAspectRatio="xMidYMid"><path fill="#161614" d="M128 0a128 128 0 0 0-40.5 249.5c6.4 1.1 8.8-2.8 8.8-6.2l-.2-23.8C60.5 227.2 53 204.4 53 204.4c-5.8-14.8-14.2-18.8-14.2-18.8-11.6-7.9.8-7.7.8-7.7 12.9.9 19.7 13.1 19.7 13.1 11.4 19.6 30 14 37.2 10.7 1.2-8.3 4.5-14 8.1-17.1-28.4-3.3-58.3-14.2-58.3-63.3 0-14 5-25.4 13.2-34.3a46 46 0 0 1 1.3-34S71.5 49.7 96 66.3a123 123 0 0 1 64 0c24.5-16.6 35.2-13.1 35.2-13.1a46 46 0 0 1 1.3 33.9c8.2 9 13.2 20.3 13.2 34.3 0 49.2-30 60-58.5 63.2 4.6 4 8.7 11.7 8.7 23.7l-.2 35.1c0 3.4 2.4 7.4 8.8 6.1A128 128 0 0 0 128 0M48 182.3q-.6 1.1-2.3.4c-.9-.4-1.4-1.3-1.1-1.9q.6-1 2.2-.4 1.6.8 1.1 2m6.2 5.7c-.6.5-1.8.3-2.6-.6q-1.2-1.7-.4-2.7 1.2-.8 2.7.6 1.3 1.5.3 2.7m4.4 7.1c-.8.6-2.1 0-2.9-1-.8-1.2-.8-2.6 0-3.1q1.4-.7 2.9 1c.8 1.2.8 2.6 0 3.1m7.3 8.4c-.7.7-2.2.5-3.3-.5s-1.5-2.5-.8-3.3c.8-.8 2.3-.5 3.4.5 1 1 1.4 2.5.7 3.3m9.4 2.8c-.3 1-1.7 1.4-3.2 1-1.4-.4-2.4-1.6-2.1-2.6s1.7-1.5 3.2-1 2.4 1.6 2.1 2.6m10.7 1.2q-.1 1.7-2.7 2-2.5-.2-2.8-2c0-1 1.2-1.9 2.8-1.9s2.7.8 2.7 1.9m10.6-.4c.2 1-.9 2-2.4 2.3s-2.8-.3-3-1.3c-.2-1.1.9-2.2 2.3-2.4 1.6-.3 3 .3 3.1 1.4"/></svg>''',
        displayName: 'GitHub',
        pkce: true, // technically is not supported yet but it is safe as the PKCE params are just ignored
        scopes: <String>['read:user', 'user:email'],
        authURL: 'https://github.com/login/oauth/authorize',
        tokenURL: 'https://github.com/login/oauth/access_token',
        userInfoURL: 'https://api.github.com/user',
      );

  /// FetchAuthUser returns an AuthUser instance based the Github's user api.
  ///
  /// API reference: https://docs.github.com/en/rest/users/users?apiVersion=2026-03-10#get-the-authenticated-user
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    return AuthUser.fromToken(
      token,
      raw.map,
      id: '${raw.integer('id')}',
      name: raw.string('name'),
      username: raw.string('login'),
      avatarURL: raw.string('avatar_url'),
      email: await _fetchVerifiedPrimaryEmail(token),
    );
  }

  /// fetchVerifiedPrimaryEmail sends an API request to retrieve the verified
  /// primary email, in case the user hasn't set "Public email address" or has
  /// unchecked the "Access your private data" permission during authentication.
  ///
  /// NB! This method can succeed and still return an empty email.
  /// Error responses that are result of insufficient scopes permissions are ignored.
  Future<String> _fetchVerifiedPrimaryEmail(Token token) async {
    final Object? emails = await fetchEmails(token, '${userInfoURL()}/emails');
    for (final JSONObject email in jsonObjects(emails)) {
      // extract the verified primary email
      if (email.boolean('verified') && email.boolean('primary')) {
        return email.string('email');
      }
    }
    return '';
  }
}
