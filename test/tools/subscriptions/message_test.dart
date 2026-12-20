// Ported from: tools/subscriptions/message_test.go
import 'dart:convert';
import 'dart:typed_data';

import 'package:pocketdox/src/tools/subscriptions/message.dart';
import 'package:test/test.dart';

void main() {
  test('MessageWrite', () {
    final Message m = Message(name: 'test_name', data: Uint8List.fromList(utf8.encode('test_data')));

    // Go WriteSSE(writer, id): the Dart Message gives the SSE bytes with toSSE(id)
    final String sb = utf8.decode(m.toSSE('test_id'));

    const String expected = 'id:test_id\nevent:test_name\ndata:test_data\n\n';

    expect(sb, expected);
  });
}
