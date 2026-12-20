// Ported from: pocketbase.go
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:pocketdox/src/serve.dart';
import 'cmd/command.dart';
import 'cmd/serve.dart';
import 'cmd/superuser.dart';
import 'core/base.dart';
import 'core/errors.dart';
import 'core/events.dart';
import 'core/shared_state.dart';
import 'tools/osutils/osutils.dart';

/// Version of PocketDox. The first part is the version of PocketBase it is compatible with.
const String version = '0.43.3-pocketdox.0';

/// PocketBase defines a PocketBase app launcher.
///
/// It is a [BaseApp], so all of the app methods can be called on it.
class PocketBase extends BaseApp {
  PocketBase._(super.config, this.rootCmd, this.args, {required this.hideStartBanner});

  /// Creates a new PocketBase instance with the flags in [args].
  ///
  /// Note that the application will not be initialized/bootstrapped yet,
  /// aka. DB connections, migrations, app settings, etc. will not be accessible.
  /// Everything will be initialized when [start] is executed.
  factory PocketBase(
    List<String> args, {
    bool hideStartBanner = false,
    bool? defaultDev,
    String defaultDataDir = '',
    String defaultEncryptionEnv = '',
  }) {
    final String name = p.basenameWithoutExtension(isProbablyGoRun() ? 'pocketdox' : Platform.executable);
    final Command rootCmd = Command(
      use: name,
      short: '$name CLI',
      version: version,
      // (they can belong to a command that a plugin adds later)
      ignoreUnknownFlags: true,
    );
    rootCmd.persistentFlags
      ..stringVar(
        'dir',
        defaultDataDir == '' ? p.join(baseDir(), 'pb_data') : defaultDataDir,
        'the PocketBase data directory',
      )
      ..stringVar(
        'encryptionEnv',
        defaultEncryptionEnv,
        'the env variable whose value of 32 characters will be used \nas encryption key for the app settings (default none)',
      )
      ..boolVar(
        'dev',
        defaultDev ?? isProbablyGoRun(),
        'enable dev mode, aka. printing logs and sql statements to the console',
      )
      ..intVar('queryTimeout', 30, 'the default SELECT queries timeout in seconds');

    // parse base flags
    // (errors are ignored, since the full flags parsing happens on execute)
    parseFlagsEarly(rootCmd, args);

    return PocketBase._(
      BaseAppConfig(
        dataDir: rootCmd.persistentFlags.getString('dir'),
        encryptionEnv: rootCmd.persistentFlags.getString('encryptionEnv'),
        isDev: rootCmd.persistentFlags.getBool('dev'),
        queryTimeout: Duration(seconds: rootCmd.persistentFlags.getInt('queryTimeout')),
      ),
      rootCmd,
      args,
      hideStartBanner: hideStartBanner,
    );
  }

  /// RootCmd is the main console command
  final Command rootCmd;
  final List<String> args;
  final bool hideStartBanner;

  /// Start starts the application, aka. registers the default system
  /// commands (serve, superuser, version) and executes [rootCmd].
  ///
  /// [setup] adds the hooks, routes and plugins. It runs once for every isolate of the server, with the app of
  /// that isolate, so it must be a top level or static function (or a closure with only plain values).
  Future<void> start({AppSetup? setup}) async {
    // for the restart after a restored backup
    processArguments = <String>[if (isProbablyGoRun()) Platform.script.toFilePath(), ...args];
    rootCmd
      ..addCommand(newSuperuserCommand(this))
      ..addCommand(newServeCommand(this, showStartBanner: !hideStartBanner, setup: setup));
    Object? error;
    try {
      await setup?.call(this);
      if (!_skipBootstrap()) await bootstrap();
      await rootCmd.execute(args);
    } on Exception catch (err) {
      error = err;
    }

    // trigger cleanups
    await onTerminate().trigger(TerminateEvent()..app = this, (TerminateEvent e) => e.app.clearBootstrap());
    if (error != null) _logFatal(error);
    await stdout.flush();
    exit(error == null ? 0 : 1);
  }

  /// skipBootstrap eagerly checks if the app should skip the bootstrap process:
  /// - already bootstrapped
  /// - is unknown command
  /// - is the default help command
  /// - is the default version command
  ///
  /// https://ganigeorgiev.com/pocketbase/discussions/404
  /// https://ganigeorgiev.com/pocketbase/discussions/1267
  bool _skipBootstrap() {
    if (isBootstrapped()) return true;
    final Command cmd;
    try {
      cmd = rootCmd.find(args);
    } on AppError {
      return true; // unknown command
    }
    if (cmd.run == null) return true;
    const Set<String> flags = <String>{'-h', '--help', '-v', '--version'};
    for (final String arg in args) {
      if (!flags.contains(arg)) continue;
      // ensure that there is no user defined flag with the same name/shorthand
      final String name = arg.replaceFirst(RegExp('^-+'), '');
      if (!cmd.flags.all.any((Flag f) => f.name == name || f.shorthand == name)) return true;
    }
    return false;
  }
}

/// Sets the known flags of [rootCmd] from [args], for the options that are needed before a command runs.
void parseFlagsEarly(Command rootCmd, List<String> args) {
  try {
    rootCmd.parseFlags(args);
  } on AppError {
    // it is reported later
  }
  // (a slice flag starts again with the next parsing)
  for (final Flag f in rootCmd.persistentFlags.all) {
    f.changed = false;
  }
}

/// The directory for pb_data, pb_hooks and pb_public: the one of the program. A bundle of `dart build cli` has
/// the program in bin/ and its libraries in lib/, so there it is the directory of the bundle.
String baseDir() {
  if (isProbablyGoRun()) return Directory.current.path;
  final String dir = p.dirname(p.absolute(Platform.executable));
  if (p.basename(dir) == 'bin' && Directory(p.join(dir, '..', 'lib')).existsSync()) return p.dirname(dir);
  return dir;
}

void _logFatal(Object err) {
  String two(int n) => '$n'.padLeft(2, '0');
  final DateTime d = DateTime.now();
  stderr.writeln(
    '${d.year}/${two(d.month)}/${two(d.day)} ${two(d.hour)}:${two(d.minute)}:${two(d.second)} $err',
  );
}
