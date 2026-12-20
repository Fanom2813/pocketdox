// Ported from: plugins/ghupdate/ghupdate_test.go
// Ported from: plugins/ghupdate/release_test.go
//
// compareVersions is the same function as in plugins/update. The whole update is not tested in Go.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:pocketdox/src/cmd/command.dart';
import 'package:pocketdox/src/plugins/ghupdate/ghupdate.dart';
import 'package:pocketdox/src/plugins/update/updater.dart';
import 'package:test/test.dart';

import '../../support/test_app.dart';

void main() {
  test('findAssetBySuffix', () {
    final Release r = githubRelease(<String, Object?>{
      'assets': <Object?>[
        for (final int i in <int>[1, 2, 22, 3]) <String, Object?>{'name': 'test$i.zip', 'browser_download_url': 'u$i'},
      ],
    }, 'x');
    expect(r.file('2.zip').url, 'u2');
    expect(() => r.file('4.zip'), throwsException);
  });

  group('update', skip: Platform.isWindows ? 'needs the zip command' : null, () {
    late TestApp app;
    late Directory root;
    late HttpServer server;
    late String tag, digest, program;

    setUp(() async {
      app = await newTestApp();
      root = await Directory.systemTemp.createTemp('pd_update');
      // the installed program and the new one
      for (final (String dir, String text) in <(String, String)>[('installed', 'old'), ('release', 'new')]) {
        File(p.join(root.path, dir, 'bin', 'app'))
          ..createSync(recursive: true)
          ..writeAsStringSync(text);
        File(p.join(root.path, dir, 'lib', '$text.so'))
          ..createSync(recursive: true)
          ..writeAsStringSync(text);
        await Process.run('chmod', <String>['755', p.join(root.path, dir, 'bin', 'app')]);
      }
      program = p.join(root.path, 'installed', 'bin', 'app');
      final String zip = p.join(root.path, 'a.zip');
      final ProcessResult r = await Process.run('zip', <String>[
        '-qr', zip, 'bin', 'lib', //
      ], workingDirectory: p.join(root.path, 'release'));
      expect(r.exitCode, 0);
      final List<int> bytes = File(zip).readAsBytesSync();
      tag = 'v2.0.0';
      digest = 'sha256:${sha256.convert(bytes)}';
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((HttpRequest req) {
        if (req.uri.path == '/repos/me/mine/releases/latest') {
          req.response.write(
            jsonEncode(<String, Object?>{
              'tag_name': tag,
              'body': 'notes',
              'assets': <Object?>[
                <String, Object?>{
                  'name': 'app${archiveSuffix()}',
                  'browser_download_url': 'http://127.0.0.1:${server.port}/a.zip',
                  'digest': digest,
                },
              ],
            }),
          );
        } else {
          req.response.add(bytes);
        }
        req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      await app.cleanup();
      await root.delete(recursive: true);
    });

    Future<void> run(List<String> args) async {
      final Command rootCmd = Command(use: 'app', version: '1.0.0');
      registerGithubUpdateCmd(
        app,
        rootCmd,
        GithubUpdateConfig(
          owner: 'me',
          repo: 'mine',
          archiveExecutable: 'app',
          baseURL: 'http://127.0.0.1:${server.port}/',
          program: program,
        ),
      );
      await rootCmd.execute(<String>['update', ...args]);
    }

    /// All files of the installed program with their content.
    Map<String, String> installed() => <String, String>{
      for (final File f in Directory(p.join(root.path, 'installed')).listSync(recursive: true).whereType<File>())
        p.relative(f.path, from: p.join(root.path, 'installed')): f.readAsStringSync(),
    };
    const Map<String, String> before = <String, String>{'bin/app': 'old', 'lib/old.so': 'old'};

    test('replaces the program and its libraries after a backup', () async {
      await run(const <String>[]);
      expect(installed(), <String, String>{'bin/app': 'new', 'lib/new.so': 'new'});
      expect(File(program).statSync().mode & 0x49, 0x49, reason: 'it must stay executable');
      expect(File(p.join(app.dataDir(), 'backups', '@update_v2.0.0.zip')).existsSync(), isTrue);
    });

    test('does nothing with the latest version', () async {
      tag = 'v1.0.0';
      await run(const <String>[]);
      expect(installed(), before);
    });

    test('refuses a file with a wrong checksum', () async {
      digest = 'sha256:${'0' * 64}';
      await expectLater(run(const <String>['--backup=false']), throwsException);
      expect(installed(), before);
    });

    test('restores the program when a part cannot be replaced', () async {
      // nothing can be renamed in this directory, so the second part (lib) fails
      final String dir = p.join(root.path, 'installed');
      await Process.run('chmod', <String>['555', dir]);
      addTearDown(() => Process.run('chmod', <String>['755', dir]));
      await expectLater(run(const <String>['--backup=false']), throwsException);
      expect(installed(), before);
      expect(Directory(p.join(app.dataDir(), 'backups')).existsSync(), isFalse);
    });
  });
}
