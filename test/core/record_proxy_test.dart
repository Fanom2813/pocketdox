// Ported from: core/record_proxy_test.go
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_proxy.dart';
import 'package:test/test.dart';

void main() {
  test('BaseRecordProxy', () {
    final BaseRecordProxy p = BaseRecordProxy();

    final Record record = newRecord(newBaseCollection('test'));
    record.id = 'test';

    p.setProxyRecord(record);

    expect(p.proxyRecord(), isNotNull, reason: 'Expected proxy record to be set');
    expect(p.proxyRecord()!.id, p.id);
    expect(p.id, 'test');
  });
}
