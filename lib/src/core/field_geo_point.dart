// Ported from: core/field_geo_point.go
import 'dart:async';

import '../tools/types/types.dart';
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'collection_model.dart';
import 'field.dart';
import 'record_model.dart';
import 'validators/validators.dart' as validators;

const String fieldTypeGeoPoint = 'geoPoint';

/// GeoPointField defines "geoPoint" type field for storing latitude and longitude GPS coordinates.
///
/// You can set the record field value as [GeoPoint], map or serialized json object with lat-lon props.
/// The stored value is always converted to [GeoPoint].
/// Nil, empty map, empty bytes slice, etc. results in zero [GeoPoint].
class GeoPointField extends Field {
  @override
  String type() => fieldTypeGeoPoint;

  @override
  String columnType(App app) => '''JSON DEFAULT '{"lon":0,"lat":0}' NOT NULL''';

  @override
  Object? prepareValue(Record record, Object? raw) {
    try {
      return GeoPoint.parse(raw);
    } on Exception {
      // an invalid value becomes the zero point, as in Go where Set ignores the error
      return const GeoPoint();
    }
  }

  @override
  void validateValue(App app, Record record) {
    final Object? val = record.getRaw(name);
    if (val is! GeoPoint) throw validators.errUnsupportedValueType;

    // zero value
    if (val.lat == 0 && val.lon == 0) {
      if (required) throw validation.errRequired;
      return;
    }
    if (val.lat < -90 || val.lat > 90) {
      throw const validation.ValidationError(
        'validation_invalid_latitude',
        'Latitude must be between -90 and 90 degrees.',
      );
    }
    if (val.lon < -180 || val.lon > 180) {
      throw const validation.ValidationError(
        'validation_invalid_longitude',
        'Longitude must be between -180 and 180 degrees.',
      );
    }
  }

  @override
  FutureOr<void> validateSettings(App app, Collection collection) => validation.validateAll(commonSettingsRules());
}
