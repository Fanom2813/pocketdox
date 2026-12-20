// Ported from: tools/auth/apple.go
import 'dart:convert';
import 'dart:typed_data';

import '../cast.dart';
import '../errors.dart';
import '../security/jwt.dart';
import 'auth.dart';
import 'base_provider.dart';
import 'internal/jwk/jwk.dart' as jwk;

/// nameApple is the unique name of the Apple provider.
const String nameApple = 'apple';

/// Apple allows authentication via Apple OAuth2.
///
/// OIDC differences: https://bitbucket.org/openid/connect/src/master/How-Sign-in-with-Apple-differs-from-OpenID-Connect.md.
class Apple extends BaseProvider implements Provider {
  /// Creates a new Apple provider instance with some defaults.
  Apple({this.jwksURL = 'https://appleid.apple.com/auth/keys'})
    : super(
        order: 1,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" width="256" height="315" preserveAspectRatio="xMidYMid"><path d="M213.8 167c.4 47.6 41.7 63.4 42.2 63.6-.3 1.2-6.6 22.6-21.8 44.8-13 19.1-26.7 38.2-48 38.6-21.1.4-28-12.5-52-12.5s-31.6 12.1-51.5 12.9c-20.7.8-36.4-20.7-49.6-39.8-27-39-47.7-110.3-20-158.4a77 77 0 0 1 65.1-39.4c20.3-.4 39.5 13.6 51.9 13.6s35.7-16.9 60.2-14.4c10.2.4 39 4.2 57.5 31.2-1.5 1-34.4 20-34 59.8M174.2 50.2A69 69 0 0 0 190.6 0c-15.8.6-35 10.5-46.3 23.8-10.2 11.8-19.1 30.6-16.7 48.7 17.6 1.3 35.7-9 46.6-22.3"/></svg>''',
        displayName: 'Apple',
        pkce: true,
        scopes: <String>['name', 'email'],
        authURL: 'https://appleid.apple.com/auth/authorize',
        tokenURL: 'https://appleid.apple.com/auth/token',
      );

  /// The url to the public keys of Apple.
  final String jwksURL;

  /// FetchAuthUser returns an AuthUser instance based on the provided token.
  ///
  /// API reference: https://developer.apple.com/documentation/signinwithapple/authenticating-users-with-sign-in-with-apple#Retrieve-the-users-information-from-Apple-ID-servers.
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    final AuthUser user = AuthUser.fromToken(token, raw.map, id: raw.string('sub'), name: raw.string('name'));
    if (toBool(raw.map['email_verified'])) user.email = raw.string('email');
    return user;
  }

  /// FetchRawUserInfo implements Provider.FetchRawUserInfo interface.
  ///
  /// Note that Apple doesn't have a UserInfo endpoint and claims about
  /// the users are instead included in the id_token (without the name - see #7090).
  @override
  Future<Uint8List> fetchRawUserInfo(Token token) async =>
      utf8.encode(jsonEncode(await _parseAndVerifyIdToken(token.extra('id_token'))));

  Future<Map<String, Object?>> _parseAndVerifyIdToken(Object? idToken) async {
    if (idToken is! String || idToken == '') {
      throw const MessageException('empty id_token');
    }

    final Map<String, Object?> claims = parseUnverifiedJWT(idToken);

    // validate common claims per https://developer.apple.com/documentation/signinwithapple/verifying-a-user#Verify-the-identity-token
    validateJWTClaims(
      claims,
      requireExp: true,
      verifyIat: true,
      leeway: idTokenLeeway,
      issuer: 'https://appleid.apple.com',
      audience: <String>[clientId()],
    );

    // validate id_token signature
    //
    // note: this step could be technically considered optional because we trust
    // the token which is a result of direct TLS communication with the provider
    // (see also https://openid.net/specs/openid-connect-core-1_0.html#IDTokenValidation)
    try {
      await jwk.validateTokenSignature(idToken, jwksURL, httpClient());
    } on Exception catch (e) {
      throw MessageException('id_token validation failed: $e', e);
    }
    return claims;
  }
}
