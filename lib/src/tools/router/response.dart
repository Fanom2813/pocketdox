// Ported from: tools/router/router.go (the response writer; BuildMux is in lib/src/http/dox_routes.dart)
//
// Go handlers write to the socket while they run. Here the event collects the answer, and Dox sends it
// when the handler chain ends. Streams go out chunk by chunk, so nothing big is held in memory.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';
import 'package:dox_http_native/dox_http_native.dart' show NativeResponse;

/// The response headers, with Go's http.Header methods.
class ResponseHeader {
  // lower case name -> (the name as it is sent, the values)
  final Map<String, (String, List<String>)> _values = <String, (String, List<String>)>{};

  String get(String key) => _values[key.toLowerCase()]?.$2.first ?? '';

  List<String> values(String key) => _values[key.toLowerCase()]?.$2 ?? const <String>[];

  void set(String key, String value) => _values[key.toLowerCase()] = (key, <String>[value]);

  void setIfEmpty(String key, String value) {
    if (get(key) == '') set(key, value);
  }

  void add(String key, String value) {
    final (String, List<String>)? v = _values[key.toLowerCase()];
    if (v == null) {
      set(key, value);
    } else {
      v.$2.add(value);
    }
  }

  void del(String key) => _values.remove(key.toLowerCase());

  void forEach(void Function(String key, List<String> values) fn) {
    for (final (String, List<String>) v in _values.values) {
      fn(v.$1, v.$2);
    }
  }
}

class ResponseWriter {
  /// Without a [_request] (a part of a batch) the answer is only collected.
  ResponseWriter([this._request]);

  final DoxRequest? _request;
  bool _streaming = false;

  final ResponseHeader _header = ResponseHeader();
  int _status = 0;
  Object? _body;
  BytesBuilder? _bytes;

  ResponseHeader header() => _header;

  /// What will be sent: a String, bytes, a stream, or a value that Dox writes as JSON.
  Object? get body => _bytes?.toBytes() ?? _body;
  set body(Object? v) {
    _bytes = null;
    _body = v;
  }

  /// Reports whether the current response was already written.
  bool written() => _status != 0;

  /// The written response status code.
  int status() => _status;

  void writeHeader(int status) {
    if (_status == 0) _status = status;
  }

  /// Writes a whole body: a String, bytes, a stream, or a value that Dox writes as JSON.
  ///
  /// Like in Go the first status stays, and a body after another one is added to it.
  void send(int status, Object? body) {
    writeHeader(status);
    if (body == null) return;
    // the usual case: the only body, which Dox can write without a copy
    if (!_streaming && _body == null && _bytes == null && _allowsBody) {
      _body = body;
    } else {
      _append(body);
    }
  }

  /// Adds bytes or text to the body.
  void write(Object data) {
    writeHeader(200);
    _append(data);
  }

  /// These have no body in HTTP, so Go refuses to write one.
  bool get _allowsBody => _status != 204 && _status != 304;

  void _append(Object data) {
    if (_hijacked || !_allowsBody) return;
    final Object? first = _body;
    if (data is Stream<List<int>> || first is Stream<List<int>>) {
      final Uint8List? start = _bytes?.takeBytes();
      _bytes = null;
      _body = _joined(<Object>[?first, ?start, data]);
      return;
    }
    final BytesBuilder bytes = _bytes ??= BytesBuilder(copy: false);
    if (first != null) {
      _body = null;
      bytes.add(_toBytes(first));
    }
    bytes.add(_toBytes(data));
  }

  static List<int> _toBytes(Object data) => switch (data) {
    String() => utf8.encode(data),
    List<int>() => data,
    _ => JSON.bytes(data),
  };

  static Stream<List<int>> _joined(List<Object> parts) async* {
    for (final Object part in parts) {
      if (part is Stream<List<int>>) {
        yield* part;
      } else {
        yield _toBytes(part);
      }
    }
  }

  /// Gives what is written so far to the connection.
  Future<void> _drain(HttpResponse res) async {
    final Object? body = _bytes?.takeBytes() ?? _body;
    _bytes = null;
    _body = null;
    if (body is Stream<List<int>>) {
      await res.addStream(body);
    } else if (body != null) {
      final List<int> bytes = _toBytes(body);
      if (bytes.isNotEmpty) res.add(bytes);
    }
  }

  /// Flush sends the head and everything that is written so far. The handler goes on, and what it writes
  /// later goes out with the next flush. It waits when the client reads too slowly.
  ///
  /// (Dox holds the first 64 KB of a streamed body back, so live data like SSE has to go this way.)
  Future<void> flush() async {
    final DoxRequest? req = _request;
    if (req == null) return;
    final HttpResponse res = req.httpRequest.response;
    if (!_streaming) {
      _streaming = true;
      writeHeader(200);
      req.takeOverResponse();
      res.statusCode = _status;
      _header.forEach(res.headers.set);
    }
    await _drain(res);
    await res.flush();
  }

  bool _hijacked = false;

  /// Gives the connection away, eg. to a WebSocket. Nothing more is sent here.
  void hijack(int status) {
    _streaming = _hijacked = true;
    writeHeader(status);
    _request?.takeOverResponse();
  }

  /// True after the first [flush].
  bool get streaming => _streaming;

  /// Completes when the client is gone, or after the end of a [streaming] response.
  Future<void> get gone {
    final HttpResponse? res = _request?.httpRequest.response;
    if (res is! NativeResponse) return res?.done ?? Completer<void>().future;
    return _streaming ? Future.any(<Future<void>>[res.gone, res.done]) : res.gone;
  }

  /// Ends a [streaming] response.
  Future<void> end() async {
    if (_hijacked) return;
    final HttpResponse res = _request!.httpRequest.response;
    try {
      await _drain(res);
      await res.close();
    } on IOException {
      // the client is gone
    }
  }

  DoxResponse toDox() {
    final DoxResponse res = DoxResponse(null).statusCode(_status == 0 ? 200 : _status);
    Object? body = _bytes?.takeBytes() ?? _body;
    // Dox sets its own type for JSON. With another type it gets the bytes.
    if (body != null && body is! String && body is! Uint8List && body is! Stream<List<int>>) {
      final String type = _header.get('Content-Type');
      if (type != '' && type != 'application/json') {
        final List<int> bytes = JSON.bytes(body);
        body = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
      }
    }
    // Without a charset in the type Dox would write text as Latin-1, and change the bytes of a body.
    if (body is String || body is Uint8List) _request?.httpRequest.response.encoding = utf8;
    if (body is Uint8List) {
      res.contentBytes(body);
    } else if (body != null) {
      res.content(body);
    } else {
      // no body has no type (the server starts with text/plain)
      _request?.httpRequest.response.headers.removeAll(HttpHeaders.contentTypeHeader);
    }
    _header.forEach((String key, List<String> values) {
      if (key.length == 12 && key.toLowerCase() == 'content-type') {
        res.contentType(_contentType(values.first));
      } else {
        // (the server has its own value for some headers, eg. X-Frame-Options)
        res.header(key, values.length == 1 ? values.first : values, replace: true);
      }
    });
    return res;
  }

  static final ContentType json = ContentType('application', 'json');

  static ContentType _contentType(String value) =>
      value == 'application/json' ? json : ContentType.parse(value);
}
