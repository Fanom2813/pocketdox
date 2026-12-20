// Ported from: core/db_model_test.go
import 'package:pocketdox/src/core/db_model.dart';
import 'package:test/test.dart';

// BaseModel is abstract in Dart (it has no table name of its own).
class _TestModel extends BaseModel {
  @override
  String tableName() => 'test';
}

void main() {
  test('BaseModel', () {
    const String id = 'test_id';

    final _TestModel m = _TestModel()..id = id;

    expect(m.pk(), id, reason: '[before PostScan] Expected PK');
    expect(m.lastSavedPK(), '', reason: '[before PostScan] Expected LastSavedPK');
    expect(m.isNew(), isTrue, reason: '[before PostScan] Expected IsNew true');

    m.postScan();

    expect(m.pk(), id, reason: '[after PostScan] Expected PK');
    expect(m.lastSavedPK(), id, reason: '[after PostScan] Expected LastSavedPK');
    expect(m.isNew(), isFalse, reason: '[after PostScan] Expected IsNew false');

    m.markAsNew();

    expect(m.pk(), id, reason: '[after MarkAsNew] Expected PK');
    expect(m.lastSavedPK(), '', reason: '[after MarkAsNew] Expected LastSavedPK');
    expect(m.isNew(), isTrue, reason: '[after MarkAsNew] Expected IsNew true');

    // mark as not new without id
    m.markAsNotNew();

    expect(m.pk(), id, reason: '[after MarkAsNotNew] Expected PK');
    expect(m.lastSavedPK(), id, reason: '[after MarkAsNotNew] Expected LastSavedPK');
    expect(m.isNew(), isFalse, reason: '[after MarkAsNotNew] Expected IsNew false');
  });
}
