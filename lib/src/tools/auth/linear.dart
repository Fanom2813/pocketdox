// Ported from: tools/auth/linear.go
import 'dart:convert';
import 'dart:typed_data';

import '../errors.dart';
import '../http_client.dart';
import 'auth.dart';
import 'base_provider.dart';

/// nameLinear is the unique name of the Linear provider.
const String nameLinear = 'linear';

/// Linear allows authentication via Linear OAuth2.
class Linear extends BaseProvider implements Provider {
  /// Creates new Linear provider instance with some defaults.
  ///
  /// API reference: https://developers.linear.app/docs/oauth/authentication
  Linear()
    : super(
        order: 16,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" width="200" height="200" fill="#222326" viewBox="0 0 100 100"><path d="M1.2 61.5c-.2-1 1-1.5 1.6-.8l36.5 36.5c.7.7.1 1.8-.8 1.6A50 50 0 0 1 1.2 61.5M0 47q0 .4.3.7l52 52.1q.4.3.8.3a50 50 0 0 0 7-1 1 1 0 0 0 .5-1.6l-58-58a1 1 0 0 0-1.7.5 50 50 0 0 0-.9 7m4.2-17.2q-.2.6.2 1.1l64.8 64.8q.5.5 1 .2l5.3-2.7q.8-.6.2-1.5L8.4 24.3a1 1 0 0 0-1.5.2Q5.4 27 4.2 29.7m8.5-11.6a1 1 0 0 1 0-1.4A50 50 0 0 1 100 50a50 50 0 0 1-16.7 37.4 1 1 0 0 1-1.4 0z"/></svg>''',
        displayName: 'Linear',
        pkce: false, // Linear doesn't support PKCE at the moment and returns an error if enabled
        scopes: <String>['read'],
        authURL: 'https://linear.app/oauth/authorize',
        tokenURL: 'https://api.linear.app/oauth/token',
        userInfoURL: 'https://api.linear.app/graphql',
      );

  /// FetchAuthUser returns an AuthUser instance based on the Linear's user api.
  ///
  /// API reference: https://developers.linear.app/docs/graphql/working-with-the-graphql-api#authentication
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    final JSONObject viewer = raw.object('data').object('viewer');
    if (!viewer.boolean('active')) {
      throw const MessageException('the Linear user account is not active');
    }
    return AuthUser.fromToken(
      token,
      raw.map,
      id: viewer.string('id'),
      name: viewer.string('name'),
      username: viewer.string('displayName'),
      email: viewer.string('email'),
      avatarURL: viewer.string('avatarUrl'),
    );
  }

  /// FetchRawUserInfo implements Provider.FetchRawUserInfo interface method.
  ///
  /// Linear doesn't have a UserInfo endpoint and information on the user
  /// is retrieved using their GraphQL API.
  @override
  Future<Uint8List> fetchRawUserInfo(Token token) => sendRawUserInfoRequest(
    Request(
      'POST',
      Uri.parse(userInfoURL()),
      headers: <String, String>{'content-type': 'application/json'},
      body: utf8.encode('{"query": "query Me { viewer { id displayName name email avatarUrl active } }"}'),
    ),
    token,
  );
}
