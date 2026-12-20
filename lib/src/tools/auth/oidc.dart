// Ported from: tools/auth/oidc.go
import 'dart:convert';
import 'dart:typed_data';

import '../cast.dart';
import '../errors.dart';
import '../osutils/env.dart';
import '../security/crypto.dart' show equal;
import '../security/jwt.dart';
import 'auth.dart';
import 'base_provider.dart';
import 'internal/jwk/jwk.dart' as jwk;

/// nameOIDC is the unique name of the OpenID Connect (OIDC) provider.
const String nameOIDC = 'oidc';

/// idTokenLeeway is the optional leeway for the id_token timestamp fields validation.
///
/// It can be changed externally using the PB_ID_TOKEN_LEEWAY env variable
/// (the value must be in seconds, e.g. "PB_ID_TOKEN_LEEWAY=60" for 1 minute).
Duration idTokenLeeway = Duration(seconds: atoi(getenv('PB_ID_TOKEN_LEEWAY')) ?? 5 * 60);

/// OIDC allows authentication via OpenID Connect (OIDC) OAuth2 provider.
///
/// If specified the user data is fetched from the userInfoURL.
/// Otherwise - from the id_token payload.
///
/// The provider support the following Extra config options:
///   - "jwksURL" - url to the keys to validate the id_token signature (optional and used only when reading the user data from the id_token)
///   - "issuers" - list of valid issuers for the iss id_token claim (optional and used only when reading the user data from the id_token)
class OIDC extends BaseProvider implements Provider {
  /// Creates new OpenID Connect (OIDC) provider instance with some defaults.
  OIDC()
    : super(
        order: 99,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" width="93" height="84" fill="none"><path fill="#ccc" d="M83.4 32.9c-8.7-5.5-21-8.8-34.3-8.8C22 24 .4 37.5.4 54 .4 69.3 18.5 81.8 42 84v-8.7c-15.9-2-27.8-10.7-27.8-21 0-11.9 15.5-21.6 34.8-21.6 9.5 0 18.2 2.4 24.5 6.3l-9 5.6h27.9V27.3z"/><path fill="#ff6200" d="M42 9.2V84l14-8.7V.2z"/></svg>''',
        displayName: 'OIDC',
        pkce: true,
        scopes: <String>['openid', 'email', 'profile'], // "openid" is the minimal requirement to return the id
      );

  /// FetchAuthUser returns an AuthUser instance based the provider's user api.
  ///
  /// API reference: https://openid.net/specs/openid-connect-core-1_0.html#StandardClaims
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    final AuthUser user = AuthUser.fromToken(
      token,
      raw.map,
      id: raw.string('sub'),
      name: raw.string('name'),
      username: raw.string('preferred_username'),
      avatarURL: raw.string('picture'),
    );
    if (toBool(raw.map['email_verified'])) user.email = raw.string('email');
    return user;
  }

  /// FetchRawUserInfo implements Provider.FetchRawUserInfo interface method.
  ///
  /// It either fetch the data from p.userInfoURL, or if not set - returns the id_token claims.
  @override
  Future<Uint8List> fetchRawUserInfo(Token token) async =>
      userInfoURL() != '' ? super.fetchRawUserInfo(token) : utf8.encode(jsonEncode(await _parseIdToken(token)));

  Future<Map<String, Object?>> _parseIdToken(Token token) async {
    final Object? idToken = token.extra('id_token');
    if (idToken is! String || idToken == '') {
      throw const MessageException('empty or invalid id_token');
    }

    final Map<String, Object?> claims = parseUnverifiedJWT(idToken);

    // validate common claims
    validateJWTClaims(claims, verifyIat: true, leeway: idTokenLeeway, audience: <String>[clientId()]);

    // validate iss (if "issuers" extra config is set)
    final Map<String, Object?> config = extra();
    final List<String> issuers = toStringList(config['issuers']);
    if (issuers.isNotEmpty) {
      final Object? iss = claims['iss'];
      final String claimIssuer = iss is String ? iss : '';
      if (!issuers.any((String issuer) => equal(claimIssuer, issuer))) {
        throw MessageException(
          'iss must be one of [${issuers.join(' ')}], got ${iss is String ? goQuote(iss) : formatValue(iss)}',
        );
      }
    }

    // validate signature (if "jwksURL" extra config is set)
    //
    // note: this step could be technically considered optional because we trust
    // the token which is a result of direct TLS communication with the provider
    // (see also https://openid.net/specs/openid-connect-core-1_0.html#IDTokenValidation)
    final String jwksURL = toStringValue(config['jwksURL']);
    if (jwksURL != '') {
      try {
        await jwk.validateTokenSignature(idToken, jwksURL, httpClient());
      } on Exception catch (e) {
        throw MessageException('id_token validation failed: $e', e);
      }
    }
    return claims;
  }
}
