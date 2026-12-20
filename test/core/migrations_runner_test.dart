// Ported from: core/migrations_runner_test.go
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/migrations_list.dart';
import 'package:pocketdox/src/core/migrations_runner.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/types/types.dart';
import 'package:test/test.dart';

import '../support/test_app.dart';

void main() {
  test('MigrationsRunnerUpAndDown', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    List<String> callsOrder = <String>[];

    final MigrationsList l = MigrationsList();
    l.register(
      (App app) {
        callsOrder.add('up2');
      },
      (App app) {
        callsOrder.add('down2');
      },
      '2_test',
    );
    l.register(
      (App app) {
        callsOrder.add('up3');
      },
      (App app) {
        callsOrder.add('down3');
      },
      '3_test',
    );
    l.register(
      (App app) {
        callsOrder.add('up1');
      },
      (App app) {
        callsOrder.add('down1');
      },
      '1_test',
    );
    l.register(
      (App app) {
        callsOrder.add('up4');
      },
      (App app) {
        callsOrder.add('down4');
      },
      '4_test',
    );
    l.add(
      Migration(
        up: (App app) {
          callsOrder.add('up5');
        },
        down: (App app) {
          callsOrder.add('down5');
        },
        file: '5_test',
        reapplyCondition: (
          App txApp,
          MigrationsRunner runner,
          String fileName,
        ) => true,
      ),
    );

    final MigrationsRunner runner = MigrationsRunner(app, l);

    // ---------------------------------------------------------------
    // simulate partially out-of-order applied migration
    // ---------------------------------------------------------------

    await app.db().insert(defaultMigrationsTable, <String, Object?>{
      'file': '4_test',
      'applied': DateTime.now().microsecondsSinceEpoch - 2,
    }).execute();

    await app.db().insert(defaultMigrationsTable, <String, Object?>{
      'file': '5_test',
      'applied': DateTime.now().microsecondsSinceEpoch - 1,
    }).execute();

    await app.db().insert(defaultMigrationsTable, <String, Object?>{
      'file': '2_test',
      'applied': DateTime.now().microsecondsSinceEpoch,
    }).execute();

    // ---------------------------------------------------------------
    // Up()
    // ---------------------------------------------------------------

    await runner.up();

    const String expectedUpCallsOrder = '["up1","up3","up5"]'; // skip up2 and up4 since they were applied already (up5 has extra reapply condition)

    final String upCallsOrder = encodeJson(callsOrder);

    if (upCallsOrder != expectedUpCallsOrder) {
      fail(
        'Expected Up() calls order $expectedUpCallsOrder, got $upCallsOrder',
      );
    }

    // ---------------------------------------------------------------

    // reset callsOrder
    callsOrder = <String>[];

    // simulate unrun migration
    l.register(null, (App app) {
      callsOrder.add('down6');
    }, '6_test');

    // simulate applied migrations from different migrations list
    await app.db().insert(defaultMigrationsTable, <String, Object?>{
      'file': 'from_different_list',
      'applied': DateTime.now().microsecondsSinceEpoch,
    }).execute();

    // ---------------------------------------------------------------

    // ---------------------------------------------------------------
    // Down()
    // ---------------------------------------------------------------

    await runner.down(2);

    const String expectedDownCallsOrder =
        '["down5","down3"]'; // revert in the applied order

    final String downCallsOrder = encodeJson(callsOrder);

    if (downCallsOrder != expectedDownCallsOrder) {
      fail(
        'Expected Down() calls order $expectedDownCallsOrder, got $downCallsOrder',
      );
    }
  });

  test('MigrationsRunnerRemoveMissingAppliedMigrations', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    // mock migrations history
    for (int i = 1; i <= 3; i++) {
      await app.db().insert(defaultMigrationsTable, <String, Object?>{
        'file': '${i}_test',
        'applied': DateTime.now().microsecondsSinceEpoch,
      }).execute();
    }

    if (!_isMigrationApplied(app, '2_test')) {
      fail('Expected 2_test migration to be applied');
    }

    // create a runner without 2_test to mock deleted migration
    final MigrationsList l = MigrationsList();
    l.register((App app) {}, (App app) {}, '1_test');
    l.register((App app) {}, (App app) {}, '3_test');

    final MigrationsRunner r = MigrationsRunner(app, l);

    await r.removeMissingAppliedMigrations();

    if (_isMigrationApplied(app, '2_test')) {
      fail('Expected 2_test migration to NOT be applied');
    }
  });
}

bool _isMigrationApplied(App app, String file) {
  try {
    final QueryRows rows = app
        .db()
        .select(<String>['(1)'])
        .from(<String>[defaultMigrationsTable])
        .where(hashExp(<String, Object?>{'file': file}))
        .limit(1)
        .rows();
    return rows.isNotEmpty && (rows.rows.first.first as num) > 0;
  } on Object {
    return false;
  }
}
