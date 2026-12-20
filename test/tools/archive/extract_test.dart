// Ported from: tools/archive/extract_test.go
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:pocketdox/src/tools/archive/create.dart';
import 'package:pocketdox/src/tools/archive/extract.dart';
import 'package:test/test.dart';

import 'test_dir.dart';

void main() {
  test('ExtractFailure', () async {
    final Directory testDir = await createTestDir();
    addTearDown(() => testDir.delete(recursive: true));

    final Directory tmp = await Directory.systemTemp.createTemp('pb_zip_extract_fail');
    addTearDown(() => tmp.delete(recursive: true));

    final String missingZipPath = p.join(tmp.path, 'pb_missing_test.zip');
    final String extractedPath = p.join(tmp.path, 'pb_zip_extract');

    await expectLater(extract(missingZipPath, extractedPath), throwsA(anything), reason: 'Expected Extract to fail due to missing zipPath');

    expect(await Directory(extractedPath).exists(), isFalse, reason: 'Expected "$extractedPath" to not be created');
  });

  test('ExtractSuccess', () async {
    final Directory testDir = await createTestDir();
    addTearDown(() => testDir.delete(recursive: true));

    final Directory tmp = await Directory.systemTemp.createTemp('pb_zip_extract_ok');
    addTearDown(() => tmp.delete(recursive: true));

    final String zipPath = p.join(tmp.path, 'pb_test.zip');
    final String extractedPath = p.join(tmp.path, 'pb_zip_extract');

    // zip testDir content (with exclude)
    await create(testDir.path, zipPath, <String>['a/b/c', 'test2', 'sub2']);

    await extract(zipPath, extractedPath);

    final List<String> availableFiles = <String>[];
    await for (final FileSystemEntity e in Directory(extractedPath).list(recursive: true, followLinks: false)) {
      if (e is Directory) {
        continue;
      }
      availableFiles.add(e.path);
    }

    // (note: symbolic links and other regular files should be missing)
    final List<String> expectedFiles = <String>[
      p.join(extractedPath, 'test'),
      p.join(extractedPath, 'a/test'),
      p.join(extractedPath, 'a/b/sub1'),
    ];

    expect(availableFiles.length, expectedFiles.length, reason: 'Expected \n$expectedFiles, \ngot \n$availableFiles');

    for (final String expected in expectedFiles) {
      expect(availableFiles.contains(expected), isTrue, reason: 'Missing file "$expected" in \n$availableFiles');
    }
  });

  test('the content of a link is not read', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('pb_zip_extract_link');
    addTearDown(() => tmp.delete(recursive: true));
    final ArchiveFile link = ArchiveFile.string('link', 'x' * 1000)..mode = 0xA1FF;
    final ArchiveFile file = ArchiveFile.string('ok', 'ok')..mode = 0x8180;
    final List<int> zip = ZipEncoder().encodeBytes(Archive()..add(link)..add(file));
    // with broken content, reading the link would fail
    final int content = 30 + 'link'.length;
    zip.fillRange(content, content + 5, 0xFF);
    await File('${tmp.path}/a.zip').writeAsBytes(zip);

    await extract('${tmp.path}/a.zip', '${tmp.path}/out');
    expect(await Directory('${tmp.path}/out').list().map((FileSystemEntity e) => p.basename(e.path)).toList(), <String>['ok']);
    expect(await File('${tmp.path}/out/ok').readAsString(), 'ok');
  });

  test('broken zips', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('pb_zip_extract_broken');
    addTearDown(() => tmp.delete(recursive: true));
    final List<int> zip = ZipEncoder().encodeBytes(Archive()..add(ArchiveFile.string('a', 'hello')..compression = CompressionType.none));
    final List<int> outside = ZipEncoder().encodeBytes(Archive()..add(ArchiveFile.string('../evil', 'x')));
    for (final (String name, List<int> bytes) in <(String, List<int>)>[
      ('checksum', zip.toList()..[31] = 0x21),
      ('cut', zip.sublist(0, 40)),
      ('not a zip', <int>[1, 2, 3]),
      ('outside', outside),
    ]) {
      await File('${tmp.path}/a.zip').writeAsBytes(bytes);
      await expectLater(extract('${tmp.path}/a.zip', '${tmp.path}/out'), throwsA(anything), reason: name);
    }
    expect(await File('${tmp.path}/evil').exists(), isFalse);
  });
}
