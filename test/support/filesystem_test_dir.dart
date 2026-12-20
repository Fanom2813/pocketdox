// Not an upstream file: Go defines createTestDir/bindHooks/checkHooks in tools/filesystem/filesystem_test.go and
// shares them with file_test.go (same Go package). The tiny images were produced by the Go encoders
// (image/png and image/jpeg of a 5x5 image.Rect), so that the sizes of the Go tests (78 bytes) still hold.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pocketdox/src/tools/filesystem/filesystem.dart' as filesystem;
import 'package:test/test.dart';

const String _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAUAAAAFEAIAAABSnW3xAAAAFUlEQVR4nGL5DwYMOAATjDEA0oABAI8TBgdNLLGtAAAAAElFTkSuQmCC';
const String _jpg =
    '/9j/2wCEAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDIBCQkJDAsMGA0NGDIhHCEyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMv/AABEIAAUABQMBIgACEQEDEQH/xAGiAAABBQEBAQEBAQAAAAAAAAAAAQIDBAUGBwgJCgsQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+gEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoLEQACAQIEBAMEBwUEBAABAncAAQIDEQQFITEGEkFRB2FxEyIygQgUQpGhscEJIzNS8BVictEKFiQ04SXxFxgZGiYnKCkqNTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqCg4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2dri4+Tl5ufo6ery8/T19vf4+fr/2gAMAwEAAhEDEQA/APf6KKKAP//Z';

const List<int> _webp = <int>[
  82, 73, 70, 70, 36, 0, 0, 0, 87, 69, 66, 80, 86, 80, 56, 32, //
  24, 0, 0, 0, 48, 1, 0, 157, 1, 42, 1, 0, 1, 0, 2, 0, 52, 37,
  164, 0, 3, 112, 0, 254, 251, 253, 80, 0,
];

String _attrs(String contentType) =>
    '{"user.cache_control":"","user.content_disposition":"","user.content_encoding":"","user.content_language":"",'
    '"user.content_type":"$contentType","user.metadata":null}';

/// createTestDir creates a temporary directory with the files that the tools/filesystem Go tests use.
///
/// Note: make sure to delete the dir after you are done working with it.
Future<Directory> createTestDir() async {
  final Directory dir = await Directory.systemTemp.createTemp('pb_test');

  Future<void> write(String name, List<int> content) => File(p.join(dir.path, name)).writeAsBytes(content);

  await Directory(p.join(dir.path, 'empty')).create(recursive: true);
  await Directory(p.join(dir.path, 'test')).create(recursive: true);

  await write('test/sub1.txt', utf8.encode('sub1'));
  await write('test/sub2.txt', utf8.encode('sub2'));

  // png
  await write('image.png', base64.decode(_png));
  await write('image.png.attrs', utf8.encode(_attrs('image/png')));

  // jpg
  await write('image.jpg', base64.decode(_jpg));
  await write('image.jpg.attrs', utf8.encode(_attrs('image/jpeg')));

  // svg
  await write('image.svg', <int>[]);

  // webp
  await write('image.webp', _webp);

  // invalid/special characters
  await write('image_!@ special', base64.decode(_png));

  // no extension
  await write('image_noext', base64.decode(_jpg));
  await write('image_noext.attrs', utf8.encode(_attrs('image/jpeg')));

  // css, js, mjs
  await write('style.css', <int>[]);
  await write('main.js', <int>[]);
  await write('main.mjs', <int>[]);

  // "docx", "xlsx", "pptx" (we are interested only in the extension)
  await write('dummy.docx', <int>[]);
  await write('dummy.xlsx', <int>[]);
  await write('dummy.pptx', <int>[]);

  return dir;
}

/// bindHooks counts the OnDelete and OnNewWriter calls of [fsys].
Map<String, int> bindHooks(filesystem.System fsys) {
  final Map<String, int> hookCalls = <String, int>{};

  fsys.onDelete().bindFunc((filesystem.DeleteEvent e) {
    hookCalls['OnDelete'] = (hookCalls['OnDelete'] ?? 0) + 1;
    return e.next();
  });

  fsys.onNewWriter().bindFunc((filesystem.NewWriterEvent e) {
    hookCalls['OnNewWriter'] = (hookCalls['OnNewWriter'] ?? 0) + 1;
    return e.next();
  });

  return hookCalls;
}

void checkHooks(Map<String, int> hookCalls, Map<String, int> expectations) {
  expectations.forEach((String event, int expected) {
    expect(hookCalls[event] ?? 0, expected, reason: 'Expected event "$event" to be called $expected times');
  });
}
