// Ported from: core/log_printer_test.go
//
// Dart only: the query logs of the dbx handles ("silence query logs") do not exist; the app does not print them.
import 'dart:io';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/log_model.dart' as core;
import 'package:pocketdox/src/core/log_printer.dart';
import 'package:pocketdox/src/tools/logger/batch_handler.dart';
import 'package:pocketdox/src/tools/logger/log.dart' as logger;
import 'package:test/test.dart';

typedef _BaseAppLoggerLevelDevPrint = ({
  String name,
  bool isDev,
  List<int> levels,
  List<int> printedLevels,
  List<int> persistedLevels,
});

void main() {
  const int testLogLevel = 4;

  final List<_BaseAppLoggerLevelDevPrint> scenarios =
      <_BaseAppLoggerLevelDevPrint>[
        (
          name: 'dev mode',
          isDev: true,
          levels: <int>[testLogLevel - 1, testLogLevel, testLogLevel + 1],
          printedLevels: <int>[
            testLogLevel - 1,
            testLogLevel,
            testLogLevel + 1,
          ],
          persistedLevels: <int>[testLogLevel, testLogLevel + 1],
        ),
        (
          name: 'nondev mode',
          isDev: false,
          levels: <int>[testLogLevel - 1, testLogLevel, testLogLevel + 1],
          printedLevels: <int>[],
          persistedLevels: <int>[testLogLevel, testLogLevel + 1],
        ),
      ];

  group('BaseAppLoggerLevelDevPrint', () {
    for (final _BaseAppLoggerLevelDevPrint s in scenarios) {
      // serial: printLog is a global that the test overwrites
      test(s.name, () async {
        final Directory testDataDir = Directory.systemTemp.createTempSync(
          'pb_base_app_test_data_dir_',
        );
        final BaseApp app = BaseApp(
          BaseAppConfig(dataDir: testDataDir.path, isDev: s.isDev),
        );
        addTearDown(() {
          app.clearBootstrap();
          testDataDir.deleteSync(recursive: true);
        });

        await app.bootstrap();
        await app.runAllMigrations();

        app.settings().logs.minLevel = testLogLevel;
        await app.save(app.settings());

        final List<int> printedLevels = <int>[];
        final List<int> persistedLevels = <int>[];

        // track printed logs
        final void Function(logger.Log log) originalPrintLog = printLog;
        addTearDown(() => printLog = originalPrintLog);
        printLog = (logger.Log log) {
          printedLevels.add(log.level);
        };

        // track persisted logs
        app.onModelAfterCreateSuccess(<String>['_logs']).bindFunc((
          ModelEvent e,
        ) async {
          final Object? l = e.model;
          if (l is core.Log) {
            persistedLevels.add(l.level);
          }
          await e.next();
        });

        // write and persist logs
        for (final int l in s.levels) {
          app.logger().log(l, 'test');
        }
        final Object handler = app.logger().handler;
        if (handler is! BatchHandler) {
          fail('Expected BatchHandler, got $handler');
        }
        await handler.writeAll(block: true); // Go: ctx with logger.BlockKey

        // check persisted log levels
        if (s.persistedLevels.length != persistedLevels.length) {
          fail(
            'Expected persisted levels \n${s.persistedLevels}\ngot\n$persistedLevels',
          );
        }
        for (final int l in persistedLevels) {
          if (!s.persistedLevels.contains(l)) {
            fail('Missing expected persisted level $l in $persistedLevels');
          }
        }

        // check printed log levels
        if (s.printedLevels.length != printedLevels.length) {
          fail(
            'Expected printed levels \n${s.printedLevels}\ngot\n$printedLevels',
          );
        }
        for (final int l in printedLevels) {
          if (!s.printedLevels.contains(l)) {
            fail('Missing expected printed level $l in $printedLevels');
          }
        }
      });
    }
  });
}
