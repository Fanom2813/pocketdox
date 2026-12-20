// Ported from: tools/types/datetime.go
//
// Differences:
// - The type is named DateTimeValue, because DateTime is a Dart core type.
// - It keeps the canonical text and the time, and makes one from the other only
//   when it is needed. A canonical date from the database is never parsed just
//   to be written to a response.
// - The precision is microseconds (Go has nanoseconds). The text has
//   milliseconds in both.
// - It is always in UTC, so addDate does not depend on the local time zone.

import 'package:dox_annotation/dox_annotation.dart';

import '../cast.dart';
import 'go_time.dart';
import 'valuer.dart';

/// The default app date strings layout (in the Go notation).
const String defaultDateLayout = '2006-01-02 15:04:05.000Z';

/// Returns new [DateTimeValue] instance with the current time.
DateTimeValue nowDateTime() => DateTimeValue(DateTime.timestamp());

/// Creates a new [DateTimeValue] from the provided value
/// (a date string in one of the cast formats, a [DateTime], a unix time, etc.).
///
/// Something that is not a date gives the zero value.
DateTimeValue parseDateTime(Object? value) => DateTimeValue.parse(value);

/// A time in UTC that is serialized with [defaultDateLayout].
///
/// The zero value is serialized as an empty string.
final class DateTimeValue
    implements Valuer, JsonWritable, Comparable<DateTimeValue> {
  DateTimeValue(DateTime time) : _time = time.toUtc();

  DateTimeValue._text(String this._text);

  /// The zero value (Go's `types.DateTime{}`).
  static final DateTimeValue zero = DateTimeValue._text('');

  factory DateTimeValue.parse(Object? value) {
    if (value is DateTimeValue) return value;
    if (value is DateTime) return DateTimeValue(value);
    if (value is int) {
      return DateTimeValue(
        DateTime.fromMillisecondsSinceEpoch(value * 1000, isUtc: true),
      );
    }
    final String s = value is String ? value : toStringValue(value);
    if (s.isEmpty) return zero;
    if (isCanonicalDate(s)) return DateTimeValue._text(s);
    final DateTime? d = castStringToTime(s);
    return d == null ? zero : DateTimeValue(d);
  }

  DateTime? _time;
  String? _text;

  static final DateTime _zeroTime = DateTime.utc(1);

  /// The time in UTC. It is year 1 for the zero value, as in Go.
  DateTime time() => _time ??= _parseCanonical(_text!);

  /// Returns a new instance with the [duration] added.
  DateTimeValue add(Duration duration) => DateTimeValue(time().add(duration));

  /// Returns the duration between [other] and this instance.
  Duration sub(DateTimeValue other) => time().difference(other.time());

  /// Returns a new instance with the years, months and days added.
  /// It follows the same overflow rules as Go's `time.AddDate`.
  DateTimeValue addDate(int years, int months, int days) =>
      DateTimeValue(addDateTo(time(), years, months, days));

  bool after(DateTimeValue other) => time().isAfter(other.time());

  bool before(DateTimeValue other) => time().isBefore(other.time());

  int compare(DateTimeValue other) => time().compareTo(other.time()).sign;

  @override
  int compareTo(DateTimeValue other) => compare(other);

  bool equal(DateTimeValue other) =>
      identical(this, other) ||
      (_time == null && other._time == null
          ? _text == other._text
          : time().isAtSameMomentAs(other.time()));

  /// The number of seconds since January 1, 1970 UTC.
  int unix() => (time().microsecondsSinceEpoch / 1000000).floor();

  bool isZero() {
    final DateTime? t = _time;
    return t == null ? _text!.isEmpty : t.isAtSameMomentAs(_zeroTime);
  }

  /// The date with [defaultDateLayout], or an empty string for the zero value.
  @override
  String toString() => _text ??= isZero() ? '' : formatDateTime(_time!);

  @override
  Object? value() => toString();

  String toJson() => toString();

  @override
  void writeJson(JsonWriter writer) => writer.string(toString());

  @override
  bool operator ==(Object other) => other is DateTimeValue && equal(other);

  @override
  int get hashCode => time().hashCode;
}

/// Adds years, months and days, and normalizes like Go's `time.AddDate`.
DateTime addDateTo(DateTime t, int years, int months, int days) => DateTime.utc(
  t.year + years,
  t.month + months,
  t.day + days,
  t.hour,
  t.minute,
  t.second,
  t.millisecond,
  t.microsecond,
);

/// Whether [s] is a valid date in exactly the [defaultDateLayout] form.
/// It makes no [DateTime] and no strings.
bool isCanonicalDate(String s) {
  if (s.length != 24 ||
      s.codeUnitAt(4) != 0x2D ||
      s.codeUnitAt(7) != 0x2D ||
      s.codeUnitAt(10) != 0x20 ||
      s.codeUnitAt(13) != 0x3A ||
      s.codeUnitAt(16) != 0x3A ||
      s.codeUnitAt(19) != 0x2E ||
      s.codeUnitAt(23) != 0x5A) {
    return false;
  }
  final int century = _two(s, 0);
  final int year = _two(s, 2);
  final int month = _two(s, 5);
  final int day = _two(s, 8);
  final int hour = _two(s, 11);
  if (century < 0 ||
      year < 0 ||
      month < 1 ||
      month > 12 ||
      day < 1 ||
      hour < 0 ||
      hour > 23 ||
      _two(s, 14) < 0 ||
      _two(s, 14) > 59 ||
      _two(s, 17) < 0 ||
      _two(s, 17) > 59 ||
      _two(s, 20) < 0 ||
      _two(s, 21) < 0) {
    return false;
  }
  if (day > 28 && day > daysInMonth(century * 100 + year, month)) return false;
  // the zero time has to become an empty string
  return century != 0 || year != 1 || s != '0001-01-01 00:00:00.000Z';
}

/// The 2 digits at [i] as a number, or -1.
int _two(String s, int i) {
  final int a = s.codeUnitAt(i) ^ 0x30;
  final int b = s.codeUnitAt(i + 1) ^ 0x30;
  return a > 9 || b > 9 ? -1 : a * 10 + b;
}

DateTime _parseCanonical(String s) => s.isEmpty
    ? DateTimeValue._zeroTime
    : DateTime.utc(
        _two(s, 0) * 100 + _two(s, 2),
        _two(s, 5),
        _two(s, 8),
        _two(s, 11),
        _two(s, 14),
        _two(s, 17),
        _two(s, 20) * 10 + s.codeUnitAt(22) - 0x30,
      );

/// Formats [t] with [defaultDateLayout].
String formatDateTime(DateTime t) {
  final DateTime u = t.isUtc ? t : t.toUtc();
  final int year = u.year;
  if (year < 0 || year > 9999) {
    final String rest = formatDateTime(
      DateTime.utc(2000, u.month, u.day, u.hour, u.minute, u.second, //
          u.millisecond),
    ).substring(4);
    return '${year < 0 ? '-${'${-year}'.padLeft(4, '0')}' : year}$rest';
  }
  final List<int> c = List<int>.filled(24, 0);
  void two(int at, int v) {
    c[at] = 0x30 + v ~/ 10;
    c[at + 1] = 0x30 + v % 10;
  }

  two(0, year ~/ 100);
  two(2, year % 100);
  c[4] = 0x2D;
  two(5, u.month);
  c[7] = 0x2D;
  two(8, u.day);
  c[10] = 0x20;
  two(11, u.hour);
  c[13] = 0x3A;
  two(14, u.minute);
  c[16] = 0x3A;
  two(17, u.second);
  c[19] = 0x2E;
  two(20, u.millisecond ~/ 10);
  c[22] = 0x30 + u.millisecond % 10;
  c[23] = 0x5A;
  return String.fromCharCodes(c);
}
