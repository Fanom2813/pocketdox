// Ported from: tools/search/identifier_macros.go

import '../types/datetime.dart';

/// The clock of the macros. It is changed only by the tests.
DateTime Function() timeNow = DateTime.timestamp;

/// The values of the `@name` identifiers: a date text or a number.
final Map<String, Object? Function()> identifierMacros =
    <String, Object? Function()>{
      '@now': () => formatDateTime(timeNow().toUtc()),
      '@yesterday': () =>
          formatDateTime(addDateTo(timeNow().toUtc(), 0, 0, -1)),
      '@tomorrow': () => formatDateTime(addDateTo(timeNow().toUtc(), 0, 0, 1)),
      '@second': () => timeNow().toUtc().second,
      '@minute': () => timeNow().toUtc().minute,
      '@hour': () => timeNow().toUtc().hour,
      '@day': () => timeNow().toUtc().day,
      '@month': () => timeNow().toUtc().month,
      // Sunday is 0
      '@weekday': () => timeNow().toUtc().weekday % 7,
      '@year': () => timeNow().toUtc().year,
      '@todayStart': () {
        final DateTime t = timeNow().toUtc();
        return formatDateTime(DateTime.utc(t.year, t.month, t.day));
      },
      '@todayEnd': () {
        final DateTime t = timeNow().toUtc();
        return _endOf(t.year, t.month, t.day);
      },
      '@monthStart': () {
        final DateTime t = timeNow().toUtc();
        return formatDateTime(DateTime.utc(t.year, t.month));
      },
      '@monthEnd': () {
        final DateTime t = timeNow().toUtc();
        return _endOf(t.year, t.month + 1, 0);
      },
      '@yearStart': () => formatDateTime(DateTime.utc(timeNow().toUtc().year)),
      '@yearEnd': () => _endOf(timeNow().toUtc().year, 12, 31),
    };

String _endOf(int year, int month, int day) =>
    formatDateTime(DateTime.utc(year, month, day, 23, 59, 59, 999));
