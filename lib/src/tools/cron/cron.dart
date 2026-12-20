// Ported from: tools/cron/cron.go
// Ported from: tools/cron/job.go
// Ported from: tools/cron/schedule.go
//
// The API of PocketBase over the scheduler of Dox, which reads the expressions and runs the jobs. Here is only what
// PocketBase does in another way: jobs come and go while it runs, and some expressions mean something else.
// A Cron is also a Schedule of Dox, so everything that Dox can do works next to it, see docs/scheduler.md.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:dox_annotation/dox_annotation.dart';
import 'package:dox_core/dox_core.dart' show CacheConfig, CacheManager, CacheStore;
import 'package:dox_scheduler/dox_scheduler.dart'
    show CronExpression, Schedule, ScheduleClock, ScheduleZone, ScheduledTask, Scheduler, TaskCallback;

import '../errors.dart';
import '../timezone.dart';

export '../timezone.dart';

const Map<String, String> _macros = <String, String>{
  '@yearly': '0 0 1 1 *',
  '@annually': '0 0 1 1 *',
  '@monthly': '0 0 1 * *',
  '@weekly': '0 0 * * 0',
  '@daily': '0 0 * * *',
  '@midnight': '0 0 * * *',
  '@hourly': '0 * * * *',
};

final RegExp _segment = RegExp(r'^(?:\d+|(?:\*|\d+-\d+)(?:/\d+)?)(?:,(?:\d+|(?:\*|\d+-\d+)(?:/\d+)?))*$');
final RegExp _stepOfOne = RegExp(r'/0*1(?=,|$)');
final RegExp _number = RegExp(r'\d+');
const List<int> _segmentMax = <int>[59, 23, 31, 12, 6];

/// Where the locks are when there is no [Cron.lockStore].
final CacheManager _locks = CacheManager(
  const CacheConfig(
    defaultStore: 'memory',
    stores: <String, Map<String, dynamic>>{
      'memory': <String, dynamic>{'driver': 'memory'},
    },
  ),
);

/// Reads a macro like `@daily`, or 5 segments: minute, hour, day of the month, month and day of the week.
///
/// Dox also takes names (`MON`), 7 for Sunday, `5/15` and more spaces, which PocketBase refuses.
CronExpression parseCron(String expression) {
  final List<String> segments = (_macros[expression] ?? expression).split(' ');
  if (segments.length != 5) {
    throw const MessageException(
      'invalid cron expression - must be a valid macro or to have exactly 5 space separated segments',
    );
  }
  for (int i = 0; i < 5; i++) {
    // (a step of 1 changes nothing, but `5/1` is every minute from 5 in Dox)
    final String s = segments[i] = segments[i].replaceAll(_stepOfOne, '');
    if (!_segment.hasMatch(s) || _number.allMatches(s).any((Match m) => (int.tryParse(m[0]!) ?? 99) > _segmentMax[i])) {
      throw MessageException('invalid cron expression - invalid segment "$s"');
    }
  }
  try {
    return CronExpression(segments.join(' '));
  } on FormatException catch (e) {
    throw MessageException('invalid cron expression - ${e.message}');
  }
}

/// A single registered cron job.
class Job implements JsonWritable {
  Job(this._id, String expression, this._fn)
    : _expression = _macros[expression] ?? expression,
      _schedule = parseCron(expression);

  /// A task of Dox. It runs with its hooks, but without its filters and locks, like `dox schedule:test`.
  Job._of(ScheduledTask task, Scheduler Function() scheduler)
    : _id = task.name,
      _expression = task.expression.expression,
      _schedule = task.expression,
      _fn = (() => scheduler().runTask(task, DateTime.now(), force: true));

  final String _id;
  final String _expression;
  final CronExpression _schedule;
  final FutureOr<void> Function() _fn;

  String id() => _id;

  /// The plain cron job schedule expression.
  String expression() => _expression;

  /// Whether the job has to run at the [wall] clock time. A day of the month and a day of the week have to match
  /// both. (In Dox one is enough.)
  bool isDue(DateTime wall) =>
      _schedule.minutes.contains(wall.minute) &&
      _schedule.hours.contains(wall.hour) &&
      _schedule.daysOfMonth.contains(wall.day) &&
      _schedule.months.contains(wall.month) &&
      _schedule.daysOfWeek.contains(wall.weekday % 7);

  FutureOr<void> run() => _fn();

  Map<String, String> toJson() => <String, String>{'id': _id, 'expression': _expression};

  @override
  void writeJson(JsonWriter writer) => writer.value(toJson());
}

/// A job of PocketBase for the scheduler of Dox.
class _Task extends ScheduledTask {
  _Task(this._cron, this.job) : super(job.id(), () => runJob(job)) {
    onEveryServer(); // (only the first isolate has a scheduler that runs)
    runInBackground();
  }

  final Cron _cron;
  final Job job;

  @override
  bool isDue(DateTime tick) =>
      tick.millisecondsSinceEpoch ~/ 60000 % max(1, _cron.interval.inMinutes) == 0 &&
      job.isDue(_cron.timezone.wallClock(tick));
}

/// A task that is added with the API of Dox.
class _DoxTask extends ScheduledTask {
  _DoxTask(super.name, super.callback, void Function(String name, Object error, StackTrace trace) onError) {
    onEveryServer(); // (only the first isolate has a scheduler that runs, so a lock is only for many servers)
    runInBackground(); // (a long task must not stop the other jobs)
    onFailure((Object e, StackTrace s) {
      // (the arguments of a program can hold a secret, which must not be in the logs)
      onError(name, e is ProcessException ? ProcessException(e.executable, const <String>[], e.message, e.errorCode) : e, s);
    });
  }

  @override
  ScheduledTask cron(String expression) => super.cron(_macros[expression] ?? expression);

  @override
  ScheduledTask timezone(String name) {
    loadTimeZones();
    return super.timezone(name);
  }
}

/// A crontab-like service for jobs.
///
/// ```dart
/// final Cron c = Cron();
/// c.mustAdd('dailyReport', '0 0 * * *', () { ... });
/// c.call('report', sendReport).weekdays().dailyAt('08:00').timezone('Europe/Sofia').withoutOverlapping();
/// c.start();
/// ```
class Cron extends Schedule {
  Cron({this._clock = const ScheduleClock(), this._onError = _printError});

  final ScheduleClock _clock;
  final void Function(String name, Object error, StackTrace trace) _onError;
  final List<ScheduledTask> _tasks = <ScheduledTask>[];

  /// The locks of `withoutOverlapping()` and `onOneServer()`. Many servers need one that they share, eg.
  /// `Dox().cache.store('redis')`. Set it before the start.
  CacheStore? lockStore;

  @override
  List<ScheduledTask> get tasks => List<ScheduledTask>.unmodifiable(_tasks);

  /// The zone of new tasks of Dox.
  @override
  ScheduleZone? get zone =>
      identical(timezone, Timezone.utc) || identical(timezone, Timezone.local) ? null : ScheduleZone(timezone.name);

  /// Adds a task with the API of Dox, also for `exec()` and `command()`.
  @override
  ScheduledTask call(String name, TaskCallback callback) {
    if (name.trim().isEmpty) throw ArgumentError.value(name, 'name', 'A task needs a name');
    if (find(name) != null) throw ArgumentError.value(name, 'name', 'Two tasks have this name');
    final ScheduledTask task = _DoxTask(name, callback, _onError);
    if (zone case final ScheduleZone z) task.zone = z;
    _tasks.add(task);
    return task;
  }

  @override
  ScheduledTask? find(String name) => _tasks.where((ScheduledTask t) => t.name == name).firstOrNull;

  /// Adds a task that exists already. It replaces the one with the same name.
  void put(ScheduledTask task) {
    remove(task.name);
    _tasks.add(task);
  }

  Scheduler? _scheduler;

  Duration _interval = const Duration(minutes: 1);
  Duration get interval => _interval;

  /// The zone of the expressions.
  Timezone timezone = Timezone.utc;

  void setTimezone(Timezone zone) => timezone = zone;

  /// Changes how often the jobs are checked (it usually should be >= 1 minute). It counts in whole minutes, or in
  /// whole seconds below a minute.
  void setInterval(Duration d) {
    _interval = d;
    _tasks.whereType<_Task>().forEach(_setRepeat);
    if (hasStarted()) start();
  }

  void _setRepeat(_Task t) =>
      t.repeatSeconds = _interval < const Duration(minutes: 1) ? _interval.inSeconds.clamp(1, 59) : null;

  /// The same as [add], that throws on failure in Dart too.
  void mustAdd(String jobId, String cronExpr, FutureOr<void> Function() run) => add(jobId, cronExpr, run);

  /// Registers a job. It replaces the one with the same id.
  void add(String jobId, String cronExpr, FutureOr<void> Function()? fn) {
    if (fn == null) throw const MessageException('failed to add new cron job: fn must be non-nil function');
    final Job job;
    try {
      job = Job(jobId, cronExpr, fn);
    } on MessageException catch (e) {
      throw MessageException('failed to add new cron job: $e', e);
    }
    final _Task task = _Task(this, job);
    _setRepeat(task);
    put(task);
  }

  void remove(String jobId) => _tasks.removeWhere((ScheduledTask t) => t.name == jobId);

  void removeAll() => _tasks.clear();

  int total() => _tasks.length;

  List<Job> jobs() => <Job>[
    for (final ScheduledTask t in _tasks) t is _Task ? t.job : Job._of(t, _newScheduler),
  ];

  /// Stops the scheduler. Jobs that run can finish.
  void stop() {
    _scheduler?.stop();
    _scheduler = null;
  }

  /// Starts the scheduler (again). The first check is at the next full interval.
  void start() {
    stop();
    final Scheduler s = _scheduler = _newScheduler();
    // (work() begins at a full minute, so an interval of seconds first needs the rest of this one)
    unawaited(s.runRepeats(_clock.now()).then((_) => s.work()));
  }

  bool hasStarted() => _scheduler != null;

  Scheduler _newScheduler() =>
      Scheduler(tasks: _tasks, store: lockStore ?? _locks.store(), clock: _clock, out: const _Log());
}

/// Runs [job]. Its error must not stop the other jobs or the isolate (Go's `routine.FireAndForget`).
Future<void> runJob(Job job) async {
  try {
    await job.run();
  } catch (e, trace) {
    _printError(job.id(), e, trace);
  }
}

void _printError(String name, Object e, StackTrace trace) =>
    stderr.writeln('[FireAndForget] RECOVERED FROM PANIC: $e\n$trace');

/// Prints what else goes wrong, eg. a ping or a hook. The scheduler also has a line for each run, and [Cron] already
/// reports the failed ones.
class _Log implements StringSink {
  const _Log();

  static final RegExp _runs = RegExp(r'^\[schedule\] \S+ (?:run|done|fail|skip) ');

  @override
  void writeln([Object? line = '']) {
    if (!_runs.hasMatch('$line')) stderr.writeln(line);
  }

  @override
  void write(Object? object) => stderr.write(object);

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) => stderr.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => stderr.writeCharCode(charCode);
}
