// Ported from: core/db_test.go
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/db.dart';
import 'package:pocketdox/src/core/db_model.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:test/test.dart';

import '../support/test_app.dart';

// mockSuperusers is the Go test model of the _superusers table.
class _MockSuperusers extends BaseModel {
  String email = '';

  @override
  String tableName() => collectionNameSuperusers;
}

void main() {
  test('GenerateDefaultRandomId', () {
    final String id1 = generateDefaultRandomId();
    final String id2 = generateDefaultRandomId();

    expect(id1, isNot(id2), reason: 'Expected id1 and id2 to differ, got "$id1"');
    expect(id1.length, 15);
    expect(id2.length, 15);
  });

  test('ModelQuery', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final SelectQuery modelsQuery = app.modelQuery(Collection());
    final SelectQuery logsModelQuery = app.auxModelQuery(Collection());

    // Go compares the Builder objects (`==` must be false because the query has its own wrapper) and its
    // message says that ModelQuery must use ConcurrentDB. `QueryInfo` has no `builder` in Dart: the
    // executor is what proves which connection is used.
    expect(identical(modelsQuery.info().executor, app.concurrentDB().executor), isTrue, reason: 'ModelQuery() is not using app.ConcurrentDB()');
    expect(identical(logsModelQuery.info().executor, app.auxConcurrentDB().executor), isTrue, reason: 'AuxModelQuery() is not using app.AuxConcurrentDB()');

    const String expectedSQL = 'SELECT {{_collections}}.* FROM `_collections`';
    final List<SelectQuery> queries = <SelectQuery>[modelsQuery, logsModelQuery];
    for (int i = 0; i < queries.length; i++) {
      expect(queries[i].toQuery().sql, expectedSQL, reason: '[$i]');
    }
  });

  test('Validate', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final _MockSuperusers u = _MockSuperusers();

    final Exception testErr = Exception('test');

    app.onModelValidate().bindFunc((ModelEvent e) {
      throw testErr;
    });

    Object? err;
    try {
      await app.validate(u);
    } on Object catch (e) {
      err = e;
    }
    expect(err, same(testErr));
  });
}
