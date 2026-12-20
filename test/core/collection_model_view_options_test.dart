// Ported from: core/collection_model_view_options_test.go
import 'package:pocketdox/src/core/base.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/test_app.dart';
import '../support/validation_errors.dart';

typedef _CollectionViewOptionsValidate = ({
  String name,
  Collection Function(App app) collection,
  List<String> expectedErrors,
});

void main() {
  group('CollectionViewOptionsValidate', () {
    final List<_CollectionViewOptionsValidate> scenarios =
        <_CollectionViewOptionsValidate>[
          (
            name: 'view with empty query',
            collection: (App app) {
              final Collection c = newViewCollection('new_auth');
              return c;
            },
            expectedErrors: <String>['fields', 'viewQuery'],
          ),
          (
            name: 'view with invalid query',
            collection: (App app) {
              final Collection c = newViewCollection('new_auth');
              c.viewQuery = 'invalid';
              return c;
            },
            expectedErrors: <String>['fields', 'viewQuery'],
          ),
          (
            name: 'view with valid query but missing id',
            collection: (App app) {
              final Collection c = newViewCollection('new_auth');
              c.viewQuery = 'select 1';
              return c;
            },
            expectedErrors: <String>['fields', 'viewQuery'],
          ),
          (
            name: 'view with valid query but empty sample id',
            collection: (App app) {
              final Collection c = newViewCollection('new_auth');
              c.viewQuery = "select '' as id";
              return c;
            },
            expectedErrors: <String>['viewQuery'],
          ),
          (
            name: 'view with valid query but duplicated sample id',
            collection: (App app) {
              final Collection c = newViewCollection('new_auth');
              c.viewQuery = "(select 'a' as id union all select 'a' as id union all select 'c' as id)";
              return c;
            },
            expectedErrors: <String>['viewQuery'],
          ),
          (
            name: 'view with valid query',
            collection: (App app) {
              final Collection c = newViewCollection('new_auth');
              c.viewQuery = 'select demo1.id, text as example from demo1';
              return c;
            },
            expectedErrors: <String>[],
          ),
          (
            name: 'update view query ',
            collection: (App app) {
              final Collection c = app.findCollectionByNameOrId('view2');
              c.viewQuery = 'select demo1.id, text as example from demo1';
              return c;
            },
            expectedErrors: <String>[],
          ),
        ];

    for (final _CollectionViewOptionsValidate s in scenarios) {
      test(s.name, () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        final Collection collection = s.collection(app);

        final Object? result = await errOf(() => app.validate(collection));

        testValidationErrors(result, s.expectedErrors);
      });
    }
  });
}
