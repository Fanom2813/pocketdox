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

  // Dart only: the actions of Go run on dox_view (null: an error)
  group('actions of Go', () {
    final Map<String, Object?> data = <String, Object?>{
      'html': '<b>"x"</b>',
      'js': 'JavaScript:alert(1)',
      'code': '</script>`\${1}/',
      'url': 'https://example.com/?a=1&b=2',
      'whole': 5.0,
      'big': 12345678.25,
      'nil': null,
      'list': <Object?>[1, null, 'é'],
      'map': <String, Object?>{'a': 1},
      'rows': <Object?>[
        <String, Object?>{'name': 'A', 'tags': <String>['x', 'y']},
        <String, Object?>{'name': 'B'},
      ],
    };
    final Registry r = Registry()..addFuncs(<String, Function>{'upper': (String s) => s.toUpperCase(), 'now': () => 'today'});
    for (final (String text, String? expected) in <(String, String?)>[
      ('', ''),
      ('a {{- /* c */ -}} b', 'ab'),
      ('{{.nil}}{{.none.x.y}}{{.whole}} {{.big}} {{.list}} {{.map}}', '5 1.234567825e+07 [1 &lt;nil&gt; é] map[a:1]'),
      ('{{.html}}{{.html | raw}}{{raw .html}}', '&lt;b&gt;&quot;x&quot;&lt;/b&gt;<b>"x"</b><b>"x"</b>'),
      ('{{upper "a\\u0062"}}{{"c" | upper}}{{upper (upper `d`)}}{{now}}', 'ABCDtoday'),
      ('{{if .none}}1{{else if eq .whole 4 5}}2{{else}}3{{end}}', '2'),
      ('{{if and .html (not .nil) (gt .whole 4)}}1{{end}}{{if or .nil .none}}2{{end}}', '1'),
      ('{{range .rows}}\n{{.name}}{{range .tags}}[{{.}}{{\$.whole}}]{{else}}-{{end}}{{end}}', '\nA[x5][y5]\nB-'),
      (r'{{range $i, $r := .rows}}{{if $i}}, {{end}}{{$i}}{{$r.name}}{{.name}}{{end}}', '0AA, 1BB'),
      (r'{{range $k, $v := .map}}{{$k}}={{$v}}{{end}}{{range .none}}x{{else}}{{.whole}}{{end}}', 'a=15'),
      (r'{{with .map}}{{.a}}{{$.whole}}{{end}}{{with $m := .map}}{{$m.a}}{{end}}{{with .nil}}x{{else}}{{.whole}}{{end}}', '1515'),
      (r'{{$x := 1}}{{range .rows}}{{$x = .name}}{{end}}{{$x}}', 'B'),
      ('{{len .list}} {{len "é"}} {{index .list 0}} {{index .map "a"}}', '3 2 1 1'),
      ('{{define "t"}}[{{.}}]{{end}}{{template "t" .whole}}{{template "t"}}{{block "b" .map}}{{.a}}{{end}}', '[5][]1'),
      ('a{{if .whole}}b{{else}}c{{end}}d (x) me@x.com @media {}', 'abd (x) me@x.com @media {}'),
      // safe in each place
      ('<a href="{{.js}}" title="{{.js}}">', '<a href="#ZgotmplZ" title="JavaScript:alert(1)">'),
      ('<a href="{{.url}}"><a href="/x?q={{.url}}">', '<a href="https://example.com/?a=1&amp;b=2"><a href="/x?q=https%3A%2F%2Fexample.com%2F%3Fa%3D1%26b%3D2">'),
      ('<a title="a>b" data-url="{{.js}}">', '<a title="a>b" data-url="#ZgotmplZ">'),
      ('<meta http-equiv="refresh" content="0;url={{.js}}">', '<meta http-equiv="refresh" content="0;url=#ZgotmplZ">'),
      ('<script>a = {{.code}}; b = "{{.code}}"; c = {{.list}}</script>', r'<script>a = "\u003C\/script\u003E`${1}\/"; b = "\u003C\/script\u003E\u0060\u0024{1}\/"; c = [1,null,"é"]</script>'),
      ('<a onclick="f({{.html}}, \'{{.html}}\')">', r'<a onclick="f(&quot;\u003Cb\u003E\&quot;x\&quot;\u003C\/b\u003E&quot;, &#39;\u003Cb\u003E\u0022x\u0022\u003C\/b\u003E&#39;)">'.replaceAll('&#39;', "'")),
      ('<p style="color: {{.html}}"><style>p { width: {{.whole}}px; color: {{.js}} }</style>{{.html}}', '<p style="color: ZgotmplZ"><style>p { width: 5px; color: ZgotmplZ }</style>&lt;b&gt;&quot;x&quot;&lt;/b&gt;'),
      ('<a href={{.url}}>', null),
      ('<a {{.html}}>', null),
      ('<iframe srcdoc="{{.html}}">', null),
      ('<script>a = "Hi {{.html}}"</script>', null),
      ('<script>a = `\n{{.html}}`</script>', null),
      ('<script>a = /{{.html}}/</script>', null),
      ('<script>a = 4 / {{.whole}} / 2</script>', '<script>a = 4 / 5.0 / 2</script>'),
      // the place must be certain
      ('{{define "t"}}{{.}}{{end}}<a href="{{template "t" .js}}">', null),
      ('<script>{{block "b" .html}}{{.}}{{end}}</script>', null),
      ('{{define "t"}}<script>{{end}}{{template "t"}}{{.code}}', null),
      ('{{if .nil}}<script>{{else}}<b>{{end}}{{.html}}</b>', null),
      ('<a href="{{if .nil}}x{{end}}{{.js}}">', null),
      ('<a href="{{if .nil}}/x{{end}}">', '<a href="">'),
      ('<a class="a{{if .whole}} b{{end}} {{.whole}}" {{if .whole}}title="{{.html}}"{{end}}>', '<a class="a b 5" title="&lt;b&gt;&quot;x&quot;&lt;/b&gt;">'),
      ('<a href="{{.nil}}{{.js}}">', '<a href="#ZgotmplZ">'),
      ('<a href="{{ nil }}{{.js}}">', '<a href="#ZgotmplZ">'),
      ('<a href="@if(nil)x@end{{.js}}">', null),
      ('{{range .rows}}<a title="{{end}}', null),
      ('<a href="{{range .list}}{{.}}/{{end}}">', null),
      ('<script>a = [{{range .list}}{{.}},{{end}}]</script>', '<script>a = [1,null,"é",]</script>'),
      ('<{{.html}}>', null),
      ('</{{.html}}>', null),
      ('<{{ html }} {{.html}}>', null),
      ('1 < {{.whole}} <- x', '1 < 5 <- x'),
      // errors
      ('{{if .whole}}', null),
      ('{{end}}', null),
      ('{{.a.}}', null),
      ('{{foo .a}}', null),
      ('{{printf "%d" 1}}', null),
      ('{{range .list}}{{break}}{{end}}', null),
      ('{{template "none" .}}', null),
      // the syntax of dox_view
      ('@each(r in rows){{ r.name.toLowerCase() }}{{ \$loop.last ? "." : "," }}@end', 'a,b.'),
      ('{{ html }} {{{ html }}} {{ upper("x") }} {{-- c --}}{{ whole > 4 && !nil ? "y" : "n" }}', '&lt;b&gt;&quot;x&quot;&lt;/b&gt; <b>"x"</b> X y'),
      ('@if(whole == 5)\n{{.whole}}\n@end\n', '5\n'),
    ]) {
      test(text == '' ? 'empty' : text, () {
        String render() => r.loadString(text).render(data);
        expected == null ? expect(render, throwsA(isA<Exception>())) : expect(render(), expected);
      });
    }

    test('a component in a file', () async {
      final Directory dir = await Directory.systemTemp.createTemp('template_test');
      addTearDown(() => dir.delete(recursive: true));
      await File('${dir.path}/page.html').writeAsString("@component('layout.html', { title: name })<p>{{.name}}</p>@end");
      await File('${dir.path}/layout.html').writeAsString(r'<title>{{ title }}</title>{{ $slots.main }}');
      final Renderer page = await r.loadFiles(<String>['${dir.path}/page.html', '${dir.path}/layout.html']);
      expect(page.render(<String, Object?>{'name': '<A>'}), '<title>&lt;A&gt;</title><p>&lt;A&gt;</p>');
    });
  });

  // Dart only
  group('views of a folder', () {
    late Registry r;
    setUp(() async {
      final Directory dir = await Directory.systemTemp.createTemp('template_test');
      addTearDown(() => dir.delete(recursive: true));
      for (final MapEntry<String, String> e in <String, String>{
        'views/layout.html': '<title>{{ title }}</title>{{ appName }}{{block "content" .}}none{{end}}',
        'views/posts/index.html': '{{define "content"}}<p>{{.name}}</p>{{end}}{{template "layout" .}}',
        'views/posts/other.html': '{{define "content"}}other{{end}}{{template "layout" .}}',
        'views/base.html': "<b>@yield('main')</b>",
        'views/child.html': "@extends('base')\n@section('main')\n@!card({ text: name })\n@end",
        'views/components/card.html': '<i>{{ text }}</i>',
        'views/two.html': 'html',
        'views/two.dox.html': 'dox',
        'views/broken.html': '{{if .a}}',
        'secret.html': 'secret',
      }.entries) {
        final File f = File('${dir.path}/${e.key}');
        await f.parent.create(recursive: true);
        await f.writeAsString(e.value);
      }
      r = Registry(viewsDir: '${dir.path}/views')..addGlobals(<String, Object?>{'appName': 'A&B', 'title': 'T'});
    });

    test('layouts, components and globals', () async {
      final Map<String, Object?> data = <String, Object?>{'name': '<A>'};
      final Renderer index = await r.view('posts/index');
      expect(index.render(data), '<title>T</title>A&amp;B<p>&lt;A&gt;</p>');
      expect((await r.view('posts/other')).render(data), '<title>T</title>A&amp;Bother');
      expect((await r.view('layout')).render(data), '<title>T</title>A&amp;Bnone');
      expect((await r.view('child')).render(data).replaceAll(RegExp(r'\s'), ''), '<b><i>&lt;A&gt;</i></b>');
      expect((await r.view('two')).render(null), 'dox');
      expect(r.view('posts/index'), same(index)); // a plain value from the cache
      // also in what is loaded already, and the data wins
      r.addGlobals(<String, Object?>{'appName': 'C'});
      expect(index.render(<String, Object?>{'name': 'x', 'title': 'U'}), '<title>U</title>C<p>x</p>');
      expect(r.loadString('{{ appName }}').render(null), 'C');
    });

    test('errors', () async {
      for (final String name in <String>['none', '../secret', 'broken', '/etc/hosts']) {
        final Renderer found = await r.view(name);
        expect(() => found.render(null), throwsA(isA<TemplateException>()), reason: name);
      }
      expect(() => r.addGlobals(<String, Object?>{'_c': 1}), throwsA(isA<TemplateException>()));
      expect(() => r.addGlobals(<String, Object?>{'f': () => 1}), throwsA(isA<TemplateException>()));
    });
  });
}
