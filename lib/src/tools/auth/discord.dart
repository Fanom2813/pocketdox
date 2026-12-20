// Ported from: tools/auth/discord.go
import 'auth.dart';
import 'base_provider.dart';

/// nameDiscord is the unique name of the Discord provider.
const String nameDiscord = 'discord';

/// Discord allows authentication via Discord OAuth2.
class Discord extends BaseProvider implements Provider {
  /// Creates a new Discord provider instance with some defaults.
  Discord()
    : super(
        order: 12,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" width="256" height="199" preserveAspectRatio="xMidYMid"><path fill="#5865f2" d="M216.9 16.6A209 209 0 0 0 164 0c-2.2 4.1-4.9 9.6-6.7 14a194 194 0 0 0-58.6 0C97 9.6 94.2 4.1 92 0a208 208 0 0 0-53 16.6A222 222 0 0 0 1 165a211 211 0 0 0 65 33 161 161 0 0 0 13.8-22.8q-11.5-4.4-21.8-10.6l5.3-4.3a149 149 0 0 0 129.6 0q2.6 2.3 5.3 4.3a136 136 0 0 1-21.9 10.6q6 12 13.9 22.9a211 211 0 0 0 64.8-33.2c5.3-56.3-9-105.1-38-148.4M85.5 135.1c-12.7 0-23-11.8-23-26.2s10.1-26.2 23-26.2 23.2 11.8 23 26.2c0 14.4-10.2 26.2-23 26.2m85 0c-12.6 0-23-11.8-23-26.2s10.2-26.2 23-26.2 23.3 11.8 23 26.2c0 14.4-10.1 26.2-23 26.2"/></svg>''',
        displayName: 'Discord',
        pkce: true,
        scopes: <String>['identify', 'email'],
        authURL: 'https://discord.com/api/oauth2/authorize',
        tokenURL: 'https://discord.com/api/oauth2/token',
        userInfoURL: 'https://discord.com/api/users/@me',
      );

  /// FetchAuthUser returns an AuthUser instance from Discord's user api.
  ///
  /// API reference:  https://discord.com/developers/docs/resources/user#user-object
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    // Build a full avatar URL using the avatar hash provided in the API response
    // https://discord.com/developers/docs/reference#image-formatting
    final String avatar = raw.string('avatar');
    final String username = raw.string('username');
    final String discriminator = raw.string('discriminator');
    String name = raw.string('global_name');
    if (name == '') {
      name = username;
      // Concatenate the user's username and discriminator into a single username string
      if (discriminator != '' && discriminator != '0') {
        name += '#$discriminator';
      }
    }
    final AuthUser user = AuthUser.fromToken(
      token,
      raw.map,
      id: raw.string('id'),
      name: name,
      username: username,
      avatarURL: avatar == '' ? '' : 'https://cdn.discordapp.com/avatars/${raw.string('id')}/$avatar.png',
    );
    if (raw.boolean('verified')) user.email = raw.string('email');
    return user;
  }
}
