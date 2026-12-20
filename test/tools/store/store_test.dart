// Ported from: tools/store/store_test.go
//
// Go zero values for a missing key: Store.get returns `V?` in Dart, so the
// tests compare `get(key) ?? 0` where Go compares with the zero value.
import 'dart:convert';

import 'package:pocketdox/src/tools/store/store.dart';
import 'package:test/test.dart';

void main() {
  test('New', () {
    final Map<String, int> data = <String, int>{'test1': 1, 'test2': 2};
    final Map<String, int> originalData = Map<String, int>.of(data);

    final Store<String, int> s = Store<String, int>(data);
    s.set('test3', 3); // add 1 item
    s.remove('test1'); // remove 1 item

    // check if data was shallow copied
    expect(data, originalData);

    expect(s.has('test1'), isFalse, reason: 'Expected test1 to be deleted, got ${s.get('test1')}');
    expect(s.get('test2'), 2);
    expect(s.get('test3'), 3);
  });

  test('Reset', () {
    final Store<String, int> s = Store<String, int>(<String, int>{'test1': 1});

    final Map<String, int> data = <String, int>{'test2': 2};
    final Map<String, int> originalData = Map<String, int>.of(data);

    s.reset(data);
    s.set('test3', 3);

    // check if data was shallow copied
    expect(data, originalData);

    expect(s.has('test1'), isFalse, reason: 'Expected test1 to be deleted, got ${s.get('test1')}');
    expect(s.get('test2'), 2);
    expect(s.get('test3'), 3);
  });

  test('Length', () {
    final Store<String, int> s = Store<String, int>(<String, int>{'test1': 1});
    s.set('test2', 2);

    expect(s.length(), 2);
  });

  test('RemoveAll', () {
    final Store<String, bool> s = Store<String, bool>(<String, bool>{'test1': true, 'test2': true});

    final List<String> keys = <String>['test1', 'test2'];

    s.removeAll();

    for (int i = 0; i < keys.length; i++) {
      expect(s.has(keys[i]), isFalse, reason: '($i) Expected "${keys[i]}" to be removed');
    }
  });

  test('Remove', () {
    final Store<String, bool> s = Store<String, bool>(<String, bool>{'test': true});

    final List<String> keys = <String>['test', 'missing'];

    for (int i = 0; i < keys.length; i++) {
      s.remove(keys[i]);
      expect(s.has(keys[i]), isFalse, reason: '($i) Expected "${keys[i]}" to be removed');
    }
  });

  test('Has', () {
    final Store<String, int> s = Store<String, int>(<String, int>{'test1': 0, 'test2': 1});

    final List<(String, bool)> scenarios = <(String, bool)>[
      ('test1', true),
      ('test2', true),
      ('missing', false),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      expect(s.has(scenarios[i].$1), scenarios[i].$2, reason: '($i)');
    }
  });

  group('Get', () {
    final Store<String, int> s = Store<String, int>(<String, int>{'test1': 0, 'test2': 1});

    final List<(String, int)> scenarios = <(String, int)>[
      ('test1', 0),
      ('test2', 1),
      ('missing', 0), // should auto fallback to the zero value
    ];

    for (final (String key, int expected) in scenarios) {
      test(key, () {
        expect(s.get(key) ?? 0, expected);
      });
    }
  });

  group('GetOk', () {
    final Store<String, int> s = Store<String, int>(<String, int>{'test1': 0, 'test2': 1});

    final List<(String, int, bool)> scenarios = <(String, int, bool)>[
      ('test1', 0, true),
      ('test2', 1, true),
      ('missing', 0, false), // should auto fallback to the zero value
    ];

    for (final (String key, int expectValue, bool expectOk) in scenarios) {
      test(key, () {
        final (int? val, bool ok) = s.getOk(key);

        expect(ok, expectOk);
        expect(val ?? 0, expectValue);
      });
    }
  });

  test('GetAll', () {
    final Map<String, int> data = <String, int>{'a': 1, 'b': 2};

    final Store<String, int> s = Store<String, int>(data);

    // fetch and delete each key to make sure that it was shallow copied
    Map<String, int> result = s.getAll();
    result.clear();

    // refetch again
    result = s.getAll();

    expect(result.length, data.length);

    for (final String k in result.keys) {
      expect(result[k], data[k], reason: 'Expected $k to be ${data[k]}, got ${result[k]}');
    }
  });

  test('Keys', () {
    final List<String> keys = Store<String, int>(<String, int>{'a': 1, 'b': 2}).keys();

    final List<String> expected = <String>['a', 'b'];

    expect(keys.length, expected.length);

    for (final String k in expected) {
      expect(keys.contains(k), isTrue, reason: 'Missing key $k in\n$keys');
    }
  });

  test('Values', () {
    final List<int> values = Store<String, int>(<String, int>{'a': 1, 'b': 2}).values();

    final List<int> expected = <int>[1, 2];

    expect(values.length, expected.length);

    for (final int v in expected) {
      expect(values.contains(v), isTrue, reason: 'Missing value $v in\n$values');
    }
  });

  test('Set', () {
    final Store<String, int> s = Store<String, int>();

    final Map<String, int> data = <String, int>{'test1': 0, 'test2': 1, 'test3': 3};

    // set values
    data.forEach((String k, int v) => s.set(k, v));

    // verify that the values are set
    data.forEach((String k, int v) {
      expect(s.has(k), isTrue, reason: 'Expected key "$k"');
      expect(s.get(k), v, reason: 'Expected $v, got ${s.get(k)} for key "$k"');
    });
  });

  test('SetFunc', () {
    final Store<String, int> s = Store<String, int>();

    // non existing value
    s.setFunc('test', (int? old) {
      expect(old ?? 0, 0, reason: 'Expected old value 0');
      return (old ?? 0) + 2;
    });
    expect(s.get('test'), 2);

    // increment existing value
    s.setFunc('test', (int? old) {
      expect(old, 2, reason: 'Expected old value 2');
      return old! + 1;
    });
    expect(s.get('test'), 3);
  });

  group('GetOrSet', () {
    final Store<String, int> s = Store<String, int>(<String, int>{'test1': 0, 'test2': 1, 'test3': 3});

    final List<(String, int, int)> scenarios = <(String, int, int)>[
      ('test2', 20, 1),
      ('test3', 2, 3),
      ('test_new', 20, 20),
      ('test_new', 50, 20), // should return the previously inserted value
    ];

    for (final (String key, int value, int expected) in scenarios) {
      test(key, () {
        final int result = s.getOrSet(key, () => value);

        expect(result, expected);
      });
    }
  });

  test('SetIfLessThanLimit', () {
    final Store<String, int> s = Store<String, int>();

    const int limit = 2;

    // set values
    final List<(String, int, bool)> scenarios = <(String, int, bool)>[
      ('test1', 1, true),
      ('test2', 2, true),
      ('test3', 3, false),
      ('test2', 4, true), // overwrite
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String key, int value, bool expected) = scenarios[i];
      final bool result = s.setIfLessThanLimit(key, value, limit);

      expect(result, expected, reason: '($i) Expected result $expected, got $result');

      if (!expected) {
        expect(s.has(key), isFalse, reason: '($i) Expected key "$key" to not be set');
      }

      if (expected) {
        expect(s.get(key), value, reason: '($i) Expected value $value, got ${s.get(key)}');
      }
    }
  });

  test('UnmarshalJSON', () {
    final Store<String, String> s = Store<String, String>();
    s.set('b', 'old'); // should be overwritten
    s.set('c', 'test3'); // ensures that the old values are not removed

    s.unmarshalJSON('{"a":"test1", "b":"test2"}');

    expect(s.get('a'), 'test1');
    expect(s.get('b'), 'test2');
    expect(s.get('c'), 'test3');
  });

  test('MarshalJSON', () {
    final Store<String, String> s = Store<String, String>();
    s.set('a', 'test1');
    s.set('b', 'test2');

    // The Go test has the comparison inverted (it fails on equality and only
    // passes because the expected string contains a space). The intent is
    // asserted here: the compact deterministic JSON.
    final String result = jsonEncode(s);

    expect(result, '{"a":"test1","b":"test2"}');
  });

  // Shrink: the Go store copies its map after shrinkThreshold deletions; the Dart
  // store has no shrink step (a Dart map gives its memory back itself), so there is
  // nothing to test. The key/length behaviour after many removals is still checked.
  test('Shrink', () {
    final Store<String, int> s = Store<String, int>();

    const int total = 1000;
    const int removed = 500;

    for (int i = 0; i < total; i++) {
      s.set(i.toString(), i);
    }

    expect(s.length(), total);

    for (int i = 0; i < removed; i++) {
      s.remove(i.toString());
    }

    expect(s.length(), total - removed);

    for (final String k in s.getAll().keys) {
      expect(int.parse(k) < removed, isFalse, reason: 'Key "$k" should have been deleted');
    }
  });
}
