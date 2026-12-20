// Dart only: what update.go and ghupdate.go have in common. In Go both files have their own copy.
//
// Differences from Go: a program built with `dart build cli` is a directory with bin/ and lib/ (the native
// libraries), and both parts are replaced together. The backup is made before that, so a failed one changes nothing.
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../cmd/command.dart';
import '../../core/base.dart';
import '../../core/errors.dart';
import '../../tools/archive/extract.dart';
import '../../tools/color.dart';
import '../../tools/osutils/osutils.dart';
import '../../tools/security/security.dart' show pseudorandomString;

/// The latest release of a source.
class Release {
  const Release({required this.tag, required this.file, this.notes = ''});

  final String tag;

  /// Finds the file with the program for a platform, eg. "_linux_amd64.zip". Throws when there is none.
  final ReleaseFile Function(String suffix) file;

  final String notes;
}

class ReleaseFile {
  const ReleaseFile(this.name, this.url, {this.sha256 = ''});

  final String name;
  final String url;

  /// The checksum, when the source gives one.
  final String sha256;
}

/// Makes the "update" command.
///
/// [program] is the file to replace, by default the one that runs.
Command newUpdateCommand(
  BaseApp app, {
  required String currentVersion,
  required String archiveExecutable,
  required Future<Release> Function() fetchLatestRelease,
  required HttpClient httpClient,
  String? program,
}) {
  final Command command = Command(
    use: 'update',
    short: 'Automatically updates the current app executable with the latest available version',
    run: (Command c, List<String> args) async {
      bool needConfirm = false;
      if (await File('/.dockerenv').exists()) {
        needConfirm = true;
        stdout
          ..writeln(yellow('NB! It seems that you are in a Docker container.'))
          ..writeln(
            yellow(
              'The update command may not work as expected in this context because usually the version of the app is managed by the container image itself.',
            ),
          );
      } else if (await File('/etc/NIXOS').exists()) {
        needConfirm = true;
        stdout
          ..writeln(yellow('NB! It seems that you are in a NixOS.'))
          ..writeln(
            yellow(
              'Due to the non-standard filesystem implementation of the environment, the update command may not work as expected.',
            ),
          );
      }
      if (needConfirm && !await yesNoPrompt('Do you want to proceed with the update?', false)) {
        stdout.writeln('The command has been cancelled.');
        return;
      }

      await _update(
        app,
        currentVersion: currentVersion,
        archiveExecutable: archiveExecutable,
        fetchLatestRelease: fetchLatestRelease,
        httpClient: httpClient,
        program: program,
        withBackup: c.persistentFlags.getBool('backup'),
      );
    },
  );
  command.persistentFlags.boolVar('backup', true, 'Creates a pb_data backup at the end of the update process');
  return command;
}

Future<void> _update(
  BaseApp app, {
  required String currentVersion,
  required String archiveExecutable,
  required Future<Release> Function() fetchLatestRelease,
  required HttpClient httpClient,
  required String? program,
  required bool withBackup,
}) async {
  if (program == null && isProbablyGoRun()) {
    throw const AppError('only a built program can be updated, not one that runs with `dart run`');
  }

  stdout.writeln(yellow('Fetching release information...'));
  final Release latest = await fetchLatestRelease();
  if (compareVersions(_withoutV(currentVersion), _withoutV(latest.tag)) <= 0) {
    stdout.writeln(green('You already have the latest version $currentVersion.'));
    return;
  }

  final String suffix = archiveSuffix();
  if (suffix == '') throw const AppError('unsupported platform');
  final ReleaseFile file = latest.file(suffix);

  final Directory dir = Directory(p.join(app.dataDir(), localTempDirName, 'update_${pseudorandomString(8)}'));
  await dir.create(recursive: true);
  try {
    stdout.writeln(yellow('Downloading ${file.name}...'));
    final String zip = p.join(dir.path, 'release.zip');
    await _downloadFile(httpClient, file, zip);

    stdout.writeln(yellow('Extracting ${file.name}...'));
    final String extracted = p.join(dir.path, 'extracted');
    await extract(zip, extracted);
    final List<(String, String)> parts = await _findParts(
      extracted,
      archiveExecutable,
      program ?? Platform.resolvedExecutable,
    );

    if (withBackup) {
      stdout.writeln(yellow('Creating pb_data backup...'));
      await app.createBackup('@update_${latest.tag}.zip');
    }

    stdout.writeln(yellow('Replacing the executable...'));
    await _replace(parts);
  } finally {
    await dir.delete(recursive: true);
  }

  // print the release notes (if any)
  final String notes = latest.notes.trim();
  if (notes != '') stdout.writeln('\n${cyan('${latest.tag} release notes:')}\n${cyan(notes)}\n');
  stdout.writeln(
    '${grey('---')}\n\n${green('Update completed successfully! You can start the executable as usual.')}\n',
  );
}

String _withoutV(String version) => version.startsWith('v') ? version.substring(1) : version;

/// The new and the current path of everything that has to be replaced.
Future<List<(String, String)>> _findParts(String extracted, String name, String program) async {
  for (final String root in <String>[extracted, p.join(extracted, 'bundle')]) {
    for (final String file in <String>[name, '$name.exe']) {
      final String inBin = p.join(root, 'bin', file);
      if (await File(inBin).exists()) {
        final String bin = p.dirname(program);
        if (p.basename(bin) != 'bin') {
          throw AppError('the release has a bin and a lib directory, but the current program is not in a "bin" directory: $program');
        }
        final String lib = p.join(root, 'lib');
        return <(String, String)>[
          (inBin, program),
          if (await Directory(lib).exists()) (lib, p.join(p.dirname(bin), 'lib')),
        ];
      }
      final String single = p.join(root, file);
      if (await File(single).exists()) return <(String, String)>[(single, program)];
    }
  }
  throw AppError('the executable in the extracted path is missing or it is inaccessible: $name');
}

/// Moves the new parts to their place. After an error everything is as it was.
Future<void> _replace(List<(String, String)> parts) async {
  final List<Future<void> Function()> undo = <Future<void> Function()>[];
  try {
    for (final (String fresh, String current) in parts) {
      final String old = '$current.old';
      await _delete(old); // of an earlier update, Windows cannot delete a program that runs
      if (await _type(current) != FileSystemEntityType.notFound) {
        await _move(current, old);
        undo.add(() => _move(old, current));
      }
      await _move(fresh, current);
      undo.add(() => _move(current, fresh));
    }
  } on FileSystemException catch (err) {
    for (final Future<void> Function() step in undo.reversed) {
      await step();
    }
    throw AppError('failed replacing the executable: $err', err);
  }
  for (final (_, String current) in parts) {
    try {
      await _delete('$current.old');
    } on FileSystemException {
      // see above
    }
  }
}

Future<FileSystemEntityType> _type(String path) => FileSystemEntity.type(path, followLinks: false);

Future<void> _move(String from, String to) async => await _type(from) == FileSystemEntityType.directory
    ? await Directory(from).rename(to)
    : await File(from).rename(to);

Future<void> _delete(String path) async {
  if (await _type(path) != FileSystemEntityType.notFound) await File(path).delete(recursive: true);
}

/// Gets a JSON object. Throws for every answer that is not a success.
Future<Map<String, Object?>> fetchReleaseJson(HttpClient client, String url) async {
  final HttpClientResponse res = await (await client.getUrl(Uri.parse(url))).close();
  final String body = await utf8.decodeStream(res);
  if (res.statusCode >= 400) throw AppError('(${res.statusCode}) failed to fetch latest releases:\n$body');
  try {
    if (jsonDecode(body) case final Map<String, Object?> data) return data;
  } on FormatException {
    // see below
  }
  throw const AppError('failed to fetch latest releases: invalid JSON');
}

Future<void> _downloadFile(HttpClient client, ReleaseFile file, String destPath) async {
  final HttpClientResponse res = await (await client.getUrl(Uri.parse(file.url))).close();
  if (res.statusCode >= 400) {
    await res.drain<void>();
    throw AppError('(${res.statusCode}) failed to send download file request');
  }
  await res.pipe(File(destPath).openWrite());
  if (file.sha256 == '') return;
  final Digest got = await sha256.bind(File(destPath).openRead()).first;
  if ('$got' != file.sha256.toLowerCase()) throw AppError('the checksum of ${file.name} is wrong');
}

/// The end of the name of the release file for [abi], or an empty string for a platform without releases.
String archiveSuffix([Abi? abi]) => switch (abi ?? Abi.current()) {
  Abi.linuxX64 => '_linux_amd64.zip',
  Abi.linuxArm64 => '_linux_arm64.zip',
  Abi.linuxArm => '_linux_armv7.zip',
  Abi.macosX64 => '_darwin_amd64.zip',
  Abi.macosArm64 => '_darwin_arm64.zip',
  Abi.windowsX64 => '_windows_amd64.zip',
  Abi.windowsArm64 => '_windows_arm64.zip',
  _ => '',
};

/// Returns 1 when [b] is newer, -1 when [a] is newer and 0 when they are equal.
///
/// Unlike in Go a part like "3-pocketdox" counts as 3 and not as 0, because our versions look like
/// "0.43.3-pocketdox.0".
int compareVersions(String a, String b) {
  List<int> split(String v) => <int>[
    for (final String part in v.split('.')) int.parse('0${RegExp(r'^\d*').stringMatch(part)}'),
  ];
  final List<int> x = split(a), y = split(b);
  for (int i = 0; i < x.length || i < y.length; i++) {
    final int m = i < x.length ? x[i] : 0, n = i < y.length ? y[i] : 0;
    if (m != n) return m < n ? 1 : -1;
  }
  return 0;
}
