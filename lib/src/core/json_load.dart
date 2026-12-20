// Dart only: typed reads of a decoded JSON object, instead of Go's reflection
// based json.Unmarshal. A missing key keeps the current value, null clears it.
import '../tools/types/types.dart';
import 'errors.dart';

extension type JsonObject(Map<String, Object?> map) {
  Never _fail(String key, String want) =>
      throw AppError('cannot read "$key" from JSON: expected $want, got ${map[key].runtimeType}');

  String string(String key, String current) {
    final Object? v = map[key];
    if (v is String) return v;
    return v == null ? (map.containsKey(key) ? '' : current) : _fail(key, 'string');
  }

  String? nullableString(String key, String? current) {
    final Object? v = map[key];
    if (v is String) return v;
    return v == null ? (map.containsKey(key) ? null : current) : _fail(key, 'string');
  }

  bool boolean(String key, bool current) {
    final Object? v = map[key];
    if (v is bool) return v;
    return v == null ? (map.containsKey(key) ? false : current) : _fail(key, 'bool');
  }

  bool? nullableBoolean(String key, bool? current) {
    final Object? v = map[key];
    if (v is bool) return v;
    return v == null ? (map.containsKey(key) ? null : current) : _fail(key, 'bool');
  }

  int integer(String key, int current) {
    final Object? v = map[key];
    if (v is int) return v;
    if (v is double && v == v.truncateToDouble() && v.abs() <= 9007199254740991) return v.toInt();
    return v == null ? (map.containsKey(key) ? 0 : current) : _fail(key, 'integer');
  }

  num? nullableNumber(String key, num? current) {
    final Object? v = map[key];
    if (v is num) return v;
    return v == null ? (map.containsKey(key) ? null : current) : _fail(key, 'number');
  }

  List<String> strings(String key, List<String> current) {
    final Object? v = map[key];
    if (v == null) return map.containsKey(key) ? <String>[] : current;
    if (v is! List) _fail(key, 'array of strings');
    return <String>[for (final Object? x in v) x is String ? x : (x == null ? '' : _fail(key, 'array of strings'))];
  }

  DateTimeValue dateTime(String key, DateTimeValue current) {
    final Object? v = map[key];
    if (v == null) return map.containsKey(key) ? DateTimeValue.zero : current;
    return DateTimeValue.parse(v);
  }

  /// The object under [key]. Null when it is missing or null.
  JsonObject? object(String key) {
    final Object? v = map[key];
    if (v == null) return null;
    return v is Map<String, Object?> ? JsonObject(v) : _fail(key, 'object');
  }

  List<JsonObject>? objects(String key) {
    final Object? v = map[key];
    if (v == null) return null;
    if (v is! List) _fail(key, 'array of objects');
    return <JsonObject>[
      for (final Object? x in v) x is Map<String, Object?> ? JsonObject(x) : _fail(key, 'array of objects'),
    ];
  }
}
