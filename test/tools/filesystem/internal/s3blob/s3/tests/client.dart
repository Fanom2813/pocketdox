// Ported from: tools/filesystem/internal/s3blob/s3/tests/client.go
//
// Package tests contains various tests helpers and utilities to assist
// with the S3 client testing.
//
// Go's http.Request/http.Response become the Request/Response of lib/src/tools/http_client.dart
// (header names are lower case there, a response without a status is a 200).
import 'dart:async';

import 'package:pocketdox/src/tools/http_client.dart';

/// NewClient creates a new test Client loaded with the specified RequestStubs.
StubClient newClient(List<RequestStub> stubs) => StubClient(stubs);

class RequestStub {
  RequestStub({required this.method, required this.url, this.match, this.response});

  final String method;

  /// plain string or regex pattern wrapped in "^pattern$"
  final String url;

  /// Gets the request with its body already read, as text (Go reads req.Body in the Match func).
  final FutureOr<bool> Function(Request req)? match;
  final Response? response;
}

class StubClient implements HTTPClient {
  StubClient(List<RequestStub> stubs) : _stubs = List<RequestStub>.of(stubs);

  final List<RequestStub> _stubs;

  /// AssertNoRemaining asserts that current client has no unprocessed requests remaining.
  void assertNoRemaining() {
    if (_stubs.isEmpty) return;

    final List<String> msgParts = <String>['not all stub requests were processed:'];
    for (final RequestStub stub in _stubs) {
      msgParts.add('- ${stub.method} ${stub.url}');
    }

    throw StateError(msgParts.join('\n'));
  }

  /// Implements the [HTTPClient] interface.
  @override
  Future<Response> send(Request req) async {
    // (iterates a copy and removes by identity, because several requests can be in flight at the same time:
    // Go guards this with a mutex)
    for (final RequestStub stub in List<RequestStub>.of(_stubs)) {
      if (req.method != stub.method) continue;

      String urlPattern = stub.url;
      if (!urlPattern.startsWith('^') && !urlPattern.endsWith(r'$')) {
        urlPattern = '^${RegExp.escape(urlPattern)}\$';
      }

      if (!RegExp(urlPattern).hasMatch(req.url.toString())) continue;

      if (stub.match != null && !await stub.match!(req)) continue;

      // remove from the remaining stubs
      _stubs.remove(stub);

      return stub.response ?? Response(200);
    }

    throw StateError(
      "the below request doesn't have a corresponding stub:\n${req.method} ${req.url}\n"
      'Headers: ${req.headers}\nBody: ${req.body == null ? '' : String.fromCharCodes(req.body!)}',
    );
  }
}
