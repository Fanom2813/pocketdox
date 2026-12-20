// Partial port of: tools/router/event_test.go (missing: FileFS, XML, BindBody xml, the TLS case of IsTLS, the
// non-main-writer cases of Written/Status)
//
// Go builds an Event with a httptest recorder. The Dart events wrap a DoxRequest, so each scenario registers a
// route in the app router, runs the Go body inside of the handler and checks the response of the client.
//   - Go's WriteTracker/StatusTracker/Unwrap cases only exist in Go (the Dart ResponseWriter always tracks).
//   - FileFS lives in apis/static.dart, XML bodies and XML responses are not supported (see event.dart).
//   - RemoteIP: the remote address of the socket can not be set, so the address expansion is checked with
//     expandIP and the event only with the loopback client.
//   - FindUploadedFiles errors with a 400 ApiError instead of http.ErrMissingFile.
//   - The invalid UTF-8 char of the JSON scenario is left out, Dart strings are always valid UTF-16.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Cookie;
import 'dart:typed_data';

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/src/tools/picker/modifiers.dart';
import 'package:pocketdox/src/tools/router/error.dart';
import 'package:pocketdox/src/tools/router/event.dart';
import 'package:pocketdox/src/tools/router/response.dart';
import 'package:pocketdox/src/tools/types/json_raw.dart';
import 'package:pocketdox/src/tools/validation/validation.dart';
import 'package:test/test.dart';

import '../../support/api_scenario.dart';
import '../../support/test_app.dart';

typedef _Send =
    Future<TestResponse> Function(String method, String url, {Object? body, Map<String, String> headers});

/// Runs [fn] inside of a route handler (the Dart events need a live request) and then [check] with the
/// response. An error of [fn] (eg. a failed expect) fails the test.
void _eventTest(
  String name,
  FutureOr<void> Function(RequestEvent e) fn, {
  String method = 'GET',
  String url = '/test',
  Object? body,
  Map<String, String> headers = const <String, String>{},
  FutureOr<void> Function(TestResponse res)? check,
}) {
  ApiScenario(
    name: name,
    beforeTestFunc: (TestApp app, ServeEvent e) {
      e.router.any('/test', (RequestEvent e) async {
        try {
          await fn(e);
        } catch (err, st) {
          Zone.current.handleUncaughtError(err, st);
        }
        if (!e.written()) e.noContent(200);
      });
    },
    sequenceFunc: (TestApp app, _Send send) async {
      final TestResponse res = await send(method, url, body: body, headers: headers);
      if (check != null) await check(res);
    },
  ).test();
}

/// Canonical (sorted keys) form of a json body, other bodies are returned as they are.
String _normalize(String raw) {
  Object? sort(Object? v) {
    if (v is Map<String, dynamic>) {
      final List<String> keys = v.keys.toList()..sort();
      return <String, Object?>{for (final String k in keys) k: sort(v[k])};
    }
    if (v is List<dynamic>) return v.map(sort).toList();
    return v;
  }

  try {
    return jsonEncode(sort(jsonDecode(raw)));
  } on FormatException {
    return raw;
  }
}

class _WriteScenario {
  _WriteScenario({
    required this.name,
    required this.status,
    this.headers = const <String, String>{},
    this.body,
    required this.expectedStatus,
    this.expectedHeaders = const <String, String>{},
    this.expectedBody = '',
    this.expectedError,
  });

  final String name;
  final int status;
  final Map<String, String> headers;
  final Object? body;
  final int expectedStatus;
  final Map<String, String> expectedHeaders;
  final String expectedBody;
  final Matcher? expectedError;
}

void _testEventResponseWrite(_WriteScenario s, FutureOr<void> Function(RequestEvent e) writeFunc) {
  _eventTest(
    s.name,
    (RequestEvent e) async {
      e.request.query; // (the query of the request is part of the event)
      s.headers.forEach((String k, String v) => e.response.header().add(k, v));
      if (s.expectedError != null) {
        expect(() async => await writeFunc(e), s.expectedError);
        try {
          await writeFunc(e);
        } on Object {
          // (checked above)
        }
      } else {
        await writeFunc(e);
      }
    },
    url: '/test?fields=a,c',
    check: (TestResponse res) {
      expect(res.status, s.expectedStatus);
      expect(_normalize(res.body), s.expectedBody);
      s.expectedHeaders.forEach((String k, String v) {
        expect(res.headers[k.toLowerCase()], v, reason: 'header $k');
      });
    },
  );
}

void main() {
  group('EventWritten', () {
    test('non-written', () {
      expect(ResponseWriter().written(), isFalse);
    });
    test('written', () {
      final ResponseWriter w = ResponseWriter()..write('test');
      expect(w.written(), isTrue);
    });
  });

  // Dart only: in Go each of these writes goes to the socket, so the first status stays and the bodies are joined.
  group('several writes', () {
    Future<String> bodyOf(ResponseWriter w) async => switch (w.body) {
      null => '',
      final String s => s,
      final Stream<List<int>> s => utf8.decode(await s.expand((List<int> b) => b).toList()),
      final List<int> b => utf8.decode(b),
      final Object o => jsonEncode(o),
    };
    Stream<List<int>> stream(String s) => Stream<List<int>>.value(utf8.encode(s));
    final Map<String, (void Function(ResponseWriter w), int, String)> scenarios =
        <String, (void Function(ResponseWriter w), int, String)>{
          'status, then a body': ((ResponseWriter w) => w..writeHeader(201)..send(200, 'x'), 201, 'x'),
          'status, then json': ((ResponseWriter w) => w..writeHeader(201)..send(200, const JsonBody(<int>[1])), 201, '[1]'),
          'write, then a body': ((ResponseWriter w) => w..write('a')..send(201, 'b'), 200, 'ab'),
          'a body, then write': ((ResponseWriter w) => w..send(201, 'a')..write('b'), 201, 'ab'),
          'two bodies': ((ResponseWriter w) => w..send(200, 'a')..send(400, const JsonBody(<int>[1])), 200, 'a[1]'),
          'json, then write': ((ResponseWriter w) => w..send(200, const JsonBody(<int>[1]))..write('b'), 200, '[1]b'),
          'a stream in the middle': (
            (ResponseWriter w) => w..write('a')..send(200, stream('b'))..write('c')..send(200, stream('d')),
            200,
            'abcd',
          ),
          'no body for 204': ((ResponseWriter w) => w..writeHeader(204)..send(200, 'x')..write('y'), 204, ''),
        };
    scenarios.forEach((String name, (void Function(ResponseWriter w), int, String) s) {
      test(name, () async {
        final ResponseWriter w = ResponseWriter();
        s.$1(w);
        expect(w.status(), s.$2);
        expect(await bodyOf(w), s.$3);
      });
    });

    _eventTest(
      'over HTTP',
      (RequestEvent e) {
        e.response.writeHeader(201);
        e.json(200, <String, Object?>{'a': 1});
        e.response.write('!');
      },
      check: (TestResponse res) {
        expect(res.status, 201);
        expect(res.body, '{"a":1}!');
      },
    );

    _eventTest(
      'after a flush',
      (RequestEvent e) async {
        e.response.write('a');
        await e.flush();
        e.string(400, 'b');
        e.stream(400, 'text/plain', stream('c'));
      },
      check: (TestResponse res) {
        expect(res.status, 200);
        expect(res.body, 'abc');
      },
    );
  });

  group('EventStatus', () {
    test('non-written', () {
      expect(ResponseWriter().status(), 0);
    });
    test('written', () {
      final ResponseWriter w = ResponseWriter()..writeHeader(123);
      expect(w.status(), 123);
    });
  });

  _eventTest('EventIsTLS (without TLS)', (RequestEvent e) {
    expect(e.isTLS(), isFalse);
  });

  _eventTest('EventSetCookie', (RequestEvent e) {
    expect(e.response.header().get('set-cookie'), '');

    e.setCookie(Cookie('test', 'a'));

    expect(e.response.header().get('set-cookie'), 'test=a');
  });

  group('EventRemoteIP', () {
    final Map<String, String?> scenarios = <String, String?>{
      '': null,
      '1.2.3.4': '1.2.3.4',
      '0000:0000:0000:0000:0000:0000:0000:0002': '0000:0000:0000:0000:0000:0000:0000:0002',
      // should always return the expanded version
      '::2': '0000:0000:0000:0000:0000:0000:0000:0002',
    };
    scenarios.forEach((String ip, String? expected) {
      test('expandIP "$ip"', () {
        expect(expandIP(ip), expected);
      });
    });

    _eventTest('loopback client', (RequestEvent e) {
      expect(e.remoteIP(), anyOf('127.0.0.1', '0000:0000:0000:0000:0000:0000:0000:0001'));
    });
  });

  group('FindUploadedFiles', () {
    final Map<String, String> scenarios = <String, String>{
      'ab.png': r'^ab\w{10}_\w{10}\.png$',
      'test': r'^test_\w{10}\.txt$',
      r'a b c d!@$.j!@$pg': r'^a_b_c_d_\w{10}\.jpg$',
      'a' * 150: r'^a{100}_\w{10}\.txt$',
    };
    scenarios.forEach((String filename, String expectedPattern) {
      const String boundary = 'xxBOUNDARYxx';
      _eventTest(
        'file $filename',
        (RequestEvent e) {
          final List<dynamic> result = e.findUploadedFiles('test');

          expect(result.length, 1);
          expect(result[0].size, 4);
          expect(result[0].name, matches(RegExp(expectedPattern)), reason: result[0].name as String);
        },
        method: 'POST',
        body:
            '--$boundary\r\nContent-Disposition: form-data; name="test"; filename="$filename"\r\n'
            'Content-Type: application/octet-stream\r\n\r\ntest\r\n--$boundary--\r\n',
        headers: <String, String>{'content-type': 'multipart/form-data; boundary=$boundary'},
      );
    });

    _eventTest(
      'missing',
      (RequestEvent e) {
        expect(() => e.findUploadedFiles('test'), throwsA(isA<ApiError>()));
      },
      method: 'POST',
      body: '--b\r\n\r\n--b--\r\n',
      headers: <String, String>{'content-type': 'multipart/form-data; boundary=b'},
    );
  });

  _eventTest('EventSetGet', (RequestEvent e) {
    // get before any set (ensures that doesn't panic)
    expect(e.get('test'), isNull);

    e.set('a', 123);
    e.set('b', 456);

    final Map<String, Object?> scenarios = <String, Object?>{'': null, 'missing': null, 'a': 123, 'b': 456};
    scenarios.forEach((String key, Object? expected) {
      expect(e.get(key), expected, reason: key);
    });
  });

  _eventTest('EventSetAllGetAll', (RequestEvent e) {
    final Map<String, Object?> data = <String, Object?>{'a': 123, 'b': 456};
    final String rawData = jsonEncode(data);

    e.setAll(data);

    // modify the data to ensure that the map was shallow copied
    data['c'] = 789;

    expect(jsonEncode(e.getAll()), rawData);
  });

  group('EventString', () {
    final List<_WriteScenario> scenarios = <_WriteScenario>[
      _WriteScenario(
        name: 'no explicit content-type',
        status: 234,
        body: 'test',
        expectedStatus: 234,
        expectedHeaders: <String, String>{'content-type': 'text/plain; charset=utf-8'},
        expectedBody: 'test',
      ),
      _WriteScenario(
        name: 'with explicit content-type',
        status: 234,
        headers: <String, String>{'content-type': 'text/test'},
        body: 'test',
        expectedStatus: 234,
        expectedHeaders: <String, String>{'content-type': 'text/test'},
        expectedBody: 'test',
      ),
    ];
    for (final _WriteScenario s in scenarios) {
      _testEventResponseWrite(s, (RequestEvent e) => e.string(s.status, s.body! as String));
    }
  });

  group('EventHTML', () {
    final List<_WriteScenario> scenarios = <_WriteScenario>[
      _WriteScenario(
        name: 'no explicit content-type',
        status: 234,
        body: 'test',
        expectedStatus: 234,
        expectedHeaders: <String, String>{'content-type': 'text/html; charset=utf-8'},
        expectedBody: 'test',
      ),
      _WriteScenario(
        name: 'with explicit content-type',
        status: 234,
        headers: <String, String>{'content-type': 'text/test'},
        body: 'test',
        expectedStatus: 234,
        expectedHeaders: <String, String>{'content-type': 'text/test'},
        expectedBody: 'test',
      ),
    ];
    for (final _WriteScenario s in scenarios) {
      _testEventResponseWrite(s, (RequestEvent e) => e.html(s.status, s.body! as String));
    }
  });

  group('EventJSON', () {
    final Map<String, Object?> body = <String, Object?>{
      'a': 123,
      'b': true,
      'c': 'test',
      // duplicated keys to ensure compliance with old data
      'e': JsonRaw('{"a":1,"a":2}'),
    };
    const String expectedPickedBody = '{"a":123,"c":"test"}';
    const String expectedFullBody = '{"a":123,"b":true,"c":"test","e":{"a":2}}';

    final List<_WriteScenario> scenarios = <_WriteScenario>[
      _WriteScenario(
        name: 'no explicit content-type',
        status: 200,
        body: body,
        expectedStatus: 200,
        // Go: without the charset. Dox writes JSON with its own type (see docs/DIFFERENCES.md).
        expectedHeaders: <String, String>{'content-type': 'application/json; charset=utf-8'},
        expectedBody: expectedPickedBody,
      ),
      _WriteScenario(
        name: 'with explicit content-type (200)',
        status: 200,
        headers: <String, String>{'content-type': 'application/test'},
        body: body,
        expectedStatus: 200,
        expectedHeaders: <String, String>{'content-type': 'application/test'},
        expectedBody: expectedPickedBody,
      ),
      _WriteScenario(
        name: 'with explicit content-type (400)', // no fields picker
        status: 400,
        headers: <String, String>{'content-type': 'application/test'},
        body: body,
        expectedStatus: 400,
        expectedHeaders: <String, String>{'content-type': 'application/test'},
        expectedBody: expectedFullBody,
      ),
    ];
    for (final _WriteScenario s in scenarios) {
      // (the "fields=a,c" query that ensures that the picker is invoked is part of the url)
      _testEventResponseWrite(s, (RequestEvent e) => e.json(s.status, s.body));
    }
  });

  _eventTest(
    'EventJSONPickError',
    (RequestEvent e) {
      expect(() => e.json(200, <String, Object?>{'a': 'test'}), throwsA(anything));

      // ensure that no explicit status code was written yet
      expect(e.written(), isFalse);
      e.response.writeHeader(567);
    },
    url: '/test?fields=a:excerpt(-1)',
    check: (TestResponse res) => expect(res.status, 567),
  );

  group('EventJSONIgnoredError', () {
    setUpAll(() => modifiers['broken_ignore'] = (List<String> args) => _BrokenModifier());
    tearDownAll(() => modifiers.remove('broken_ignore'));

    _eventTest(
      'broken modifier',
      (RequestEvent e) {
        e.json(200, <String, Object?>{'a': 'test'});
      },
      url: '/test?fields=a:broken_ignore',
      check: (TestResponse res) {
        expect(res.status, 200);
        expect(res.body, '{"a":"test"}');
      },
    );
  });

  group('EventStream', () {
    final _WriteScenario s = _WriteScenario(
      name: 'stream',
      status: 234,
      headers: <String, String>{'content-type': 'text/test'},
      body: 'test',
      expectedStatus: 234,
      expectedHeaders: <String, String>{'content-type': 'text/test'},
      expectedBody: 'test',
    );
    _testEventResponseWrite(
      s,
      (RequestEvent e) => e.stream(
        s.status,
        s.headers['content-type']!,
        Stream<List<int>>.value(utf8.encode(s.body! as String)),
      ),
    );
  });

  group('EventBlob', () {
    final _WriteScenario s = _WriteScenario(
      name: 'blob',
      status: 234,
      headers: <String, String>{'content-type': 'text/test'},
      body: 'test',
      expectedStatus: 234,
      expectedHeaders: <String, String>{'content-type': 'text/test'},
      expectedBody: 'test',
    );
    _testEventResponseWrite(
      s,
      (RequestEvent e) => e.blob(s.status, s.headers['content-type']!, Uint8List.fromList(utf8.encode('test'))),
    );
  });

  group('EventNoContent', () {
    final _WriteScenario s = _WriteScenario(
      name: 'no content',
      status: 234,
      headers: <String, String>{'content-type': 'text/test'},
      expectedStatus: 234,
      expectedHeaders: <String, String>{'content-type': 'text/test'},
      expectedBody: '',
    );
    _testEventResponseWrite(s, (RequestEvent e) => e.noContent(s.status));
  });

  _eventTest(
    'EventFlush',
    (RequestEvent e) async {
      e.response.write('test');
      await e.flush();

      expect(e.response.streaming, isTrue, reason: 'Expected response to be flushed');
    },
    check: (TestResponse res) {
      expect(res.status, 200);
      expect(res.body, 'test');
    },
  );

  group('EventRedirect', () {
    final List<_WriteScenario> scenarios = <_WriteScenario>[
      _WriteScenario(
        name: 'non-30x status',
        status: 200,
        expectedStatus: 200,
        expectedError: throwsA(isA<ApiError>().having((ApiError e) => e.message, 'message', 'Invalid redirect status code.')),
      ),
      _WriteScenario(
        name: '30x status',
        status: 302,
        // should be overwritten with the argument
        headers: <String, String>{'location': 'test'},
        expectedStatus: 302,
        expectedHeaders: <String, String>{'location': 'example'},
      ),
    ];
    for (final _WriteScenario s in scenarios) {
      _testEventResponseWrite(s, (RequestEvent e) => e.redirect(s.status, 'example'));
    }
  });

  group('error helpers', () {
    final Object data = <String, Object?>{'a': errRequired, 'b': 'test'};
    String expected(int status) =>
        '{"data":{"a":{"code":"validation_invalid_value","message":"Invalid value."},'
        '"b":{"code":"validation_invalid_value","message":"Invalid value."}},'
        '"message":"Message_test.","status":$status}';

    _eventTest('EventError', (RequestEvent e) {
      expect(encodeJson(e.error(123, 'message_test', data)), expected(123));
    });
    _eventTest('EventBadRequestError', (RequestEvent e) {
      expect(encodeJson(e.badRequestError('message_test', data)), expected(400));
    });
    _eventTest('EventNotFoundError', (RequestEvent e) {
      expect(encodeJson(e.notFoundError('message_test', data)), expected(404));
    });
    _eventTest('EventForbiddenError', (RequestEvent e) {
      expect(encodeJson(e.forbiddenError('message_test', data)), expected(403));
    });
    _eventTest('EventUnauthorizedError', (RequestEvent e) {
      expect(encodeJson(e.unauthorizedError('message_test', data)), expected(401));
    });
    _eventTest('EventTooManyRequestsError', (RequestEvent e) {
      expect(encodeJson(e.tooManyRequestsError('message_test', data)), expected(429));
    });
    _eventTest('EventInternalServerError', (RequestEvent e) {
      expect(encodeJson(e.internalServerError('message_test', data)), expected(500));
    });
  });

  group('EventBindBody', () {
    const String emptyDst = '{}';
    const String queryDst = 'a=123&b=-456&c=test';
    const String jsonDst = '{"a":123,"b":-456,"c":"test"}';
    // (the form values are strings in the Dart map, Go converts them while it fills the struct)
    const String formDst = '{"a":123,"b":-456,"c":"test"}';
    const String boundary = 'xxBOUNDARYxx';
    const String mpBody =
        '--$boundary\r\nContent-Disposition: form-data; name="@jsonPayload"\r\n\r\n{"a":123}\r\n'
        '--$boundary\r\nContent-Disposition: form-data; name="b"\r\n\r\n-456\r\n'
        '--$boundary\r\nContent-Disposition: form-data; name="c"\r\n\r\ntest\r\n--$boundary--\r\n';

    final List<(String, String, String, bool)> scenarios = <(String, String, String, bool)>[
      ('', jsonDst, emptyDst, true),
      ('application/rtf', jsonDst, emptyDst, true), // unsupported
      // empty body
      ('application/json;charset=emptybody', '', emptyDst, false),
      // json
      ('application/json', jsonDst, jsonDst, false),
      ('application/json;charset=abc', jsonDst, jsonDst, false),
      // x-www-form-urlencoded
      ('application/x-www-form-urlencoded', queryDst, formDst, false),
      ('application/x-www-form-urlencoded;charset=abc', queryDst, formDst, false),
      // multipart
      ('multipart/form-data; boundary=$boundary', mpBody, formDst, false),
    ];

    for (final (String contentType, String body, String expectDst, bool expectError) in scenarios) {
      _eventTest(
        'content type "$contentType"',
        (RequestEvent e) {
          Map<String, Object?> dst = <String, Object?>{};
          Object? err;
          try {
            dst = e.bindBody();
          } on Object catch (e) {
            err = e;
          }

          expect(err != null, expectError, reason: '$err');

          // normalize the numbers like Go does while it fills the struct
          final Map<String, Object?> normalized = <String, Object?>{
            for (final MapEntry<String, Object?> en in dst.entries)
              en.key: (en.key == 'a' || en.key == 'b') && en.value is String ? int.parse(en.value! as String) : en.value,
          };
          expect(_normalize(jsonEncode(normalized)), _normalize(expectDst));
        },
        method: 'POST',
        body: body,
        headers: <String, String>{'content-type': contentType},
      );
    }
  });
}

class _BrokenModifier implements Modifier {
  @override
  Object? modify(Object? value) => throw Exception('test_error');
}
