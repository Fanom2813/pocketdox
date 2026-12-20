// Ported from: tools/template/renderer_test.go
import 'package:dox_view/dox_view.dart';
import 'package:pocketdox/src/tools/template/registry.dart';
import 'package:test/test.dart';

void main() {
  group('RendererRender', () {
    ViewEngine tpl(String text) => ViewEngine(MemoryTemplateLoader(<String, String>{'': text}));

    final List<(String, Renderer, Object?, bool, String)> scenarios = <(String, Renderer, Object?, bool, String)>[
      ('with nil template', Renderer(), null, true, ''),
      ('with parse error', Renderer(template: tpl(''), parseError: const TemplateException('test')), null, true, ''),
      ('with execute error', Renderer(template: tpl('{{ _.Name }}')), null, true, ''),
      ('no error', Renderer(template: tpl('Hello {{ _.Name }}!')), <String, Object?>{'Name': 'world'}, false, 'Hello world!'),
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
