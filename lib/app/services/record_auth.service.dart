// Ported from: apis/record_auth.go (the routes are in lib/routes/api.dart)
import 'dart:async';
import 'dart:convert';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/tools/security/security.dart';

/// The auth collection of the request.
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
