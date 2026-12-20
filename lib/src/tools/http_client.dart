// Dart only: the part of Go's net/http client that the S3, OAuth2 and download
// code needs. All requests share two connection pools.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// An outgoing request. Header names are lower case.
class Request {
  Request(this.method, this.url, {Map<String, String>? headers, this.body, this.timeout})
    : headers = headers ?? <String, String>{};

  final String method;
  final Uri url;
  final Map<String, String> headers;
  final List<int>? body;

  /// Limits the wait for the response headers, and then for each part of the body.
  final Duration? timeout;
}

/// A received response. Read the body or call [close], otherwise the connection
/// can not be used again.
class Response {
  Response(this.statusCode, {Map<String, String>? headers, Stream<List<int>>? body})
    : headers = headers ?? const <String, String>{},
      body = body ?? const Stream<List<int>>.empty();

  final int statusCode;

  /// The lower case names with their values. Repeated values are joined with ", ".
  final Map<String, String> headers;
  final Stream<List<int>> body;

  String header(String name) => headers[name.toLowerCase()] ?? '';

  Future<Uint8List> bytes() async {
    final BytesBuilder out = BytesBuilder(copy: false);
    await body.forEach(out.add);
    return out.takeBytes();
  }

  Future<String> text() async => utf8.decode(await bytes(), allowMalformed: true);

  Future<void> close() => body.drain<void>();
}

/// Sends requests. Tests give their own.
abstract interface class HTTPClient {
  Future<Response> send(Request req);
}

/// The client for everything but S3.
final HTTPClient defaultClient = IOClient();

/// An [HTTPClient] on top of dart:io with a shared connection pool.
class IOClient implements HTTPClient {
  /// [autoUncompress] false gives the body as it was stored.
  IOClient({bool autoUncompress = true})
    : _client = HttpClient()
        ..autoUncompress = autoUncompress
        ..connectionTimeout = const Duration(seconds: 30)
        ..idleTimeout = const Duration(seconds: 90);

  final HttpClient _client;

  @override
  Future<Response> send(Request req) async {
    final Future<HttpClientRequest> opening = _client.openUrl(req.method, req.url);
    final Duration? timeout = req.timeout;
    HttpClientRequest? open;
    Future<HttpClientResponse> exchange() async {
      final HttpClientRequest r = open = await opening;
      final List<int>? body = req.body;
      r.maxRedirects = 10;
      r.contentLength = body?.length ?? 0;
      req.headers.forEach((String name, String value) {
        if (name != 'host' && name != 'content-length') r.headers.set(name, value);
      });
      if (body != null) r.add(body);
      return r.close();
    }

    final Future<HttpClientResponse> pending = exchange();
    final HttpClientResponse res = timeout == null
        ? await pending
        : await pending.timeout(
            timeout,
            onTimeout: () {
              pending.ignore();
              open?.abort();
              throw TimeoutException('${req.method} ${req.url.replace(query: '')}', timeout);
            },
          );
    final Map<String, String> headers = <String, String>{};
    res.headers.forEach((String name, List<String> values) => headers[name] = values.join(', '));
    return Response(res.statusCode, headers: headers, body: timeout == null ? res : res.timeout(timeout));
  }
}
