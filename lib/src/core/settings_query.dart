// Ported from: core/settings_query.go
import 'dart:convert';

import '../tools/cast.dart';
import '../tools/dbx/dbx.dart';
import '../tools/osutils/env.dart';
import '../tools/security/security.dart';
import '../tools/types/types.dart';
import 'base.dart';
import 'db.dart';
import 'db_model.dart';
import 'errors.dart';
import 'events.dart';
import 'settings_model.dart';

/// A row of the _params table.
class Param extends RowModel {
  DateTimeValue created = DateTimeValue.zero;
  DateTimeValue updated = DateTimeValue.zero;
  String value = '';

  @override
  String tableName() => paramsTable;

  @override
  Map<String, Object?> toRow() => <String, Object?>{'id': id, 'created': created, 'updated': updated, 'value': value};

  @override
  void fromRow(Map<String, Object?> row) {
    id = toStringValue(row['id']);
    created = DateTimeValue.parse(row['created']);
    updated = DateTimeValue.parse(row['updated']);
    value = _text(row['value']);
    postScan();
  }

  static String _text(Object? raw) => raw is List<int> ? utf8.decode(raw) : toStringValue(raw);
}

extension AppSettings on BaseApp {
  /// ReloadSettings initializes and reloads the stored application settings.
  ///
  /// If no settings were stored it will persist the current app ones.
  ///
  /// The other isolates reload them too, as Go has one copy for the whole process.
  Future<void> reloadSettings() async {
    await loadSettings();
    announceReload(settingsVersion);
  }

  /// Gives the settings to the isolates that start later, as a script has left them in memory.
  void shareSettings() {
    final QueryRows rows = _settingsRow();
    if (rows.isNotEmpty) _shareResult(Param._text(rows.rows.first.first));
  }

  void _shareResult(String value) =>
      sharedStore().setRaw(_resultKey, jsonEncode(<String>[value, settings().encode()]));

  QueryRows _settingsRow() => modelQuery(Param())
      .select(<String>['value'])
      .andWhere(hashExp(<String, Object?>{'id': paramsKeySettings}))
      .limit(1)
      .rows();

  /// Like [reloadSettings], for this isolate only.
  ///
  /// The hooks of scripts run once for a change, as in Go. With [follow] this isolate takes over the settings as
  /// they have left them in the isolate of the change, if that was for the same stored value.
  Future<void> loadSettings({bool follow = false}) async {
    final QueryRows rows = _settingsRow();

    // no settings were previously stored -> save
    // (loadSettings() will be invoked again by a system hook after successful save)
    if (rows.isEmpty) {
      // force insert in case the param entry was deleted manually after application start
      settings().markAsNew();
      return save(settings());
    }

    final String value = Param._text(rows.rows.first.first);
    String? result;
    if (follow) {
      final String? raw = sharedStore().getRaw(_resultKey);
      if (raw != null) {
        final List<Object?> r = jsonDecode(raw) as List<Object?>;
        if (r[0] == value) result = r[1]! as String;
      }
    }
    final SettingsReloadEvent event = SettingsReloadEvent()
      ..app = this
      ..scriptsDone = result != null;
    await hooks.onSettingsReload.trigger(event, (SettingsReloadEvent e) => _loadParam(e.app, result ?? value));
    if (event.scriptsRan) {
      _shareResult(value);
    } else if (!follow) {
      sharedStore().remove(_resultKey);
    }
  }
}

/// The stored settings that a script has handled last, and the settings after it.
const String _resultKey = '@settingsAfterScripts';

/// Loads the settings from the stored param into the app ones.
///
/// @todo note that the encryption may get removed in the future since it doesn't
/// really accomplish much and it might be better to find a way to encrypt the backups
/// or implement support for resolving env variables.
void _loadParam(App app, String value) {
  Object? data;
  try {
    // try first without decryption
    data = jsonDecode(value);
  } on FormatException {
    // failed, try to decrypt
    final String encryptionKey = getenv(app.encryptionEnv());
    // load without decryption has failed and there is no encryption key to use for decrypt
    if (encryptionKey == '') {
      throw AppError('invalid settings db data or missing encryption key "${app.encryptionEnv()}"');
    }
    try {
      data = jsonDecode(utf8.decode(decrypt(value, encryptionKey)));
    } on FormatException catch (err) {
      throw AppError(err.message); // the text without the name of the exception
    }
  }
  if (data is! Map<String, Object?>) throw const AppError('invalid settings db data');
  app.settings()
    ..load(data)
    ..postScan();
}
