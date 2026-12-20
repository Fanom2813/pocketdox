// Ported from: core/event_request_batch.go
import 'dart:async';

import '../tools/cast.dart';
import '../tools/validation/validation.dart' as validation;
import 'event_request.dart';

class BatchRequestEvent extends RequestEvent {
  BatchRequestEvent(super.e) : super.of();

  List<InternalRequest> batch = <InternalRequest>[];
}

class InternalRequest implements validation.Validatable {
  InternalRequest({this.method = '', this.url = '', Map<String, String>? headers, Map<String, Object?>? body})
    : headers = headers ?? <String, String>{},
      body = body ?? <String, Object?>{};

  factory InternalRequest.fromJson(Map<String, Object?> m) => InternalRequest(
    method: toStringValue(m['method']),
    url: toStringValue(m['url']),
    headers: toStringMap(m['headers']).map((String k, Object? v) => MapEntry<String, String>(k, toStringValue(v))),
    body: toStringMap(m['body']),
  );

  // note: for uploading files the value must be either *filesystem.File or []*filesystem.File
  Map<String, Object?> body;
  Map<String, String> headers;
  String method;
  String url;

  @override
  FutureOr<void> validate() => validation.validateAll(<validation.Field>[
    validation.Field('method', method, const <validation.Rule>[
      validation.required,
      validation.In(<String>['GET', 'POST', 'PUT', 'PATCH', 'DELETE']),
    ]),
    validation.Field('url', url, const <validation.Rule>[validation.required, validation.Length(0, 2000)]),
  ]);
}
