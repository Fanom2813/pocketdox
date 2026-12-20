// Partial port of: tools/filesystem/internal/s3blob/s3/s3_escape_test.go
//
// Go's escapePath and escapeQuery are SigV4Signer.encode (without the slash) and encodeQuery in Dart.
// Go's url.Values is a sorted map, the Dart query map keeps the insertion order, so the keys are given sorted.
import 'package:dox_storage/dox_storage.dart' show SigV4Signer;
import 'package:pocketdox/src/tools/filesystem/internal/s3blob/s3/s3.dart';
import 'package:test/test.dart';

void main() {
  test('EscapePath', () {
    final String escaped = SigV4Signer.encode(
      '/ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~ !@#\$%^&*()+={}[]?><\\|,`\'"/@sub1/@sub2/a/b/c/1/2/3',
      encodeSlash: false,
    );

    const String expected =
        '/ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~%20%21%40%23%24%25%5E%26%2A%28%29%2B%3D%7B%7D%5B%5D%3F%3E%3C%5C%7C%2C%60%27%22/%40sub1/%40sub2/a/b/c/1/2/3';

    expect(escaped, expected);
  });

  test('EscapeQuery', () {
    const String key =
        '/ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~ !@#\$%^&*()+={}[]?><\\|,`\'"';

    final String escaped = encodeQuery(<String, String>{key: key, 'abc': '123'});

    const String expected =
        '%2FABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~%20%21%40%23%24%25%5E%26%2A%28%29%2B%3D%7B%7D%5B%5D%3F%3E%3C%5C%7C%2C%60%27%22=%2FABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~%20%21%40%23%24%25%5E%26%2A%28%29%2B%3D%7B%7D%5B%5D%3F%3E%3C%5C%7C%2C%60%27%22&abc=123';

    expect(escaped, expected);
  });
}
