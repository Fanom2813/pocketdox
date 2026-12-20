// Ported from: apis/middlewares_body_limit.go
//
// Dox reads the body before the middlewares run, so the limit has two steps:
//   1. Dox stops at the biggest limit of the app (see [maxRequestBody]), without holding uploads in memory.
//      A route without a limit reads its body itself (see DoxRoutes).
//   2. this middleware checks the limit of the route
import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_core/http/request/http_request_body.dart' show unreadJson;
import 'package:pocketdox/app/http/middleware/rate_limit.middleware.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/collection_query.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/tools/hook/hook.dart';
import 'package:pocketdox/src/tools/router/router.dart';

ApiError errRequestEntityTooLarge() => ApiError(413, 'Request entity too large');

const int defaultMaxBodySize = 32 << 20;

const String defaultBodyLimitMiddlewareId = 'pbBodyLimit';
const int defaultBodyLimitMiddlewarePriority = defaultRateLimitMiddlewarePriority + 10;

class BodyLimitHandler extends Handler<RequestEvent> {
  BodyLimitHandler(this.limit, {required super.func})
    : super(id: defaultBodyLimitMiddlewareId, priority: defaultBodyLimitMiddlewarePriority);

  /// In bytes. Zero or less is no limit, null when it depends on the request.
  final int? limit;
}

/// BodyLimit returns a middleware handler that changes the default request body size limit.
///
/// If limitBytes <= 0, no limit is applied.
///
/// Otherwise, if the request body size exceeds the configured limitBytes,
/// it sends 413 error response.
Handler<RequestEvent> bodyLimit(int limitBytes) {
  if (limitBytes > _biggestRouteLimit) _biggestRouteLimit = limitBytes;
  return BodyLimitHandler(
    limitBytes,
    func: (RequestEvent e) {
      applyBodyLimit(e, limitBytes);
      return e.next();
    },
  );
}

Handler<RequestEvent> dynamicCollectionBodyLimit([String collectionPathParam = 'collection']) => BodyLimitHandler(
  null,
  func: (RequestEvent e) {
    final Collection collection;
    try {
      collection = e.app.findCachedCollectionByNameOrId(e.pathValue(collectionPathParam));
    } on Exception catch (err) {
      throw e.notFoundError('Missing or invalid collection context.', err);
    }
    applyBodyLimit(e, collectionBodyLimit(collection));
    return e.next();
  },
);

final Expando<int> _limits = Expando<int>();

int collectionBodyLimit(Collection collection) => _limits[collection] ??= () {
  int limit = defaultMaxBodySize;
  if (!collection.isView()) {
    for (final Field f in collection.fields) {
      if (f case final MaxBodySizeCalculator calc) limit += calc.calculateMaxBodySize();
    }
  }
  return limit;
}();

void applyBodyLimit(RequestEvent e, int limitBytes) {
  // no limit
  if (limitBytes <= 0) return;

  final DoxRequest req = e.request;
  final int length = req.httpRequest.contentLength;
  if (length > limitBytes) throw errRequestEntityTooLarge();

  // a chunked body has no length, so the bytes that were read are counted (like Go's maxBytesReader,
  // for every kind of body)
  if (length < 0 && _readBodySize(req.requestBody) > limitBytes) throw errRequestEntityTooLarge();
}

/// The size in bytes of a body that is already read.
///
/// A JSON body that is not parsed yet and an urlencoded body give their raw bytes. A multipart body gives the
/// bytes of its field names, text values and files (the boundaries and part headers that Go counts too
/// are not kept by Dox). A body that is already parsed as JSON has no raw bytes anymore: it is encoded again.
int _readBodySize(RequestBody body) {
  // (before kind: reading the kind parses the JSON)
  final Uint8List? raw = unreadJson(body);
  if (raw != null) return raw.length;

  switch (body.kind) {
    case BodyKind.multipart:
      int size = 0;
      for (final MapEntry<String, Object> part in body.parts!) {
        final Object v = part.value;
        size += utf8.encode(part.key).length + (v is RequestFile ? v.length : utf8.encode('$v').length);
      }
      return size;
    case BodyKind.urlEncoded:
      return utf8.encode(body.text ?? '').length;
    case BodyKind.json:
      return utf8.encode(jsonEncode(body.json)).length;
    default:
      return 0;
  }
}

// -------------------------------------------------------------------

/// For the places that need a number, but have no limit.
const int noBodyLimit = 1 << 50;

int _biggestRouteLimit = defaultMaxBodySize;

App? _app;
Object? _collections;
int _biggestCollectionLimit = defaultMaxBodySize;

/// Sets the app whose collections decide about [maxRequestBody].
void useBodyLimitsOf(App app) => _app = app;

/// The biggest body that any route of this isolate takes. A bigger one gets 413 before it is read.
int maxRequestBody() {
  final App? app = _app;
  if (app == null) return noBodyLimit; // a server that starts: the limits can change later
  final CollectionsCache? cache = app.cachedCollections;
  if (cache != null && !identical(cache, _collections)) {
    _collections = cache;
    _biggestCollectionLimit = defaultMaxBodySize;
    for (final Collection c in cache.list) {
      final int limit = collectionBodyLimit(c);
      if (limit > _biggestCollectionLimit) _biggestCollectionLimit = limit;
    }
  }
  final int batch = batchBodyLimit(app);
  int max = _biggestRouteLimit;
  if (_biggestCollectionLimit > max) max = _biggestCollectionLimit;
  return batch > max ? batch : max;
}

/// The body limit of the batch endpoint.
int batchBodyLimit(App app) {
  final int max = app.settings().batch.maxBodySize;
  return max <= 0 ? 128 << 20 : max;
}
