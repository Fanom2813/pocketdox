// Ported from: tools/cron/job_test.go
//
// The Go test builds a Job with its private fields. The Dart Job takes the id, the
// schedule and the function as positional constructor arguments.
import 'dart:convert';

import 'package:pocketdox/src/tools/cron/job.dart';
import 'package:pocketdox/src/tools/cron/schedule.dart';
import 'package:test/test.dart';

void main() {
  test('JobId', () {
    const String expected = 'test';

    final Job j = Job(expected, Schedule('* * * * *'), () {});

    expect(j.id(), expected);
  });

  test('JobExpr', () {
    const String expected = '1 2 3 4 5';

    final Schedule s = Schedule(expected);

    final Job j = Job('', s, () {});

    expect(j.expression(), expected);
  });

  test('JobRun', () async {
    String calls = '';

    // Go: Job{} has a nil fn and Run() must not panic. A Dart Job has a required fn:
    // there is no nil case.
    final Job j2 = Job('', Schedule('* * * * *'), () {
      calls += '2';
    });

    await j2.run();

    expect(calls, '2');
  });

  test('JobMarshalJSON', () {
    final Schedule s = Schedule('1 2 3 4 5');

    final Job j = Job('test_id', s, () {});

    expect(jsonEncode(j), '{"id":"test_id","expression":"1 2 3 4 5"}');
  });
}
