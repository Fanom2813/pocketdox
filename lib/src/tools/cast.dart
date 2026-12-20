// Dart only: the github.com/spf13/cast conversions that PocketBase relies on,
// plus the Go number formatting that they need.
//
// The plain functions return the zero value when a conversion is not possible,
// the `E` functions throw a [CastException].

import 'dart:convert';
import 'dart:typed_data';

/// Thrown by the `E` variants when a value can not be converted.
class CastException implements Exception {
  const CastException(this.value, this.type);

  final Object? value;
  final String type;

  @override
  String toString() =>
      'unable to cast $value of type ${value.runtimeType} to $type';
}

// bool
// -------------------------------------------------------------------

/// Same as `cast.ToBool`.
bool toBool(Object? v) {
  if (v is bool) return v;
  if (v == null) return false;
  if (v is num) return v != 0;
  if (v is String) return parseBool(v) ?? false;
  if (v is Duration) return v != Duration.zero;
  return false;
}

/// Same as `strconv.ParseBool`. Returns null for an invalid string.
bool? parseBool(String s) => switch (s) {
  '1' || 't' || 'T' || 'TRUE' || 'true' || 'True' => true,
  '0' || 'f' || 'F' || 'FALSE' || 'false' || 'False' => false,
  _ => null,
};

// int
// -------------------------------------------------------------------

/// Same as `cast.ToInt` / `cast.ToInt64`.
int toInt(Object? v) {
  if (v is int) return v;
  if (v == null) return 0;
  if (v is double) return _truncate(v);
  if (v is bool) return v ? 1 : 0;
  if (v is String) return v.isEmpty ? 0 : parseInt(_trimDecimal(v)) ?? 0;
  if (v is Duration) return v.inMicroseconds * 1000;
  return 0;
}

int _truncate(double v) => v.isNaN ? 0 : v.toInt();

/// Same as `strconv.Atoi`: decimal digits with an optional sign only.
int? atoi(String s) {
  int i = 0;
  final int n = s.length;
  if (n == 0) return null;
  final int first = s.codeUnitAt(0);
  if (first == 0x2B || first == 0x2D) i = 1;
  if (i == n) return null;
  for (int j = i; j < n; j++) {
    final int c = s.codeUnitAt(j) ^ 0x30;
    if (c > 9) return null;
  }
  // null when out of the int64 range
  return int.tryParse(s);
}

/// Same as `strconv.ParseInt(s, 0, 64)`: also accepts the 0x, 0o, 0b and 0
/// prefixes, and underscores between digits.
int? parseInt(String s) {
  final int? simple = atoi(s);
  int start = 0;
  if (s.isNotEmpty && (s[0] == '+' || s[0] == '-')) start = 1;
  final int n = s.length;
  // decimal, with no leading zero
  if (simple != null && (n - start == 1 || s.codeUnitAt(start) != 0x30)) {
    return simple;
  }
  if (start >= n) return null;
  final bool negative = start == 1 && s[0] == '-';
  String digits = s.substring(start);
  int radix = 10;
  bool prefixed = false;
  if (digits.length > 1 && digits[0] == '0') {
    switch (digits[1]) {
      case 'x' || 'X' when digits.length > 2:
        radix = 16;
        digits = digits.substring(2);
      case 'o' || 'O' when digits.length > 2:
        radix = 8;
        digits = digits.substring(2);
      case 'b' || 'B' when digits.length > 2:
        radix = 2;
        digits = digits.substring(2);
      default:
        radix = 8;
        digits = digits.substring(1);
    }
    prefixed = true;
  }
  if (digits.contains('_')) {
    if (digits.endsWith('_') || digits.contains('__')) return null;
    if (digits.startsWith('_') && !prefixed) return null;
    digits = digits.replaceAll('_', '');
  }
  // BigInt trims spaces and accepts a second sign
  if (digits.isEmpty || digits.codeUnitAt(0) <= 0x2F) return null;
  if (digits.codeUnitAt(digits.length - 1) <= 0x20) return null;
  final BigInt? big = BigInt.tryParse(digits, radix: radix);
  if (big == null) return null;
  final BigInt signed = negative ? -big : big;
  return signed.isValidInt ? signed.toInt() : null;
}

final RegExp _stringNumber = RegExp(r'^([-+]?\d*)(\.\d*)?$');

String _trimDecimal(String s) {
  if (!s.contains('.')) return s;
  final Match? m = _stringNumber.firstMatch(s);
  if (m == null) return s;
  final String whole = m[1]!;
  return switch (whole) {
    '' => '0',
    '-' || '+' => '${whole}0',
    _ => whole,
  };
}

// double
// -------------------------------------------------------------------

/// Same as `cast.ToFloat64`.
double toDouble(Object? v) {
  if (v is double) return v;
  if (v is int) return v.toDouble();
  if (v == null) return 0;
  if (v is bool) return v ? 1 : 0;
  if (v is String) return v.isEmpty ? 0 : parseFloat(v) ?? 0;
  if (v is Duration) return v.inMicroseconds * 1000.0;
  return 0;
}

final RegExp _hexFloat = RegExp(
  r'^([+-]?)0[xX]_?([0-9a-fA-F_]*)(?:\.([0-9a-fA-F_]*))?[pP]([+-]?\d+)$',
);

/// Same as `strconv.ParseFloat(s, 64)`. Returns null on a syntax or range error.
double? parseFloat(String s) {
  if (s.isEmpty) return null;
  // Dart trims the spaces and accepts "NaN" and "Infinity" only in this case
  int letters = 0;
  for (int i = 0; i < s.length; i++) {
    final int c = s.codeUnitAt(i);
    if (c >= 0x30 && c <= 0x39 || c == 0x2E || c == 0x2B || c == 0x2D) continue;
    if (c == 0x65 || c == 0x45) continue;
    letters++;
    if (c <= 0x20 || c > 0x7E) return null;
  }
  if (_digitGroups.hasMatch(s)) return parseFloat(s.replaceAll('_', ''));
  if (letters == 0) {
    double? v = double.tryParse(s);
    // Go accepts "5." and "5.e3" too
    if (v == null && s.contains('.')) {
      v = _trailingDot.hasMatch(s)
          ? double.tryParse(s.replaceFirst('.', ''))
          : null;
    }
    return v == null || v.isInfinite ? null : v;
  }
  final bool negative = s[0] == '-';
  final String word = (negative || s[0] == '+' ? s.substring(1) : s)
      .toLowerCase();
  if (word == 'nan') return word.length == s.length ? double.nan : null;
  if (word == 'inf' || word == 'infinity') {
    return negative ? double.negativeInfinity : double.infinity;
  }
  final Match? hex = _hexFloat.firstMatch(s);
  if (hex == null) return null;
  final String whole = hex[2]!.replaceAll('_', '');
  final String frac = (hex[3] ?? '').replaceAll('_', '');
  if (whole.isEmpty && frac.isEmpty) return null;
  final int exp = int.parse(hex[4]!) - frac.length * 4;
  if (exp.abs() > 5000) return null;
  final BigInt mantissa = BigInt.parse('$whole$frac', radix: 16);
  final double v = exp >= 0
      ? (mantissa << exp).toDouble()
      : mantissa / (BigInt.one << -exp);
  if (v.isInfinite) return null;
  return hex[1] == '-' ? -v : v;
}

/// A decimal number with underscores between the digits.
final RegExp _digitGroups = RegExp(
  r'^[+-]?(?!0[xX])[\d.eE+-]*\d_\d(?:_?[\d.eE+-])*$',
);
final RegExp _trailingDot = RegExp(r'^[+-]?\d+\.(?:[eE][+-]?\d+)?$');

// String
// -------------------------------------------------------------------

/// Same as `cast.ToString`. Returns an empty string for lists and maps.
String toStringValue(Object? v) {
  if (v is String) return v;
  if (v == null) return '';
  return _stringOrNull(v) ?? '';
}

/// Same as `cast.ToStringE`.
String toStringValueE(Object? v) {
  if (v is String) return v;
  if (v == null) return '';
  return _stringOrNull(v) ?? (throw CastException(v, 'string'));
}

String? _stringOrNull(Object v) {
  if (v is String) return v;
  if (v is int) return v.toString();
  if (v is double) return formatFloat(v);
  if (v is bool) return v ? 'true' : 'false';
  if (v is Uint8List) return utf8.decode(v, allowMalformed: true);
  if (v is Iterable || v is Map || v is Function || v is Record) return null;
  if (v is DateTime) return _timeString(v);
  // the Go Stringer and error cases
  final String s = v.toString();
  return s.startsWith("Instance of '") ? null : s;
}

/// Same as `time.Time.String()`: `2023-01-01 10:00:00.5 +0000 UTC`.
String _timeString(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  final int micros = t.millisecond * 1000 + t.microsecond;
  final String fraction = micros == 0
      ? ''
      : '.${micros.toString().padLeft(6, '0').replaceFirst(RegExp(r'0+$'), '')}';
  final int offset = t.timeZoneOffset.inMinutes;
  final String zone =
      '${offset < 0 ? '-' : '+'}${two(offset.abs() ~/ 60)}${two(offset.abs() % 60)}';
  return '${t.year.toString().padLeft(4, '0')}-${two(t.month)}-${two(t.day)} '
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}$fraction '
      '$zone ${t.timeZoneName}';
}

/// Same as `cast.ToStringSlice`.
List<String> toStringList(Object? v) {
  if (v is List<String>) return v;
  if (v == null) return <String>[];
  if (v is String) return fields(v);
  if (v is Iterable) {
    final List<String> result = <String>[];
    for (final Object? item in v) {
      final String? s = item == null ? '' : _stringOrNull(item);
      if (s == null) return <String>[];
      result.add(s);
    }
    return result;
  }
  final String? s = _stringOrNull(v);
  return s == null ? <String>[] : <String>[s];
}

/// Same as `strings.Fields`: the parts of [s] between the white space.
List<String> fields(String s) {
  final String trimmed = s.trim();
  return trimmed.isEmpty ? <String>[] : trimmed.split(_spaces);
}

final RegExp _spaces = RegExp(r'[\s\u0085]+');

/// Same as `cast.ToStringMap`.
Map<String, Object?> toStringMap(Object? v) {
  if (v is Map<String, Object?>) return v;
  if (v is Map) {
    return <String, Object?>{
      for (final MapEntry<Object?, Object?> e in v.entries)
        toStringValue(e.key): e.value,
    };
  }
  if (v is String) {
    try {
      final Object? decoded = jsonDecode(v);
      if (decoded is Map<String, Object?>) return decoded;
    } on FormatException {
      // the same as an empty map
    }
  }
  return <String, Object?>{};
}

// Go formatting
// -------------------------------------------------------------------

/// Same as `strconv.FormatFloat(v, 'f', -1, 64)`: the shortest form, never
/// with an exponent and with no ".0".
String formatFloat(double v) {
  if (v.isNaN) return 'NaN';
  if (v.isInfinite) return v > 0 ? '+Inf' : '-Inf';
  final String s = v.toString();
  if (s.endsWith('.0')) return s.substring(0, s.length - 2);
  final int e = s.indexOf('e');
  if (e < 0) return s;
  // expand the exponent
  final int exp = int.parse(s.substring(e + 1));
  final bool negative = s.startsWith('-');
  final String mantissa = s.substring(negative ? 1 : 0, e);
  final int dot = mantissa.indexOf('.');
  final String digits = mantissa.replaceFirst('.', '');
  final int point = (dot < 0 ? mantissa.length : dot) + exp;
  final String out = point <= 0
      ? '0.${'0' * -point}$digits'
      : point >= digits.length
      ? digits.padRight(point, '0')
      : '${digits.substring(0, point)}.${digits.substring(point)}';
  return negative ? '-$out' : out;
}

/// Same as `fmt.Sprintf("%v", v)` for the plain values.
String formatValue(Object? v) {
  if (v == null) return '<nil>';
  if (v is double) return _formatG(v);
  if (v is List) return '[${v.map(formatValue).join(' ')}]';
  if (v is Map) {
    final List<String> parts = <String>[
      for (final MapEntry<Object?, Object?> e in v.entries)
        '${formatValue(e.key)}:${formatValue(e.value)}',
    ]..sort();
    return 'map[${parts.join(' ')}]';
  }
  if (v is DateTime) return _timeString(v);
  return v.toString();
}

/// `%v` of a float: an exponent below 1e-4 and from 1e21.
String _formatG(double v) {
  final double a = v.abs();
  if (v == 0 || !v.isFinite || a >= 1e-4 && a < 1e21) return formatFloat(v);
  final String s = v.toStringAsExponential();
  final int e = s.indexOf('e');
  final String exp = s.substring(e + 2).padLeft(2, '0');
  return '${s.substring(0, e)}e${s[e + 1]}$exp';
}

/// Same as `strconv.Quote`: a double quoted Go string.
String goQuote(String s) {
  final StringBuffer out = StringBuffer('"');
  for (final int c in s.runes) {
    switch (c) {
      case 0x22:
        out.write(r'\"');
      case 0x5C:
        out.write(r'\\');
      case 0x07:
        out.write(r'\a');
      case 0x08:
        out.write(r'\b');
      case 0x09:
        out.write(r'\t');
      case 0x0A:
        out.write(r'\n');
      case 0x0B:
        out.write(r'\v');
      case 0x0C:
        out.write(r'\f');
      case 0x0D:
        out.write(r'\r');
      default:
        if (c >= 0x20 && c < 0x7F) {
          out.writeCharCode(c);
        } else if (c < 0x80) {
          out.write('\\x${c.toRadixString(16).padLeft(2, '0')}');
        } else if (_printable.hasMatch(String.fromCharCode(c))) {
          out.writeCharCode(c);
        } else {
          final String hex = c.toRadixString(16);
          out.write(
            c > 0xFFFF
                ? '\\U${hex.padLeft(8, '0')}'
                : '\\u${hex.padLeft(4, '0')}',
          );
        }
    }
  }
  out.write('"');
  return out.toString();
}

final RegExp _printable = RegExp(
  r'^[\p{L}\p{M}\p{N}\p{P}\p{S}]$',
  unicode: true,
);

/// The same number in the type that makes Dart write the same JSON as Go:
/// `5.0` is written as `5`.
num jsonNumber(double v) =>
    v.abs() < 9007199254740992 && v == v.truncateToDouble() && !_isNegZero(v)
    ? v.toInt()
    : v;

bool _isNegZero(double v) => v == 0 && v.isNegative;

/// The number of UTF-8 bytes of [s] (Go's `len(s)`).
int byteLength(String s) {
  int n = s.length;
  for (int i = 0; i < s.length; i++) {
    final int c = s.codeUnitAt(i);
    if (c < 0x80) continue;
    if (c < 0x800) {
      n += 1;
    } else if (c >= 0xD800 &&
        c < 0xDC00 &&
        i + 1 < s.length &&
        (s.codeUnitAt(i + 1) & 0xFC00) == 0xDC00) {
      n += 2; // 2 units are 4 bytes
      i++;
    } else {
      n += 2;
    }
  }
  return n;
}

/// The first [max] bytes of [s], without half characters (Go's `s[:max]`).
String cutBytes(String s, int max) {
  int bytes = 0;
  int i = 0;
  while (i < s.length) {
    final int c = s.codeUnitAt(i);
    final bool pair =
        (c & 0xFC00) == 0xD800 &&
        i + 1 < s.length &&
        (s.codeUnitAt(i + 1) & 0xFC00) == 0xDC00;
    bytes += c < 0x80
        ? 1
        : c < 0x800
        ? 2
        : pair
        ? 4
        : 3;
    if (bytes > max) return s.substring(0, i);
    i += pair ? 2 : 1;
  }
  return s;
}
