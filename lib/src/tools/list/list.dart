// Ported from: tools/list/list.go
//
// `ExistInSlice` is `List.contains` and `ToInterfaceSlice` is not needed in Dart.

import 'dart:convert';
import 'dart:math';

import '../cast.dart';
import '../go_regexp.dart';
import '../lru_cache.dart';
import '../types/json_raw.dart';
import '../types/valuer.dart';

final LruCache<String, RegExp> _cachedPatterns = LruCache<String, RegExp>(500);

/// Returns a new list with only the [base] elements that don't exist in
/// [subtract].
List<T> subtractSlice<T>(List<T> base, List<T> subtract) {
  final Set<T> removed = subtract.toSet();
  return <T>[
    for (final T item in base)
      if (!removed.contains(item)) item,
  ];
}

/// Checks whether an element exists in a list of the same type.
bool existInSlice<T>(T item, List<T> list) => list.contains(item);

/// Checks whether a string exists in a list either by direct match, or by a
/// regular expression (eg. `^\w+$`).
///
/// Note: Only list items starting with '^' and ending with '$' are treated as
/// regular expressions!
bool existInSliceWithRegex(String str, List<String> list) {
  for (final String field in list) {
    if (!field.startsWith('^') || !field.endsWith(r'$')) {
      if (str == field) return true;
      continue;
    }
    RegExp? pattern = _cachedPatterns.get(field);
    if (pattern == null) {
      try {
        pattern = compileRegExp(field);
      } on RegExpSyntaxException {
        continue;
      }
      _cachedPatterns.set(field, pattern);
    }
    if (pattern.hasMatch(str)) return true;
  }
  return false;
}

/// Returns only the nonzero unique values from a list.
List<T> nonzeroUniques<T>(Iterable<T> list) {
  final Set<T> result = <T>{};
  for (final T v in list) {
    if (v == null || v == '' || v == 0 || v == false) continue;
    result.add(v);
  }
  return result.toList();
}

/// Casts [value] to a list of non-zero unique strings.
List<String> toUniqueStringSlice(Object? value) {
  switch (value) {
    case null || '':
      return <String>[];
    case final List<String> v:
      return nonzeroUniques(v);
    case final String v:
      // check if it is a json encoded array of strings
      if (v.contains('[')) {
        final (List<String> items, bool ok) = _decodeStrings(v);
        return nonzeroUniques(ok ? items : <String>[...items, v]);
      }
      return <String>[v];
    case final JsonRaw v:
      return nonzeroUniques(_decodeStrings(v.raw).$1);
    case Valuer() || DateTime():
      // json.Marshaler that doesn't encode to an array of strings (eg. time.Time, types.DateTime)
      return <String>[];
    default:
      return nonzeroUniques(toStringList(value));
  }
}

/// Decodes a JSON array of strings. When it has something else, the strings
/// before it are kept, as in Go.
(List<String>, bool) _decodeStrings(String raw) {
  final List<String> items = <String>[];
  try {
    final Object? decoded = jsonDecode(raw);
    if (decoded == null) return (items, true);
    if (decoded is! List) return (items, false);
    for (final Object? item in decoded) {
      if (item != null && item is! String) return (items, false);
      items.add(item == null ? '' : item as String);
    }
    return (items, true);
  } on FormatException {
    return (items, false);
  }
}

/// Splits [list] into chunks.
///
/// Zero or negative [chunkSize] argument is normalized to 1.
List<List<T>> toChunks<T>(List<T> list, int chunkSize) {
  final int size = max(chunkSize, 1);
  return <List<T>>[
    for (int i = 0; i < list.length; i += size)
      list.sublist(i, min(i + size, list.length)),
  ];
}
