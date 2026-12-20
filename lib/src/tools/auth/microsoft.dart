// Ported from: tools/auth/microsoft.go
import '../cast.dart';
import '../security/jwt.dart';
import 'auth.dart';
import 'base_provider.dart';

/// nameMicrosoft is the unique name of the Microsoft provider.
const String nameMicrosoft = 'microsoft';

/// _extraIdTokenEmailClaim is the name of the extra map entry that
/// specifies which email extraction method to use
const String _extraIdTokenEmailClaim = 'idTokenEmailClaim';

/// Microsoft allows authentication via Azure AD/Entra ID OAuth2.
class Microsoft extends BaseProvider implements Provider {
  /// Creates new Microsoft AD provider instance with some defaults.
  Microsoft()
    : super(
        order: 3,
        logo: '''<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" preserveAspectRatio="xMidYMid"><path fill="#f1511b" d="M122 122H0V0h122z"/><path fill="#80cc28" d="M256 122H134V0h122z"/><path fill="#00adef" d="M122 256H0V134h122z"/><path fill="#fbbc09" d="M256 256H134V134h122z"/></svg>''',
        displayName: 'Microsoft',
        pkce: true,
        scopes: <String>['User.Read'],
        authURL: 'https://login.microsoftonline.com/common/oauth2/v2.0/authorize',
        tokenURL: 'https://login.microsoftonline.com/common/oauth2/v2.0/token',
        userInfoURL: 'https://graph.microsoft.com/v1.0/me',
      );

  /// FetchAuthUser returns an AuthUser instance based on the Microsoft's user api.
  ///
  /// Graph explorer:  https://developer.microsoft.com/en-us/graph/graph-explorer
  /// API reference:   https://learn.microsoft.com/en-us/graph/api/user-get
  /// Optional claims: https://learn.microsoft.com/en-us/entra/identity-platform/optional-claims-reference
  @override
  Future<AuthUser> fetchAuthUser(Token token) async {
    final JSONObject raw = await fetchRawUser(token);
    final AuthUser user = AuthUser.fromToken(token, raw.map, id: raw.string('id'), name: raw.string('displayName'));
    user.email = switch (extra()[_extraIdTokenEmailClaim]) {
      'any_verified' => switch (_extractIdTokenVerifiedPrimaryEmail(token)) {
        '' => _extractIdTokenVerifiedXmsEdovEmail(token),
        final String email => email,
      },
      'verified_primary_email' => _extractIdTokenVerifiedPrimaryEmail(token),
      'email_and_xms_edov' => _extractIdTokenVerifiedXmsEdovEmail(token),
      'email' => _extractIdTokenEmail(token),
      _ => raw.string('mail'),
    };
    return user;
  }

  /// SetExtra implements Provider.SetExtra() interface method.
  ///
  /// It is a superset of [BaseProvider.setExtra] and will also inject
  /// the "openid" scope in case the idTokenEmailClaim config is set.
  @override
  void setExtra(Map<String, Object?> data) {
    super.setExtra(data);
    if (toStringValue(data[_extraIdTokenEmailClaim]) != '' && !scopes().contains('openid')) {
      setScopes(<String>[...scopes(), 'openid']);
    }
  }

  /// The claims of the id_token, empty when it is missing or not valid.
  ///
  /// The token comes directly from the provider, so its signature is not checked.
  Map<String, Object?> _extractIdTokenClaims(Token trustedIdToken) {
    final Object? idToken = trustedIdToken.extra('id_token');
    if (idToken is! String || idToken == '') return const <String, Object?>{};
    try {
      final Map<String, Object?> claims = parseUnverifiedJWT(idToken);
      validateJWTClaims(claims, verifyIat: true, leeway: idTokenLeeway);
      return claims;
    } on JWTException {
      return const <String, Object?>{};
    }
  }

  /// https://learn.microsoft.com/en-us/entra/identity-platform/optional-claims-reference#v10-and-v20-optional-claims-set
  String _extractIdTokenVerifiedPrimaryEmail(Token token) =>
      _stringOrEmpty(_extractIdTokenClaims(token)['verified_primary_email']);

  /// xms_edov tells that the email domain owner is verified.
  String _extractIdTokenVerifiedXmsEdovEmail(Token token) {
    final Map<String, Object?> claims = _extractIdTokenClaims(token);
    return toBool(claims['xms_edov']) ? _stringOrEmpty(claims['email']) : '';
  }

  String _extractIdTokenEmail(Token token) => _stringOrEmpty(_extractIdTokenClaims(token)['email']);

  static String _stringOrEmpty(Object? v) => v is String ? v : '';
}
