// Ported from: tools/types/geo_point_test.go
//
// The Dart GeoPoint is immutable and GeoPoint.parse is the Go Scan method. Go scans
// into a point that already has a value (lon 1, lat 2) and leaves it unchanged for
// an empty value or a missing key; parse returns a new point, so the unchanged cases
// give the zero point (0,0) in Dart and a failing parse throws (the point stays as it was).
import 'dart:convert';
import 'dart:typed_data';

import 'package:pocketdox/src/tools/types/geo_point.dart';
import 'package:pocketdox/src/tools/types/json_raw.dart';
import 'package:test/test.dart';

Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  group('GeoPointAsMap', () {
    final List<(String, GeoPoint, Map<String, Object?>)> scenarios = <(String, GeoPoint, Map<String, Object?>)>[
      ('zero', GeoPoint(), <String, Object?>{'lon': 0.0, 'lat': 0.0}),
      ('non-zero', GeoPoint(lon: -10, lat: 20.123), <String, Object?>{'lon': -10.0, 'lat': 20.123}),
    ];

    for (final (String name, GeoPoint point, Map<String, Object?> expected) in scenarios) {
      test(name, () {
        final Map<String, Object?> result = point.asMap();

        expect(result.length, expected.length, reason: 'Expected ${expected.length} keys, got ${result.length}: $result');

        expected.forEach((String k, Object? v) {
          expect(result.containsKey(k), isTrue, reason: 'Missing expected "$k" key: $result');
          expect(result[k], v, reason: 'Expected "$k" key value $v, got ${result[k]}');
        });
      });
    }
  });

  group('GeoPointStringAndValue', () {
    final List<(String, GeoPoint, String)> scenarios = <(String, GeoPoint, String)>[
      ('zero', GeoPoint(), '{"lon":0,"lat":0}'),
      ('non-zero', GeoPoint(lon: -10, lat: 20.123), '{"lon":-10,"lat":20.123}'),
    ];

    for (final (String name, GeoPoint point, String expected) in scenarios) {
      test(name, () {
        final String str = point.toString();
        final Object? val = point.value();

        expect(str, val, reason: 'Expected String and Value to return the same value');
        expect(str, expected);
      });
    }
  });

  group('GeoPointScan', () {
    final List<(Object?, bool, String)> scenarios = <(Object?, bool, String)>[
      (null, false, '{"lon":1,"lat":2}'),
      ('', false, '{"lon":1,"lat":2}'),
      (JsonRaw(), false, '{"lon":1,"lat":2}'),
      (Uint8List(0), false, '{"lon":1,"lat":2}'),
      ('{}', false, '{"lon":1,"lat":2}'),
      ('[]', true, '{"lon":1,"lat":2}'),
      (0, true, '{"lon":1,"lat":2}'),
      ('{"lon":"1.23","lat":"4.56"}', true, '{"lon":1,"lat":2}'),
      ('{"lon":1.23,"lat":4.56}', false, '{"lon":1.23,"lat":4.56}'),
      (_bytes('{"lon":1.23,"lat":4.56}'), false, '{"lon":1.23,"lat":4.56}'),
      (JsonRaw('{"lon":1.23,"lat":4.56}'), false, '{"lon":1.23,"lat":4.56}'),
      (GeoPoint(), false, '{"lon":0,"lat":0}'),
      (GeoPoint(lon: 1.23, lat: 4.56), false, '{"lon":1.23,"lat":4.56}'),
      // (&types.GeoPoint{...}) pointer variant: the same value in Dart
      (GeoPoint(lon: 1.23, lat: 4.56), false, '{"lon":1.23,"lat":4.56}'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Object? value, bool expectErr, String expectStr) = scenarios[i];
      test('${i}_$value', () {
        GeoPoint point = const GeoPoint(lon: 1, lat: 2);

        bool hasErr = false;
        try {
          point = GeoPoint.parse(value);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectErr);
        // Go keeps the previous point for the empty/unchanged cases: parse gives the zero point
        final String expected = !expectErr && expectStr == '{"lon":1,"lat":2}' ? '{"lon":0,"lat":0}' : expectStr;
        expect(point.toString(), expected);
      });
    }
  });
}
