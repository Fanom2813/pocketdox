// Dart only: the part of github.com/spf13/cobra and pflag that PocketBase uses. (package:args does not know
// `--automigrate=false`, and hooks can add their own commands with `$app.rootCmd`.)
import 'dart:async';
import 'dart:io';

import '../core/errors.dart';

/// One flag. [value] is a String, an int, a bool or a list of strings, like its default.
class Flag {
  Flag(this.name, this.defaultValue, this.usage, {this.shorthand = ''}) : value = defaultValue;

  final String name;
  final String shorthand;
  final String usage;
  final Object defaultValue;
  Object value;

  /// Whether the command fails without it.
  bool required = false;

  /// Whether it was on the command line.
  bool changed = false;

  String get type => switch (defaultValue) {
    bool() => 'bool',
    int() => 'int',
    List<String>() => 'strings',
    _ => 'string',
  };

  void set(String raw) {
    AppError invalid(String why) => AppError('invalid argument "$raw" for "--$name" flag: $why');
    switch (defaultValue) {
      case bool():
        value = switch (raw) {
          '1' || 't' || 'T' || 'true' || 'TRUE' || 'True' => true,
          '0' || 'f' || 'F' || 'false' || 'FALSE' || 'False' => false,
          _ => throw invalid('must be true or false'),
        };
      case int():
        value = int.tryParse(raw) ?? (throw invalid('strconv.ParseInt: parsing "$raw": invalid syntax'));
      case List<String>():
        value = <String>[if (changed) ...value as List<String>, if (raw != '') ...raw.split(',')];
      default:
        value = raw;
    }
    changed = true;
  }

  String get _left =>
      '  ${shorthand == '' ? '    ' : '-$shorthand, '}--$name${type == 'bool' ? '[=true|false]' : ' $type'}';

  String get _default => switch (defaultValue) {
    false || 0 || '' => '',
    final List<String> v => v.isEmpty ? '' : ' (default [${v.join(',')}])',
    final String v => ' (default "$v")',
    final Object v => ' (default $v)',
  };
}

/// The flags of a command, by name.
class FlagSet {
  final Map<String, Flag> _flags = <String, Flag>{};

  Iterable<Flag> get all => _flags.values;

  Flag add(Flag flag) => _flags[flag.name] = flag;

  Flag stringVar(String name, String defaultValue, String usage, {String shorthand = ''}) =>
      add(Flag(name, defaultValue, usage, shorthand: shorthand));

  Flag boolVar(String name, bool defaultValue, String usage, {String shorthand = ''}) =>
      add(Flag(name, defaultValue, usage, shorthand: shorthand));

  Flag intVar(String name, int defaultValue, String usage, {String shorthand = ''}) =>
      add(Flag(name, defaultValue, usage, shorthand: shorthand));

  Flag stringSliceVar(String name, List<String> defaultValue, String usage, {String shorthand = ''}) =>
      add(Flag(name, defaultValue, usage, shorthand: shorthand));

  Flag? lookup(String name) => _flags[name];

  String getString(String name) => _flags[name]!.value as String;
  bool getBool(String name) => _flags[name]!.value as bool;
  int getInt(String name) => _flags[name]!.value as int;
  List<String> getStringSlice(String name) => _flags[name]!.value as List<String>;
}

typedef RunFunc = FutureOr<void> Function(Command command, List<String> args);

/// A command of the console, with its sub commands.
class Command {
  Command({
    required this.use,
    this.short = '',
    this.long = '',
    this.example = '',
    this.version = '',
    this.hidden = false,
    this.ignoreUnknownFlags = false,
    this.run,
    this.aliases = const <String>[],
  });

  /// The one-line usage: the name and its arguments.
  String use;

  /// The short description in the list of commands.
  String short;

  /// The long description of `--help`.
  String long;
  String example;
  String version;
  bool hidden;
  bool ignoreUnknownFlags;

  /// Other names that can be used in place of the first word of [use].
  List<String> aliases;

  /// The text that is printed when the command is used, eg. which one to use now. It is not in the help then.
  String deprecated = '';

  /// Gives everything after the name to [run], flags too.
  bool disableFlagParsing = false;

  RunFunc? run;

  /// Checks the arguments, before anything runs.
  RunFunc? args;

  /// What runs around [run]. The persistent ones are for the sub commands too, but only the nearest one runs.
  RunFunc? persistentPreRun, preRun, postRun, persistentPostRun;

  /// The flags of only this command.
  final FlagSet flags = FlagSet();

  /// The flags of this command and all its sub commands.
  final FlagSet persistentFlags = FlagSet();

  Command? _parent;
  final List<Command> _commands = <Command>[];

  Command? get parent => _parent;
  Command get root => _parent?.root ?? this;
  List<Command> get commands => List<Command>.unmodifiable(_commands);

  String get name => use.split(' ').first;

  String get commandPath => _parent == null ? name : '${_parent!.commandPath} $name';

  void addCommand(Command command) {
    command._parent = this;
    _commands.add(command);
  }

  void removeCommand(Command command) {
    if (_commands.remove(command)) command._parent = null;
  }

  List<Flag> _visible() => <Flag>[
    _help,
    if (version != '') _version,
    ...flags.all,
    for (Command? c = this; c != null; c = c._parent) ...c.persistentFlags.all,
  ];

  late final Flag _help = Flag('help', false, 'help for $name', shorthand: 'h');
  late final Flag _version = Flag('version', false, 'version for $name', shorthand: 'v');

  /// The command that [args] name. Throws for an unknown one.
  Command find(List<String> args) => _find(args).$1;

  (Command, List<String>) _find(List<String> args) {
    final int i = _firstArgument(args);
    if (i < 0) return (this, args);
    for (final Command c in _commands) {
      if (c.name == args[i] || c.aliases.contains(args[i])) return c._find(<String>[...args.take(i), ...args.skip(i + 1)]);
    }
    if (_parent == null && _commands.isNotEmpty) throw AppError('unknown command "${args[i]}" for "$commandPath"');
    return (this, args);
  }

  /// The position of the first argument that is not a flag or the value of one.
  int _firstArgument(List<String> args) {
    final List<Flag> known = _visible();
    for (int i = 0; i < args.length; i++) {
      final String a = args[i];
      if (a == '--') return -1;
      if (!a.startsWith('-') || a == '-') return i;
      if (a.contains('=')) continue;
      final Flag? f = known
          .where((Flag f) => a.startsWith('--') ? f.name == a.substring(2) : f.shorthand == a.substring(1))
          .firstOrNull;
      if (f != null && f.type != 'bool') i++;
    }
    return -1;
  }

  /// Sets the flags from [args] and returns the other arguments.
  List<String> parseFlags(List<String> args) {
    final List<String> rest = <String>[];
    final List<Flag> known = _visible();
    for (int i = 0; i < args.length; i++) {
      final String a = args[i];
      if (a == '--') return <String>[...rest, ...args.skip(i + 1)];
      if (!a.startsWith('-') || a == '-') {
        rest.add(a);
        continue;
      }
      final bool isLong = a.startsWith('--');
      final int eq = a.indexOf('=');
      final String name = a.substring(isLong ? 2 : 1, eq < 0 ? null : eq);
      final Flag? f = known.where((Flag f) => isLong ? f.name == name : f.shorthand == name).firstOrNull;
      if (f == null) {
        if (!ignoreUnknownFlags) {
          throw AppError(isLong ? 'unknown flag: --$name' : "unknown shorthand flag: '${name[0]}' in $a");
        }
        // it can have a value
        if (eq < 0 && i + 1 < args.length && !args[i + 1].startsWith('-')) i++;
      } else if (eq >= 0) {
        f.set(a.substring(eq + 1));
      } else if (f.type == 'bool') {
        f.set('true');
      } else if (i + 1 < args.length) {
        f.set(args[++i]);
      } else {
        throw AppError('flag needs an argument: ${isLong ? '--$name' : "'$name' in $a"}');
      }
    }
    return rest;
  }

  /// Runs the command that [args] name.
  Future<void> execute(List<String> args) async {
    final (Command cmd, List<String> cmdArgs) = _find(args);
    if (cmd.deprecated != '') stderr.writeln('Command "${cmd.name}" is deprecated, ${cmd.deprecated}');
    final List<String> rest = cmd.disableFlagParsing ? cmdArgs : cmd.parseFlags(cmdArgs);
    if (cmd._help.value == true) {
      stdout.write(cmd.help());
    } else if (cmd.version != '' && cmd._version.value == true) {
      stdout.writeln('${cmd.name} version ${cmd.version}');
    } else if (cmd.run == null) {
      stdout.write(cmd.help());
    } else {
      await cmd.args?.call(cmd, rest);
      await cmd._nearest((Command c) => c.persistentPreRun)?.call(cmd, rest);
      await cmd.preRun?.call(cmd, rest);
      final List<String> missing = <String>[
        for (final Flag f in cmd._visible())
          if (f.required && !f.changed) '"${f.name}"',
      ]..sort();
      if (missing.isNotEmpty) throw AppError('required flag(s) ${missing.join(', ')} not set');
      await cmd.run!(cmd, rest);
      await cmd.postRun?.call(cmd, rest);
      await cmd._nearest((Command c) => c.persistentPostRun)?.call(cmd, rest);
    }
  }

  RunFunc? _nearest(RunFunc? Function(Command c) of) {
    for (Command? c = this; c != null; c = c._parent) {
      if (of(c) case final RunFunc f) return f;
    }
    return null;
  }

  /// The text of `--help`.
  String help() {
    final StringBuffer out = StringBuffer();
    final String about = long == '' ? short : long;
    if (about != '') out.writeln('${about.trimRight()}\n');

    final List<Command> subs = <Command>[
      for (final Command c in _commands)
        if (!c.hidden && c.deprecated == '') c,
    ]..sort((Command a, Command b) => a.name.compareTo(b.name));

    out.writeln('Usage:');
    final String parents = _parent == null ? '' : '${_parent!.commandPath} ';
    if (run != null) out.writeln('  $parents$use${use.contains('[flags]') ? '' : ' [flags]'}');
    if (subs.isNotEmpty) out.writeln('  $commandPath [command]');

    if (aliases.isNotEmpty) out.writeln('\nAliases:\n  ${<String>[name, ...aliases].join(', ')}');
    if (example != '') out.writeln('\nExamples:\n$example');

    if (subs.isNotEmpty) {
      final int width = subs.fold(11, (int w, Command c) => c.name.length > w ? c.name.length : w);
      out.writeln('\nAvailable Commands:');
      for (final Command c in subs) {
        out.writeln('  ${c.name.padRight(width)} ${c.short}');
      }
    }

    void list(String title, List<Flag> flags) {
      if (flags.isEmpty) return;
      flags.sort((Flag a, Flag b) => a.name.compareTo(b.name));
      final int width = flags.fold(0, (int w, Flag f) => f._left.length > w ? f._left.length : w) + 3;
      out.writeln('\n$title:');
      for (final Flag f in flags) {
        out.writeln('${f._left.padRight(width)}${f.usage.replaceAll('\n', '\n${' ' * width}')}${f._default}');
      }
    }

    list('Flags', <Flag>[_help, if (version != '') _version, ...flags.all, ...persistentFlags.all]);
    list('Global Flags', <Flag>[for (Command? c = _parent; c != null; c = c._parent) ...c.persistentFlags.all]);

    if (subs.isNotEmpty) out.writeln('\nUse "$commandPath [command] --help" for more information about a command.');
    return out.toString();
  }
}
