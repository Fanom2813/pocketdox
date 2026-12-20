// Ported from: tools/auth/monday.go
import 'dart:convert';
import 'dart:typed_data';

import '../errors.dart';
import '../http_client.dart';
import 'auth.dart';
import 'base_provider.dart';

/// nameMonday is the unique name of the Monday provider.
const String nameMonday = 'monday';

/// Monday is an auth provider for monday.com.
class Monday extends BaseProvider implements Provider {
  /// Creates a new Monday provider instance with some defaults.
  Monday()
    : super(
        order: 18,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" xml:space="preserve" viewBox="0 0 127 127"><path fill="#fb275d" d="M24.8 87.2c-3.7 0-7.1-1.9-8.9-5.1a9 9 0 0 1 .3-9.9L34.5 44c1.9-3.1 5.4-4.9 9.1-4.8s7.1 2.1 8.8 5.3 1.5 7-.5 9.9L33.4 82.6a10 10 0 0 1-8.6 4.6"/><path fill="#fc0" d="M56.1 87.2c-3.7 0-7.1-1.9-8.9-5a9 9 0 0 1 .3-9.9l18.4-28.1c1.9-3.1 5.3-5 9.1-4.9s7.1 2.1 8.8 5.3 1.5 7-.7 10l-18.4 28a11 11 0 0 1-8.6 4.6"/><path fill="#00ca72" d="M86.7 87.2c5.6 0 10.2-4.6 10.2-10.2s-4.6-10.2-10.2-10.2S76.5 71.4 76.5 77c0 5.7 4.5 10.2 10.2 10.2"/></svg>''',
        displayName: 'monday.com',
        pkce: true,
        scopes: <String>['me:read'],
        authURL: 'https://auth.monday.com/oauth2/authorize',
        tokenURL: 'https://auth.monday.com/oauth2/token',
        userInfoURL: 'https://api.monday.com/v2',
      );

  /// FetchAuthUser returns an AuthUser instance based on the Monday's user api.
  ///
  /// API reference: https://developer.monday.com/api-reference/reference/me
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    final JSONObject me = raw.object('data').object('me');
    if (!me.boolean('enabled')) {
      throw const MessageException('the monday.com user account is not enabled');
    }
    final AuthUser user = AuthUser.fromToken(
      token,
      raw.map,
      id: me.string('id'),
      name: me.string('name'),
      avatarURL: me.string('photo_small'),
    );
    if (me.boolean('is_verified')) user.email = me.string('email');
    return user;
  }

  /// FetchRawUserInfo implements Provider.FetchRawUserInfo interface method.
  ///
  /// monday.com doesn't have a UserInfo endpoint and information on the user
  /// is retrieved using their GraphQL API.
  @override
  Future<Uint8List> fetchRawUserInfo(Token token) => sendRawUserInfoRequest(
    Request(
      'POST',
      Uri.parse(userInfoURL()),
      headers: <String, String>{'content-type': 'application/json'},
      body: utf8.encode('{"query": "query { me { id enabled name email is_verified photo_small }}"}'),
    ),
    token,
  );
}
