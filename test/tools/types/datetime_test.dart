// Ported from: tools/types/datetime_test.go
//
// The upstream DateTime type is DateTimeValue in Dart (the name of dart:core's
// DateTime is taken). Go Scan/UnmarshalJSON have no Dart method: parseDateTime is
// the single way to read a value, so those groups call it (JSON is decoded first).
import 'dart:convert';

import 'package:pocketdox/src/tools/types/datetime.dart' as types;
import 'package:test/test.dart';

String _fmt(DateTime t, [bool withMs = false]) {
  final String s = t.toUtc().toIso8601String().replaceFirst('T', ' ');
  return withMs ? s : s.substring(0, 19);
}

void main() {
  test('NowDateTime', () {
    final String now = _fmt(DateTime.now()); // without ms part for test consistency
    final types.DateTimeValue dt = types.nowDateTime();

    expect(dt.toString().contains(now), isTrue, reason: 'Expected $now, got ${dt.toString()}');
  });

  group('ParseDateTime', () {
    final DateTime nowTime = DateTime.now().toUtc();
    final types.DateTimeValue nowDateTime = types.parseDateTime(nowTime);
    final String nowStr = types.parseDateTime(nowTime).toString();

    final List<(Object?, String)> scenarios = <(Object?, String)>[
      (null, ''),
      ('', ''),
      ('invalid', ''),
      (nowDateTime, nowStr),
      (nowTime, nowStr),
      (1641024040, '2022-01-01 08:00:40.000Z'),
      // int32, int64, uint, uint64 and uint32 are all int in Dart
      (1641024040, '2022-01-01 08:00:40.000Z'),
      (1641024040, '2022-01-01 08:00:40.000Z'),
      (1641024040, '2022-01-01 08:00:40.000Z'),
      (1641024040, '2022-01-01 08:00:40.000Z'),
      ('2022-01-01 11:23:45.678', '2022-01-01 11:23:45.678Z'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Object? value, String expected) = scenarios[i];
      test('${i}_$value', () {
        final types.DateTimeValue dt = types.parseDateTime(value);

        expect(dt.toString(), expected);
      });
    }
  });

  test('DateTimeTime', () {
    const String str = '2022-01-01 11:23:45.678Z';

    final DateTime expected = DateTime.parse(str);

    final types.DateTimeValue dt = types.parseDateTime(str);

    final DateTime result = dt.time();

    expect(expected.isAtSameMomentAs(result), isTrue, reason: 'Expected time $expected, got $result');
  });

  test('DateTimeAdd', () {
    final types.DateTimeValue d1 = types.parseDateTime('2024-01-01 10:00:00.123Z');

    final types.DateTimeValue d2 = d1.add(const Duration(hours: 1));

    expect(d1.toString(), '2024-01-01 10:00:00.123Z', reason: 'Expected d1 to remain unchanged');
    expect(d2.toString(), '2024-01-01 11:00:00.123Z');
  });

  test('DateTimeSub', () {
    final types.DateTimeValue d1 = types.parseDateTime('2024-01-01 10:00:00.123Z');
    final types.DateTimeValue d2 = types.parseDateTime('2024-01-01 10:30:00.123Z');

    final Duration result = d2.sub(d1);

    expect(result.inMinutes, 30);
  });

  test('DateTimeAddDate', () {
    final types.DateTimeValue d1 = types.parseDateTime('2024-01-01 10:00:00.123Z');

    final types.DateTimeValue d2 = d1.addDate(1, 2, 3);

    expect(d1.toString(), '2024-01-01 10:00:00.123Z', reason: 'Expected d1 to remain unchanged');
    expect(d2.toString(), '2025-03-04 10:00:00.123Z');
  });

  group('DateTime comparisons', () {
    final types.DateTimeValue d1 = types.parseDateTime('2024-01-01 10:00:00.123Z');
    final types.DateTimeValue d2 = types.parseDateTime('2024-01-02 10:00:00.123Z');
    final types.DateTimeValue d3 = types.parseDateTime('2024-01-03 10:00:00.123Z');

    final List<(types.DateTimeValue, types.DateTimeValue, bool)> after = <(types.DateTimeValue, types.DateTimeValue, bool)>[
      (d1, d1, false), (d1, d2, false), (d1, d3, false), //
      (d2, d1, true), (d2, d2, false), (d2, d3, false),
      (d3, d1, true), (d3, d2, true), (d3, d3, false),
    ];
    for (int i = 0; i < after.length; i++) {
      test('after_$i', () => expect(after[i].$1.after(after[i].$2), after[i].$3));
    }

    final List<(types.DateTimeValue, types.DateTimeValue, bool)> before = <(types.DateTimeValue, types.DateTimeValue, bool)>[
      (d1, d1, false), (d1, d2, true), (d1, d3, true), //
      (d2, d1, false), (d2, d2, false), (d2, d3, true),
      (d3, d1, false), (d3, d2, false), (d3, d3, false),
    ];
    for (int i = 0; i < before.length; i++) {
      test('before_$i', () => expect(before[i].$1.before(before[i].$2), before[i].$3));
    }

    final List<(types.DateTimeValue, types.DateTimeValue, int)> compare = <(types.DateTimeValue, types.DateTimeValue, int)>[
      (d1, d1, 0), (d1, d2, -1), (d1, d3, -1), //
      (d2, d1, 1), (d2, d2, 0), (d2, d3, -1),
      (d3, d1, 1), (d3, d2, 1), (d3, d3, 0),
    ];
    for (int i = 0; i < compare.length; i++) {
      test('compare_$i', () => expect(compare[i].$1.compare(compare[i].$2), compare[i].$3));
    }

    final types.DateTimeValue e1 = types.parseDateTime('2024-01-01 10:00:00.123Z');
    final types.DateTimeValue e2 = types.parseDateTime('2024-01-01 10:00:00.123Z');
    final types.DateTimeValue e3 = types.parseDateTime('2024-01-01 10:00:00.124Z');
    final List<(types.DateTimeValue, types.DateTimeValue, bool)> equal = <(types.DateTimeValue, types.DateTimeValue, bool)>[
      (e1, e1, true),
      (e1, e2, true),
      (e1, e3, false),
    ];
    for (int i = 0; i < equal.length; i++) {
      test('equal_$i', () => expect(equal[i].$1.equal(equal[i].$2), equal[i].$3));
    }
  });

  group('DateTimeUnix', () {
    final List<(String, int)> scenarios = <(String, int)>[
      ('', -62135596800),
      ('2022-01-01 11:23:45.678Z', 1641036225),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String date, int expected) = scenarios[i];
      test('${i}_$date', () {
        final types.DateTimeValue dt = types.parseDateTime(date);

        expect(dt.unix(), expected);
      });
    }
  });

  test('DateTimeIsZero', () {
    final types.DateTimeValue dt0 = types.DateTimeValue.zero;
    expect(dt0.isZero(), isTrue, reason: 'Expected zero datatime, got $dt0');

    final types.DateTimeValue dt1 = types.nowDateTime();
    expect(dt1.isZero(), isFalse, reason: 'Expected non-zero datatime, got $dt1');
  });

  test('DateTimeString', () {
    final types.DateTimeValue dt0 = types.DateTimeValue.zero;
    expect(dt0.toString(), '', reason: 'Expected empty string for zero datetime');

    const String expected = '2022-01-01 11:23:45.678Z';
    final types.DateTimeValue dt1 = types.parseDateTime(expected);
    expect(dt1.toString(), expected);
  });

  group('DateTimeMarshalJSON', () {
    final List<(String, String)> scenarios = <(String, String)>[
      ('', '""'),
      ('2022-01-01 11:23:45.678', '"2022-01-01 11:23:45.678Z"'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String date, String expected) = scenarios[i];
      test('${i}_$date', () {
        final types.DateTimeValue dt = types.parseDateTime(date);

        expect(jsonEncode(dt), expected);
      });
    }
  });

  group('DateTimeUnmarshalJSON', () {
    final List<(String, String)> scenarios = <(String, String)>[
      ('', ''),
      ('invalid_json', ''),
      ("'123'", ''),
      ('2022-01-01 11:23:45.678', ''),
      ('"2022-01-01 11:23:45.678"', '2022-01-01 11:23:45.678Z'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String date, String expected) = scenarios[i];
      test('${i}_$date', () {
        types.DateTimeValue dt = types.DateTimeValue.zero;
        try {
          dt = types.parseDateTime(jsonDecode(date));
        } on Object {
          // the Go test ignores the returned error
        }

        expect(dt.toString(), expected);
      });
    }
  });

  group('DateTimeValue', () {
    final String nowStr = types.nowDateTime().toString();
    final List<(Object?, String)> scenarios = <(Object?, String)>[
      ('', ''),
      ('invalid', ''),
      (1641024040, '2022-01-01 08:00:40.000Z'),
      ('2022-01-01 11:23:45.678', '2022-01-01 11:23:45.678Z'),
      (types.parseDateTime(nowStr), nowStr),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Object? value, String expected) = scenarios[i];
      test('${i}_$value', () {
        final types.DateTimeValue dt = types.parseDateTime(value);

        expect(dt.value(), expected);
      });
    }
  });

  group('DateTimeScan', () {
    final String now = _fmt(DateTime.now()); // without ms part for test consistency

    final List<(Object?, String)> scenarios = <(Object?, String)>[
      (null, ''),
      ('', ''),
      ('invalid', ''),
      (types.nowDateTime(), now),
      (DateTime.now(), now),
      (1.0, ''),
      (1641024040, '2022-01-01 08:00:40.000Z'),
      ('2022-01-01 11:23:45.678', '2022-01-01 11:23:45.678Z'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Object? value, String expected) = scenarios[i];
      test('${i}_$value', () {
        final types.DateTimeValue dt = types.parseDateTime(value);

        expect(dt.toString().contains(expected), isTrue, reason: 'Expected "$expected", got "$dt"');
      });
    }
  });
}
