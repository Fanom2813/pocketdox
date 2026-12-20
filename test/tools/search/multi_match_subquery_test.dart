// Ported from: tools/search/multi_match_subquery_test.go
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/search/multi_match_subquery.dart';
import 'package:test/test.dart';

import '../../support/deterministic_json.dart';

void main() {
  test('MultiMatchSubqueryBuild', () {
    // Go creates a dummy db; Expression.build needs no db in Dart
    final MultiMatchSubquery mm = MultiMatchSubquery(
      targetTableAlias: 'test_TargetTableAlias',
      fromTableName: 'test_FromTableName',
      fromTableAlias: 'test_FromTableAlias',
      valueIdentifier: '({:mm},{:external})',
      joins: <Join>[
        Join(tableName: 'join_table1', tableAlias: 'join_alias1'),
        Join(tableName: 'join_table2', tableAlias: 'join_alias2', on: newExp('123={:join}', <String, Object?>{'join': 'test_join'})),
      ],
      params: <String, Object?>{'mm': 'test_mm'},
    );

    final Params params = <String, Object?>{'external': 'test_external'};

    final String result = mm.build(params);

    const String expectedResult =
        'SELECT ({:mm},{:external}) as [[multiMatchValue]] FROM `test_FromTableName` `test_FromTableAlias` LEFT JOIN `join_table1` `join_alias1` LEFT JOIN `join_table2` `join_alias2` ON 123={:join} WHERE `test_FromTableAlias`.`id` = `test_TargetTableAlias`.`id`';
    expect(result, expectedResult);

    // the params from all expressions should be merged in the root
    expect(deterministicJson(params), '{"external":"test_external","join":"test_join","mm":"test_mm"}');
  });
}
