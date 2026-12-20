// Ported from: tools/auth/twitch.go
import 'dart:typed_data';

import '../errors.dart';
import '../http_client.dart';
import 'auth.dart';
import 'base_provider.dart';

/// nameTwitch is the unique name of the Twitch provider.
const String nameTwitch = 'twitch';

/// Twitch allows authentication via Twitch OAuth2.
class Twitch extends BaseProvider implements Provider {
  /// Creates new Twitch provider instance with some defaults.
  Twitch()
    : super(
        order: 23,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" width="256" height="268" preserveAspectRatio="xMidYMid"><path fill="#5a3e85" d="M17 0 0 47v186h64v35h35l35-35h52l70-70V0zm24 23h192v128l-41 41h-64l-35 35v-35H41zm64 117h23V70h-23zm64 0h23V70h-23z"/></svg>''',
        displayName: 'Twitch',
        pkce: true,
        scopes: <String>['user:read:email'],
        authURL: 'https://id.twitch.tv/oauth2/authorize',
        tokenURL: 'https://id.twitch.tv/oauth2/token',
        userInfoURL: 'https://api.twitch.tv/helix/users',
      );

  /// FetchAuthUser returns an AuthUser instance based the Twitch's user api.
  ///
  /// API reference: https://dev.twitch.tv/docs/api/reference#get-users
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    final List<JSONObject> data = raw.objects('data');
    if (data.isEmpty) {
      throw const MessageException('failed to fetch AuthUser data');
    }
    final JSONObject first = data.first;
    return AuthUser.fromToken(
      token,
      raw.map,
      id: first.string('id'),
      name: first.string('display_name'),
      username: first.string('login'),
      email: first.string('email'),
      avatarURL: first.string('profile_image_url'),
    );
  }

  /// FetchRawUserInfo implements Provider.FetchRawUserInfo interface method.
  ///
  /// This differ from BaseProvider because Twitch requires the Client-Id header.
  @override
  Future<Uint8List> fetchRawUserInfo(Token token) => sendRawUserInfoRequest(
    Request('GET', Uri.parse(userInfoURL()), headers: <String, String>{'client-id': clientId()}),
    token,
  );
}
