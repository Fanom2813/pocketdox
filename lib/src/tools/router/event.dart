// Ported from: tools/router/event.go
//
// Not ported: xml bodies and xml responses, fileFS is in lib/app/services/static_files.service.dart.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart';

import '../filesystem/filesystem.dart' as filesystem;
import '../hook/hook.dart';
import '../picker/picker.dart';
import 'error.dart';
import 'response.dart';
import 'unmarshal_request_data.dart';

const String indexPage = 'index.html';

ApiError errUnsupportedContentType() => newBadRequestError('Unsupported Content-Type');
ApiError errInvalidRedirectStatusCode() => newInternalServerError('Invalid redirect status code');
ApiError errFileNotFound() => newNotFoundError('File not found');

/// The part of a request that all events of that request share: Go embeds the same *RequestEvent
/// pointer in each of them.
class EventState {
  EventState(this.request, {bool detached = false}) : response = ResponseWriter(detached ? null : request);

  final DoxRequest request;
  final ResponseWriter response;
  Map<String, Object?>? store;

  /// Whether a hook, a middleware or a route of the user can run in this request.
  bool hasCustomCode = false;

  /// The pattern of the matched route, with its method ("GET /api/{id}").
  String pattern = '';

  /// The values of the route placeholders.
  Map<String, dynamic> pathValues = const <String, dynamic>{};
  Map<String, Object?>? body;

  /// The request headers that a hook has changed, with lower case names. (The ones of Dox can not change.)
  Map<String, String>? headers;

  /// The address when a hook has changed it. (The one of Dox can not change.)
  Uri? uri;

  /// The uploads of a request inside of a batch. Null for a normal request.
  Map<String, List<filesystem.File>>? files;
}

/// Event specifies based Route handler event that is usually intended
/// to be embedded as part of a custom event struct.
abstract class RouterEvent<S extends EventState> extends Event {
  RouterEvent(this.state);

  final S state;

  @override
  void beforeCustomCode() => state.hasCustomCode = true;

  DoxRequest get request => state.request;
  ResponseWriter get response => state.response;

  /// The address of the request, with the changes of the hooks.
  Uri get uri => state.uri ?? request.uri;

  /// The value of the "fields" query parameter (if any).
  String get pickedFields {
    final Object? v = state.uri == null ? request.query['fields'] : state.uri!.queryParameters['fields'];
    return v is String ? v : '';
  }

  /// The value of the route placeholder [name], or an empty string.
  String pathValue(String name) => '${state.pathValues[name] ?? ''}';

  /// The first value of the request header [name], or an empty string.
  String requestHeader(String name) =>
      state.headers?[name.toLowerCase()] ?? request.httpHeaders[name]?.first ?? '';

  /// Written reports whether the current response has already been written.
  bool written() => response.written();

  /// Status reports the status code of the current response.
  int status() => response.status();

  /// IsTLS reports whether the connection on which the request was received is TLS.
  bool isTLS() => request.isSecure();

  /// SetCookie is an alias for adding a Set-Cookie header.
  void setCookie(Cookie cookie) => response.header().add('Set-Cookie', cookie.toString());

  /// RemoteIP returns the IP address of the client that sent the request.
  ///
  /// IPv6 addresses are returned expanded.
  /// For example, "2001:db8::1" becomes "2001:0db8:0000:0000:0000:0000:0000:0001".
  ///
  /// Note that if you are behind reverse proxy(ies), this method returns
  /// the IP of the last connecting proxy.
  String remoteIP() {
    return normalizeRemoteIP(request.httpRequest.connectionInfo?.remoteAddress.address ?? request.clientIp);
  }

  /// FindUploadedFiles extracts all form files of [key] from a http request
  /// and returns them as filesystem files.
  List<filesystem.File> findUploadedFiles(String key) {
    final List<filesystem.File> files = uploadedFiles(key);
    if (files.isEmpty) throw newBadRequestError('http: no such file');
    return files;
  }

  /// Same as [findUploadedFiles], with an empty list when there are none.
  List<filesystem.File> uploadedFiles(String key) =>
      state.files?[key] ??
      <filesystem.File>[
      for (final MapEntry<String, Object> part
          in request.requestBody.parts ?? const <MapEntry<String, Object>>[])
        if (part.key == key && part.value is RequestFile)
          filesystem.newFileFromMultipart(part.value as RequestFile),
      ];

  // Store
  // -------------------------------------------------------------------

  /// Get retrieves single value from the current event data store.
  Object? get(String key) => state.store?[key];

  /// GetAll returns a copy of the current event data store.
  Map<String, Object?> getAll() => <String, Object?>{...?state.store};

  /// Set saves single value into the current event data store.
  void set(String key, Object? value) => (state.store ??= <String, Object?>{})[key] = value;

  /// SetAll saves all items from [m] into the current event data store.
  void setAll(Map<String, Object?> m) => (state.store ??= <String, Object?>{}).addAll(m);

  // Response writers
  // -------------------------------------------------------------------

  /// String writes a plain string response.
  void string(int status, String data) => _send(status, 'text/plain; charset=utf-8', data);

  /// HTML writes an HTML response.
  void html(int status, String data) => _send(status, 'text/html; charset=utf-8', data);

  /// JSON writes a JSON response.
  ///
  /// It also provides a generic response data fields picker if the "fields" query parameter is set.
  /// For example, if you are requesting `?fields=a,b` for `e.json(200, {"a":1, "b":2, "c":3})`,
  /// it should result in a JSON response like: `{"a":1, "b": 2}`.
  void json(int status, Object? data) {
    Object? out = data;
    if (status >= 200 && status <= 299) {
      final String fields = pickedFields;
      if (fields != '') {
        try {
          out = pick(data, fields);
        } on InvalidModifierDataException {
          // ignored like in PocketBase: the data goes out as it is
        }
      }
    }
    // Like in Go a later change of [data] is not sent. When only PocketDox itself runs nothing changes it, so Dox
    // writes the JSON directly into the response, without a copy.
    _send(status, 'application/json', state.hasCustomCode ? JSON.bytes(out) : JsonBody(out));
  }

  /// Stream streams the specified reader into the response.
  void stream(int status, String contentType, Stream<List<int>> reader) {
    response.header().set('Content-Type', contentType);
    response.send(status, reader);
  }

  /// Blob writes a blob (bytes slice) response.
  void blob(int status, String contentType, Uint8List b) => _send(status, contentType, b);

  void _send(int status, String contentType, Object body) {
    response.header().setIfEmpty('Content-Type', contentType);
    response.send(status, body);
  }

  /// Flush sends what is written so far to the client.
  Future<void> flush() => response.flush();

  /// NoContent writes a response with no body (ex. 204).
  void noContent(int status) => response.writeHeader(status);

  /// Redirect writes a redirect response to the specified url.
  /// The status code must be in between 300 – 399 range.
  void redirect(int status, String url) {
    if (status < 300 || status > 399) throw errInvalidRedirectStatusCode();
    response.header().set('Location', url);
    response.writeHeader(status);
  }

  // ApiError helpers
  // -------------------------------------------------------------------

  ApiError error(int status, String message, [Object? errData]) => ApiError(status, message, errData);
  ApiError badRequestError([String message = '', Object? errData]) => newBadRequestError(message, errData);
  ApiError notFoundError([String message = '', Object? errData]) => newNotFoundError(message, errData);
  ApiError forbiddenError([String message = '', Object? errData]) => newForbiddenError(message, errData);
  ApiError unauthorizedError([String message = '', Object? errData]) =>
      newUnauthorizedError(message, errData);
  ApiError tooManyRequestsError([String message = '', Object? errData]) =>
      newTooManyRequestsError(message, errData);
  ApiError internalServerError([String message = '', Object? errData]) =>
      newInternalServerError(message, errData);

  // Binders
  // -------------------------------------------------------------------

  /// The request body as a map. It is decoded once for all events of the request.
  ///
  /// Dox has read the body before the handler runs, so this never waits.
  Map<String, Object?> bindBody() => state.body ??= _readBody();

  Map<String, Object?> _readBody() {
    final RequestBody body = request.requestBody;
    switch (body.kind) {
      case BodyKind.none:
        if (request.httpRequest.contentLength > 0) throw errUnsupportedContentType();
        return <String, Object?>{};
      case BodyKind.json:
        final Object? data = body.json;
        if (data is Map<String, Object?>) return data;
        if (data == null) return <String, Object?>{};
        throw const FormatException('the json body must be an object');
      case BodyKind.invalidJson:
        throw const FormatException('invalid json body');
      case BodyKind.urlEncoded:
        return unmarshalRequestData(Uri(query: body.text).queryParametersAll);
      case BodyKind.multipart:
        // files are not part of the body, see findUploadedFiles
        final Map<String, List<Object>> values = <String, List<Object>>{};
        for (final MapEntry<String, Object> part in body.parts!) {
          if (part.value is String) (values[part.key] ??= <Object>[]).add(part.value);
        }
        return unmarshalRequestData(values);
      case BodyKind.other:
        if (request.httpRequest.contentLength == 0) return <String, Object?>{};
        throw errUnsupportedContentType();
    }
  }
}

/// A JSON response body. Dox writes a bare String as text, so every JSON value goes out in this wrapper.
class JsonBody implements JsonWritable {
  const JsonBody(this.data);

  final Object? data;

  @override
  void writeJson(JsonWriter w) => w.value(data);

  Object? toJson() => data;
}

/// The normalized form of a remote address, "invalid IP" when it has none.
String normalizeRemoteIP(String? ip) {
  // an IPv4 client of a socket that listens for both
  if (ip != null && ip.startsWith('::ffff:') && ip.contains('.')) ip = ip.substring(7);
  return ip == null ? 'invalid IP' : expandIP(ip) ?? 'invalid IP';
}

/// The canonical form of an IP address with IPv6 written in full, or null when [ip] is not valid.
String? expandIP(String ip) {
  // the common case first
  if (!ip.contains(':')) {
    final InternetAddress? a = InternetAddress.tryParse(ip);
    return a != null && a.type == InternetAddressType.IPv4 && a.address == ip ? ip : null;
  }
  final int zone = ip.indexOf('%');
  final InternetAddress? a = InternetAddress.tryParse(zone < 0 ? ip : ip.substring(0, zone));
  if (a == null) return null;
  final Uint8List b = a.rawAddress;
  if (b.length == 4) return a.address;
  final StringBuffer s = StringBuffer();
  for (int i = 0; i < 16; i += 2) {
    if (i > 0) s.write(':');
    s.write((b[i] << 8 | b[i + 1]).toRadixString(16).padLeft(4, '0'));
  }
  // Go writes an IPv4-mapped address as ::ffff:1.2.3.4 here
  final String text = s.toString();
  if (text.startsWith('0000:0000:0000:0000:0000:ffff:')) {
    return '0000:0000:0000:0000:0000:ffff:${b[12]}.${b[13]}.${b[14]}.${b[15]}';
  }
  return zone < 0 ? text : text + ip.substring(zone);
}
