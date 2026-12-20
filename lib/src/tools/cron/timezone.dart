// No upstream file: the part of Go's `time.Location` that Cron.SetTimezone and the
// JS `Timezone` class need. Dart only knows UTC and the local zone, so named zones
// are read from the zoneinfo files of the system, like Go does.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../errors.dart';
import '../lru_cache.dart';

/// A time zone (Go's `time.Location`).
class Timezone {
  Timezone._(this.name, this._times, this._offsets, this._first, this._rule);

  Timezone._plain(this.name)
    : _times = const <int>[],
      _offsets = const <int>[],
      _first = 0,
      _rule = null;

  /// A zone that is always [offset] from UTC.
  Timezone.fixed(this.name, Duration offset)
    : _times = const <int>[],
      _offsets = const <int>[],
      _first = offset.inSeconds,
      _rule = null;

  static final Timezone utc = Timezone._plain('UTC');
  static final Timezone local = Timezone._plain('Local');

  static const List<String> _dirs = <String>[
    '/usr/share/zoneinfo/',
    '/usr/share/lib/zoneinfo/',
    '/usr/lib/locale/TZ/',
    '/etc/zoneinfo/',
  ];

  /// Scripts can load names that come from a request, and one zone has many
  /// spellings (`Europe/./Sofia`), so it has a limit.
  static final LruCache<String, Timezone> _cache = LruCache<String, Timezone>(100);

  /// Loads a zone by its IANA name, like `Europe/Sofia`. `''` and `UTC` give
  /// [utc], `Local` gives [local]. Throws when the name is not known.
  ///
  /// It is not async, because scripts also use zones where they can not wait (the
  /// functions of `$template.addFuncs()`). It reads one file of a few KB, and only
  /// when the zone is not in the cache.
  static Timezone load(String name) {
    if (name == '' || name == 'UTC') return utc;
    if (name == 'Local') return local;
    if (name.contains('..') || name.startsWith('/') || name.contains(r'\')) {
      throw const MessageException('time: invalid location name');
    }
    final Timezone? cached = _cache.get(name);
    if (cached != null) return cached;
    final String? custom = Platform.environment['ZONEINFO'];
    for (final String dir in <String>[
      if (custom != null && custom != '') '$custom/',
      ..._dirs,
    ]) {
      final File file = File('$dir$name');
      if (!file.existsSync()) continue;
      final Timezone zone = _parse(name, file.readAsBytesSync());
      _cache.set(name, zone);
      return zone;
    }
    throw MessageException('unknown time zone $name');
  }

  final String name;

  /// When each offset starts, in unix seconds.
  final List<int> _times;
  final List<int> _offsets;

  /// The offset before the first time.
  final int _first;

  /// For the time after the last entry.
  final _PosixRule? _rule;

  /// The seconds east of UTC at [t].
  int offsetAt(DateTime t) {
    if (identical(this, local)) return t.toLocal().timeZoneOffset.inSeconds;
    final int sec = (t.microsecondsSinceEpoch / 1000000).floor();
    final _PosixRule? rule = _rule;
    if (rule != null && (_times.isEmpty || sec >= _times.last)) {
      return rule.offsetAt(sec);
    }
    if (_times.isEmpty || sec < _times.first) return _first;
    int lo = 0, hi = _times.length;
    while (hi - lo > 1) {
      final int mid = (lo + hi) >> 1;
      if (_times[mid] <= sec) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return _offsets[lo];
  }

  /// The wall clock of this zone at [t], as a [DateTime] whose fields (hour,
  /// day, weekday and so on) are the ones to read.
  DateTime wallClock(DateTime t) =>
      t.toUtc().add(Duration(seconds: offsetAt(t)));

  @override
  String toString() => name;

  /// Reads a TZif file (RFC 8536).
  static Timezone _parse(String name, Uint8List bytes) {
    final ByteData d = ByteData.sublistView(bytes);
    if (bytes.length < 44 || d.getUint32(0) != 0x545a6966) {
      throw MessageException('malformed time zone information in $name');
    }
    int at = 0, size = 4;
    List<int> counts() => <int>[
      for (int i = 0; i < 6; i++) d.getUint32(at + 20 + i * 4),
    ];
    List<int> c = counts(); // isut, isstd, leap, time, type, char
    int block() =>
        44 + c[3] * (size + 1) + c[4] * 6 + c[5] + c[2] * (size + 4) + c[1] + c[0];
    if (bytes[4] >= 0x32) {
      // version 2 and up has a second block with 64 bit times
      at = block();
      size = 8;
      c = counts();
    }
    final int times = at + 44;
    final int types = times + c[3] * size, infos = types + c[3];
    int offset(int type) => d.getInt32(infos + type * 6);
    bool isDst(int type) => bytes[infos + type * 6 + 4] != 0;
    int first = 0;
    for (int i = 0; i < c[4]; i++) {
      if (!isDst(i)) {
        first = offset(i);
        break;
      }
    }
    _PosixRule? rule;
    if (size == 8) {
      final String footer = latin1
          .decode(bytes.sublist(at + block()))
          .replaceAll('\n', '');
      rule = _PosixRule.parse(footer);
    }
    return Timezone._(
      name,
      <int>[
        for (int i = 0; i < c[3]; i++)
          size == 8 ? d.getInt64(times + i * 8) : d.getInt32(times + i * 4),
      ],
      <int>[for (int i = 0; i < c[3]; i++) offset(bytes[types + i])],
      first,
      rule,
    );
  }
}

/// A POSIX TZ rule, like `EET-2EEST,M3.5.0/3,M10.5.0/4`.
class _PosixRule {
  _PosixRule(this.std, this.dst, this.start, this.end);

  final int std;
  final int dst;
  final String? start;
  final String? end;

  static final RegExp _format = RegExp(
    r'^(?:<[^>]+>|[A-Za-z]+)([-+]?[\d:]+)'
    r'(?:(?:<[^>]+>|[A-Za-z]+)([-+]?[\d:]+)?,([^,]+),([^,]+))?$',
  );

  static _PosixRule? parse(String s) {
    final RegExpMatch? m = _format.firstMatch(s);
    if (m == null) return null;
    final int std = -_seconds(m[1]!); // POSIX counts west of UTC
    final String? dst = m[2];
    return _PosixRule(
      std,
      dst == null ? std + 3600 : -_seconds(dst),
      m[3],
      m[4],
    );
  }

  static int _seconds(String s) {
    final bool negative = s.startsWith('-');
    final List<String> p = s.replaceFirst(RegExp('^[-+]'), '').split(':');
    int total = int.parse(p[0]) * 3600;
    if (p.length > 1) total += int.parse(p[1]) * 60;
    if (p.length > 2) total += int.parse(p[2]);
    return negative ? -total : total;
  }

  int offsetAt(int sec) {
    final String? from = start, to = end;
    if (from == null || to == null) return std;
    final int year = DateTime.fromMillisecondsSinceEpoch(
      (sec + std) * 1000,
      isUtc: true,
    ).year;
    final int a = _change(from, year) - std, b = _change(to, year) - dst;
    final bool summer = a < b ? sec >= a && sec < b : sec >= a || sec < b;
    return summer ? dst : std;
  }

  /// The wall clock second of a change in [year].
  static int _change(String rule, int year) {
    final List<String> parts = rule.split('/');
    final int time = parts.length > 1 ? _seconds(parts[1]) : 7200;
    final String day = parts[0];
    DateTime date;
    if (day.startsWith('M')) {
      final List<int> m = day.substring(1).split('.').map(int.parse).toList();
      date = DateTime.utc(year, m[0]);
      date = DateTime.utc(
        year,
        m[0],
        1 + (m[2] - date.weekday % 7 + 7) % 7 + (m[1] - 1) * 7,
      );
      if (date.month != m[0]) date = date.subtract(const Duration(days: 7));
    } else if (day.startsWith('J')) {
      int n = int.parse(day.substring(1)); // 1-365, February 29 never counts
      final bool leap = DateTime.utc(year, 3, 0).day == 29;
      if (leap && n >= 60) n++;
      date = DateTime.utc(year, 1, n);
    } else {
      date = DateTime.utc(year, 1, 1 + int.parse(day));
    }
    return date.millisecondsSinceEpoch ~/ 1000 + time;
  }
}
