// Dart only: the versions that tell the isolates of a server about a change of the settings or collections.
import 'dart:isolate';

import 'package:pocketdox/src/core/shared_state.dart';
import 'package:test/test.dart';

void main() {
  test('SharedVersion sees a change before its first use', () {
    // one object per isolate in the real server
    final SharedVersion a = SharedVersion(SharedSlots('test').settings);
    final SharedVersion b = SharedVersion(SharedSlots('test').settings);

    a.bump();

    expect(a.takeChange(), isFalse, reason: 'the isolate with the change already has it');
    expect(b.takeChange(), isTrue, reason: 'the other isolate must reload');
    expect(b.takeChange(), isFalse);
    expect(b.current, a.current);
  });

  test('processArguments are the same in every isolate', () async {
    processArguments = <String>['serve', '--dir', 'a "b"'];
    expect(await Isolate.run(() => processArguments), <String>['serve', '--dir', 'a "b"']);
  });

  test('SharedVersion.bump does not hide a change of another isolate', () {
    final SharedVersion a = SharedVersion(SharedSlots('test').settings);
    final SharedVersion b = SharedVersion(SharedSlots('test').settings);

    b.bump();
    a.bump();

    expect(a.takeChange(), isTrue);
    expect(b.takeChange(), isTrue);
    expect(b.current, a.current);
  });
}
