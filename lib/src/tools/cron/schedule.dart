// Ported from: tools/cron/schedule.go
import '../cast.dart' show atoi;
import '../errors.dart';

/// A parsed single time moment.
class Moment {
  const Moment({
    required this.minute,
    required this.hour,
    required this.day,
    required this.month,
    required this.dayOfWeek,
  });

  /// Creates a new moment from the fields of [t] (its time zone is not changed).
  Moment.fromTime(DateTime t)
    : minute = t.minute,
      hour = t.hour,
      day = t.day,
      month = t.month,
      dayOfWeek = t.weekday % 7; // 0 is Sunday

  final int minute;
  final int hour;
  final int day;
  final int month;
  final int dayOfWeek;

  Map<String, int> toJson() => <String, int>{
    'minute': minute,
    'hour': hour,
    'day': day,
    'month': month,
    'dayOfWeek': dayOfWeek,
  };
}

const Map<String, String> _macros = <String, String>{
  '@yearly': '0 0 1 1 *',
  '@annually': '0 0 1 1 *',
  '@monthly': '0 0 1 * *',
  '@weekly': '0 0 * * 0',
  '@daily': '0 0 * * *',
  '@midnight': '0 0 * * *',
  '@hourly': '0 * * * *',
};

/// The parsed information for each time component when a cron job should run.
class Schedule {
  Schedule._(
    this.rawExpr,
    this.minutes,
    this.hours,
    this.days,
    this.months,
    this.daysOfWeek,
  );

  /// Creates a new schedule from a cron expression.
  ///
  /// A cron expression could be a macro OR 5 segments separated by space,
  /// representing: minute, hour, day of the month, month and day of the week.
  ///
  /// The following segment formats are supported:
  ///   - wildcard: *
  ///   - range:    1-30
  ///   - step:     */n or 1-30/n
  ///   - list:     1,2,3,10-20/n
  ///
  /// The following macros are supported:
  ///   - @yearly (or @annually)
  ///   - @monthly
  ///   - @weekly
  ///   - @daily (or @midnight)
  ///   - @hourly
  factory Schedule(String cronExpr) {
    final String expr = _macros[cronExpr] ?? cronExpr;
    final List<String> segments = expr.split(' ');
    if (segments.length != 5) {
      throw const MessageException(
        'invalid cron expression - must be a valid macro or to have exactly 5 space separated segments',
      );
    }
    return Schedule._(
      expr,
      _parseCronSegment(segments[0], 0, 59),
      _parseCronSegment(segments[1], 0, 23),
      _parseCronSegment(segments[2], 1, 31),
      _parseCronSegment(segments[3], 1, 12),
      _parseCronSegment(segments[4], 0, 6),
    );
  }

  final String rawExpr;
  final Set<int> minutes;
  final Set<int> hours;
  final Set<int> days;
  final Set<int> months;
  final Set<int> daysOfWeek;

  /// Checks whether the provided [Moment] satisfies the current schedule.
  bool isDue(Moment m) =>
      minutes.contains(m.minute) &&
      hours.contains(m.hour) &&
      days.contains(m.day) &&
      daysOfWeek.contains(m.dayOfWeek) &&
      months.contains(m.month);

  Map<String, Object> toJson() {
    Map<String, Object> slots(Set<int> s) => <String, Object>{
      for (final int i in s) '$i': const <String, Object>{},
    };
    return <String, Object>{
      'minutes': slots(minutes),
      'hours': slots(hours),
      'days': slots(days),
      'months': slots(months),
      'daysOfWeek': slots(daysOfWeek),
    };
  }
}

int _number(String s) =>
    atoi(s) ??
    (throw MessageException('strconv.Atoi: parsing "$s": invalid syntax'));

/// Parses a single cron expression segment and returns its time schedule slots.
Set<int> _parseCronSegment(String segment, int min, int max) {
  final Set<int> slots = <int>{};
  for (final String p in segment.split(',')) {
    final List<String> stepParts = p.split('/');

    // step (*/n, 1-30/n)
    int step = 1;
    if (stepParts.length == 2) {
      step = _number(stepParts[1]);
      if (step < 1 || step > max) {
        throw MessageException(
          'invalid segment step boundary - the step must be between 1 and the $max',
        );
      }
    } else if (stepParts.length > 2) {
      throw const MessageException(
        'invalid segment step format - must be in the format */n or 1-30/n',
      );
    }

    // find the min and max range of the segment part
    int rangeMin = min, rangeMax = max;
    if (stepParts[0] != '*') {
      // single digit (1) or range (1-30)
      final List<String> rangeParts = stepParts[0].split('-');
      switch (rangeParts.length) {
        case 1:
          if (step != 1) {
            throw const MessageException(
              'invalid segment step - step > 1 could be used only with the wildcard or range format',
            );
          }
          rangeMin = rangeMax = _number(rangeParts[0]);
          if (rangeMin < min || rangeMin > max) {
            throw const MessageException(
              'invalid segment value - must be between the min and max of the segment',
            );
          }
        case 2:
          rangeMin = _number(rangeParts[0]);
          if (rangeMin < min || rangeMin > max) {
            throw MessageException(
              'invalid segment range minimum - must be between $min and $max',
            );
          }
          rangeMax = _number(rangeParts[1]);
          if (rangeMax < rangeMin || rangeMax > max) {
            throw MessageException(
              'invalid segment range maximum - must be between $rangeMin and $max',
            );
          }
        default:
          throw const MessageException(
            'invalid segment range format - the range must have 1 or 2 parts',
          );
      }
    }

    // fill the slots
    for (int i = rangeMin; i <= rangeMax; i += step) {
      slots.add(i);
    }
  }
  return slots;
}
