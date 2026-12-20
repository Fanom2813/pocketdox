// Dart only: the time limit of queries. Go does it with a context, here a native thread stops SQLite.
import 'package:pocketdox/src/core/db_connect.dart';
import 'package:test/test.dart';

const String _slow =
    'WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM c WHERE x < 100000000000) SELECT count(*) FROM c';

void main() {
  test('a query over its time fails and the connection stays usable', () {
    final DbConnection db = DbConnection(':memory:', queryTimeout: const Duration(milliseconds: 300));
    addTearDown(db.close);
    for (final int? limit in <int?>[null, 1]) {
      final Stopwatch w = Stopwatch()..start();
      expect(
        () => db.query(_slow, const <Object?>[], limit: limit),
        throwsA(isA<DbError>().having((DbError e) => e.cause.resultCode, 'resultCode', 9)),
      );
      expect(w.elapsedMilliseconds, inInclusiveRange(290, 5000));
      expect(db.query('SELECT 1', const <Object?>[]).rows, <Object?>[<Object?>[1]]);
    }
  });

  test('a pause between queries does not count', () async {
    final DbConnection db = DbConnection(':memory:', queryTimeout: const Duration(milliseconds: 100));
    addTearDown(db.close);
    db.query('SELECT 1', const <Object?>[]);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(db.query('SELECT 2', const <Object?>[]).rows, <Object?>[<Object?>[2]]);
  });
}
