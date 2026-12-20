// Ported from: tools/template/renderer_test.go
import 'package:pocketdox/src/tools/template/registry.dart';
import 'package:pocketdox/src/tools/template/renderer.dart';
import 'package:test/test.dart';

void main() {
  group('RendererRender', () {
    // Go: html/template with Option("missingkey=error"); the Go struct data is a map here
    ParsedTemplate tpl() => ParsedTemplate('', <String, Function>{})..parse('', 'Hello {{.Name}}!');

    final List<(String, Renderer, Object?, bool, String)> scenarios = <(String, Renderer, Object?, bool, String)>[
      ('with nil template', Renderer(), null, true, ''),
      ('with parse error', Renderer(template: tpl(), parseError: const TemplateException('test')), null, true, ''),
      ('with execute error', Renderer(template: tpl()), null, true, ''),
      ('no error', Renderer(template: tpl()), <String, Object?>{'Name': 'world'}, false, 'Hello world!'),
    ];

    for (final (String name, Renderer renderer, Object? data, bool expectedHasErr, String expectedResult) in scenarios) {
      test(name, () {
        String result = '';
        bool hasErr = false;
        try {
          result = renderer.render(data);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectedHasErr);
        expect(result, expectedResult);
      });
    }
  });
}
