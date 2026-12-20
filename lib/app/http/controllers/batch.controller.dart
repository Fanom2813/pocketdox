// Ported from: apis/batch.go
//
// Go writes each part of a batch as a multipart request and parses it again. Here a part gets its body and
// files directly. Its Content-Type header stays the one of the batch request.
import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io';

import 'package:dox_core/dox_core.dart' show BodyKind, DoxRequest, RequestFile;
import 'package:pocketdox/app/http/controllers/record.controller.dart';
import 'package:pocketdox/app/http/middleware/body_limit.middleware.dart';
import 'package:pocketdox/app/services/record_helpers.service.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/event_request_batch.dart';
import 'package:pocketdox/src/core/json_load.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'package:pocketdox/src/tools/cast.dart';
import 'package:pocketdox/src/tools/filesystem/filesystem.dart' as filesystem;
import 'package:pocketdox/src/tools/router/router.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' as validation;

/// POST /api/batch
abstract final class BatchController {
  /// NB! When the request is submitted as multipart/form-data,
  /// the regular fields data is expected to be submitted as serialized
  /// json under the @jsonPayload field and file keys need to follow the
  /// pattern "requests.N.fileField" or  requests[N].fileField.
  static Future<void> store(RequestEvent e) async {
    final BatchConfig settings = e.app.settings().batch;
    if (!settings.enabled || settings.maxRequests <= 0) throw e.forbiddenError('Batch requests are not allowed.');

    // for now always limit
    final Duration txTimeout = Duration(seconds: settings.timeout <= 0 ? 3 : settings.timeout);

    applyBodyLimit(e, batchBodyLimit(e.app));

    // load base requests data
    final List<InternalRequest> requests;
    try {
      requests = <InternalRequest>[
        for (final JsonObject o in JsonObject(e.bindBody()).objects('requests') ?? const <JsonObject>[])
          InternalRequest.fromJson(o.map),
      ];
    } on Exception catch (err) {
      throw e.badRequestError('Failed to read the submitted batch data.', err);
    }

    // load uploaded files into each request item
    // note: expects the files to be under "requests.N.fileField" or "requests[N].fileField" format
    // 		 (the other regular fields must be put under `@jsonPayload` as serialized json)
    if (e.request.requestBody.kind == BodyKind.multipart) _loadFiles(e, requests);

    // validate batch request form
    try {
      await validation.validateAll(<validation.Field>[
        validation.Field('requests', requests, <validation.Rule>[
          validation.required,
          validation.Length(0, settings.maxRequests),
        ]),
      ]);
    } on Exception catch (err) {
      throw e.badRequestError('Invalid batch request data.', err);
    }

    final BatchRequestEvent event = BatchRequestEvent(e)..batch = requests;
    await e.app.onBatchRequest().trigger(event, (BatchRequestEvent e) async {
      final List<BatchRequestResult> results;
      try {
        results = await BatchProcessor(e, requestInfoContextBatch).process(e.batch, txTimeout);
      } on Exception catch (err) {
        throw firstApiError(err, e.badRequestError('Batch transaction failed.', err));
      }
      e.json(200, results);
    });
  }
}

typedef HandleFunc = FutureOr<void> Function(RequestEvent e);

typedef BatchActionHandlerFunc =
    HandleFunc Function(App app, InternalRequest ir, Map<String, String> params, RecordFinalizer next);

/// ValidBatchActions defines a map with the supported batch InternalRequest actions.
///
/// Note: when adding new routes make sure that their middlewares are inlined!
final Map<RegExp, BatchActionHandlerFunc> validBatchActions = <RegExp, BatchActionHandlerFunc>{
  // "upsert" handler
  RegExp(r'^PUT /api/collections/(?<collection>[^\/\?]+)/records(?<query>\?.*)?$'):
      (App app, InternalRequest ir, Map<String, String> params, RecordFinalizer next) {
        final String path = '/api/collections/${params['collection']}/records';
        final String query = params['query'] ?? '';
        final String id = toStringValue(ir.body['id']);
        if (id != '' && _exists(app, params['collection']!, id)) {
          // update
          params['id'] = id; // required for the path value
          ir
            ..method = 'PATCH'
            ..url = '$path/$id$query';
          return RecordController.update(responseWriteAfterTx: false, optFinalizer: next);
        }
        // create
        ir
          ..method = 'POST'
          ..url = '$path$query';
        return RecordController.store(responseWriteAfterTx: false, optFinalizer: next);
      },
  RegExp(r'^POST /api/collections/(?<collection>[^\/\?]+)/records(\?.*)?$'):
      (App app, InternalRequest ir, Map<String, String> params, RecordFinalizer next) =>
          RecordController.store(responseWriteAfterTx: false, optFinalizer: next),
  RegExp(r'^PATCH /api/collections/(?<collection>[^\/\?]+)/records/(?<id>[^\/\?]+)(\?.*)?$'):
      (App app, InternalRequest ir, Map<String, String> params, RecordFinalizer next) =>
          RecordController.update(responseWriteAfterTx: false, optFinalizer: next),
  RegExp(r'^DELETE /api/collections/(?<collection>[^\/\?]+)/records/(?<id>[^\/\?]+)(\?.*)?$'):
      (App app, InternalRequest ir, Map<String, String> params, RecordFinalizer next) =>
          RecordController.destroy(responseWriteAfterTx: false, optFinalizer: next),
};

bool _exists(App app, String collection, String id) {
  try {
    app.findRecordById(collection, id);
    return true;
  } on Exception {
    return false;
  }
}

class BatchRequestResult {
  BatchRequestResult(this.status, this.body);

  final int status;
  final Object? body;

  Map<String, Object?> toJson() => <String, Object?>{'body': body, 'status': status};
}

final RegExp _fileKey = RegExp(r'^requests(?:\.(\d+)\.|\[(\d+)\]\.)(.*)$');

void _loadFiles(RequestEvent e, List<InternalRequest> requests) {
  for (final MapEntry<String, Object> part in e.request.requestBody.parts!) {
    final Object v = part.value;
    final RegExpMatch? m = v is RequestFile ? _fileKey.firstMatch(part.key) : null;
    if (m == null) continue;
    final int? i = int.tryParse(m[1] ?? m[2]!);
    // ("01" is not a valid position)
    if (i == null || i >= requests.length || '$i' != (m[1] ?? m[2])) continue;
    final Map<String, Object?> body = requests[i].body;
    final Object? files = body[m[3]!];
    final List<filesystem.File> list = files is List<filesystem.File> ? files : body[m[3]!] = <filesystem.File>[];
    list.add(filesystem.newFileFromMultipart(v as RequestFile));
  }
}

class BatchProcessor {
  BatchProcessor(this._baseEvent, this._infoContext);

  final RequestEvent _baseEvent;
  final String _infoContext;
  final List<BatchRequestResult> _results = <BatchRequestResult>[];
  int _failedIndex = 0;
  bool _stopped = false;

  Future<List<BatchRequestResult>> process(List<InternalRequest> batch, Duration timeout) =>
      _baseEvent.app.runInTransaction((App txApp) async {
        try {
          await _process(txApp, batch, 0).timeout(
            timeout,
            // note: we don't return 408 Reques Timeout error because
            // some browsers perform automatic retry behind the scenes
            // which are hard to debug and unnecessary
            onTimeout: () => throw const _BatchTimeout(),
          );
        } on _BatchTimeout {
          throw const AppError('batch transaction timeout');
        } on Exception catch (err) {
          throw validation.ValidationErrors(<String, Object?>{
            'requests': validation.ValidationErrors(<String, Object?>{
              '$_failedIndex': BatchResponseError(
                code: 'batch_request_failed',
                message: 'Batch request failed.',
                err: toApiError(err),
              ),
            }),
          });
        } finally {
          // used to interupts the recursive processing calls in case of a timeout or connection close
          _stopped = true;
        }
        // note: due to the process recursion the final results order is reversed
        return _results.reversed.toList();
      });

  /// Each part runs inside of the one before it, so that the hooks of a part end after all later parts.
  Future<void> _process(App activeApp, List<InternalRequest> batch, int i) async {
    if (_stopped || i >= batch.length) return;
    _results.add(
      await _processInternalRequest(activeApp, _baseEvent, batch[i], _infoContext, (Record _) async {
        if (i + 1 >= batch.length) return;
        try {
          await _process(activeApp, batch, i + 1);
        } catch (_) {
          // update the failed batch index (if not already)
          if (_failedIndex == 0) _failedIndex = i + 1;
          rethrow;
        }
      }),
    );
  }
}

class _BatchTimeout implements Exception {
  const _BatchTimeout();
}

Future<BatchRequestResult> _processInternalRequest(
  App activeApp,
  RequestEvent baseEvent,
  InternalRequest ir,
  String infoContext,
  RecordFinalizer next,
) async {
  final String full = '${ir.method.toUpperCase()} ${ir.url}';
  HandleFunc? handle;
  final Map<String, String> params = <String, String>{};
  for (final MapEntry<RegExp, BatchActionHandlerFunc> a in validBatchActions.entries) {
    final RegExpMatch? m = a.key.firstMatch(full);
    if (m == null) continue;
    for (final String name in m.groupNames) {
      params[name] = m.namedGroup(name) ?? '';
    }
    handle = a.value(activeApp, ir, params, next);
    break;
  }
  if (handle == null) throw const AppError('unknown batch request action');

  // construct a new request
  // ---------------------------------------------------------------
  final DoxRequest base = baseEvent.request;
  final Uri uri = base.httpRequest.uri.resolve(ir.url);
  final HttpHeaders headers = ir.headers.isEmpty ? base.httpHeaders : _Headers(base.httpHeaders, ir.headers);
  final _InnerRequest inner = _InnerRequest(base.httpRequest, ir.method.toUpperCase(), uri, headers);

  final RequestEvent event =
      RequestEvent.detached(
          activeApp,
          DoxRequest(
            route: base.route,
            uri: uri,
            httpHeaders: headers,
            httpRequest: inner,
            contentType: base.contentType,
            clientIp: base.clientIp,
            scheme: base.scheme(),
          ),
        )
        ..auth = baseEvent.auth
        ..setAll(baseEvent.getAll())
        // load RequestInfo context
        ..set(requestEventKeyInfoContext, infoContext == '' ? requestInfoContextDefault : infoContext);

  // separate regular fields from files
  final Map<String, Object?> body = <String, Object?>{};
  final Map<String, List<filesystem.File>> files = <String, List<filesystem.File>>{};
  ir.body.forEach((String k, Object? v) {
    if (v is filesystem.File) {
      files[k] = <filesystem.File>[v];
    } else if (v is List && v.isNotEmpty && v.every((Object? f) => f is filesystem.File)) {
      files[k] = v.cast<filesystem.File>();
    } else {
      body[k] = v;
    }
  });
  event.state
    ..pattern = full
    // load batch request path params
    ..pathValues = params
    ..body = body
    ..files = files;

  // execute
  // ---------------------------------------------------------------
  final FutureOr<void> r = handle(event);
  if (r is Future<void>) await r;

  final Object? out = event.response.body;
  return BatchRequestResult(
    event.response.status() == 0 ? 200 : event.response.status(),
    // as text, because the next parts can change the same objects
    switch (out) {
      JsonBody() => JsonRaw(encodeJson(out)),
      // (the JSON is made at once when there are hooks)
      List<int>() when event.response.header().get('Content-Type') == 'application/json' => JsonRaw(utf8.decode(out)),
      _ => out,
    },
  );
}

/// The HTTP request of one part: the one of the batch with its own method, url and headers.
class _InnerRequest implements HttpRequest {
  _InnerRequest(this._base, this.method, this.uri, this.headers);

  final HttpRequest _base;

  @override
  final String method;
  @override
  final Uri uri;
  @override
  final HttpHeaders headers;

  @override
  int get contentLength => 0;
  @override
  HttpConnectionInfo? get connectionInfo => _base.connectionInfo;
  @override
  X509Certificate? get certificate => _base.certificate;
  @override
  List<Cookie> get cookies => _base.cookies;
  @override
  String get protocolVersion => _base.protocolVersion;
  @override
  bool get persistentConnection => _base.persistentConnection;
  @override
  Uri get requestedUri => _base.requestedUri.resolveUri(uri);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName} is not available for a part of a batch request');
}

class _Headers implements HttpHeaders {
  _Headers(this._base, Map<String, String> own) {
    own.forEach((String k, String v) {
      // individual Authorization header keys don't have affect
      // because the auth state is populated from the base event
      final String name = k.toLowerCase();
      if (name != 'authorization') _own[name] = <String>[v];
    });
  }

  final HttpHeaders _base;
  final Map<String, List<String>> _own = <String, List<String>>{};

  @override
  List<String>? operator [](String name) => _own[name.toLowerCase()] ?? _base[name];

  @override
  String? value(String name) => this[name]?.first;

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _base.forEach((String name, List<String> values) {
      if (!_own.containsKey(name.toLowerCase())) action(name, values);
    });
    _own.forEach(action);
  }

  @override
  String? get host => _base.host;
  @override
  ContentType? get contentType => _base.contentType;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName} is not available for a part of a batch request');
}

// -------------------------------------------------------------------

class BatchResponseError implements Exception, SafeErrorItem, SafeErrorResolver {
  BatchResponseError({required this.code, required this.message, required this.err});

  final ApiError err;
  @override
  final String code;
  @override
  final String message;

  @override
  Object? resolve(Map<String, Object?> errData) => errData..['response'] = err;

  Map<String, Object?> toJson() => <String, Object?>{'message': message, 'code': code, 'response': err};

  @override
  String toString() => message;
}
