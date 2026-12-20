// Ported from: tools/router/unmarshal_request_data_test.go
//
// Go also fills structs by reflection (struct tags `form`/`query`/`json`, pointers,
// embedded structs, time.Time, encoding.TextUnmarshaler, prefixes and the
// "non-pointer struct"/"invalid struct value" error cases). Dart has no reflection and
// unmarshalRequestData only returns the map, so only the map scenarios are ported:
// "*map[string]any". The struct scenarios (valid pointer struct, non-pointer struct,
// invalid struct uint/int/bool/time/TextUnmarshaler values, custom tag, custom prefix,
// unexported fields) and the unsupported dst types ("*map[string][]string" etc.) are
// Go-only.
import 'package:pocketdox/src/tools/router/unmarshal_request_data.dart';
import 'package:pocketdox/src/tools/types/json_raw.dart';
import 'package:test/test.dart';

void main() {
  test('UnmarshalRequestData *map[string]any', () {
    final Map<String, List<Object>> mapData = <String, List<Object>>{
      'number1': <Object>['1'],
      'number2': <Object>['2', '3'],
      'number3': <Object>['2.1', '-3.4'],
      'number4': <Object>['0', '-0', '0.0001'],
      'string0': <Object>[''],
      'string1': <Object>['a'],
      'string2': <Object>['b', 'c'],
      'string3': <Object>[
        '0.0',
        '-0.0',
        '000.1',
        '000001',
        '-000001',
        '1.6E-35',
        '-1.6E-35',
        '10e100',
        '1_000_000',
        '1.000.000',
        ' 123 ',
        '0b1',
        '0xFF',
        '1234A',
        'Infinity',
        '-Infinity',
        'undefined',
        'null',
      ],
      'bool1': <Object>['true'],
      'bool2': <Object>['true', 'false'],
      'mixed': <Object>['true', '123', 'test'],
      '@jsonPayload': <Object>['{"json_a":null,"json_b":123}', '{"json_c":[1,2,3]}'],
    };

    const String expected =
        '{"bool1":true,"bool2":[true,false],"json_a":null,"json_b":123,"json_c":[1,2,3],"mixed":[true,123,"test"],"number1":1,"number2":[2,3],"number3":[2.1,-3.4],"number4":[0,-0,0.0001],"string0":"","string1":"a","string2":["b","c"],"string3":["0.0","-0.0","000.1","000001","-000001","1.6E-35","-1.6E-35","10e100","1_000_000","1.000.000"," 123 ","0b1","0xFF","1234A","Infinity","-Infinity","undefined","null"]}';

    final Map<String, Object?> result = unmarshalRequestData(mapData);

    // (Dart writes the same number as -0.0)
    expect(encodeJson(result).replaceAll(',-0.0,', ',-0,'), expected);
  });
}
