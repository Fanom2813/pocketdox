// Ported from: tools/types/geo_point.go
//
// Difference: the type is immutable, [GeoPoint.parse] is the `Scan` method.

import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_annotation/dox_annotation.dart';

import '../cast.dart';
import '../errors.dart';
import 'json_raw.dart';
import 'valuer.dart';

/// Geo coordinates that are stored as a JSON object (e.g. `{"lon":0,"lat":0}`).
///
/// An object and not an array, because there is no fixed standard for the order
/// of the coordinates.
final class GeoPoint implements Valuer, JsonWritable {
  const GeoPoint({this.lon = 0, this.lat = 0});

  /// Creates a point from null, another point, a map or a JSON text with the
  /// `lon` and `lat` props. Throws when the value is something else.
  factory GeoPoint.parse(Object? value) {
    if (value is GeoPoint) return value;
    try {
      final Object? v = switch (value) {
        null => null,
        final JsonRaw j => j.isEmpty ? null : jsonDecode(j.raw),
        final String s => s.isEmpty ? null : jsonDecode(s),
        final Uint8List b => b.isEmpty ? null : jsonDecode(utf8.decode(b)),
        _ => value,
      };
      if (v == null) return const GeoPoint();
      if (v is! Map) throw const FormatException('expected a JSON object');
      return GeoPoint(lon: _number(v['lon']), lat: _number(v['lat']));
    } on FormatException catch (e) {
      throw MessageException(
        '[GeoPoint] unable to scan value $value: ${e.message}',
        e,
      );
    }
  }

  static double _number(Object? v) => switch (v) {
    null => 0,
    final num n => n.toDouble(),
    _ => throw FormatException('cannot use $v as a number'),
  };

  final double lon;
  final double lat;

  /// The value to use in an API rule expression.
  Map<String, Object?> asMap() => <String, Object?>{'lon': lon, 'lat': lat};

  @override
  String toString() => '{"lon":${_text(lon)},"lat":${_text(lat)}}';

  static String _text(double v) => jsonNumber(v).toString();

  @override
  Object? value() => toString();

  Map<String, Object?> toJson() => <String, Object?>{
    'lon': jsonNumber(lon),
    'lat': jsonNumber(lat),
  };

  @override
  void writeJson(JsonWriter writer) => writer
    ..startObject()
    ..key('lon')
    ..value(jsonNumber(lon))
    ..key('lat')
    ..value(jsonNumber(lat))
    ..endObject();

  @override
  bool operator ==(Object other) =>
      other is GeoPoint && other.lon == lon && other.lat == lat;

  @override
  int get hashCode => Object.hash(lon, lat);
}
