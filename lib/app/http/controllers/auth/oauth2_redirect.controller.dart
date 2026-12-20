// Ported from: apis/record_auth_with_oauth2_redirect.go
import 'dart:convert';

import 'package:pocketdox/app/http/controllers/realtime.controller.dart' show realtimeClientIPKey;
import 'package:pocketdox/app/http/middleware/rate_limit.middleware.dart';
import 'package:pocketdox/app/services/realtime_hub.service.dart';
import 'package:pocketdox/app/services/record_auth.service.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/json_load.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'package:pocketdox/src/forms/form_data.dart';
import 'package:pocketdox/src/tools/cast.dart';
import 'package:pocketdox/src/tools/security/security.dart';
import 'package:pocketdox/src/tools/subscriptions/subscriptions.dart';
import 'package:pocketdox/src/ui/systemui.dart';

/// /api/oauth2-redirect
abstract final class OAuth2RedirectController {
  static Future<void> redirect(RequestEvent e) async {
    final OAuth2RedirectData data = OAuth2RedirectData();
    String appleUser = ''; // returned by Apple only

    if (e.request.method == 'POST') {
      try {
        final FormData body = FormData.of(e);
        data
          ..state = body.string('state')
          ..code = body.string('code')
          ..error = body.string('error');
        if (!body.strict) appleUser = body.string('user');
      } on Exception catch (err) {
        e.app.logger().warn('Failed to read OAuth2 redirect data', <Object?>['error', err, 'userIP', e.realIP()]);
        return _failureRedirect(e);
      }
    } else {
      final Map<String, List<String>> query = e.uri.queryParametersAll;
      data
        ..state = query['state']?.first ?? ''
        ..code = query['code']?.first ?? ''
        ..error = query['error']?.first ?? '';
    }

    if (data.state == '') {
      e.app.logger().warn('Missing OAuth2 state parameter', <Object?>['userIP', e.realIP()]);
      return _failureRedirect(e);
    }

    final Client? client = await _findClient(e, data.state);
    if (client == null) return _failureRedirect(e);

    if (data.code != '' && data.error == '') {
      // temporary store the Apple user's name so that it can be later retrieved with the authWithOAuth2 call
      // (see https://ganigeorgiev.com/pocketbase/discussions/7090)
      if (appleUser != '') {
        try {
          parseAndStoreAppleRedirectName(e.app, _appleNameKeyPrefix + data.code, appleUser);
        } on Exception catch (err) {
          // non-critical error
          e.app.logger().warn('Failed to parse and load Apple Redirect name data', <Object?>[
            'error', err, //
            'userIP', e.realIP(),
          ]);
        }
      }

      // ask for manual confirmation to minimize the risk of XSRF attack vectors
      //
      // note: custom registered clients (aka. those without realtimeClientIPKey in the store)
      // are excluded from the check for backward compatibility
      final Object? connectionIP = client.get(realtimeClientIPKey);
      final String realIP = e.realIP();
      if (connectionIP is String && connectionIP != '' && realIP != connectionIP) {
        final String key = randomString(50);
        client.set(key, data.toJson());
        return e.html(
          200,
          await renderOAuth2RedirectConfirm(
            pageTitle: 'Confirm authentication',
            state: data.state,
            key: key,
            connectionIP: connectionIP,
            redirectIP: realIP,
          ),
        );
      }
    }

    return _endRedirectClient(e, client, data);
  }

  static Future<void> confirm(RequestEvent e) async {
    final String state, key; // the key should be empty if "cancelled"
    try {
      final FormData body = FormData.of(e);
      state = body.string('state');
      key = body.string('key');
    } on Exception catch (err) {
      e.app.logger().warn('Failed to read OAuth2 redirect confirm data', <Object?>['error', err]);
      return _failureRedirect(e);
    }

    final Client? client = await _findClient(e, state);
    if (client == null) return _failureRedirect(e);

    OAuth2RedirectData data = OAuth2RedirectData(state: state);

    if (!allowRate(e, '@pb_oauth2_confirm_$state', RateLimitRule(maxRequests: 3, duration: 180))) {
      data.error = 'Too many attempts, please try again later.';
      e.app.logger().warn('OAuth2 redirect confirm - internal rate limit reached', <Object?>[
        'clientId', state, //
        'userIP', e.realIP(),
      ]);
    } else if (key == '') {
      data.error = 'Cancelled authentication.';
    } else {
      // confirmed
      final Object? stored = client.get(key);
      if (stored is Map<Object?, Object?> && stored.containsKey('code')) {
        data = OAuth2RedirectData(state: toStringValue(stored['state']))
          ..code = toStringValue(stored['code'])
          ..error = toStringValue(stored['error']);
      } else {
        data.error = 'Missing or invalid OAuth2 client data.';
      }
    }

    return _endRedirectClient(e, client, data);
  }
}

const String _oauth2SubscriptionTopic = '@oauth2';
const String _appleNameKeyPrefix = '@redirect_name_';

class OAuth2RedirectData {
  OAuth2RedirectData({this.state = '', this.code = '', this.error = ''});

  String state;
  String code;
  String error;

  /// (as a plain map it can also go to a realtime client of another isolate)
  Map<String, Object?> toJson() => <String, Object?>{'state': state, 'code': code, if (error != '') 'error': error};
}

/// The realtime client that waits for the redirect. It can belong to another isolate.
Future<Client?> _findClient(RequestEvent e, String id) async {
  Object? cause;
  try {
    final Client client = await RealtimeHub.of(e.app).clientById(id);
    if (!client.isDiscarded() && client.hasSubscription(_oauth2SubscriptionTopic)) return client;
  } on Exception catch (err) {
    cause = err;
  }
  e.app.logger().warn('Missing or invalid OAuth2 subscription client', <Object?>[
    'error', cause, //
    'clientId', id,
    'userIP', e.realIP(),
  ]);
  return null;
}

Future<void> _endRedirectClient(RequestEvent e, Client client, OAuth2RedirectData data) {
  client
    ..send(Message(name: _oauth2SubscriptionTopic, data: utf8.encode(jsonEncode(data))))
    ..unsubscribe(<String>[_oauth2SubscriptionTopic]);

  if (data.error != '' || data.code == '') {
    e.app.logger().warn('Failed OAuth2 redirect due to an error or missing code parameter', <Object?>[
      'error', data.error, //
      'clientId', data.state,
    ]);
    return _failureRedirect(e);
  }
  return _successRedirect(e);
}

Future<void> _failureRedirect(RequestEvent e) async =>
    e.html(400, await renderOAuth2RedirectFailure(pageTitle: 'Authentication failed'));

Future<void> _successRedirect(RequestEvent e) async =>
    e.html(200, await renderOAuth2RedirectSuccess(pageTitle: 'Authentication completed'));

/// parseAndStoreAppleRedirectName extracts the first and last name
/// from serializedNameData and temporary store them where all isolates see them.
///
/// This is hacky workaround to forward safely and seamlessly the Apple
/// redirect user's name back to the OAuth2 auth handler.
///
/// Note that currently Apple is the only provider that behaves like this and
/// for now it is unnecessary to check whether the redirect is coming from Apple or not.
///
/// Ideally this shouldn't be needed and will be removed in the future
/// once Apple adds a dedicated userinfo endpoint.
void parseAndStoreAppleRedirectName(App app, String nameKey, String serializedNameData) {
  if (serializedNameData == '') return;

  // just in case to prevent storing large strings in memory
  if (byteLength(nameKey) > 1000) throw const AppError('nameKey is too large');

  // https://developer.apple.com/documentation/signinwithapple/incorporating-sign-in-with-apple-into-other-platforms#Handle-the-response
  final Object? extracted = jsonDecode(serializedNameData);
  if (extracted is! Map<String, Object?>) throw const AppError('the user data must be a json object');
  final JsonObject name = JsonObject(extracted).object('name') ?? JsonObject(const <String, Object?>{});

  // truncate just in case to prevent storing large strings in memory
  final String fullName = cutBytes('${name.string('firstName', '')} ${name.string('lastName', '')}', 150).trim();
  if (fullName == '') return;

  setTemporary(app, nameKey, fullName, const Duration(minutes: 1));
}

/// Takes the name of [parseAndStoreAppleRedirectName] for the authorization [code], if there is one.
String? takeAppleRedirectName(App app, String code) {
  final Object? name = getTemporary(app, _appleNameKeyPrefix + code);
  if (name is! String) return null;
  app.sharedStore().remove(_appleNameKeyPrefix + code);
  return name;
}
