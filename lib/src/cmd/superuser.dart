// Ported from: cmd/superuser.go
import 'dart:io';

import '../core/base.dart';
import '../core/collection_model.dart';
import '../core/errors.dart';
import '../core/otp_model.dart';
import '../core/record_model.dart';
import '../core/record_model_auth.dart';
import '../core/record_model_superusers.dart';
import '../core/record_query.dart';
import '../core/settings_model.dart';
import '../tools/color.dart';
import '../tools/security/security.dart';
import '../tools/validation/is.dart' as is_;
import 'command.dart';

/// NewSuperuserCommand creates and returns new command for managing
/// superuser accounts (create, update, upsert, delete).
Command newSuperuserCommand(App app) => Command(use: 'superuser', short: 'Manage superusers')
  ..addCommand(_upsert(app))
  ..addCommand(_create(app))
  ..addCommand(_update(app))
  ..addCommand(_delete(app))
  ..addCommand(_otp(app))
  ..addCommand(_ips(app));

bool _isEmail(String v) {
  if (v == '') return false;
  try {
    is_.emailFormat.validate(v);
    return true;
  } on Exception {
    return false;
  }
}

void _checkCredentials(List<String> args) {
  if (args.length != 2) throw const AppError('missing email and password arguments');
  if (!_isEmail(args[0])) throw const AppError('missing or invalid email address');
}

Collection _superusers(App app) {
  try {
    return app.findCachedCollectionByNameOrId(collectionNameSuperusers);
  } on Exception catch (err) {
    throw AppError('failed to fetch "$collectionNameSuperusers" collection: $err', err);
  }
}

Record? _byEmail(App app, String email) {
  try {
    return app.findAuthRecordByEmail(collectionNameSuperusers, email);
  } on Exception {
    return null;
  }
}

Command _upsert(App app) => Command(
  use: 'upsert',
  example: 'superuser upsert test@example.com 1234567890',
  short: 'Creates, or updates if email exists, a single superuser',
  run: (Command _, List<String> args) async {
    _checkCredentials(args);
    final Collection superusers = _superusers(app);
    final Record superuser = (_byEmail(app, args[0]) ?? Record(superusers))
      ..setEmail(args[0])
      ..setPassword(args[1]);
    try {
      await app.save(superuser);
    } on Exception catch (err) {
      throw AppError('failed to upsert superuser account: $err', err);
    }
    stdout.writeln(green('Successfully saved superuser "${superuser.email()}"!'));
  },
);

Command _create(App app) => Command(
  use: 'create',
  example: 'superuser create test@example.com 1234567890',
  short: 'Creates a new superuser',
  run: (Command _, List<String> args) async {
    _checkCredentials(args);
    final Record superuser = Record(_superusers(app))
      ..setEmail(args[0])
      ..setPassword(args[1]);
    try {
      await app.save(superuser);
    } on Exception catch (err) {
      throw AppError('failed to create new superuser account: $err', err);
    }
    stdout.writeln(green('Successfully created new superuser "${superuser.email()}"!'));
  },
);

Command _update(App app) => Command(
  use: 'update',
  example: 'superuser update test@example.com 1234567890',
  short: 'Changes the password of a single superuser',
  run: (Command _, List<String> args) async {
    _checkCredentials(args);
    final Record? superuser = _byEmail(app, args[0]);
    if (superuser == null) throw AppError('superuser with email "${args[0]}" doesn\'t exist');
    superuser.setPassword(args[1]);
    try {
      await app.save(superuser);
    } on Exception catch (err) {
      throw AppError('failed to change superuser "${superuser.email()}" password: $err', err);
    }
    stdout.writeln(green('Successfully changed superuser "${superuser.email()}" password!'));
  },
);

Command _delete(App app) => Command(
  use: 'delete',
  example: 'superuser delete test@example.com',
  short: 'Deletes an existing superuser',
  run: (Command _, List<String> args) async {
    if (args.isEmpty || !_isEmail(args[0])) throw const AppError('invalid or missing email address');
    final Record? superuser = _byEmail(app, args[0]);
    if (superuser == null) {
      stdout.writeln(yellow('superuser "${args[0]}" is missing or already deleted'));
      return;
    }
    try {
      await app.delete(superuser);
    } on Exception catch (err) {
      throw AppError('failed to delete superuser "${superuser.email()}": $err', err);
    }
    stdout.writeln(green('Successfully deleted superuser "${superuser.email()}"!'));
  },
);

Command _otp(App app) => Command(
  use: 'otp',
  example: 'superuser otp test@example.com',
  short: 'Creates a new OTP for the specified superuser',
  run: (Command _, List<String> args) async {
    if (args.isEmpty || !_isEmail(args[0])) throw const AppError('invalid or missing email address');
    final Record? superuser = _byEmail(app, args[0]);
    if (superuser == null) throw AppError('superuser with email "${args[0]}" doesn\'t exist');
    final Collection collection = superuser.collection();
    if (!collection.otp.enabled) throw const AppError('OTP auth is not enabled for the _superusers collection');

    final String pass = randomStringWithAlphabet(collection.otp.length, '1234567890');
    final OTP otp = newOTP(app)
      ..setCollectionRef(collection.id)
      ..setRecordRef(superuser.id);
    otp.proxyRecord()!.setPassword(pass);
    try {
      await app.save(otp);
    } on Exception catch (err) {
      throw AppError('failed to create OTP: $err', err);
    }
    stdout
      ..write(onGreen('Successfully created OTP for superuser "${superuser.email()}":'))
      ..writeln(green('\n├─ Id:    ${otp.id}'))
      ..writeln(green('├─ Pass:  $pass'))
      ..writeln(green('└─ Valid: ${collection.otp.duration}s\n\n'));
  },
);

Command _ips(App app) => Command(
  use: 'ips',
  example: 'superuser ips 127.0.0.1 10.0.0.0/24',
  short:
      'Updates the superuser IPs whitelist setting (the IPs/subnets arguments must be space separated; leave empty to clear the whitelist restriction)',
  run: (Command _, List<String> args) async {
    final Settings settings = app.settings()..superuserIPs = args;
    await app.save(settings);
    if (args.isEmpty) {
      stdout.writeln(green('Successfully cleared SuperuserIPs setting!'));
      return;
    }
    stdout.writeln(onGreen('Successfully updated SuperuserIPs setting:'));
    final List<String> ips = app.settings().superuserIPs;
    for (int i = 0; i < ips.length; i++) {
      stdout.writeln(green('${i == ips.length - 1 ? '└─' : '├─'} ${ips[i]}'));
    }
  },
);
