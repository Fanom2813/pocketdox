// Ported from: core/log_model_test.go
import 'dart:convert';

import 'package:pocketdox/src/core/log_model.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:test/test.dart';

import '../support/test_app.dart';

typedef _LogDBExport = ({String name, Log log, int limit, String expectJSON});

void main() {
  test('LogTableName', () {
    final Log log = Log();

    final String name = log.tableName();
    if (name != logsTableName) {
      fail('Expected Log table name $logsTableName, got $name');
    }
  });

  group('LogDBExport', () {
    final DateTimeValue date = parseDateTime('2026-08-18 10:20:30.456Z');

    const int messageLimit = 8000;
    const int dataLimit = 16 << 10;

    final List<_LogDBExport> scenarios = <_LogDBExport>[
      (
        name: 'empty log',
        log: Log(),
        limit: 0, // 0 -> use default
        expectJSON: '{"created":"","data":{},"id":"","level":0,"message":""}',
      ),
      (
        name: 'with message and data below the default limits',
        log: Log()
          ..id = 'test_id'
          ..created = date
          ..level = 123
          ..message = 'test_message'
          ..data = <String, Object?>{'a': 'test1', 'b': 'test2'},
        limit: 0,
        expectJSON: '{"created":"2026-08-18 10:20:30.456Z","data":{"a":"test1","b":"test2"},"id":"test_id","level":123,"message":"test_message"}',
      ),
      (
        name: 'with message and data exactly the default limits',
        log: Log()
          ..id = 'test_id'
          ..created = date
          ..level = 123
          ..message = 'a' * messageLimit
          ..data = <String, Object?>{
            'a': 'test1',
            'b': 'test2',
            'c': 'a' * (dataLimit - 32),
          },
        limit: 0,
        expectJSON:
            '{"created":"2026-08-18 10:20:30.456Z","data":{"a":"test1","b":"test2","c":"${'a' * (dataLimit - 32)}"},"id":"test_id","level":123,"message":"${'a' * messageLimit}"}',
      ),
      (
        name: 'with message and data above the default limits',
        log: Log()
          ..id = 'test_id'
          ..created = date
          ..level = 123
          ..message =
              '${'a' * messageLimit}x' // "x" should be omitted
          ..data = <String, Object?>{
            'a': 'test1',
            'b': 'test2',
            'c': '${'a' * (dataLimit - 32)}x', // the end will be incomplete and something like `"c":"...aaaaaax`
          },
        limit: 0,
        expectJSON:
            '{"created":"2026-08-18 10:20:30.456Z","data":{"__pb_truncated__":true,"a":"test1","b":"test2","c":"${'a' * (dataLimit - 32)}x"},"id":"test_id","level":123,"message":"${'a' * messageLimit}"}',
      ),
      (
        name: 'with data above custom limit',
        log: Log()
          ..id = 'test_id'
          ..created = date
          ..level = 123
          ..message = 'test_message'
          ..data = <String, Object?>{
            'a': 'test1',
            'b': 'test2',
            'c': '${'a' * ((2 << 10) - 32)}x', // the end will be incomplete and something like `"c":"...aaaaaax`
          },
        limit: 2 << 10,
        expectJSON:
            '{"created":"2026-08-18 10:20:30.456Z","data":{"__pb_truncated__":true,"a":"test1","b":"test2","c":"${'a' * ((2 << 10) - 32)}x"},"id":"test_id","level":123,"message":"test_message"}',
      ),
    ];

    for (final _LogDBExport s in scenarios) {
      test(s.name, () async {
        final TestApp testApp = await newTestApp();
        addTearDown(testApp.cleanup);
        testApp.settings().logs.maxDataSize = s.limit;

        final Map<String, Object?> result = s.log.dbExport(testApp);

        // Go marshals the data column as a JSON object; the Dart export keeps its raw JSON text.
        final Object? data = result['data'];
        final String raw = encodeJson(<String, Object?>{
          ...result,
          'data': data is String ? jsonDecode(data) : data,
        });

        if (raw != s.expectJSON) {
          fail('Expected export data\n${s.expectJSON}\ngot\n$raw');
        }
      });
    }
  });
}
