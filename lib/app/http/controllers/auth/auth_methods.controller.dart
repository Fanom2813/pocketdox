// Ported from: apis/record_auth_methods.go
import 'package:pocketdox/app/services/record_auth.service.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/tools/auth/auth.dart' as auth;
import 'package:pocketdox/src/tools/security/security.dart';

/// GET /api/collections/{collection}/auth-methods
abstract final class AuthMethodsController {
  static void index(RequestEvent e) {
    final Collection collection = findAuthCollection(e);
    final List<String> identityFields = collection.passwordAuth.enabled
        ? collection.passwordAuth.identityFields
        : const <String>[];

    final List<Map<String, Object?>> providers = <Map<String, Object?>>[];
    if (collection.oauth2.enabled) {
      for (final OAuth2ProviderConfig config in collection.oauth2.providers) {
        try {
          providers.add(_providerInfo(config));
        } on Exception catch (err) {
          e.app.logger().debug('Failed to setup OAuth2 provider', <Object?>['name', config.name, 'error', '$err']);
        }
      }
    }

    e.json(200, <String, Object?>{
      'password': <String, Object?>{'identityFields': identityFields, 'enabled': collection.passwordAuth.enabled},
      'oauth2': <String, Object?>{'providers': providers, 'enabled': collection.oauth2.enabled},
      // (the durations are in seconds)
      'mfa': <String, Object?>{
        'enabled': collection.mfa.enabled,
        'duration': collection.mfa.enabled ? collection.mfa.duration : 0,
      },
      'otp': <String, Object?>{
        'enabled': collection.otp.enabled,
        'duration': collection.otp.enabled ? collection.otp.duration : 0,
      },

      // legacy fields
      // @todo remove after dropping v0.22 support
      'authProviders': <Map<String, Object?>>[
        // clone without the logo
        for (final Map<String, Object?> p in providers) <String, Object?>{...p, 'logo': ''},
      ],
      'usernamePassword': identityFields.contains('username'),
      'emailPassword': identityFields.contains('email'),
    });
  }
}

Map<String, Object?> _providerInfo(OAuth2ProviderConfig config) {
  final auth.Provider provider = config.initProvider();
  final String displayName = provider.displayName();
  final String state = randomString(30);

  // technically could be omitted if the provider doesn't support PKCE,
  // but to avoid breaking existing typed clients we'll return them as empty string
  String codeVerifier = '', codeChallenge = '', codeChallengeMethod = '';

  final List<auth.AuthCodeOption> urlOpts = <auth.AuthCodeOption>[
    // see https://developer.apple.com/documentation/sign_in_with_apple/sign_in_with_apple_js/incorporating_sign_in_with_apple_into_other_platforms#3332113
    if (config.name == auth.nameApple) auth.setAuthURLParam('response_mode', 'form_post'),
  ];

  if (provider.pkce()) {
    codeVerifier = randomString(43);
    codeChallenge = s256Challenge(codeVerifier);
    codeChallengeMethod = 'S256';
    urlOpts
      ..add(auth.setAuthURLParam('code_challenge', codeChallenge))
      ..add(auth.setAuthURLParam('code_challenge_method', codeChallengeMethod));
  }

  // empty redirect_uri so that users can append their redirect url
  final String authURL = '${provider.buildAuthURL(state, urlOpts)}&redirect_uri=';

  return <String, Object?>{
    'name': config.name,
    'displayName': displayName == '' ? config.name : displayName,
    'logo': provider.logo(),
    'state': state,
    'authURL': authURL,
    // @todo
    // deprecated: use AuthURL instead
    // AuthUrl will be removed after dropping v0.22 support
    'authUrl': authURL,
    'codeVerifier': codeVerifier,
    'codeChallenge': codeChallenge,
    'codeChallengeMethod': codeChallengeMethod,
  };
}
