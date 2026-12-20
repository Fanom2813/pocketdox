// Ported from: tools/osutils/run_test.go
//
// The Go test swaps os.Args and the private runDirs table to check the detection
// of `go run` binaries. The Dart isProbablyGoRun checks the running executable
// (`dart run` / `dart test`), which cannot be swapped: the table cases are Go-only.
// Under `dart test` the program is started from source, so it is true.
import 'package:pocketdox/src/tools/osutils/run.dart';
import 'package:test/test.dart';

void main() {
  test('IsProbablyGoRun', () {
    expect(isProbablyGoRun(), isTrue);
  });
}
