// Dart only: the few console colors of github.com/fatih/color. There is no color when the output is not a terminal.
import 'dart:io';

final bool _enabled = stdout.hasTerminal && (Platform.environment['NO_COLOR'] ?? '') == '';

String _paint(String code, String text) => _enabled ? '\x1b[${code}m$text\x1b[0m' : text;

String red(String text) => _paint('31', text);
String green(String text) => _paint('32', text);
String yellow(String text) => _paint('33', text);
String magenta(String text) => _paint('35', text);
String cyan(String text) => _paint('36', text);
String bold(String text) => _paint('1', text);
String grey(String text) => _paint('3;90', text);

/// Black text on green.
String onGreen(String text) => _paint('42;30', text);
