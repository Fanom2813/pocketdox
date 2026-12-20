// Ported from: plugins/jsvm/form_data_test.go
import 'dart:convert';

import 'package:pocketdox/src/plugins/jsvm/binds_os.dart';
import 'package:pocketdox/src/tools/filesystem/filesystem.dart' as filesystem;
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late JsApp js;
  setUpAll(() async => js = await newJsApp());
  tearDownAll(() => js.close());

  Future<Object?> run(String source) => js.run('const data = new FormData(); $source');

  test('FormDataAppendAndSet', () async {
    expect(
      await run('''
        data.append("a", 1);
        data.append("a", 2);

        data.append("b", 3);
        data.append("b", 4);
        data.set("b", 5); // should overwrite the previous 2 calls

        data.set("c", 6);
        data.set("c", 7);

        [data["a"], data["b"], data["c"]]
      '''),
      <Object?>[
        <int>[1, 2],
        <int>[5],
        <int>[7],
      ],
    );
  });

  test('FormDataDelete', () async {
    expect(
      await run('''
        data.append("a", 1);
        data.append("a", 2);
        data.append("b", 3);

        data.delete("missing"); // should do nothing
        data.delete("a");

        [Object.keys(data).length, data["b"][0]]
      '''),
      <int>[1, 3],
    );
  });

  test('FormDataGet', () async {
    expect(await run('data.append("a", 1); data.append("a", 2); [data.get("missing"), data.get("a")]'), <int?>[null, 1]);
  });

  test('FormDataGetAll', () async {
    expect(await run('data.append("a", 1); data.append("a", 2); [data.getAll("missing"), data.getAll("a")]'), <Object?>[
      null,
      <int>[1, 2],
    ]);
  });

  test('FormDataHas', () async {
    expect(await run('data.append("a", 1); [data.has("missing"), data.has("a")]'), <bool>[false, true]);
  });

  test('FormDataKeys', () async {
    expect(
      await run('data.append("a", 1); data.append("b", 1); data.append("c", 1); data.append("a", 1); data.keys()'),
      unorderedEquals(<String>['a', 'b', 'c']),
    );
  });

  const String entries = 'data.append("a", 1); data.append("b", 2); data.append("c", 3); data.append("a", 4);';

  test('FormDataValues', () async {
    expect(await run('$entries data.values()'), unorderedEquals(<int>[1, 2, 3, 4]));
  });

  test('FormDataEntries', () async {
    final String raw = (await run('$entries JSON.stringify(data.entries())'))! as String;
    expect(jsonDecode(raw), hasLength(4));
    for (final String e in <String>['["a",1]', '["a",4]', '["b",2]', '["c",3]']) {
      expect(raw, contains(e));
    }
  });

  test('FormDataToMultipart', () async {
    final filesystem.File f = filesystem.newFileFromBytes(utf8.encode('abc'), 'test');
    final MultipartBody mp = await MultipartBody.of(<List<Object?>>[
      <Object?>['a', 1], // should be casted
      <Object?>['b', 'test1'],
      <Object?>['b', 'test2'],
      <Object?>['c', f],
    ]);
    final String body = await utf8.decodeStream(mp.read());

    expect(mp.contentType, contains('multipart/form-data; boundary='));
    expect(mp.length, body.length);
    for (final String part in <String>[
      'Content-Disposition: form-data; name="a"\r\n\r\n1',
      'Content-Disposition: form-data; name="b"\r\n\r\ntest1',
      'Content-Disposition: form-data; name="b"\r\n\r\ntest2',
      'Content-Disposition: form-data; name="c"; filename="test"\r\nContent-Type: application/octet-stream\r\n\r\nabc',
    ]) {
      expect(body, contains(part));
    }
  });
}
