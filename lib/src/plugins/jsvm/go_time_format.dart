// Dart only: time.Format of Go, for the layouts of `new DateTime().time().format(...)`. The other way round is in
// tools/types/go_time.dart.
import '../../tools/cron/timezone.dart';

const List<String> _months = <String>[
  'January', 'February', 'March', 'April', 'May', 'June', 'July', //
  'August', 'September', 'October', 'November', 'December',
];
const List<String> _days = <String>['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// The parts of a layout, longest first where one is the start of another. (`Jan` is no part of a word.)
final RegExp _part = RegExp(
  '2006|January|Jan(?![a-z])|Monday|Mon(?![a-z])|MST|002|01|02|03|04|05|06|15|PM|pm|__2|_2(?!006)'
  '|Z07:00:00|Z070000|Z07:00|Z0700|Z07|-07:00:00|-070000|-07:00|-0700|-07|[.,](?:0+|9+)(?![0-9])|1|2|3|4|5',
);

/// [t] in [zone] as text, with a [layout] like `2006-01-02 15:04:05`.
String goTimeFormat(DateTime t, Timezone zone, String layout) {
  final int offset = zone.offsetAt(t);
  final DateTime d = t.toUtc().add(Duration(seconds: offset));
  String two(int n) => '$n'.padLeft(2, '0');

  String zoneText(String p) {
    if (p.startsWith('Z') && offset == 0) return 'Z';
    final int a = offset.abs();
    final String h = '${offset < 0 ? '-' : '+'}${two(a ~/ 3600)}', m = two(a ~/ 60 % 60), s = two(a % 60);
    return switch (p.substring(1)) {
      '07' => h,
      '0700' => '$h$m',
      '07:00' => '$h:$m',
      '070000' => '$h$m$s',
      _ => '$h:$m:$s',
    };
  }

  final int hour12 = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final int yearDay = DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(d.year)).inDays + 1;
  return layout.replaceAllMapped(_part, (Match m) {
    final String p = m[0]!;
    return switch (p) {
      '2006' => '${d.year < 0 ? '-' : ''}${'${d.year.abs()}'.padLeft(4, '0')}',
      '06' => two(d.year % 100),
      'January' => _months[d.month - 1],
      'Jan' => _months[d.month - 1].substring(0, 3),
      '01' => two(d.month),
      '1' => '${d.month}',
      'Monday' => _days[d.weekday - 1],
      'Mon' => _days[d.weekday - 1].substring(0, 3),
      '02' => two(d.day),
      '_2' => '${d.day}'.padLeft(2),
      '2' => '${d.day}',
      '002' => '$yearDay'.padLeft(3, '0'),
      '__2' => '$yearDay'.padLeft(3),
      '15' => two(d.hour),
      '03' => two(hour12),
      '3' => '$hour12',
      '04' => two(d.minute),
      '4' => '${d.minute}',
      '05' => two(d.second),
      '5' => '${d.second}',
      'PM' => d.hour < 12 ? 'AM' : 'PM',
      'pm' => d.hour < 12 ? 'am' : 'pm',
      'MST' => _zoneName(t, zone, offset),
      _ when p.startsWith('.') || p.startsWith(',') => _fraction(d, p),
      _ => zoneText(p),
    };
  });
}

String _fraction(DateTime d, String p) {
  final String micros = '${d.microsecondsSinceEpoch % 1000000}'.padLeft(6, '0');
  final String all = micros.padRight(p.length < 7 ? 6 : p.length - 1, '0');
  String s = all.substring(0, p.length - 1);
  if (p[1] == '0') return '${p[0]}$s';
  s = s.replaceFirst(RegExp(r'0+$'), '');
  return s == '' ? '' : '${p[0]}$s';
}

/// The short name of the zone. Only the system knows those of the named zones, so these give the offset, as Go
/// does for a zone without a name.
String _zoneName(DateTime t, Timezone zone, int offset) {
  if (zone.name == 'UTC') return 'UTC';
  if (zone.name == 'Local') return t.toLocal().timeZoneName;
  final int a = offset.abs();
  final String h = '${a ~/ 3600}'.padLeft(2, '0'), m = '${a ~/ 60 % 60}'.padLeft(2, '0');
  return '${offset < 0 ? '-' : '+'}$h${m == '00' ? '' : m}';
}
