// Dart only: the entry point that the Dox CLI expects. `dox s` starts it, and `dox build` makes build/bundle of it.
// It is bin/pocketdox.dart with `serve` as its default command.
import 'package:pocketdox/src/base_main.dart';

void main(List<String> args) => runPocketBase(args.isEmpty ? const <String>['serve'] : args);
