// Dart only: completeJson against what Go's encoding/json/v2 keeps of a cut text (the output of Go 1.27).
import 'package:pocketdox/src/tools/types/json_raw.dart';
import 'package:test/test.dart';

void main() {
  const Map<String, String> scenarios = <String, String>{
    r'{"a":1,"c":"abc"': '{"a":1,"c":"abc"}',
    r'{"a":1,"c":"ab': '{"a":1,"c":null}',
    r'{"a":1,"c":123': '{"a":1,"c":123}',
    r'{"a":1,"c":tr': '{"a":1,"c":null}',
    r'{"a":1,"c":true': '{"a":1,"c":true}',
    r'{"a":1,"c":{"x":1,"y":"q': '{"a":1,"c":{"x":1,"y":null}}',
    r'{"a":1,"c":{"x":1}': '{"a":1,"c":{"x":1}}',
    r'{"a":1,"c":[1,2,"z': '{"a":1,"c":[1,2,null]}',
    r'{"a":1,"c":[1,{"k":[5,"u': '{"a":1,"c":[1,{"k":[5,null]}]}',
    r'{"a":1,"c":': '{"a":1,"c":null}',
    r'{"a":1,"c': '{"a":1}',
    r'{"a":1,"c"': '{"a":1}',
    r'{"a":1,': '{"a":1}',
    r'{"a":1,"c":{': '{"a":1,"c":{}}',
    r'{"a":1,"c":[': '{"a":1,"c":[null]}',
    r'{"a":"x\"},{","c":"\': r'{"a":"x\"},{","c":null}',
    r'{': '{}',
  };
  scenarios.forEach((String cut, String expected) => test(cut, () => expect(completeJson(cut), expected)));

  test('every cut of a text gives valid JSON', () {
    const String text = r'{"a":{"b":[1,-2.5e3,{"c":null}],"d":"q\"\u00e9,:"},"e":[[],{}],"f":false}';
    for (int i = 1; i <= text.length; i++) {
      expect(isValidJson(completeJson(text.substring(0, i))), isTrue, reason: text.substring(0, i));
    }
  });
}
