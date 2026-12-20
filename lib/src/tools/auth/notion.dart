// Ported from: tools/auth/notion.go
import 'dart:typed_data';

import '../http_client.dart';
import 'auth.dart';
import 'base_provider.dart';

/// nameNotion is the unique name of the Notion provider.
const String nameNotion = 'notion';

/// Notion allows authentication via Notion OAuth2.
class Notion extends BaseProvider implements Provider {
  /// Creates new Notion provider instance with some defaults.
  Notion()
    : super(
        order: 17,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" fill="none"><path fill="#000" d="M61 0 6 4q-6 2-6 7v61l3 8 13 17q2 4 8 3l65-4q7-1 7-7V21q0-3-4-5L74 3q-4-4-13-3M26 20q-7 1-9-2l-8-6q-1-2 1-2l54-4q5 0 8 2l9 7 1 1zm-6 68V30q0-3 3-4l63-3q3 0 3 3v58q1 5-4 5l-60 3q-5 1-5-4m59-55q1 4-1 4l-3 1v43l-7 2q-4 0-6-4L43 49v29l6 1s0 4-5 4H30l2-3 3-1V41h-5q0-4 4-5l14-1 20 31V39l-5-1q0-3 3-4z"/></svg>''',
        displayName: 'Notion',
        pkce: true,
        authURL: 'https://api.notion.com/v1/oauth/authorize',
        tokenURL: 'https://api.notion.com/v1/oauth/token',
        userInfoURL: 'https://api.notion.com/v1/users/me',
      );

  /// FetchAuthUser returns an AuthUser instance based on the Notion's User api.
  /// API reference: https://developers.notion.com/reference/get-self
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    final JSONObject owner = raw.object('bot').object('owner').object('user');
    return AuthUser.fromToken(
      token,
      raw.map,
      id: owner.string('id'),
      name: owner.string('name'),
      email: owner.object('person').string('email'),
      avatarURL: owner.string('avatar_url'),
    );
  }

  /// FetchRawUserInfo implements Provider.FetchRawUserInfo interface method.
  ///
  /// This differ from BaseProvider because Notion requires a version header for all requests
  /// (https://developers.notion.com/reference/versioning).
  @override
  Future<Uint8List> fetchRawUserInfo(Token token) => sendRawUserInfoRequest(
    Request('GET', Uri.parse(userInfoURL()), headers: <String, String>{'notion-version': '2022-06-28'}),
    token,
  );
}
