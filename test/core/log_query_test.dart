// Ported from: core/log_query_test.go
import 'package:pocketdox/src/core/log_model.dart';
import 'package:pocketdox/src/core/log_query.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:test/test.dart';

import '../support/dynamic_stubs.dart';
import '../support/request.dart';
import '../support/sprintf.dart';
import '../support/test_app.dart';

typedef _FindLogById = ({String id, bool expectError});
typedef _CountLogs = ({
  String name,
  List<Expression?> expressions,
  int expectTotal,
});
typedef _DeleteOldLogs = ({String date, int expectedTotal});

void main() {
  group('FindLogById', () {
    final List<_FindLogById> scenarios = <_FindLogById>[
      (id: '', expectError: true),
      (id: 'invalid', expectError: true),
      (id: '00000000-9f38-44fb-bf82-c8f53b310d91', expectError: true),
      (id: '873f2133-9f38-44fb-bf82-c8f53b310d91', expectError: false),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final _FindLogById s = scenarios[i];
      test(sprintf_('%d_%s', i, s.id), () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        await stubLogsData(app);

        Log? log;
        final Object? err = await errOf(() async {
          log = app.findLogById(s.id);
        });

        final bool hasErr = err != null;
        if (hasErr != s.expectError) {
          fail('Expected hasErr to be ${s.expectError}, got $hasErr ($err)');
        }

        if (log != null && log!.id != s.id) {
          fail('Expected log with id ${s.id}, got ${log!.id}');
        }
      });
    }
  });

  group('CountLogs', () {
    final List<_CountLogs> scenarios = <_CountLogs>[
      (
        name: 'nil expression',
        expressions: <Expression?>[null],
        expectTotal: 2,
      ),
      (
        name: 'no matches',
        expressions: <Expression?>[
          null,
          like('message', <String>['test']),
          hashExp(<String, Object?>{'level': 1}),
        ],
        expectTotal: 0,
      ),
      (
        name: 'with matches',
        expressions: <Expression?>[
          null,
          like('message', <String>['test']),
          hashExp(<String, Object?>{'level': 0}),
        ],
        expectTotal: 1,
      ),
    ];

    for (final _CountLogs s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        await stubLogsData(app);

        final int total = app.countLogs(s.expressions);

        if (total != s.expectTotal) {
          fail('Expected total ${s.expectTotal}, got $total');
        }
      });
    }
  });

  test('LogsStats', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);
    await stubLogsData(app);

    const String expected =
        '[{"date":"2022-05-01 10:00:00.000Z","total":1},{"date":"2022-05-02 10:00:00.000Z","total":1}]';

    final String now = DateTimeValue(DateTime.now().toUtc()).toString();
    final Expression exp = newExp('[[created]] <= {:date}', <String, Object?>{
      'date': now,
    });
    final List<LogsStatsItem> result = app.logsStats(exp);

    final String encoded = encodeJson(result);
    if (encoded != expected) {
      fail('Expected\n$expected\ngot\n$encoded');
    }
  });

  group('DeleteOldLogs', () {
    final List<_DeleteOldLogs> scenarios = <_DeleteOldLogs>[
      (
        date: '2022-01-01 10:00:00.000Z',
        expectedTotal: 2,
      ), // no logs to delete before that time
      (
        date: '2022-05-01 11:00:00.000Z',
        expectedTotal: 1,
      ), // only 1 log should have left
      (
        date: '2022-05-03 11:00:00.000Z',
        expectedTotal: 0,
      ), // no more logs should have left
      (
        date: '2022-05-04 11:00:00.000Z',
        expectedTotal: 0,
      ), // no more logs should have left
    ];

    for (final _DeleteOldLogs s in scenarios) {
      test(s.date, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        await stubLogsData(app);

        final DateTime date = parseDateTime(s.date).time();

        await app.deleteOldLogs(date);

        // check total remaining logs
        final int total =
            (app.logQuery().select(<String>['count(*)']).rows().rows.first.first
                    as num)
                .toInt();

        if (total != s.expectedTotal) {
          fail('Expected ${s.expectedTotal} remaining logs, got $total');
        }
      });
    }
  });
}
