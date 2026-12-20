// Ported from: apis/installer.go
import 'dart:async';
import 'dart:io';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/record_query.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import 'package:pocketdox/src/tools/color.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/osutils/osutils.dart';
import 'package:pocketdox/src/ui/ui.dart';

/// DefaultInstallerFunc is the default PocketBase installer function.
///
/// It will attempt to open a link in the browser (with a short-lived auth
/// token for the systemSuperuser) to the installer UI so that users can
/// create their own custom superuser record.
///
/// See https://ganigeorgiev.com/pocketbase/discussions/5814.
Future<void> defaultInstallerFunc(App app, Record systemSuperuser, String baseURL) async {
  final String cmd = '${_executablePath()} superuser upsert EMAIL PASS';
  if (dashboard == null) {
    stdout.writeln(magenta('You can create your first superuser by running: $cmd'));
    return;
  }

  final String token = systemSuperuser.newStaticAuthToken(const Duration(minutes: 30));

  // launch url (ignore errors and always print a help text as fallback)
  final String url = '${baseURL.replaceFirst(RegExp(r'/+$'), '')}/_/#/pbinstall/$token';
  try {
    await launchURL(url);
  } on Exception {
    // the text below is enough
  }
  stdout
    ..writeln(
      magenta("\n(!) Launch the URL below in the browser if it hasn't been open already to create your first superuser account:"),
    )
    ..writeln(bold(cyan(url)))
    ..writeln(grey('(you can also create your first superuser by running: $cmd)\n'));
}

Future<void> loadInstaller(
  App app,
  String baseURL,
  FutureOr<void> Function(App app, Record systemSuperuser, String baseURL)? installerFunc,
) async {
  if (installerFunc == null || !_needInstallerSuperuser(app)) return;
  await installerFunc(app, await _findOrCreateInstallerSuperuser(app), baseURL);
}

bool _needInstallerSuperuser(App app) {
  try {
    return app.countRecords(collectionNameSuperusers, <Expression>[
          not(hashExp(<String, Object?>{'email': defaultInstallerEmail})),
        ]) ==
        0;
  } on Exception {
    return false;
  }
}

Future<Record> _findOrCreateInstallerSuperuser(App app) async {
  final Collection col = app.findCachedCollectionByNameOrId(collectionNameSuperusers);
  try {
    return app.findAuthRecordByEmail(col, defaultInstallerEmail);
  } on NoRowsException {
    final Record record = Record(col)
      ..setEmail(defaultInstallerEmail)
      ..setRandomPassword();
    await app.save(record);
    return record;
  }
}

String _executablePath() => isProbablyGoRun() ? 'dart run' : Platform.resolvedExecutable;
