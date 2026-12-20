// Ported from: tools/store/store.go
// No mutex: an isolate runs one thing at a time. No shrink step: a Dart map
// gives its memory back itself. For values that all isolates must see, use
// SharedStore of lib/src/native/shared.dart.
import 'dart:convert';

/// An in memory key-value data store of one isolate.
class Store<K, T> {
  /// Creates a new store with a shallow copy of the provided [data] (if any).
  Store([Map<K, T>? data]) {
    reset(data);
  }

  Map<K, T> _data = <K, T>{};

  /// Clears the store and replaces the store data with a shallow copy of the
  /// provided [newData].
  void reset([Map<K, T>? newData]) => _data = <K, T>{...?newData};

  /// The current number of elements in the store.
  int length() => _data.length;

  /// Removes all the existing store entries.
  void removeAll() => reset();

  /// Removes a single entry from the store (does nothing if it is missing).
  void remove(K key) => _data.remove(key);

  /// Checks if an element with the specified key exist or not.
  bool has(K key) => _data.containsKey(key);

  /// Returns a single element value from the store, or null when it is not set.
  T? get(K key) => _data[key];

  /// Similar to [get] but returns also whether the key exists or not.
  (T?, bool) getOk(K key) {
    final T? v = _data[key];
    return (v, v != null || _data.containsKey(key));
  }

  /// Returns a shallow copy of the current store data.
  Map<K, T> getAll() => <K, T>{..._data};

  /// Returns a list with all of the store keys.
  List<K> keys() => _data.keys.toList();

  /// Returns a list with all of the store values.
  List<T> values() => _data.values.toList();

  /// Sets (or overwrites if already exists) a new value for [key].
  void set(K key, T value) => _data[key] = value;

  /// Sets (or overwrites if already exists) a new value resolved from the
  /// function callback. It receives the old value (null when there is none).
  ///
  /// ```dart
  /// s.setFunc('count', (int? old) => (old ?? 0) + 1);
  /// ```
  void setFunc(K key, T Function(T? old) fn) => _data[key] = fn(_data[key]);

  /// Retrieves a single existing value for the provided key or stores a new
  /// one if it doesn't exist.
  T getOrSet(K key, T Function() setFunc) => _data.putIfAbsent(key, setFunc);

  /// Sets (or overwrites if already exists) a new value for [key].
  ///
  /// It is similar to [set] but **it will skip adding new elements** to the
  /// store if the store length has reached the specified limit. false is
  /// returned if the [maxAllowedElements] limit is reached.
  bool setIfLessThanLimit(K key, T value, int maxAllowedElements) {
    if (_data.length >= maxAllowedElements && !_data.containsKey(key)) {
      return false;
    }
    _data[key] = value;
    return true;
  }

  /// Imports the provided JSON object into the store. Entries with the same
  /// key are overwritten with the new value.
  void unmarshalJSON(String data) {
    final Object? raw = jsonDecode(data);
    if (raw == null) return;
    _data.addAll((raw as Map<String, dynamic>).cast<K, T>());
  }

  /// The current store data, for `jsonEncode`.
  Map<K, T> toJson() => getAll();
}
