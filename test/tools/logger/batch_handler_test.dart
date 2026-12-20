// Ported from: tools/logger/batch_handler_test.go
//
// Go NewBatchHandler panics without a WriteFunc: in Dart `writeFunc` is a required
// constructor argument, so the "panic" case cannot be written (compile time error).

import 'package:pocketdox/src/tools/errors.dart';
import 'package:pocketdox/src/tools/logger/logger.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' show ValidationError, ValidationErrors;
import 'package:test/test.dart';

import '../../support/deterministic_json.dart';

void _checkLogMessages(List<String> expected, List<Log> logs) {
  expect(logs.length, expected.length, reason: 'Expected ${expected.length} batched logs, got ${logs.length} (expected: $expected)');

  for (final String message in expected) {
    expect(logs.any((Log l) => l.message == message), isTrue, reason: 'Missing "$message" log message');
  }
}

LogRecord _record(int level, String message) => LogRecord(DateTime.now(), level, message);

void main() {
  test('NewBatchHandlerDefaults', () {
    final BatchHandler h = BatchHandler(BatchOptions(writeFunc: (List<Log> logs, bool block) {}));

    expect(h.options.batchSize, 100);
    expect(h.options.level, levelInfo, reason: 'Expected default Level Info');
    expect(h.options.beforeAddFunc, isNull, reason: 'Expected default BeforeAddFunc to be nil');
    expect(h.group, '');
    expect(h.attrs, isEmpty);
    expect(h.logs, isEmpty);
  });

  group('BatchHandlerEnabled', () {
    final BatchHandler h = BatchHandler(BatchOptions(level: levelWarn, writeFunc: (List<Log> logs, bool block) {}));

    final Logger l = Logger(h);

    final List<(int, bool)> scenarios = <(int, bool)>[
      (levelDebug, false),
      (levelInfo, false),
      (levelWarn, true),
      (levelError, true),
    ];

    for (final (int level, bool expected) in scenarios) {
      test('Level $level', () {
        expect(l.enabled(level), expected);
      });
    }
  });

  test('BatchHandlerSetLevel', () {
    final BatchHandler h = BatchHandler(BatchOptions(level: levelWarn, writeFunc: (List<Log> logs, bool block) {}));

    expect(h.options.level, levelWarn);

    h.setLevel(levelDebug);

    expect(h.options.level, levelDebug);
  });

  group('BatchHandlerWithAttrsAndWithGroup', () {
    final BatchHandler h0 = BatchHandler(BatchOptions(writeFunc: (List<Log> logs, bool block) {}));

    final BatchHandler h1 = h0.withAttrs(<Attr>[const Attr('test1', 1)]);
    final BatchHandler h2 = h1.withGroup('h2_group');
    final BatchHandler h3 = h2.withAttrs(<Attr>[const Attr('test2', 2)]);

    final List<(String, BatchHandler, BatchHandler?, String, int)> scenarios = <(String, BatchHandler, BatchHandler?, String, int)>[
      ('h0', h0, null, '', 0),
      ('h1', h1, h0, '', 1),
      ('h2', h2, h1, 'h2_group', 0),
      ('h3', h3, h2, '', 1),
    ];

    for (final (String name, BatchHandler handler, BatchHandler? expectedParent, String expectedGroup, int expectedAttrs) in scenarios) {
      test(name, () {
        expect(handler.group, expectedGroup);
        expect(identical(handler.parent, expectedParent), isTrue, reason: 'Expected parent $expectedParent, got ${handler.parent}');
        expect(handler.attrs.length, expectedAttrs);
      });
    }
  });

  test('BatchHandlerHandle', () async {
    final List<Log> beforeLogs = <Log>[];
    List<Log> writeLogs = <Log>[];

    final BatchHandler h = BatchHandler(BatchOptions(
      batchSize: 3,
      beforeAddFunc: (Log log) {
        beforeLogs.add(log);

        // skip test2 log
        return log.message != 'test2';
      },
      writeFunc: (List<Log> logs, bool block) {
        writeLogs = logs;
      },
    ));

    await h.handle(_record(levelInfo, 'test1'));
    await h.handle(_record(levelInfo, 'test2'));
    await h.handle(_record(levelInfo, 'test3'));

    // no batch write
    {
      _checkLogMessages(<String>['test1', 'test2', 'test3'], beforeLogs);

      _checkLogMessages(<String>['test1', 'test3'], h.logs);

      // should be empty because no batch write has happened yet
      expect(writeLogs.length, 0);
    }

    // add one more log to trigger the batch write
    {
      await h.handle(_record(levelInfo, 'test4'));

      // should be empty after the batch write
      _checkLogMessages(<String>[], h.logs);

      _checkLogMessages(<String>['test1', 'test3', 'test4'], writeLogs);
    }
  });

  test('BatchHandlerWriteAll', () async {
    final List<Log> beforeLogs = <Log>[];
    List<Log> writeLogs = <Log>[];

    final BatchHandler h = BatchHandler(BatchOptions(
      batchSize: 3,
      beforeAddFunc: (Log log) {
        beforeLogs.add(log);
        return true;
      },
      writeFunc: (List<Log> logs, bool block) {
        writeLogs = logs;
      },
    ));

    await h.handle(_record(levelInfo, 'test1'));
    await h.handle(_record(levelInfo, 'test2'));

    _checkLogMessages(<String>['test1', 'test2'], beforeLogs);
    _checkLogMessages(<String>['test1', 'test2'], h.logs);
    _checkLogMessages(<String>[], writeLogs); // empty because the batch size hasn't been reached

    // force trigger the batch write
    await h.writeAll();

    _checkLogMessages(<String>['test1', 'test2'], beforeLogs);
    _checkLogMessages(<String>[], h.logs); // reset
    _checkLogMessages(<String>['test1', 'test2'], writeLogs);
  });

  test('BatchHandlerAttrsFormat', () async {
    final List<Log> beforeLogs = <Log>[];

    final BatchHandler h0 = BatchHandler(BatchOptions(
      beforeAddFunc: (Log log) {
        beforeLogs.add(log);
        return true;
      },
      writeFunc: (List<Log> logs, bool block) {},
    ));

    final BatchHandler h1 = h0.withAttrs(<Attr>[const Attr('a', 1), const Attr('b', '123')]);

    final BatchHandler h2 = h1.withGroup('sub').withAttrs(<Attr>[
      const Attr('c', 3),
      const Attr('d', <String, Object?>{'d.1': 1}),
      const Attr('e', MessageException('example error')),
    ]);

    final LogRecord record = LogRecord(DateTime.now(), levelInfo, 'hello', <Attr>[const Attr('name', 'test')]);

    await h0.handle(record);
    await h1.handle(record);
    await h2.handle(record);

    // errors serialization checks
    final ValidationError validationErr = const ValidationError('validation_code', 'validation_message');
    ValidationErrors validationErrors() => ValidationErrors(<String, Object?>{
      'a': validationErr,
      'b': const MessageException('plain'),
    });
    final LogRecord errorsRecord = LogRecord(DateTime.now(), levelError, 'details', <Attr>[
      Attr('validation.Errors', validationErrors()),
      Attr('wrapped_validation.Errors', MessageException('wrapped: ${validationErrors()}', validationErrors())),
      Attr('map[string]any', <String, Object?>{
        'a': validationErr,
        'b': const MessageException('plain'),
        'c': 'test_any',
        'd': <String, Object?>{
          'nestedA': const ValidationError('nested_code', 'nested_message'),
          'nestedB': const MessageException('nested_plain'),
        },
      }),
      Attr('map[string]error', <String, Object?>{
        'a': validationErr,
        'b': const MessageException('plain'),
      }),
      Attr('map[string]validation.Error', <String, Object?>{
        'a': validationErr,
        'b': null,
      }),
      const Attr('plain_error', MessageException('plain')),
    ]);
    await h0.handle(errorsRecord);

    final List<String> expected = <String>[
      '{"name":"test"}',
      '{"a":1,"b":"123","name":"test"}',
      '{"a":1,"b":"123","sub":{"c":3,"d":{"d.1":1},"e":"example error","name":"test"}}',
      '{"map[string]any":{"a":"validation_message","b":"plain","c":"test_any","d":{"nestedA":"nested_message","nestedB":"nested_plain"}},"map[string]error":{"a":"validation_message","b":"plain"},"map[string]validation.Error":{"a":"validation_message","b":null},"plain_error":"plain","validation.Errors":{"a":"validation_message","b":"plain"},"wrapped_validation.Errors":{"data":{"a":"validation_message","b":"plain"},"raw":"wrapped: a: validation_message; b: plain."}}',
    ];

    expect(beforeLogs.length, expected.length);

    for (int i = 0; i < expected.length; i++) {
      expect(deterministicJson(beforeLogs[i].data), expected[i], reason: 'log handler $i');
    }
  });
}
