// Partial port of: apis/middlewares.go
// The auth middlewares. The rest is in default.middleware.dart.
import 'dart:async';

import 'package:pocketdox/app/http/middleware/rate_limit.middleware.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import 'package:pocketdox/src/tools/router/router.dart';

const int defaultLoadAuthTokenMiddlewarePriority = defaultRateLimitMiddlewarePriority - 20;
const String defaultLoadAuthTokenMiddlewareId = 'pbLoadAuthToken';

const int defaultRejectUnknownTokenMiddlewarePriority = 9999;
const String defaultRejectUnknownTokenMiddlewareId = 'pbRejectUnknownToken';

const String defaultRequireGuestOnlyMiddlewareId = 'pbRequireGuestOnly';
const String defaultRequireAuthMiddlewareId = 'pbRequireAuth';
const String defaultRequireSuperuserAuthMiddlewareId = 'pbRequireSuperuserAuth';
const String defaultRequireSuperuserOrOwnerAuthMiddlewareId = 'pbRequireSuperuserOrOwnerAuth';
const String defaultRequireSameCollectionContextAuthMiddlewareId = 'pbRequireSameCollectionContextAuth';

/// RequireGuestOnly middleware requires a request to NOT have a valid
/// Authorization header.
///
/// This middleware is the opposite of [requireAuth].
Handler<RequestEvent> requireGuestOnly() => Handler<RequestEvent>(
  id: defaultRequireGuestOnlyMiddlewareId,
  func: (RequestEvent e) {
    if (e.auth != null) throw newBadRequestError('The request can be accessed only by guests.');
    return e.next();
  },
);

/// RequireAuth middleware requires a request to have a valid record Authorization header.
///
/// The auth record could be from any collection.
/// You can further filter the allowed record auth collections by specifying their names.
///
/// Example:
///
///	requireAuth()                        // any auth collection
///	requireAuth(['_superusers', 'users']) // only the listed auth collections
Handler<RequestEvent> requireAuth([List<String> optCollectionNames = const <String>[]]) =>
    Handler<RequestEvent>(id: defaultRequireAuthMiddlewareId, func: _requireAuth(optCollectionNames));

FutureOr<void> Function(RequestEvent) _requireAuth(List<String> optCollectionNames) => (RequestEvent e) {
  final Record? auth = e.auth;
  if (auth == null) throw e.unauthorizedError('The request requires valid record authorization token.');
  // check record collection name
  if (optCollectionNames.isNotEmpty && !optCollectionNames.contains(auth.collection().name)) {
    throw e.forbiddenError('The authorized record is not allowed to perform this action.');
  }
  return e.next();
};

/// RequireSuperuserAuth middleware requires a request to have
/// a valid superuser Authorization header.
Handler<RequestEvent> requireSuperuserAuth() => Handler<RequestEvent>(
  id: defaultRequireSuperuserAuthMiddlewareId,
  func: _requireAuth(const <String>[collectionNameSuperusers]),
);

/// RequireSuperuserOrOwnerAuth middleware requires a request to have
/// a valid superuser or regular record owner Authorization header set.
///
/// This middleware is similar to [requireAuth] but
/// for the auth record token expects to have the same id as the path
/// parameter ownerIdPathParam (default to "id" if empty).
Handler<RequestEvent> requireSuperuserOrOwnerAuth([String ownerIdPathParam = '']) => Handler<RequestEvent>(
  id: defaultRequireSuperuserOrOwnerAuthMiddlewareId,
  func: (RequestEvent e) {
    final Record? auth = e.auth;
    if (auth == null) throw e.unauthorizedError('The request requires superuser or record authorization token.');
    if (auth.isSuperuser()) return e.next();

    // note: it is considered "safe" to compare only the record id
    // since the auth record ids are treated as unique across all auth collections
    if (auth.id != e.pathValue(ownerIdPathParam == '' ? 'id' : ownerIdPathParam)) {
      throw e.forbiddenError('You are not allowed to perform this request.');
    }
    return e.next();
  },
);

/// RequireSameCollectionContextAuth middleware requires a request to have
/// a valid record Authorization header and the auth record's collection to
/// match the one from the route path parameter (default to "collection" if collectionParam is empty).
Handler<RequestEvent> requireSameCollectionContextAuth([String collectionPathParam = '']) => Handler<RequestEvent>(
  id: defaultRequireSameCollectionContextAuthMiddlewareId,
  func: (RequestEvent e) {
    final Record? auth = e.auth;
    if (auth == null) throw e.unauthorizedError('The request requires valid record authorization token.');

    Collection? collection;
    try {
      collection = e.app.findCachedCollectionByNameOrId(
        e.pathValue(collectionPathParam == '' ? 'collection' : collectionPathParam),
      );
    } on Exception {
      // the same answer as for another collection
    }
    if (collection == null || auth.collection().id != collection.id) {
      throw e.forbiddenError('The request requires auth record from ${auth.collection().name} collection.');
    }
    return e.next();
  },
);

/// The "Bearer" schema prefix is not required by PocketBase and it is
/// supported only for compatibility with the defaults of some HTTP clients.
String trimBearer(String token) =>
    token.length > 7 && token.substring(0, 7).toLowerCase() == 'bearer ' ? token.substring(7) : token;

String getAuthTokenFromRequest(RequestEvent e) => trimBearer(e.requestHeader('authorization'));

/// loadAuthToken attempts to load the auth context based on the "Authorization: TOKEN" header value.
///
/// This middleware does nothing in case of:
///   - missing, invalid or expired token
///   - e.auth is already loaded by another middleware
///
/// This middleware is registered by default for all routes.
///
/// Note: We don't throw an error on invalid or expired token to allow
/// users to extend with their own custom handling in external middleware(s).
Handler<RequestEvent> loadAuthToken() => Handler<RequestEvent>(
  id: defaultLoadAuthTokenMiddlewareId,
  priority: defaultLoadAuthTokenMiddlewarePriority,
  func: (RequestEvent e) {
    // already loaded by another middleware
    if (e.auth != null) return e.next();

    final String token = getAuthTokenFromRequest(e);
    if (token == '') return e.next();

    try {
      e.auth = e.app.findAuthRecordByToken(token, const <String>[tokenTypeAuth]);
    } on Exception catch (err) {
      e.app.logger().debug('loadAuthToken failure', <Object?>['error', err]);
    }
    return e.next();
  },
);

Handler<RequestEvent> rejectUnknownToken() => Handler<RequestEvent>(
  id: defaultRejectUnknownTokenMiddlewareId,
  priority: defaultRejectUnknownTokenMiddlewarePriority,
  func: (RequestEvent e) {
    // there is a token with the request but no associated auth record,
    // meaning that most likely the token is unknown, invalid or expired
    // (e.g. the user changed their password)
    if (e.auth == null && getAuthTokenFromRequest(e) != '') {
      throw e.unauthorizedError('', const AppError('unknown authorization token'));
    }
    return e.next();
  },
);
