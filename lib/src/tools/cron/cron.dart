// Ported from: tools/cron/cron.go
/// A crontab-like service to execute and schedule repeative tasks/jobs.
///
/// ```dart
/// final Cron c = Cron();
/// c.mustAdd('dailyReport', '0 0 * * *', () { ... });
/// c.start();
/// ```
library;

import 'dart:async';
import 'dart:io';

import '../errors.dart';
import 'job.dart';
import 'schedule.dart';
import 'timezone.dart';

export 'job.dart';
export 'schedule.dart';
export 'timezone.dart';

/// A crontab-like class for tasks/jobs scheduling.
///
/// The default tick interval is 1 minute and the default time zone is UTC. You
/// can change them with [setInterval] and [setTimezone].
class Cron {
  Duration _interval = const Duration(minutes: 1);
  Timezone _timezone = Timezone.utc;
  List<Job> _jobs = <Job>[];
  Timer? _timer;
  bool _ticking = false;

  Duration get interval => _interval;
  Timezone get timezone => _timezone;

  /// Changes the current cron tick interval (it usually should be >= 1 minute).
  void setInterval(Duration d) {
    _interval = d;
    if (_ticking) start(); // restart the ticker
  }

  /// Changes the current cron tick timezone.
  void setTimezone(Timezone timezone) => _timezone = timezone;

  /// The same as [add], that throws on failure in Dart too.
  void mustAdd(String jobId, String cronExpr, FutureOr<void> Function() run) =>
      add(jobId, cronExpr, run);

  /// Registers a single cron job.
  ///
  /// If there is already a job with the provided id, then the old job will be
  /// replaced with the new one.
  ///
  /// [cronExpr] is a regular cron expression, eg. "0 */3 * * *" (aka. at minute
  /// 0 past every 3rd hour). Check [Schedule] for the supported tokens.
  void add(String jobId, String cronExpr, FutureOr<void> Function()? fn) {
    if (fn == null) {
      throw const MessageException(
        'failed to add new cron job: fn must be non-nil function',
      );
    }
    final Schedule schedule;
    try {
      schedule = Schedule(cronExpr);
    } on MessageException catch (e) {
      throw MessageException('failed to add new cron job: $e', e);
    }
    _jobs = <Job>[
      for (final Job j in _jobs)
        if (j.id() != jobId) j,
      Job(jobId, schedule, fn),
    ];
  }

  /// Removes a single cron job by its id.
  void remove(String jobId) => _jobs = <Job>[
    for (final Job j in _jobs)
      if (j.id() != jobId) j,
  ];

  /// Removes all registered cron jobs.
  void removeAll() => _jobs = <Job>[];

  /// The current total number of registered cron jobs.
  int total() => _jobs.length;

  /// A shallow copy of the currently registered cron jobs.
  List<Job> jobs() => _jobs.toList();

  /// Stops the current cron ticker (if not already).
  ///
  /// You can resume the ticker by calling [start].
  void stop() {
    _timer?.cancel();
    _timer = null;
    _ticking = false;
  }

  /// Starts the cron ticker.
  ///
  /// Calling [start] on an already started cron will restart the ticker.
  void start() {
    stop();
    _schedule(0);
  }

  // Every tick sets the timer of the next one at 00 of the interval, so the
  // ticks do not drift when the isolate was busy or the clock was changed.
  void _schedule(int previous) {
    final int step = _interval.inMicroseconds;
    final int now = DateTime.now().microsecondsSinceEpoch;
    int next = (now ~/ step + 1) * step;
    // a timer can be a little early: never run the same tick twice
    if (next == previous) next += step;
    _timer = Timer(Duration(microseconds: next - now), () {
      _ticking = true;
      _schedule(next);
      final int at = DateTime.now().microsecondsSinceEpoch;
      _runDue(DateTime.fromMicrosecondsSinceEpoch(at < next ? next : at));
    });
  }

  /// Checks whether the current cron ticker has been started (the first tick
  /// starts it, at 00 of the interval).
  bool hasStarted() => _ticking;

  /// Runs all registered jobs that are scheduled for the provided time.
  void _runDue(DateTime t) {
    final Moment moment = Moment.fromTime(_timezone.wallClock(t));
    for (final Job j in _jobs) {
      if (j.isDue(moment)) unawaited(runJob(j));
    }
  }
}

/// Runs [job]. Its error must not stop the ticker, the other jobs or the isolate (Go's `routine.FireAndForget`).
Future<void> runJob(Job job) async {
  try {
    await job.run();
  } catch (e, trace) {
    stderr.writeln('[FireAndForget] RECOVERED FROM PANIC: $e\n$trace');
  }
}
