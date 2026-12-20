// No upstream file: the time zones of Go (`time.Location`) for cron jobs and scripts, from the timezone package.
import 'package:dox_scheduler/dox_scheduler.dart' show ScheduleZone;
import 'package:timezone/data/latest_all.dart' as data;
import 'package:timezone/timezone.dart' as tz;

import 'errors.dart';

bool _loaded = false;

/// Loads the data of all zones. Dox has less (eg. no `EET` and `US/Pacific`), and puts it in place of ours when it
/// loads, so it has to do that first.
void loadTimeZones() {
  if (_loaded) return;
  ScheduleZone('Europe/London');
  data.initializeTimeZones();
  _loaded = true;
}

class Timezone {
  const Timezone._(this.name, [this._location]);

  static const Timezone utc = Timezone._('UTC');
  static const Timezone local = Timezone._('Local');

  /// Loads a zone by its IANA name, like `Europe/Sofia`. `''` and `UTC` give [utc], `Local` gives [local].
  static Timezone load(String name) {
    if (name == '' || name == 'UTC') return utc;
    if (name == 'Local') return local;
    loadTimeZones();
    try {
      return Timezone._(name, tz.getLocation(name));
    } on tz.LocationNotFoundException {
      throw MessageException('unknown time zone $name');
    }
  }

  final String name;
  final tz.Location? _location;

  /// The seconds east of UTC at [t].
  int offsetAt(DateTime t) => identical(this, local)
      ? t.toLocal().timeZoneOffset.inSeconds
      : _at(t)?.offset.inSeconds ?? 0;

  /// The short name at [t], like `EEST`.
  String abbreviationAt(DateTime t) => identical(this, local)
      ? t.toLocal().timeZoneName
      : _at(t)?.abbreviation ?? 'UTC';

  tz.TimeZone? _at(DateTime t) {
    if (t.year > 2037) {
      // The data ends in 2037 and the last rules go on, as in Go. So take a year with the same weekdays.
      int year = 2037;
      while (DateTime.utc(year, 3).weekday != DateTime.utc(t.year, 3).weekday) {
        year--;
      }
      final DateTime u = t.toUtc();
      t = DateTime.utc(year, u.month, u.day, u.hour, u.minute, u.second);
    }
    return _location?.timeZone(t.millisecondsSinceEpoch);
  }

  /// The wall clock of this zone at [t], as a [DateTime] whose fields are the ones to read.
  DateTime wallClock(DateTime t) => t.toUtc().add(Duration(seconds: offsetAt(t)));

  @override
  String toString() => name;
}
