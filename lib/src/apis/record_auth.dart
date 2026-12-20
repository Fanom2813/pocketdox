// Ported from: apis/record_auth.go
import 'dart:async';
import 'dart:convert';

import '../core/base.dart';
import '../core/event_request.dart';
import '../tools/router/router.dart';
import '../tools/security/security.dart';
import 'middlewares.dart';
import 'middlewares_rate_limit.dart';
import 'record_auth_email_change_confirm.dart';
import 'record_auth_email_change_request.dart';
import 'record_auth_impersonate.dart';
import 'record_auth_methods.dart';
import 'record_auth_otp_request.dart';
import 'record_auth_password_reset_confirm.dart';
import 'record_auth_password_reset_request.dart';
import 'record_auth_refresh.dart';
import 'record_auth_verification_confirm.dart';
import 'record_auth_verification_request.dart';
import 'record_auth_with_oauth2.dart';
import 'record_auth_with_oauth2_redirect.dart';
import 'record_auth_with_otp.dart';
import 'record_auth_with_password.dart';

/// bindRecordAuthApi registers the auth record api endpoints and
/// the corresponding handlers.
void bindRecordAuthApi(App app, RouterGroup<RequestEvent> rg) {
  // global oauth2 subscription redirect handler
  // (POST in case of response_mode=form_post)
  //
  // skip success log as it could contain sensitive information in the url
  rg.get('/oauth2-redirect', oauth2RedirectHandler).bind(<_Middleware>[skipSuccessActivityLog()]);
  rg.post('/oauth2-redirect', oauth2RedirectHandler).bind(<_Middleware>[skipSuccessActivityLog()]);
  rg.post('/oauth2-redirect/confirm', oauth2RedirectConfirmHandler);

  final RouterGroup<RequestEvent> sub = rg.group('/collections/{collection}');

  sub.get('/auth-methods', recordAuthMethods).bind(_limit(<String>['listAuthMethods']));

  sub
      .post('/auth-refresh', recordAuthRefresh)
      .bind(<_Middleware>[..._limit(<String>['authRefresh']), requireSameCollectionContextAuth()]);

  sub.post('/auth-with-password', recordAuthWithPassword).bind(_limit(<String>['authWithPassword', 'auth']));
  sub.post('/auth-with-oauth2', recordAuthWithOAuth2).bind(_limit(<String>['authWithOAuth2', 'auth']));

  sub.post('/request-otp', recordRequestOTP).bind(_limit(<String>['requestOTP']));
  sub.post('/auth-with-otp', recordAuthWithOTP).bind(_limit(<String>['authWithOTP', 'auth']));

  sub.post('/request-password-reset', recordRequestPasswordReset).bind(_limit(<String>['requestPasswordReset']));
  sub.post('/confirm-password-reset', recordConfirmPasswordReset).bind(_limit(<String>['confirmPasswordReset']));

  sub.post('/request-verification', recordRequestVerification).bind(_limit(<String>['requestVerification']));
  sub.post('/confirm-verification', recordConfirmVerification).bind(_limit(<String>['confirmVerification']));

  sub
      .post('/request-email-change', recordRequestEmailChange)
      .bind(<_Middleware>[..._limit(<String>['requestEmailChange']), requireSameCollectionContextAuth()]);
  sub.post('/confirm-email-change', recordConfirmEmailChange).bind(_limit(<String>['confirmEmailChange']));

  sub.post('/impersonate/{id}', recordAuthImpersonate).bind(<_Middleware>[requireSuperuserAuth()]);
}

typedef _Middleware = Handler<RequestEvent>;

List<_Middleware> _limit(List<String> tags) => <_Middleware>[collectionPathRateLimit('', tags)];

Collection findAuthCollection(RequestEvent e) {
  Object? cause;
  try {
    final Collection collection = e.app.findCachedCollectionByNameOrId(e.pathValue('collection'));
    if (collection.isAuth()) return collection;
  } on Exception catch (err) {
    cause = err;
  }
  throw e.notFoundError('Missing or invalid auth collection context.', cause);
}

// What the auth handlers share. (Dart only)
// -------------------------------------------------------------------

/// Runs [fn] in a later event, so that the response does not wait for it (Go's routine.FireAndForget).
/// An error goes to the log with [failure] as its message.
void fireAndForget(App app, String failure, Future<void> Function() fn) {
  Timer.run(() async {
    try {
      await fn();
    } catch (err) {
      app.logger().error(failure, <Object?>['error', err]);
    }
  });
}

/// The claims of [token], also when it is expired. Nothing is verified.
Map<String, Object?> unverifiedClaims(String token) {
  try {
    return parseUnverifiedJWT(token);
  } on JWTException catch (err) {
    return err.claims;
  }
}

/// Keeps a JSON [value] for a short time where all isolates see it.
///
/// Go removes the key with a timer. Here the value also knows when it ends, because the isolate with the timer
/// can stop before that.
void setTemporary(App app, String key, Object? value, Duration duration) {
  final int until = DateTime.now().add(duration).millisecondsSinceEpoch;
  app.sharedStore().setRaw(key, jsonEncode(<Object?>[until, value]));
  Timer(duration + const Duration(seconds: 1), () => getTemporary(app, key));
}

/// The value of [setTemporary], or null when there is none (any more).
Object? getTemporary(App app, String key) {
  final String? raw = app.sharedStore().getRaw(key);
  if (raw == null) return null;
  final List<Object?> entry = jsonDecode(raw) as List<Object?>;
  if ((entry[0]! as int) > DateTime.now().millisecondsSinceEpoch) return entry[1];
  app.sharedStore().remove(key);
  return null;
}
