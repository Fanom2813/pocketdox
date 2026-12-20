// Ported from: tools/cron/cron_test.go
//
// The Go test is internal (it reads the private fields interval, timezone, jobs and
// ticker of the Cron): the Dart getters/methods interval, timezone, jobs() and
// hasStarted() are used. The job schedule is not exposed by the Dart Job, so its JSON
// is built again from the job expression. Cron.mustAdd takes a required function in
// Dart, so the nil case of Go is checked through add().
import 'dart:async';

import 'package:dox_scheduler/dox_scheduler.dart' show Schedule, ScheduleClock, ScheduleZone, ScheduledTask;
import 'package:pocketdox/src/tools/cron/cron.dart';
import 'package:test/test.dart';

import '../../support/cron_slots.dart';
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
  test('time zones', () {
    final DateTime summer = DateTime.utc(2024, 7), winter = DateTime.utc(2024);
    final Timezone sofia = Timezone.load('Europe/Sofia');
    expect(<int>[sofia.offsetAt(winter), sofia.offsetAt(summer)], <int>[7200, 10800]);
    expect(<String>[sofia.abbreviationAt(winter), sofia.abbreviationAt(summer)], <String>['EET', 'EEST']);
    expect(sofia.offsetAt(DateTime.utc(2050, 7)), 10800);
    expect(Timezone.load('US/Pacific').offsetAt(winter), -8 * 3600);
    ScheduleZone('Europe/Sofia'); // (Dox loads its own data)
    expect(Timezone.load('EET').offsetAt(summer), 10800);
    expect(() => Timezone.load('../etc/passwd'), throwsException);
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
        expect(deterministicJson(cronSlots(indexedJobs[k]!.expression()), keepTopLevelOrder: true), v, reason: 'Expected "$k" schedule');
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
    // Go uses testing/synctest (fake clock) with a 250ms interval. The interval of Dox is in seconds.
    final List<String> calls = <String>[];
    final _Clock clock = _Clock(DateTime.utc(2024, 1, 1, 10, 58, 30));
    final Cron c = Cron(clock: clock)..setInterval(const Duration(seconds: 20));
    void add(String id, String expr) => c.add(id, expr, () => calls.add('$id ${clock.time}'));
    add('test1', '59 * * * *');
    c.add('fails', '* * * * *', () => throw StateError('the job failed'));

    add('test0', '58 * * * *');

    // call twice start to check if the previous ticker will be reseted
    c
      ..start()
      ..start();
    expect(c.hasStarted(), isTrue);
    await clock.until(DateTime.utc(2024, 1, 1, 11));
    expect(calls, <String>['test0 10:58:40', 'test1 10:59:00', 'test1 10:59:20', 'test1 10:59:40']);

    // a job that comes or goes while it runs, in another zone
    calls.clear();
    c
      ..setInterval(const Duration(minutes: 2))
      ..setTimezone(Timezone.load('Asia/Tokyo'))
      ..remove('test1');
    add('test2', '1-4 20 * * 1');
    await clock.until(DateTime.utc(2024, 1, 1, 11, 10));
    expect(calls, <String>['test2 11:02:00', 'test2 11:04:00']);

    // call twice stop to ensure that the second stop is no-op
    calls.clear();
    c
      ..stop()
      ..stop();
    expect(c.hasStarted(), isFalse);
    add('test3', '* * * * *');
    await clock.until(DateTime.utc(2024, 1, 1, 11, 20));
    expect(calls, isEmpty);
  });

  // Dart only
  test('the arguments of a failed program are not in its error', () async {
    final List<String> errors = <String>[];
    final Cron c = Cron(onError: (String name, Object e, _) => errors.add('$name: $e'))
      ..exec('sh', args: <String>['-c', 'exit 3', 's3cret'], name: 'fails')
      ..exec('/no/such/program', args: <String>['s3cret'], name: 'missing');
    for (final Job j in c.jobs()) {
      await j.run();
    }
    expect(errors, <Matcher>[
      allOf(startsWith('fails: '), contains('Exit code 3'), isNot(contains('s3cret'))),
      allOf(startsWith('missing: '), contains('/no/such/program'), isNot(contains('s3cret'))),
    ]);
  });

  // Dart only
  test('tasks of Dox next to the jobs of PocketBase', () async {
    final List<String> calls = <String>[];
    final List<String> errors = <String>[];
    final _Clock clock = _Clock(DateTime.utc(2024, 1, 1, 7, 58, 20));
    final Cron c = Cron(clock: clock, onError: (String name, Object e, _) => errors.add('$name: $e'));
    void Function() note(String id) =>
        () => calls.add('$id ${clock.time}');

    // (a schedule file of Dox works as it is)
    void schedule(Schedule s) {
      s.call('sofia', note('sofia')).weekdays().dailyAt('10:00').timezone('EET');
      s.call('seconds', note('seconds')).everyThirtySeconds().between('07:58', '07:59');
      s.call('filtered', note('filtered')).when(() => false);
      s.call('fails', () => throw StateError('no')).cron('@hourly').onFailure((_, _) => calls.add('hook'));
      s.exec('sh', args: <String>['-c', 'echo hi'], name: 'shell').yearly().onOutput((String o) => calls.add(o.trim()));
    }

    schedule(c);
    final Completer<void> slow = Completer<void>();
    c
      ..call('slow', () {
        note('slow')();
        return slow.future;
      }).withoutOverlapping()
      ..add('pb', '* * * * *', note('pb'))
      ..start();
    expect(() => c.call('pb', () {}), throwsArgumentError);
    await clock.until(DateTime.utc(2024, 1, 1, 8, 1));
    c.stop();
    slow.complete();

    List<String> of(String id) => calls.where((String s) => s.startsWith(id)).toList();
    expect(of('sofia'), <String>['sofia 08:00:00']);
    expect(of('seconds'), <String>['seconds 07:58:30', 'seconds 07:59:00', 'seconds 07:59:30']);
    expect(of('filtered'), isEmpty);
    expect(of('slow'), <String>['slow 07:59:00'], reason: 'the first run still runs');
    expect(of('pb'), <String>['pb 07:59:00', 'pb 08:00:00', 'pb 08:01:00']);
    expect(of('hook'), hasLength(1));
    expect(errors, <String>['fails: Bad state: no']);

    // the list of the API, which can also run them
    final Map<String, Job> jobs = <String, Job>{for (final Job j in c.jobs()) j.id(): j};
    expect(jobs['sofia']!.expression(), '0 10 * * 1-5');
    await jobs['filtered']!.run();
    await jobs['shell']!.run();
    expect(calls, containsAll(<Object>[startsWith('filtered'), 'hi']));

    // (`remove` and `put` of a script that goes away)
    final ScheduledTask task = c.find('sofia')!;
    c.remove('sofia');
    expect(c.find('sofia'), isNull);
    c.put(task);
    expect(c.total(), 7);
  });
}

/// A clock that only moves with [until].
class _Clock implements ScheduleClock {
  _Clock(this._now);

  DateTime _now;
  final List<(DateTime, Completer<void>)> _sleeps = <(DateTime, Completer<void>)>[];

  String get time => _now.toIso8601String().substring(11, 19);

  @override
  DateTime now() => _now;

  @override
  Future<void> sleep(Duration duration) {
    final Completer<void> c = Completer<void>();
    _sleeps.add((_now.add(duration), c));
    return c.future;
  }

  Future<void> until(DateTime end) async {
    while (true) {
      await pumpEventQueue();
      if (!_now.isBefore(end)) return;
      _now = _now.add(const Duration(seconds: 1));
      _sleeps.removeWhere(((DateTime, Completer<void>) s) {
        if (s.$1.isAfter(_now)) return false;
        s.$2.complete();
        return true;
      });
    }
  }
}
