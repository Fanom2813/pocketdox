// Ported from: tests/api.go
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart' show Route;
import 'package:dox_core/testing.dart';
import 'package:pocketdox/routes/pocket_router.dart';
import 'package:pocketdox/src/http/dox_routes.dart';
import 'package:pocketdox/app/http/middleware/body_limit.middleware.dart';
import 'package:pocketdox/config/app.dart' show PocketConfig;
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:test/test.dart' as t;

import 'test_app.dart';

/// ApiScenario defines a single api request test case/scenario.
class ApiScenario {
  ApiScenario({
    this.name = '',
    this.method = '',
    this.url = '',
    this.body,
    this.headers = const <String, String>{},
    this.delay = Duration.zero,
    this.timeout = Duration.zero,
    this.disableTestAppCleanup = false,
    this.expectedStatus = 0,
    this.expectedContent = const <String>[],
    this.notExpectedContent = const <String>[],
    this.expectedEvents = const <String, int>{},
    this.testAppFactory,
    this.beforeTestFunc,
    this.afterTestFunc,
    this.sequenceFunc,
  });

  /// name is the test name.
  String name;

  /// method is the HTTP method of the test request to use.
  String method;

  /// url is the url/path of the endpoint you want to test.
  String url;

  /// body specifies the body to send with the request: a String (sent as is),
  /// a `List<int>` (bytes) or a Map/List (sent as JSON). Go takes an io.Reader.
  ///
  /// For example: `'{"title":"abc"}'`
  Object? body;

  /// headers specifies the headers to send with the request (e.g. "Authorization": "abc")
  Map<String, String> headers;

  /// delay adds a delay before checking the expectations usually
  /// to ensure that all fired non-awaited tasks have finished.
  Duration delay;

  /// timeout specifies how long to wait before cancelling the request.
  ///
  /// A zero or negative value means that there will be no timeout.
  Duration timeout;

  /// disableTestAppCleanup disables the builtin TestApp cleanup at
  /// the end of the ApiScenario execution.
  ///
  /// This option works only when explicit testAppFactory is specified
  /// and means that the developer is responsible to do the necessary
  /// after test cleanup on their own (e.g. by manually calling testApp.cleanup()).
  bool disableTestAppCleanup;

  // expectations
  // ---------------------------------------------------------------

  /// expectedStatus specifies the expected response HTTP status code.
  int expectedStatus;

  /// List of keywords that MUST exist in the response body.
  ///
  /// Either expectedContent or notExpectedContent must be set if the response body is non-empty.
  /// Leave both fields empty if you want to ensure that the response didn't have any body (e.g. 204).
  List<String> expectedContent;

  /// List of keywords that MUST NOT exist in the response body.
  ///
  /// Either expectedContent or notExpectedContent must be set if the response body is non-empty.
  /// Leave both fields empty if you want to ensure that the response didn't have any body (e.g. 204).
  List<String> notExpectedContent;

  /// List of hook events to check whether they were fired or not.
  ///
  /// You can use the wildcard "*" event key if you want to ensure
  /// that no other hook events except those listed have been fired.
  ///
  /// For example:
  ///
  ///     {'*': 0} // no hook events were fired
  ///     {'*': 0, 'EventA': 2} // no hook events, except EventA were fired
  ///     {'EventA': 2, 'EventB': 0} // ensures that EventA was fired exactly 2 times and EventB exactly 0 times.
  Map<String, int> expectedEvents;

  // test hooks
  // ---------------------------------------------------------------

  FutureOr<TestApp> Function()? testAppFactory;
  FutureOr<void> Function(TestApp app, ServeEvent e)? beforeTestFunc;
  FutureOr<void> Function(TestApp app, TestResponse res)? afterTestFunc;

  /// sequenceFunc is a PocketDox-only extension (Go tests call `mux.ServeHTTP` directly, several times,
  /// against the same router; there is no such loop in a declarative ApiScenario).
  ///
  /// When set, the scenario only registers the routes (beforeTestFunc) and hands a `send` function to
  /// sequenceFunc; no request is made with method/url and the expectedStatus/content/events are not checked.
  FutureOr<void> Function(
    TestApp app,
    Future<TestResponse> Function(String method, String url, {Object? body, Map<String, String> headers}) send,
  )?
  sequenceFunc;

  /// clone returns a copy of the scenario (Go copies the struct by value).
  ApiScenario clone() => ApiScenario(
    name: name,
    method: method,
    url: url,
    body: body,
    headers: Map<String, String>.of(headers),
    delay: delay,
    timeout: timeout,
    disableTestAppCleanup: disableTestAppCleanup,
    expectedStatus: expectedStatus,
    expectedContent: List<String>.of(expectedContent),
    notExpectedContent: List<String>.of(notExpectedContent),
    expectedEvents: Map<String, int>.of(expectedEvents),
    testAppFactory: testAppFactory,
    beforeTestFunc: beforeTestFunc,
    afterTestFunc: afterTestFunc,
    sequenceFunc: sequenceFunc,
  );

  /// test registers the test scenario (the Go `scenario.Test(t)`).
  /// Call it from main() or from a group().
  ///
  /// Example:
  ///
  ///     ApiScenario(
  ///       name: 'list example collection',
  ///       method: 'GET',
  ///       url: '/api/collections/example/records',
  ///       expectedStatus: 200,
  ///       expectedContent: <String>['"totalItems":3'],
  ///       expectedEvents: <String, int>{'OnRecordsListRequest': 1, 'OnRecordEnrich': 3},
  ///     ).test();
  void test() {
    t.test(normalizedName(), _run);
  }

  String normalizedName() {
    if (name == '') {
      return '$method:$url';
    }
    return name;
  }

  Future<void> _run() async {
    final TestApp testApp;
    if (testAppFactory != null) {
      testApp = await testAppFactory!();
    } else {
      testApp = await newTestApp();
    }

    try {
      await _execute(testApp);
    } finally {
      if (testAppFactory == null || !disableTestAppCleanup) {
        await testApp.cleanup();
      }
    }
  }

  Future<void> _execute(TestApp testApp) async {
    final _Server server = await _startServer(testApp);

    try {
      // manually trigger the serve event to ensure that custom app routes and middlewares are registered
      final ServeEvent serveEvent = server.serveEvent;

      await testApp.onServe().trigger(serveEvent, (ServeEvent e) async {
        if (beforeTestFunc != null) {
          await beforeTestFunc!(testApp, e);
        }

        // reset the event counters in case a hook was triggered from a before func (eg. db save)
        testApp.resetEventCalls();

        if (sequenceFunc != null) {
          _mountRoutes(server.serveEvent);
          await sequenceFunc!(testApp, (String m, String u, {Object? body, Map<String, String> headers = const <String, String>{}}) {
            final Map<String, String> h = <String, String>{'content-type': 'application/json'};
            headers.forEach((String k, String v) => h[k.toLowerCase()] = v.trim());
            return server.client.send(m, u, body: body, headers: h);
          });
          return;
        }

        // execute request (the timeout middleware of Go is done by the client)
        final Map<String, String> reqHeaders = <String, String>{'content-type': 'application/json'};
        // trim whitespaces for consistency with the net/http request parsing
        headers.forEach((String k, String v) => reqHeaders[k.toLowerCase()] = v.trim());

        final TestResponse res = await _send(server, method, url, body, reqHeaders, timeout);

        // Go uses t.Errorf for these checks: collect all failures and continue, so that the
        // remaining checks and afterTestFunc still run.
        final List<String> failures = <String>[];

        if (res.status != expectedStatus) {
          failures.add('Expected status code $expectedStatus, got ${res.status}');
        }

        // @todo consider removing in favour of an awaited event queue
        if (delay > Duration.zero) {
          await Future<void>.delayed(delay);
        }

        if (expectedContent.isEmpty && notExpectedContent.isEmpty) {
          if (res.bodyBytes.isNotEmpty) {
            failures.add('Expected empty body, got \n${res.body}');
          }
        } else {
          final String normalizedBody = _normalizeJson(res.body);

          for (final String item in expectedContent) {
            if (!normalizedBody.contains(item)) {
              failures.add('Cannot find $item in response body \n$normalizedBody');
              break;
            }
          }

          for (final String item in notExpectedContent) {
            if (normalizedBody.contains(item)) {
              failures.add("Didn't expect $item in response body \n$normalizedBody");
              break;
            }
          }
        }

        final Map<String, int> remainingEvents = Map<String, int>.of(testApp.eventCalls);

        bool noOtherEventsShouldRemain = false;
        expectedEvents.forEach((String event, int expectedNum) {
          if (event == '*' && expectedNum <= 0) {
            noOtherEventsShouldRemain = true;
            return;
          }

          final int actualNum = remainingEvents[event] ?? 0;
          if (actualNum != expectedNum) {
            failures.add('Expected event $event to be called $expectedNum, got $actualNum');
          }

          remainingEvents.remove(event);
        });

        if (noOtherEventsShouldRemain && remainingEvents.isNotEmpty) {
          failures.add('Missing expected remaining events:\n$remainingEvents\nAll triggered app events are:\n${testApp.eventCalls}');
        }

        if (afterTestFunc != null) {
          await afterTestFunc!(testApp, res);
        }

        if (failures.isNotEmpty) {
          t.fail(failures.join('\n'));
        }
      });
    } finally {
      server.serveEvent.app.onServe().unbindAll();
    }
  }
}

/// _Server groups what _startServer wires.
class _Server {
  _Server(this.serveEvent, this.client);
  final ServeEvent serveEvent;
  final DoxTestClient client;
}

/// One server for all scenarios of a test file. The scenarios run one after the other, each with its own app
/// and routes.
Future<DoxTestClient>? _client;

/// _startServer creates the app router (Go: apis.NewRouter), the ServeEvent
/// that carries it, and a DoxTestClient started over the same app.
Future<_Server> _startServer(TestApp app) async {
  final DoxTestClient client = await (_client ??= DoxTestClient.start(PocketConfig()));
  useBodyLimitsOf(app);
  final ServeEvent event = ServeEvent()
    ..app = app
    ..router = newRouter(app);
  return _Server(event, client);
}

/// The address of the server that the scenarios of a file share.
Future<Uri> testServerUrl() async => (await _client!).baseUri;

/// Makes the routes of [e] the only ones of the server.
void _mountRoutes(ServeEvent e) {
  final Route table = Route();
  table.routes.clear();
  table.fallbacks.clear();
  table.mounts.clear();
  table.index; // forget the routes of the scenario before
  DoxRoutes(e.app, e.router).register();
}

/// _send runs one request through the HTTP stack. A positive timeout cancels
/// the request after that time (keep-alive routes such as realtime), and the
/// response has what came until then.
Future<TestResponse> _send(
  _Server server,
  String method,
  String url,
  Object? body,
  Map<String, String> headers,
  Duration timeout,
) async {
  _mountRoutes(server.serveEvent);
  if (timeout <= Duration.zero) return server.client.send(method, url, body: body, headers: headers);

  final HttpClient http = HttpClient()..connectionFactory = _connectWithReset;
  try {
    final HttpClientRequest req = await http.openUrl(method, server.client.baseUri.resolve(url));
    headers.forEach(req.headers.set);
    if (body != null) {
      req.add(body is List<int> ? body : utf8.encode(body is String ? body : jsonEncode(body)));
    }
    // A handler that skips every write never sends the response head. Go's httptest recorder
    // reports 200 with an empty body in that case, so the same is returned here.
    //
    // The wait for the response head is longer than [timeout] because the first request of a test
    // file also pays the cold start of the server, which is not part of the Go measurement.
    final HttpClientResponse? res = await req.close().then<HttpClientResponse?>((HttpClientResponse r) => r).timeout(
      timeout + const Duration(seconds: 2),
      onTimeout: () {
        req.abort();
        http.close(force: true);
        return null;
      },
    );
    if (res == null) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return TestResponse(200, <String, String>{}, Uint8List(0));
    }
    final BytesBuilder data = BytesBuilder(copy: false);
    final Completer<void> end = Completer<void>();
    final StreamSubscription<List<int>> sub = res.listen(data.add, onDone: end.complete, onError: (Object _) {});
    await end.future.timeout(timeout, onTimeout: () {});
    http.close(force: true);
    unawaited(sub.cancel());
    // Go cancels the request context and waits for the handler to return, so the app state (for example
    // the realtime clients) is clean when the request function returns. A disconnect needs a moment to
    // be noticed by the server.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final Map<String, String> found = <String, String>{};
    res.headers.forEach((String name, List<String> values) => found[name.toLowerCase()] = values.join(', '));
    return TestResponse(res.statusCode, found, data.takeBytes());
  } finally {
    http.close(force: true);
  }
}

/// The socket ends with a reset. Dox treats a normal close as a client that can still read, and notices that it
/// is gone with the next message or after the idle timeout.
Future<ConnectionTask<Socket>> _connectWithReset(Uri url, String? proxyHost, int? proxyPort) async {
  final ConnectionTask<Socket> task = await Socket.startConnect(url.host, url.port);
  return ConnectionTask.fromSocket(
    task.socket.then((Socket s) {
      // SO_LINGER with zero seconds
      s.setRawOption(
        RawSocketOption(
          Platform.isLinux ? 1 : 0xffff,
          Platform.isLinux ? 13 : 0x80,
          Uint8List.fromList(<int>[1, 0, 0, 0, 0, 0, 0, 0]),
        ),
      );
      return s;
    }),
    task.cancel,
  );
}

/// _normalizeJson removes the insignificant whitespaces of a JSON body, like the
/// Go jsontext encoder does. A body that is not JSON is returned as is.
String _normalizeJson(String raw) {
  try {
    jsonDecode(raw);
  } on FormatException {
    // not a json...
    return raw;
  }

  final StringBuffer sb = StringBuffer();
  bool inString = false;
  bool escaped = false;
  for (int i = 0; i < raw.length; i++) {
    final String c = raw[i];
    if (inString) {
      sb.write(c);
      if (escaped) {
        escaped = false;
      } else if (c == r'\') {
        escaped = true;
      } else if (c == '"') {
        inString = false;
      }
    } else if (c == '"') {
      inString = true;
      sb.write(c);
    } else if (c != ' ' && c != '\n' && c != '\r' && c != '\t') {
      sb.write(c);
    }
  }
  return sb.toString();
}
