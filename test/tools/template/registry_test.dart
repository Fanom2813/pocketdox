// Ported from: tools/template/registry_test.go
//
// The Go test is internal (r.funcs, renderer.template). The Dart Registry keeps the
// funcs private, so they are checked through the rendering. The file loaders
// (loadFiles/loadFS) are async.
import 'dart:io';

import 'package:pocketdox/src/tools/template/registry.dart';
import 'package:test/test.dart';

Future<Directory> _makeDir() async {
  final Directory dir = await Directory.systemTemp.createTemp('template_test');
  addTearDown(() => dir.delete(recursive: true));
  await File('${dir.path}/base.html').writeAsString('Base:{{template "content" .}}');
  await File('${dir.path}/content.html').writeAsString('{{define "content"}}Content:{{.|raw}}{{end}}');
  return dir;
}

void main() {
  test('NewRegistry', () {
    final Registry r = Registry();

    expect(r.cache.length, 0, reason: 'Expected cache store length to be 0');

    // the only default func is "raw"
    expect(r.loadString('{{.|raw}}').render('<b>'), '<b>');
    expect(() => r.loadString('{{.|test}}').render('a'), throwsA(anything));
  });

  test('RegistryAddFuncs', () {
    final Registry r = Registry();

    r.addFuncs(<String, Function>{'test': (String a) => '$a-TEST'});

    expect(r.loadString('{{.|raw}}').render('x'), 'x');

    final String result = r.loadString('{{.|test}}').render('example');

    expect(result, 'example-TEST');
  });

  group('RegistryLoadFiles', () {
    final Registry r = Registry();

    test('invalid or missing files', () async {
      await r.loadFiles(<String>['file1.missing', 'file2.missing']);

      final Renderer? renderer = r.cache.get('file1.missing,file2.missing');

      expect(renderer, isNotNull, reason: 'Expected renderer to be initialized even if invalid');
      expect(renderer!.template, isNull);
      expect(renderer.parseError, isNotNull);
    });

    test('valid files', () async {
      final Directory dir = await _makeDir();

      final List<String> files = <String>['${dir.path}/base.html', '${dir.path}/content.html'];

      await r.loadFiles(files);

      final Renderer? renderer = r.cache.get(files.join(','));

      expect(renderer, isNotNull);
      expect(renderer!.template, isNotNull);
      expect(renderer.parseError, isNull);

      expect(renderer.render('<h1>123</h1>'), 'Base:Content:<h1>123</h1>');
    });
  });

  group('RegistryLoadString', () {
    final Registry r = Registry();

    test('invalid template string', () {
      const String txt = 'test {{define "content"}}';

      r.loadString(txt);

      final Renderer? renderer = r.cache.get(txt);

      expect(renderer, isNotNull, reason: 'Expected renderer to be initialized even if invalid');
      expect(renderer!.template, isNull);
      expect(renderer.parseError, isNotNull);
    });

    test('valid template string', () {
      const String txt = 'test {{.|raw}}';

      r.loadString(txt);

      final Renderer? renderer = r.cache.get(txt);

      expect(renderer, isNotNull);
      expect(renderer!.template, isNotNull);
      expect(renderer.parseError, isNull);

      expect(renderer.render('<h1>123</h1>'), 'test <h1>123</h1>');
    });
  });

  // Dart only
  test('the cache has a limit', () {
    final Registry r = Registry();
    final Renderer first = r.loadString('0');
    for (int i = 1; i < r.cache.max; i++) {
      r.loadString('$i');
    }
    expect(r.loadString('0'), same(first)); // used again, so it stays
    r.loadString('new');
    expect(r.cache.length, r.cache.max);
    expect(r.loadString('0'), same(first));
    expect(r.cache.get('1'), isNull);
    expect(r.loadString('1').render(null), '1');
  });

  group('RegistryLoadFS', () {
    final Registry r = Registry();

    test('invalid fs', () async {
      const String dir = '__missing__';
      final List<String> files = <String>['missing1', 'missing2'];
      final String key = '$dir$files';

      await r.loadFS(dir, files);

      final Renderer? renderer = r.cache.get(key);

      expect(renderer, isNotNull, reason: 'Expected renderer to be initialized even if invalid');
      expect(renderer!.template, isNull);
      expect(renderer.parseError, isNotNull);
    });

    test('valid fs', () async {
      final Directory dir = await _makeDir();
      final List<String> files = <String>['base.html', 'content.html'];
      final String key = '${dir.path}$files';

      await r.loadFS(dir.path, files);

      final Renderer? renderer = r.cache.get(key);

      expect(renderer, isNotNull);
      expect(renderer!.template, isNotNull);
      expect(renderer.parseError, isNull);

      expect(renderer.render('<h1>123</h1>'), 'Base:Content:<h1>123</h1>');
    });
  });
}
