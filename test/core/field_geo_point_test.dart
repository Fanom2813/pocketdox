// Ported from: core/field_geo_point_test.go
import 'dart:convert';
import 'dart:typed_data';

import 'package:pocketdox/src/core/field_geo_point.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/sprintf.dart';
import 'field_test.dart';

typedef _GeoPointFieldPrepareValue0 = ({Object? raw, String expected});
typedef _GeoPointFieldValidateValue0 = ({
  String name,
  GeoPointField field,
  Record Function() record,
  bool expectError,
});

void main() {
  group('GeoPointFieldBaseMethods', () {
    testFieldBaseMethods(fieldTypeGeoPoint);
  });

  test('GeoPointFieldColumnType', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final GeoPointField f = (GeoPointField());

    final String expected = 'JSON DEFAULT \'{"lon":0,"lat":0}\' NOT NULL';

    {
      final Object v = f.columnType(app);
      if (v != expected) {
        fail('Expected\n$expected\ngot\n$v');
      }
    }
  });

  group('GeoPointFieldPrepareValue', () {
    final GeoPointField f = (GeoPointField());
    final Record record = newRecord(newBaseCollection('test'));

    final List<_GeoPointFieldPrepareValue0> scenarios =
        <_GeoPointFieldPrepareValue0>[
          (raw: null, expected: '{"lon":0,"lat":0}'),
          (raw: '', expected: '{"lon":0,"lat":0}'),
          (raw: Uint8List(0), expected: '{"lon":0,"lat":0}'),
          (raw: <String, Object?>{}, expected: '{"lon":0,"lat":0}'),
          (raw: GeoPoint(lon: 10, lat: 20), expected: '{"lon":10,"lat":20}'),
          (raw: GeoPoint(lon: 10, lat: 20), expected: '{"lon":10,"lat":20}'),
          (
            raw: utf8.encode('{"lon": 10, "lat": 20}'),
            expected: '{"lon":10,"lat":20}',
          ),
          (
            raw: <String, Object?>{'lon': 10, 'lat': 20},
            expected: '{"lon":10,"lat":20}',
          ),
          (
            raw: <String, Object?>{'lon': 10, 'lat': 20},
            expected: '{"lon":10,"lat":20}',
          ),
        ];

    for (int i = 0; i < scenarios.length; i++) {
      final _GeoPointFieldPrepareValue0 s = scenarios[i];
      test(sprintf_('%d_%#v', i, s.raw), () async {
        final Object? v = f.prepareValue(record, s.raw);

        final String raw = encodeJson(v);
        final String rawStr = raw;

        if (rawStr != s.expected) {
          fail('Expected\n${s.expected}\ngot\n$rawStr');
        }
      });
    }
  });

  group('GeoPointFieldValidateValue', () {
    final Collection collection = newBaseCollection('test_collection');

    final List<_GeoPointFieldValidateValue0> scenarios =
        <_GeoPointFieldValidateValue0>[
          (
            name: 'invalid raw value',
            field: (GeoPointField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', 123);
              return record;
            },
            expectError: true,
          ),
          (
            name: 'zero field value (non-required)',
            field: (GeoPointField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', GeoPoint());
              return record;
            },
            expectError: false,
          ),
          (
            name: 'zero field value (required)',
            field: (GeoPointField()
              ..name = 'test'
              ..required = true),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', GeoPoint());
              return record;
            },
            expectError: true,
          ),
          (
            name: 'non-zero Lat field value (required)',
            field: (GeoPointField()
              ..name = 'test'
              ..required = true),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', GeoPoint(lat: 1));
              return record;
            },
            expectError: false,
          ),
          (
            name: 'non-zero Lon field value (required)',
            field: (GeoPointField()
              ..name = 'test'
              ..required = true),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', GeoPoint(lon: 1));
              return record;
            },
            expectError: false,
          ),
          (
            name: 'non-zero Lat-Lon field value (required)',
            field: (GeoPointField()
              ..name = 'test'
              ..required = true),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', GeoPoint(lon: -1, lat: -2));
              return record;
            },
            expectError: false,
          ),
          (
            name: 'lat < -90',
            field: (GeoPointField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', GeoPoint(lat: -90.1));
              return record;
            },
            expectError: true,
          ),
          (
            name: 'lat > 90',
            field: (GeoPointField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', GeoPoint(lat: 90.1));
              return record;
            },
            expectError: true,
          ),
          (
            name: 'lon < -180',
            field: (GeoPointField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', GeoPoint(lon: -180.1));
              return record;
            },
            expectError: true,
          ),
          (
            name: 'lon > 180',
            field: (GeoPointField()..name = 'test'),
            record: () {
              final Record record = newRecord(collection);
              record.setRaw('test', GeoPoint(lon: 180.1));
              return record;
            },
            expectError: true,
          ),
        ];

    for (final _GeoPointFieldValidateValue0 s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);
        Object? err = await errOf(() => s.field.validateValue(app, s.record()));

        final bool hasErr = err != null;
        if (hasErr != s.expectError) {
          fail('Expected hasErr ${s.expectError}, got $hasErr ($err)');
        }
      });
    }
  });

  group('GeoPointFieldValidateSettings', () {
    testDefaultFieldIdValidation(fieldTypeGeoPoint);
    testDefaultFieldNameValidation(fieldTypeGeoPoint);
    testDefaultFieldHelpValidation(fieldTypeGeoPoint);
  });
}
