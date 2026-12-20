/// Values that every isolate of the process sees at once.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'bindings.dart';

/// A number in shared memory. Reading it is a plain memory load.
class SharedCounter {
  SharedCounter(int slot) : _slot = slot, _p = counterAt(slot);

  final int _slot;
  final Pointer<Int64> _p;

  int get value => _p.value;

  int add([int n = 1]) => counterAdd(_slot, n);
}

/// A key-value store of JSON values, the same one in every isolate.
class SharedStore {
  SharedStore(this._prefix);

  final String _prefix;

  T _withKey<T>(String key, T Function(Pointer<Utf8> k, int n) run) {
    final List<int> b = utf8.encode('$_prefix$key');
    final Pointer<Uint8> k = malloc<Uint8>(b.length + 1);
    k.asTypedList(b.length).setAll(0, b);
    try {
      return run(k.cast(), b.length);
    } finally {
      malloc.free(k);
    }
  }

  T _withBytes<T>(List<int> b, T Function(Pointer<Uint8> p) run) {
    final Pointer<Uint8> p = malloc<Uint8>(b.length + 1);
    p.asTypedList(b.length).setAll(0, b);
    try {
      return run(p);
    } finally {
      malloc.free(p);
    }
  }

  String? getRaw(String key) => _withKey(key, (Pointer<Utf8> k, int n) {
    final Pointer<Int64> len = malloc<Int64>();
    final Pointer<Uint8> v = storeGet(k, n, len);
    final String? out = v == nullptr
        ? null
        : utf8.decode(v.asTypedList(len.value));
    if (v != nullptr) pdFree(v.cast());
    malloc.free(len);
    return out;
  });

  bool _set(String key, String raw, int mode, [String old = '']) {
    final Uint8List v = utf8.encode(raw), o = utf8.encode(old);
    return _withKey(
      key,
      (Pointer<Utf8> k, int n) => _withBytes(
        v,
        (Pointer<Uint8> vp) => _withBytes(
          o,
          (Pointer<Uint8> op) =>
              storeSet(k, n, vp, v.length, mode, op, o.length) == 1,
        ),
      ),
    );
  }

  void setRaw(String key, String raw) => _set(key, raw, 0);

  /// Sets the value only when the key is missing.
  bool addRaw(String key, String raw) => _set(key, raw, 1);

  /// Sets the value only when the current value is [old].
  bool swapRaw(String key, String old, String raw) => _set(key, raw, 2, old);

  bool remove(String key) => _withKey(
    key,
    (Pointer<Utf8> k, int n) => storeRemove(k, n) == 1,
  );

  /// Takes the lock [key] for the [isolate], with [raw] as its value. False when an isolate already has it.
  bool lock(String key, int isolate, [String raw = '']) {
    if (!addRaw(key, raw)) return false;
    setRaw('$_ownerPrefix$key', '$isolate');
    return true;
  }

  void unlock(String key) {
    remove('$_ownerPrefix$key');
    remove(key);
  }

  /// Removes the locks that the [isolate] had when it crashed.
  void unlockAll(int isolate) {
    for (final String k in keys()) {
      if (k.startsWith(_ownerPrefix) && getRaw(k) == '$isolate') unlock(k.substring(_ownerPrefix.length));
    }
  }

  static const String _ownerPrefix = '@owner:';

  List<String> keys() => _withKey('', (Pointer<Utf8> k, int n) {
    final Pointer<Int64> len = malloc<Int64>();
    final Pointer<Uint8> p = storeKeys(k, n, len);
    final Uint8List all = Uint8List.fromList(p.asTypedList(len.value));
    pdFree(p.cast());
    malloc.free(len);
    final ByteData d = ByteData.sublistView(all);
    final List<String> out = <String>[];
    for (int i = 0; i < all.length;) {
      final int l = d.getUint32(i, Endian.host);
      out.add(
        utf8.decode(all.sublist(i + 4, i + 4 + l)).substring(_prefix.length),
      );
      i += 4 + l;
    }
    return out;
  });
}
