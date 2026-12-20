// Ported from: tools/auth/gitlab.go
import 'auth.dart';
import 'base_provider.dart';

/// nameGitlab is the unique name of the Gitlab provider.
const String nameGitlab = 'gitlab';

/// Gitlab allows authentication via Gitlab OAuth2.
class Gitlab extends BaseProvider implements Provider {
  /// Creates new Gitlab provider instance with some defaults.
  Gitlab()
    : super(
        order: 8,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" width="256" height="247" fill="none"><path fill="#e24329" d="m251.7 97.7-.3-.9-34.7-90.6a9 9 0 0 0-9-5.7q-3 .2-5.2 2a9 9 0 0 0-3.1 4.7L176 78.9H81L57.7 7.2a9.1 9.1 0 0 0-17.2-1L5.6 96.8l-.4.9a64.4 64.4 0 0 0 21.4 74.5h.1l.3.3L80 212l26 19.8 16 12a11 11 0 0 0 13 0l15.9-12 26.2-19.8 53.1-39.9h.2a64.5 64.5 0 0 0 21.3-74.5"/><path fill="#fc6d26" d="m251.7 97.7-.3-.9c-17 3.5-32.9 10.6-46.7 21l-76.2 57.6 48.5 36.7 53.2-39.8.2-.1a64.5 64.5 0 0 0 21.3-74.5"/><path fill="#fca326" d="m80 212.1 26 19.8 16 12a11 11 0 0 0 13 0l15.9-12 26.2-19.8s-22.7-17-48.6-36.7z"/><path fill="#fc6d26" d="M52.2 117.8a117 117 0 0 0-46.6-21l-.4.9a64.4 64.4 0 0 0 21.4 74.5h.1l.3.3L80 212l48.5-36.7z"/></svg>''',
        displayName: 'GitLab',
        pkce: true,
        scopes: <String>['read_user'],
        authURL: 'https://gitlab.com/oauth/authorize',
        tokenURL: 'https://gitlab.com/oauth/token',
        userInfoURL: 'https://gitlab.com/api/v4/user',
      );

  /// FetchAuthUser returns an AuthUser instance based the Gitlab's user api.
  ///
  /// API reference: https://docs.gitlab.com/api/users/#retrieve-the-current-user
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    final AuthUser user = AuthUser.fromToken(
      token,
      raw.map,
      id: '${raw.integer('id')}',
      name: raw.string('name'),
      username: raw.string('username'),
      avatarURL: raw.string('avatar_url'),
    );
    // ensure that the email is confirmed (see #7669)
    final String confirmedAt = raw.string('confirmed_at');
    if (_rfc3339.hasMatch(confirmedAt) &&
        DateTime.tryParse(confirmedAt) != null &&
        !confirmedAt.startsWith('0001-01-01')) {
      user.email = raw.string('email');
    }
    return user;
  }

  static final RegExp _rfc3339 = RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d([.,]\d+)?(Z|[+-]\d\d:\d\d)$');
}
