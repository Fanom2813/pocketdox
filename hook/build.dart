import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

/// Builds the native library: the JavaScript engine, the memory shared by the isolates and the Dashboard files.
Future<void> main(List<String> args) {
  return build(args, (BuildInput input, BuildOutputBuilder output) async {
    if (!input.config.buildCodeAssets) return;
    final OS os = input.config.code.targetOS;
    final File ui = await _packDashboard(input, output, asHeader: os == OS.windows);
    await CBuilder.library(
      name: 'pocketdox',
      assetName: 'src/native/bindings.dart',
      sources: <String>['native/pd_js.c', 'native/pd_shared.c', 'native/pd_logs.c', 'native/pd_ui.c'],
      // (not in `includes`: the hook would see its own output as a changed input and run again every time)
      includes: <String>['native'],
      defines: <String, String?>{'PD_UI_BIN': '"${ui.path.replaceAll(r'\', '/')}"'},
      std: 'c11',
      // (-O3 and no PLT calls: the interpreter loop of QuickJS is about 10% faster than with -O2)
      optimizationLevel: OptimizationLevel.o3,
      flags: <String>['-fno-plt', '-fno-semantic-interposition', if (os != OS.windows) '-fomit-frame-pointer'],
      libraries: <String>[if (os == OS.linux) ...<String>['m', 'pthread']],
    ).run(input: input, output: output);
  });
}

/// Writes ui/dist as one file, each entry compressed with gzip. All numbers are 4 bytes, little endian:
/// the size of everything, the number of entries, then for each entry the sizes of the name, of the content
/// and of the compressed content, the name and the compressed content.
Future<File> _packDashboard(BuildInput input, BuildOutputBuilder output, {required bool asHeader}) async {
  final Directory dist = Directory.fromUri(input.packageRoot.resolve('ui/dist/'));
  final List<File> files = <File>[
    if (dist.existsSync())
      for (final File f in dist.listSync(recursive: true).whereType<File>())
        if (!f.path.endsWith('.DS_Store')) f,
  ]..sort((File a, File b) => a.path.compareTo(b.path));

  final GZipCodec gzip = GZipCodec(level: 9);
  final BytesBuilder out = BytesBuilder(copy: false);
  void number(int n) => out.add(Uint8List(4)..buffer.asByteData().setUint32(0, n, Endian.little));
  number(files.length);
  for (final File f in files) {
    final List<int> name = utf8.encode(f.path.substring(dist.path.length).replaceAll(r'\', '/'));
    final Uint8List raw = f.readAsBytesSync();
    final List<int> small = gzip.encode(raw);
    number(name.length);
    number(raw.length);
    number(small.length);
    out
      ..add(name)
      ..add(small);
  }
  final Uint8List body = out.takeBytes();
  number(body.length + 4);
  out.add(body);
  final Uint8List all = out.takeBytes();

  output.dependencies.addAll(<Uri>[dist.uri, for (final File f in files) f.uri]);
  final Directory dir = Directory.fromUri(input.outputDirectory.resolve('ui/'))..createSync(recursive: true);
  if (!asHeader) return File.fromUri(dir.uri.resolve('ui.bin'))..writeAsBytesSync(all);

  final Uint8List padded = Uint8List((all.length + 7) ~/ 8 * 8)..setAll(0, all);
  final Uint64List words = padded.buffer.asUint64List();
  return File.fromUri(dir.uri.resolve('pd_ui_data.h'))..writeAsStringSync(
    'static const unsigned long long pd_ui_data[] = {\n'
    '${words.map((int w) => '0x${BigInt.from(w).toUnsigned(64).toRadixString(16)}ULL').join(',\n')}\n};\n',
  );
}
