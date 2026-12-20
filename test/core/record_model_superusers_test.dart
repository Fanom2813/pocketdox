// Ported from: core/record_model_superusers_test.go
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:test/test.dart';

import '../support/test_app.dart';

void main() {
  test('RecordIsSuperUser', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Record demo1 = await app.findRecordById('demo1', '84nmscqy84lsi1t');

    final Record user = await app.findAuthRecordByEmail('users', 'test@example.com');

    final Record superuser = await app.findAuthRecordByEmail(collectionNameSuperusers, 'test@example.com');

    final List<(Record, bool)> scenarios = <(Record, bool)>[
      (demo1, false),
      (user, false),
      (superuser, true),
    ];

    for (final (Record record, bool expected) in scenarios) {
      expect(record.isSuperuser(), expected, reason: record.collection().name);
    }
  });
}
