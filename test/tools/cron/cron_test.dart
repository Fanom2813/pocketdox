// Ported from: tools/cron/cron_test.go
//
// The Go test is internal (it reads the private fields interval, timezone, jobs and
// ticker of the Cron): the Dart getters/methods interval, timezone, jobs() and
// hasStarted() are used. The job schedule is not exposed by the Dart Job, so its JSON
// is built again from the job expression. Cron.mustAdd takes a required function in
// Dart, so the nil case of Go is checked through add().
import 'package:pocketdox/src/tools/cron/cron.dart';
import 'package:test/test.dart';

import '../../support/deterministic_json.dart';

void main() {
  test('CronNew', () {
    final Cron c = Cron();

    const Duration expectedInterval = Duration(minutes: 1);
    expect(c.interval, expectedInterval);

    expect(c.timezone.toString(), Timezone.utc.toString());

    expect(c.jobs(), isEmpty, reason: 'Expected no jobs by default');

    expect(c.hasStarted(), isFalse, reason: 'Expected the ticker NOT to be initialized');
  });

  test('CronSetInterval', () {
    final Cron c = Cron();

    const Duration interval = Duration(minutes: 2);

    c.setInterval(interval);

    expect(c.interval, interval);
  });

  // Dart only
  test('the cache of the time zones has a limit', () {
    final Timezone first = Timezone.load('Asia/Tokyo');
    expect(Timezone.load('Asia/Tokyo'), same(first));
    // other spellings of one file, like a request could send them
    for (int i = 1; i <= 100; i++) {
      Timezone.load('Asia/${'./' * i}Tokyo');
    }
    final Timezone again = Timezone.load('Asia/Tokyo');
    expect(again, isNot(same(first)));
    expect(again.offsetAt(DateTime.utc(2026)), 9 * 3600);
  });

  test('CronSetTimezone', () {
    final Cron c = Cron();

    final Timezone timezone = Timezone.load('Asia/Tokyo');

    c.setTimezone(timezone);

    expect(c.timezone.toString(), timezone.toString());
  });

  test('CronAddAndRemove', () {
    final Cron c = Cron();

    expect(() => c.add('test0', '* * * * *', null), throwsA(anything), reason: 'Expected nil function error');

    expect(() => c.add('test1', 'invalid', () {}), throwsA(anything), reason: 'Expected invalid cron expression error');

    c.add('test2', '* * * * *', () {});

    c.add('test3', '* * * * *', () {});

    c.add('test4', '* * * * *', () {});

    // overwrite test2
    c.add('test2', '1 2 3 4 5', () {});

    c.add('test5', '1 2 3 4 5', () {});

    // mock job deletion
    c.remove('test4');

    // try to remove non-existing (should be no-op)
    c.remove('missing');

    final Map<String, Job> indexedJobs = <String, Job>{for (final Job j in c.jobs()) j.id(): j};

    // check job keys
    {
      final List<String> expectedKeys = <String>['test3', 'test2', 'test5'];

      expect(c.jobs().length, expectedKeys.length);

      for (final String k in expectedKeys) {
        expect(indexedJobs[k], isNotNull, reason: 'Expected job with key $k, got nil');
      }
    }

    // check the jobs schedule
    {
      final Map<String, String> expectedSchedules = <String, String>{
        'test2': r'{"minutes":{"1":{}},"hours":{"2":{}},"days":{"3":{}},"months":{"4":{}},"daysOfWeek":{"5":{}}}',
        'test3': r'{"minutes":{"0":{},"1":{},"10":{},"11":{},"12":{},"13":{},"14":{},"15":{},"16":{},"17":{},"18":{},"19":{},"2":{},"20":{},"21":{},"22":{},"23":{},"24":{},"25":{},"26":{},"27":{},"28":{},"29":{},"3":{},"30":{},"31":{},"32":{},"33":{},"34":{},"35":{},"36":{},"37":{},"38":{},"39":{},"4":{},"40":{},"41":{},"42":{},"43":{},"44":{},"45":{},"46":{},"47":{},"48":{},"49":{},"5":{},"50":{},"51":{},"52":{},"53":{},"54":{},"55":{},"56":{},"57":{},"58":{},"59":{},"6":{},"7":{},"8":{},"9":{}},"hours":{"0":{},"1":{},"10":{},"11":{},"12":{},"13":{},"14":{},"15":{},"16":{},"17":{},"18":{},"19":{},"2":{},"20":{},"21":{},"22":{},"23":{},"3":{},"4":{},"5":{},"6":{},"7":{},"8":{},"9":{}},"days":{"1":{},"10":{},"11":{},"12":{},"13":{},"14":{},"15":{},"16":{},"17":{},"18":{},"19":{},"2":{},"20":{},"21":{},"22":{},"23":{},"24":{},"25":{},"26":{},"27":{},"28":{},"29":{},"3":{},"30":{},"31":{},"4":{},"5":{},"6":{},"7":{},"8":{},"9":{}},"months":{"1":{},"10":{},"11":{},"12":{},"2":{},"3":{},"4":{},"5":{},"6":{},"7":{},"8":{},"9":{}},"daysOfWeek":{"0":{},"1":{},"2":{},"3":{},"4":{},"5":{},"6":{}}}',
        'test5': r'{"minutes":{"1":{}},"hours":{"2":{}},"days":{"3":{}},"months":{"4":{}},"daysOfWeek":{"5":{}}}',
      };
      expectedSchedules.forEach((String k, String v) {
        expect(deterministicJson(Schedule(indexedJobs[k]!.expression()), keepTopLevelOrder: true), v, reason: 'Expected "$k" schedule');
      });
    }
  });

  test('CronMustAdd', () {
    final Cron c = Cron();

    // Go: the first call panics (the deferred recover asserts that), so the second
    // part of the Go test is never reached. Both parts are checked here.
    expect(() => c.add('test1', '* * * * *', null), throwsA(anything), reason: "test1 didn't panic");

    c.mustAdd('test2', '* * * * *', () {});

    expect(c.jobs().any((Job j) => j.id() == 'test2'), isTrue, reason: "Couldn't find job test2");
  });

  test('CronRemoveAll', () {
    final Cron c = Cron();

    c.add('test1', '* * * * *', () {});
    c.add('test2', '* * * * *', () {});
    c.add('test3', '* * * * *', () {});

    expect(c.jobs().length, 3);

    c.removeAll();

    expect(c.jobs().length, 0);
  });

  test('CronTotal', () {
    final Cron c = Cron();

    expect(c.total(), 0);

    c.add('test1', '* * * * *', () {});
    c.add('test2', '* * * * *', () {});

    // overwrite
    c.add('test1', '* * * * *', () {});

    expect(c.total(), 2);
  });

  test('CronJobs', () async {
    final Cron c = Cron();

    String calls = '';

    c.add('a', '1 * * * *', () {
      calls += 'a';
    });

    c.add('b', '2 * * * *', () {
      calls += 'b';
    });

    // overwrite
    c.add('b', '3 * * * *', () {
      calls += 'b';
    });

    final List<Job> jobs = c.jobs();

    expect(jobs.length, 2);

    for (final Job j in jobs) {
      await j.run();
    }

    expect(calls, 'ab');
  });

  test('CronStartStop', () async {
    // Go uses testing/synctest (fake clock) with a 250ms interval, 500ms and 1000ms sleeps.
    // Dart runs with the real clock and its ticks are aligned to the interval, so the
    // test starts right after a tick boundary: with a 200ms interval, 500ms give exactly
    // 2 ticks and 900ms give exactly 4 (safe margin of ~90ms).
    int test1 = 0;
    int test2 = 0;

    final Cron c = Cron();

    c.setInterval(const Duration(milliseconds: 200));

    c.add('test1', '* * * * *', () {
      test1++;
    });

    c.add('test2', '* * * * *', () {
      test2++;
    });

    // call twice start to check if the previous ticker will be reseted
    await _alignToTick(const Duration(milliseconds: 200));
    c.start();
    c.start();

    await Future<void>.delayed(const Duration(milliseconds: 500));

    // call twice stop to ensure that the second stop is no-op
    c.stop();
    c.stop();

    int expectedCalls = 2;

    expect(test1, expectedCalls);
    expect(test2, expectedCalls);

    // resume for 900ms
    await _alignToTick(const Duration(milliseconds: 200));
    c.start();

    await Future<void>.delayed(const Duration(milliseconds: 900));

    c.stop();

    expectedCalls += 4;

    expect(test1, expectedCalls);
    expect(test2, expectedCalls);
  });
}

/// _alignToTick waits until ~10ms after the next multiple of [interval] (the ticks of
/// the Dart Cron are aligned to the wall clock).
Future<void> _alignToTick(Duration interval) async {
  final int step = interval.inMicroseconds;
  final int now = DateTime.now().microsecondsSinceEpoch;
  final int next = (now ~/ step + 1) * step;
  await Future<void>.delayed(Duration(microseconds: next - now + 10000));
}
