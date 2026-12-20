// Ported from: tools/osutils/cmd.go
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../errors.dart';
import '../validation/is.dart' as validation;

/// LaunchURL attempts to open the provided url in the user's default browser.
///
/// It is platform dependent and it uses:
///   - "open" on macOS
///   - "rundll32" on Windows
///   - "xdg-open" on everything else (Linux, FreeBSD, etc.)
Future<void> launchURL(String url) async {
  if (!validation.isURL(url)) throw const MessageException('must be a valid URL');
  final (String command, List<String> args) = switch (Platform.operatingSystem) {
    'macos' => ('open', <String>[url]),
    'windows' => ('rundll32', <String>['url.dll,FileProtocolHandler', url]),
    _ => ('xdg-open', <String>[url]),
  };
  await Process.start(command, args, mode: ProcessStartMode.detached);
}

/// YesNoPrompt performs a console prompt that asks the user for Yes/No answer.
///
/// If the user just press Enter (aka. doesn't type anything) it returns the fallback value.
///
/// [stdin] replaces the input of the process.
Future<bool> yesNoPrompt(String message, bool fallback, {Stream<List<int>>? stdin}) async {
  final String options = fallback ? 'Y/n' : 'y/N';
  final StreamIterator<String> lines = StreamIterator<String>(
    (stdin ?? _stdin).transform(utf8.decoder).transform(const LineSplitter()),
  );
  try {
    while (true) {
      stderr.write('$message ($options) ');
      final String line = await lines.moveNext() ? lines.current.trim().toLowerCase() : '';
      switch (line) {
        case '':
          return fallback;
        case 'y' || 'yes':
          return true;
        case 'n' || 'no':
          return false;
      }
    }
  } finally {
    await lines.cancel();
  }
}

/// The process input can be listened to only once, so a second prompt needs a
/// broadcast stream.
final Stream<List<int>> _stdin = stdin.asBroadcastStream();
