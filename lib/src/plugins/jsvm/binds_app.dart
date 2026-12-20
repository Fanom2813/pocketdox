// Dart only: `$app` and what it gives (database, store, cron, logger, commands). Go reads these with reflection.
// ignore_for_file: always_specify_types
import 'dart:async';
import 'dart:convert';
import 'dart:io' show stderr;

import '../../cmd/command.dart';
import 'package:dox_scheduler/dox_scheduler.dart' show ScheduledTask;
import 'package:pocketdox/app/services/websocket.service.dart';
import '../../core/base.dart';
import '../../core/collection_import.dart';
import '../../core/db_model.dart';
import '../../core/errors.dart';
import '../../core/event_request.dart';
import '../../core/record_model.dart';
import '../../pocketbase.dart';
import '../../tools/cast.dart';
import '../../tools/cron/cron.dart';
import '../../tools/dbx/dbx.dart' as dbx;
import '../../tools/logger/logger.dart';
import '../../tools/types/types.dart';
import 'binds.dart';
import 'host.dart';

dbx.SelectQuery _recordQuery(BaseApp app, Object? collection) {
  final dbx.SelectQuery q = app.recordQuery(collection);
  return q..let((q) => queryCollection[q] = getCollectionByModelOrIdentifier(app, collection));
}

extension<T> on T {
  void let(void Function(T v) f) => f(this);
}

ExpandFetchFunc? _fetchFunc(BaseApp app, JsFunction? f) => f == null
    ? null
    : (relField, relIds) async => [
        for (final Object? r
            in await callChecked(f, [app.findCachedCollectionByNameOrId(relField.collectionId), relIds])
                    as List<Object?>? ??
                const <Object?>[])
          r! as Record,
      ];

/// The commands of an isolate that has no console: nobody runs them.
final Expando<Command> _noCommands = Expando<Command>();

final List<HostType<Object>> appTypes = <HostType<Object>>[
  HostType<BaseApp>(
    'App',
    props: {
      '~rootCmd': (
        (app) => app is PocketBase ? app.rootCmd : _noCommands[app.store()] ??= Command(use: 'pocketbase'),
        null,
      ),
    },
    pure: {
      'isBootstrapped': (app, a) => app.isBootstrapped(),
      'isTransactional': (app, a) => app.isTransactional(),
      'txInfo': (app, a) => app.txInfo(),
      'dataDir': (app, a) => app.dataDir(),
      'encryptionEnv': (app, a) => app.encryptionEnv(),
      'isDev': (app, a) => app.isDev(),
      'settings': (app, a) => app.settings(),
      'store': (app, a) => AppStore.of(app),
      'cron': (app, a) => app.cron(),
      'logger': (app, a) => app.logger(),
      'subscriptionsBroker': (app, a) => app.subscriptionsBroker(),
      'newMailClient': (app, a) => app.newMailClient(),
      'newFilesystem': (app, a) => app.newFilesystem(),
      'newBackupsFilesystem': (app, a) => app.newBackupsFilesystem(),
      'db': (app, a) => app.db(),
      'concurrentDB': (app, a) => app.concurrentDB(),
      'nonconcurrentDB': (app, a) => app.nonconcurrentDB(),
      'auxDB': (app, a) => app.auxDB(),
      'auxConcurrentDB': (app, a) => app.auxConcurrentDB(),
      'auxNonconcurrentDB': (app, a) => app.auxNonconcurrentDB(),
      'unsafeWithoutHooks': (app, a) => app.unsafeWithoutHooks(),
      // tables
      'hasTable': (app, a) => app.hasTable(a.str(0)),
      'auxHasTable': (app, a) => app.auxHasTable(a.str(0)),
      'tableColumns': (app, a) => app.tableColumns(a.str(0)),
      'tableInfo': (app, a) => [
        for (final TableInfoRow r in app.tableInfo(a.str(0)))
          {
            'pk': r.pk,
            'index': r.index,
            'name': r.name,
            'type': r.type,
            'notNull': r.notNull,
            'defaultValue': {'string': r.defaultValue ?? '', 'valid': r.defaultValue != null},
          },
      ],
      'tableIndexes': (app, a) => app.tableIndexes(a.str(0)),
      // queries
      'modelQuery': (app, a) => switch (a.of<Model>(0)) {
        final Record r => _recordQuery(app, r.collection()),
        final Model m => app.modelQuery(m),
      },
      'auxModelQuery': (app, a) => app.auxModelQuery(a.of<Model>(0)),
      'recordQuery': (app, a) => _recordQuery(app, a[0]),
      'collectionQuery': (app, a) => app.collectionQuery(),
      'logQuery': (app, a) => app.logQuery(),
      'findLogById': (app, a) => app.findLogById(a.str(0)),
      'logsStats': (app, a) => [
        for (final LogsStatsItem i in app.logsStats(a.opt<dbx.Expression>(0))) {'date': i.date, 'total': i.total},
      ],
      'countLogs': (app, a) => app.countLogs(expressions(a, 0)),
      // collections
      'findAllCollections': (app, a) => app.findAllCollections(a.restStrings(0)),
      'findCollectionByNameOrId': (app, a) => app.findCollectionByNameOrId(a.str(0)),
      'findCachedCollectionByNameOrId': (app, a) => app.findCachedCollectionByNameOrId(a.str(0)),
      'findCollectionReferences': (app, a) =>
          app.findCollectionReferences(a.of<Collection>(0), a.restStrings(1)),
      'findCachedCollectionReferences': (app, a) =>
          app.findCachedCollectionReferences(a.of<Collection>(0), a.restStrings(1)),
      'isCollectionNameUnique': (app, a) => app.isCollectionNameUnique(a.str(0), a.restStrings(1)),
      // records
      'findRecordById': (app, a) => app.findRecordById(a[0], a.str(1), queryFilters(a, 2)),
      'findRecordsByIds': (app, a) => app.findRecordsByIds(a[0], a.strings(1), queryFilters(a, 2)),
      'findAllRecords': (app, a) => app.findAllRecords(a[0], expressions(a, 1)),
      'findFirstRecordByData': (app, a) => app.findFirstRecordByData(a[0], a.str(1), a[2]),
      'findRecordsByFilter': (app, a) => app.findRecordsByFilter(
        a[0],
        a.str(1),
        a.str(2),
        a.integer(3),
        a.integer(4),
        a.restOf<Map<String, Object?>>(5),
      ),
      'findFirstRecordByFilter': (app, a) =>
          app.findFirstRecordByFilter(a[0], a.str(1), a.restOf<Map<String, Object?>>(2)),
      'countRecords': (app, a) => app.countRecords(a[0], expressions(a, 1)),
      'findAuthRecordByToken': (app, a) => app.findAuthRecordByToken(a.str(0), a.restStrings(1)),
      'findAuthRecordByEmail': (app, a) => app.findAuthRecordByEmail(a[0], a.str(1)),
      'canAccessRecord': (app, a) =>
          app.canAccessRecord(a.of<Record>(0), a.of<RequestInfo>(1), a[2] == null ? null : a.str(2)),
      'findRecordByViewFile': (app, a) => app.findRecordByViewFile(a[0], a.str(1), a.str(2)),
      // system records
      'findAllExternalAuthsByRecord': (app, a) => app.findAllExternalAuthsByRecord(a.of<Record>(0)),
      'findAllExternalAuthsByCollection': (app, a) => app.findAllExternalAuthsByCollection(a.of<Collection>(0)),
      'findFirstExternalAuthByExpr': (app, a) => app.findFirstExternalAuthByExpr(a.of<dbx.Expression>(0)),
      'findAllMFAsByRecord': (app, a) => app.findAllMFAsByRecord(a.of<Record>(0)),
      'findAllMFAsByCollection': (app, a) => app.findAllMFAsByCollection(a.of<Collection>(0)),
      'findMFAById': (app, a) => app.findMFAById(a.str(0)),
      'findAllOTPsByRecord': (app, a) => app.findAllOTPsByRecord(a.of<Record>(0)),
      'findAllOTPsByCollection': (app, a) => app.findAllOTPsByCollection(a.of<Collection>(0)),
      'findOTPById': (app, a) => app.findOTPById(a.str(0)),
      'findAllAuthOriginsByRecord': (app, a) => app.findAllAuthOriginsByRecord(a.of<Record>(0)),
      'findAllAuthOriginsByCollection': (app, a) => app.findAllAuthOriginsByCollection(a.of<Collection>(0)),
      'findAuthOriginById': (app, a) => app.findAuthOriginById(a.str(0)),
      'findAuthOriginByRecordAndFingerprint': (app, a) =>
          app.findAuthOriginByRecordAndFingerprint(a.of<Record>(0), a.str(1)),
    },
    methods: {
      'bootstrap': (app, a) => app.bootstrap(),
      'clearBootstrap': (app, a) => app.clearBootstrap(),
      'resetBootstrapState': (app, a) => app.clearBootstrap(),
      'reloadSettings': (app, a) => app.reloadSettings(),
      'reloadCachedCollections': (app, a) => app.reloadCachedCollections(),
      'createBackup': (app, a) => app.createBackup(a.str(0)),
      'restoreBackup': (app, a) => app.restoreBackup(a.str(0)),
      'restart': (app, a) => app.restart(),
      'runSystemMigrations': (app, a) => app.runSystemMigrations(),
      'runAppMigrations': (app, a) => app.runAppMigrations(),
      'runAllMigrations': (app, a) => app.runAllMigrations(),
      'deleteTable': (app, a) => app.deleteTable(a.str(0)),
      'deleteView': (app, a) => app.deleteView(a.str(0)),
      'saveView': (app, a) => app.saveView(a.str(0), a.str(1)),
      'createViewFields': (app, a) async => Ref(await app.createViewFields(a.str(0))),
      'dryRunView': (app, a) async {
        final DryRunViewResult r = await app.dryRunView(a.str(0), a.integer(1));
        return {'fields': Ref(r.fields), 'sample': r.sample};
      },
      'vacuum': (app, a) => app.vacuum(),
      'auxVacuum': (app, a) => app.auxVacuum(),
      'delete': (app, a) => app.delete(a.of<Model>(0)),
      'auxDelete': (app, a) => app.auxDelete(a.of<Model>(0)),
      'save': (app, a) => app.save(a.of<Model>(0)),
      'saveNoValidate': (app, a) => app.saveNoValidate(a.of<Model>(0)),
      'auxSave': (app, a) => app.auxSave(a.of<Model>(0)),
      'auxSaveNoValidate': (app, a) => app.auxSaveNoValidate(a.of<Model>(0)),
      'validate': (app, a) => app.validate(a.of<Model>(0)),
      'runInTransaction': (app, a) =>
          app.runInTransaction<void>((tx) async => callChecked(a.of<JsFunction>(0), [tx])),
      'auxRunInTransaction': (app, a) =>
          app.auxRunInTransaction<void>((tx) async => callChecked(a.of<JsFunction>(0), [tx])),
      'deleteOldLogs': (app, a) => app.deleteOldLogs(switch (a[0]) {
        final DateTime t => t,
        final Object? v => DateTimeValue.parse(v).time(),
      }),
      'truncateCollection': (app, a) => app.truncateCollection(a.of<Collection>(0)),
      'importCollections': (app, a) =>
          app.importCollections(a.listOf<Map<String, Object?>>(0), a.boolean(1)),
      'importCollectionsByMarshaledJSON': (app, a) =>
          app.importCollectionsByMarshaledJSON(utf8.decode(a.bytes(0)), a.boolean(1)),
      'syncRecordTableSchema': (app, a) =>
          app.syncRecordTableSchema(a.of<Collection>(0), a.opt<Collection>(1)),
      'deleteAllExternalAuthsByRecord': (app, a) => app.deleteAllExternalAuthsByRecord(a.of<Record>(0)),
      'deleteAllMFAsByRecord': (app, a) => app.deleteAllMFAsByRecord(a.of<Record>(0)),
      'deleteExpiredMFAs': (app, a) => app.deleteExpiredMFAs(),
      'deleteAllOTPsByRecord': (app, a) => app.deleteAllOTPsByRecord(a.of<Record>(0)),
      'deleteExpiredOTPs': (app, a) => app.deleteExpiredOTPs(),
      'deleteAllAuthOriginsByRecord': (app, a) => app.deleteAllAuthOriginsByRecord(a.of<Record>(0)),
      'expandRecord': (app, a) =>
          app.expandRecord(a.of<Record>(0), a.strings(1), _fetchFunc(app, a.opt<JsFunction>(2))),
      'expandRecords': (app, a) =>
          app.expandRecords(a.listOf<Record>(0), a.strings(1), _fetchFunc(app, a.opt<JsFunction>(2))),
    },
    json: (app) => const <String, Object?>{},
  ),
  HostType<TxAppInfo>(
    'TxAppInfo',
    keep: {
      'onComplete': (i, a) {
        final JsFunction f = a.of<JsFunction>(0);
        i.onComplete((err) async {
          try {
            await callChecked(f, [err]);
          } finally {
            a.host.drop(f);
          }
        });
        return null;
      },
    },
  ),
  HostType<dbx.Builder>(
    'Builder',
    make: {
      'newQuery|Query': (b, a) => b.newQuery(a.str(0)),
      'select|SelectQuery': (b, a) => b.select(a.restStrings(0)),
      'insert|Query': (b, a) => b.insert(a.str(0), a.map(1)),
      'upsert|Query': (b, a) => b.upsert(a.str(0), a.map(1), a.restStrings(2)),
      'update|Query': (b, a) => b.update(a.str(0), a.map(1), a.opt<dbx.Expression>(2)),
      'delete|Query': (b, a) => b.delete(a.str(0), a.opt<dbx.Expression>(1)),
      'createTable|Query': (b, a) => b.createTable(a.str(0), stringMap(a.map(1)), a.restStrings(2)),
      'renameTable|Query': (b, a) => b.renameTable(a.str(0), a.str(1)),
      'dropTable|Query': (b, a) => b.dropTable(a.str(0)),
      'truncateTable|Query': (b, a) => b.truncateTable(a.str(0)),
      'addColumn|Query': (b, a) => b.addColumn(a.str(0), a.str(1), a.str(2)),
      'dropColumn|Query': (b, a) => b.dropColumn(a.str(0), a.str(1)),
      'renameColumn|Query': (b, a) => b.renameColumn(a.str(0), a.str(1), a.str(2)),
      'alterColumn|Query': (b, a) => b.alterColumn(a.str(0), a.str(1), a.str(2)),
      'addPrimaryKey|Query': (b, a) => b.addPrimaryKey(a.str(0), a.str(1), a.restStrings(2)),
      'dropPrimaryKey|Query': (b, a) => b.dropPrimaryKey(a.str(0), a.str(1)),
      'addForeignKey|Query': (b, a) =>
          b.addForeignKey(a.str(0), a.str(1), a.strings(2), a.strings(3), a.str(4), a.restStrings(5)),
      'dropForeignKey|Query': (b, a) => b.dropForeignKey(a.str(0), a.str(1)),
      'createIndex|Query': (b, a) => b.createIndex(a.str(0), a.str(1), a.restStrings(2)),
      'createUniqueIndex|Query': (b, a) => b.createUniqueIndex(a.str(0), a.str(1), a.restStrings(2)),
      'dropIndex|Query': (b, a) => b.dropIndex(a.str(0), a.str(1)),
    },
    pure: {
      'quote': (b, a) => b.quote(a.str(0)),
      'quoteSimpleTableName': (b, a) => b.quoteSimpleTableName(a.str(0)),
      'quoteSimpleColumnName': (b, a) => b.quoteSimpleColumnName(a.str(0)),
      'quoteTableName': (b, a) => b.quoteTableName(a.str(0)),
      'quoteColumnName': (b, a) => b.quoteColumnName(a.str(0)),
      'generatePlaceholder': (b, a) => '{:p${a.integer(0)}}',
    },
    json: (b) => const <String, Object?>{},
  ),
  HostType<AppStore>(
    'Store',
    methods: {
      'getShared': (s, a) => s.getShared(a.str(0)),
      'setShared': (s, a) => s.setShared(a.str(0), a.str(1)),
      'addShared': (s, a) => s.addShared(a.str(0), a.str(1)),
      'get': (s, a) => s.local.get(a.str(0)),
      'has': (s, a) => s.has(a.str(0)),
      'remove': (s, a) => s.remove(a.str(0)),
      'length': (s, a) => s.keys().length,
      'removeAll': (s, a) => s.keys().forEach(s.remove),
      'reset': (s, a) {
        s.keys().forEach(s.remove);
        a.map(0).forEach((k, v) => s.setShared(k, encodeJson(v)));
        return null;
      },
      'getAll': (s, a) => {
        'local': s.local.getAll(),
        'shared': {for (final String k in s.sharedKeys()) k: ?s.getShared(k)},
      },
      'setIfLessThanLimitShared': (s, a) {
        if (!s.has(a.str(0)) && s.keys().length >= a.integer(2)) return false;
        s.setShared(a.str(0), a.str(1));
        return true;
      },
    },
    keep: {'set': (s, a) => s.setLocal(a.str(0), a[1])},
    json: (s) => const <String, Object?>{},
  ),
  HostType<Logger>(
    'Logger',
    self: {
      'debug': (l, a) => l.debug(a.str(0), a.rest(1)),
      'info': (l, a) => l.info(a.str(0), a.rest(1)),
      'warn': (l, a) => l.warn(a.str(0), a.rest(1)),
      'error': (l, a) => l.error(a.str(0), a.rest(1)),
    },
    pure: {
      'enabled': (l, a) => l.enabled(a.integer(1)),
      'with': (l, a) => l.withAttrs(a.rest(0)),
      'withGroup': (l, a) => l.withGroup(a.str(0)),
    },
    methods: {'log': (l, a) => l.log(a.integer(1), a.str(2), a.rest(3))},
    json: (l) => const <String, Object?>{},
  ),
  HostType<SocketClient>(
    'SocketClient',
    props: {
      'id': ((ws) => ws.id, null),
      'userId': ((ws) => ws.userId, null),
      'collection': ((ws) => ws.collection, null),
      'collectionId': ((ws) => ws.collectionId, null),
      'remoteAddress': ((ws) => ws.remoteAddress, null),
    },
    pure: {'inRoom': (ws, a) => ws.inRoom(a.str(0))},
    self: {
      'sendFrame': (ws, a) => ws.send(a[0]!),
      'joinRooms': (ws, a) => a.strings(0).forEach(ws.join),
      'leaveRooms': (ws, a) => a.strings(0).forEach(ws.leave),
      'leaveAll': (ws, a) => ws.leaveAll(),
      'close': (ws, a) => ws.close(a[0] == null ? null : a.integer(0), a[1] == null ? null : a.str(1)),
    },
    json: (ws) => <String, Object?>{'id': ws.id, 'userId': ws.userId, 'collection': ws.collection},
  ),
  HostType<Cron>(
    'Cron',
    pure: {
      'jobs': (c, a) => c.jobs(),
      'total': (c, a) => c.total(),
      'hasStarted': (c, a) => c.hasStarted(),
    },
    keep: {
      'add': _addCron,
      'mustAdd': _addCron,
      'call': (c, a) {
        final JsFunction f = a.of<JsFunction>(1);
        return _addTask(c, a, (Cron n) => n.call(a.str(0), () async => callChecked(f, const [])));
      },
      'exec': (c, a) => _addTask(c, a, (Cron n) => n.exec(a.str(0), args: a.strings(1), name: _name(a))),
      'command': (c, a) => _addTask(c, a, (Cron n) => n.command(a.str(0), args: a.strings(1), name: _name(a))),
    },
    methods: {
      'remove': (c, a) => _removeCron(c, a, a.str(0)),
      'removeAll': (c, a) {
        for (final Job j in c.jobs()) {
          _removeCron(c, a, j.id());
        }
        return null;
      },
      'start': (c, a) => c.start(),
      'stop': (c, a) => c.stop(),
      'setInterval': (c, a) => c.setInterval(a.nanoseconds(0)),
      'setTimezone': (c, a) => c.setTimezone(Timezone.load(a.str(0))),
    },
    json: (c) => const <String, Object?>{},
  ),
  HostType<Job>(
    'Job',
    pure: {'id': (j, a) => j.id(), 'expression': (j, a) => j.expression()},
    methods: {'run': (j, a) => j.run()},
    json: (j) => j.toJson(),
  ),

  // a task of Dox, see docs/scheduler.md
  HostType<ScheduledTask>(
    'ScheduledTask',
    props: {'name': ((t) => t.name, null)},
    pure: {'nextRun': (t, a) => t.nextRun(DateTime.now())},
    // (all are `keep`, so that a wrong argument fails in its own line)
    keep: {
      'everySecond': (t, a) => t.everySecond(),
      'everyTwoSeconds': (t, a) => t.everyTwoSeconds(),
      'everyFiveSeconds': (t, a) => t.everyFiveSeconds(),
      'everyTenSeconds': (t, a) => t.everyTenSeconds(),
      'everyFifteenSeconds': (t, a) => t.everyFifteenSeconds(),
      'everyTwentySeconds': (t, a) => t.everyTwentySeconds(),
      'everyThirtySeconds': (t, a) => t.everyThirtySeconds(),
      'everyMinute': (t, a) => t.everyMinute(),
      'everyTwoMinutes': (t, a) => t.everyTwoMinutes(),
      'everyThreeMinutes': (t, a) => t.everyThreeMinutes(),
      'everyFourMinutes': (t, a) => t.everyFourMinutes(),
      'everyFiveMinutes': (t, a) => t.everyFiveMinutes(),
      'everyTenMinutes': (t, a) => t.everyTenMinutes(),
      'everyFifteenMinutes': (t, a) => t.everyFifteenMinutes(),
      'everyThirtyMinutes': (t, a) => t.everyThirtyMinutes(),
      'hourly': (t, a) => t.hourly(),
      'daily': (t, a) => t.daily(),
      'weekly': (t, a) => t.weekly(),
      'monthly': (t, a) => t.monthly(),
      'quarterly': (t, a) => t.quarterly(),
      'yearly': (t, a) => t.yearly(),
      'weekdays': (t, a) => t.weekdays(),
      'weekends': (t, a) => t.weekends(),
      'mondays': (t, a) => t.mondays(),
      'tuesdays': (t, a) => t.tuesdays(),
      'wednesdays': (t, a) => t.wednesdays(),
      'thursdays': (t, a) => t.thursdays(),
      'fridays': (t, a) => t.fridays(),
      'saturdays': (t, a) => t.saturdays(),
      'sundays': (t, a) => t.sundays(),
      'onOneServer': (t, a) => t.onOneServer(),
      'onEveryServer': (t, a) => t.onEveryServer(),
      'hourlyAt': (t, a) => t.hourlyAt(a.integer(0)),
      'everyTwoHours': (t, a) => t.everyTwoHours(a.integer(0)),
      'everyThreeHours': (t, a) => t.everyThreeHours(a.integer(0)),
      'everyFourHours': (t, a) => t.everyFourHours(a.integer(0)),
      'everySixHours': (t, a) => t.everySixHours(a.integer(0)),
      'everyOddHour': (t, a) => t.everyOddHour(a.integer(0)),
      'cron': (t, a) => t.cron(a.str(0)),
      'dailyAt': (t, a) => t.dailyAt(a.str(0)),
      'at': (t, a) => t.at(a.str(0)),
      'timezone': (t, a) => t.timezone(a.str(0)),
      'sendOutputTo': (t, a) => t.sendOutputTo(a.str(0)),
      'appendOutputTo': (t, a) => t.appendOutputTo(a.str(0)),
      'pingBefore': (t, a) => t.pingBefore(a.str(0)),
      'thenPing': (t, a) => t.thenPing(a.str(0)),
      'pingOnSuccess': (t, a) => t.pingOnSuccess(a.str(0)),
      'pingOnFailure': (t, a) => t.pingOnFailure(a.str(0)),
      'pingBeforeIf': (t, a) => t.pingBeforeIf(a.boolean(0), a.str(1)),
      'thenPingIf': (t, a) => t.thenPingIf(a.boolean(0), a.str(1)),
      'pingOnSuccessIf': (t, a) => t.pingOnSuccessIf(a.boolean(0), a.str(1)),
      'pingOnFailureIf': (t, a) => t.pingOnFailureIf(a.boolean(0), a.str(1)),
      'between': (t, a) => t.between(a.str(0), a.str(1)),
      'unlessBetween': (t, a) => t.unlessBetween(a.str(0), a.str(1)),
      'twiceDaily': (t, a) => t.twiceDaily(a.integer(0, 1), a.integer(1, 13)),
      'twiceDailyAt': (t, a) => t.twiceDailyAt(a.integer(0, 1), a.integer(1, 13), a.integer(2)),
      'weeklyOn': (t, a) => t.weeklyOn(a.integer(0), a.str(1, '00:00')),
      'monthlyOn': (t, a) => t.monthlyOn(a.integer(0), a.str(1, '00:00')),
      'lastDayOfMonth': (t, a) => t.lastDayOfMonth(a.str(0, '00:00')),
      'twiceMonthly': (t, a) => t.twiceMonthly(a.integer(0, 1), a.integer(1, 16), a.str(2, '00:00')),
      'quarterlyOn': (t, a) => t.quarterlyOn(a.integer(0, 1), a.str(1, '00:00')),
      'yearlyOn': (t, a) => t.yearlyOn(a.integer(0, 1), a.integer(1, 1), a.str(2, '00:00')),
      'days': (t, a) => t.days(<int>[for (final Object? d in a.items(0)) toInt(d)]),
      'environments': (t, a) => t.environments(a.strings(0)),
      'withoutOverlapping': (t, a) => a[0] == null ? t.withoutOverlapping() : t.withoutOverlapping(_seconds(a)),
      'timeout': (t, a) => t.timeout(_seconds(a)),
      'when': (t, a) => t.when(_filter(a)),
      'skip': (t, a) => t.skip(_filter(a)),
      'before': (t, a) => t.before(_hook(a)),
      'after': (t, a) => t.after(_hook(a)),
      'onSuccess': (t, a) => t.onSuccess(_hook(a)),
      'onFailure': (t, a) {
        final JsFunction f = a.of<JsFunction>(0);
        return t.onFailure((Object e, _) async => callChecked(f, <Object?>[e is Exception ? e : AppError('$e')]));
      },
      'onOutput': (t, a) {
        final JsFunction f = a.of<JsFunction>(0);
        return t.onOutput((String output) async => callChecked(f, <Object?>[output]));
      },
    },
    json: (t) => <String, Object?>{'name': t.name, 'expression': t.expression.expression},
  ),

  // ---- commands
  HostType<Command>(
    'Command',
    props: {
      'use': ((c) => c.use, (c, a) => c.use = a.str(0)),
      'short': ((c) => c.short, (c, a) => c.short = a.str(0)),
      'long': ((c) => c.long, (c, a) => c.long = a.str(0)),
      'example': ((c) => c.example, (c, a) => c.example = a.str(0)),
      'version': ((c) => c.version, (c, a) => c.version = a.str(0)),
      'hidden': ((c) => c.hidden, (c, a) => c.hidden = a.boolean(0)),
      'aliases': ((c) => c.aliases, (c, a) => c.aliases = a.strings(0)),
      'deprecated': ((c) => c.deprecated, (c, a) => c.deprecated = a.str(0)),
      'disableFlagParsing': ((c) => c.disableFlagParsing, (c, a) => c.disableFlagParsing = a.boolean(0)),
      'args': ((c) => _callRun(c, c.args), (c, a) => c.args = _runFunc(a.opt<JsFunction>(0))),
      for (final String e in const ['', 'E']) ...{
        'run$e': ((c) => _callRun(c, c.run), (c, a) => c.run = _runFunc(a.opt<JsFunction>(0))),
        'preRun$e': ((c) => _callRun(c, c.preRun), (c, a) => c.preRun = _runFunc(a.opt<JsFunction>(0))),
        'postRun$e': ((c) => _callRun(c, c.postRun), (c, a) => c.postRun = _runFunc(a.opt<JsFunction>(0))),
        'persistentPreRun$e': (
          (c) => _callRun(c, c.persistentPreRun),
          (c, a) => c.persistentPreRun = _runFunc(a.opt<JsFunction>(0)),
        ),
        'persistentPostRun$e': (
          (c) => _callRun(c, c.persistentPostRun),
          (c, a) => c.persistentPostRun = _runFunc(a.opt<JsFunction>(0)),
        ),
      },
    },
    pure: {
      'name': (c, a) => c.name,
      'commandPath': (c, a) => c.commandPath,
      'parent': (c, a) => c.parent,
      'hasParent': (c, a) => c.parent != null,
      'root': (c, a) => c.root,
      'hasAlias': (c, a) => c.aliases.contains(a.str(0)),
      'hasSubCommands': (c, a) => c.commands.isNotEmpty,
      'runnable': (c, a) => c.run != null,
      'commands': (c, a) => c.commands,
      'flags': (c, a) => c.flags,
      'persistentFlags': (c, a) => c.persistentFlags,
      'help': (c, a) => c.help(),
    },
    methods: {
      'addCommand': (c, a) => a.restOf<Command>(0).forEach(c.addCommand),
      'removeCommand': (c, a) => a.restOf<Command>(0).forEach(c.removeCommand),
      'markFlagRequired': (c, a) => _flag(c.flags, a.str(0)).required = true,
      'markPersistentFlagRequired': (c, a) => _flag(c.persistentFlags, a.str(0)).required = true,
      // (like in Go they write to the error output)
      for (final String name in const ['print', 'printErr']) ...{
        name: (c, a) => stderr.write(a.restStrings(0).join()),
        '${name}ln': (c, a) => stderr.writeln(a.restStrings(0).join(' ')),
      },
    },
    json: (c) => const <String, Object?>{},
  ),
  HostType<FlagSet>(
    'FlagSet',
    methods: {
      'string': (f, a) => f.stringVar(a.str(0), a.str(1), a.str(2)),
      'bool': (f, a) => f.boolVar(a.str(0), a.boolean(1), a.str(2)),
      'int': (f, a) => f.intVar(a.str(0), a.integer(1), a.str(2)),
      'stringSlice': (f, a) => f.stringSliceVar(a.str(0), a.strings(1), a.str(2)),
      'stringP': (f, a) => f.stringVar(a.str(0), a.str(2), a.str(3), shorthand: a.str(1)),
      'boolP': (f, a) => f.boolVar(a.str(0), a.boolean(2), a.str(3), shorthand: a.str(1)),
      'intP': (f, a) => f.intVar(a.str(0), a.integer(2), a.str(3), shorthand: a.str(1)),
      'stringSliceP': (f, a) => f.stringSliceVar(a.str(0), a.strings(2), a.str(3), shorthand: a.str(1)),
      'set': (f, a) => _flag(f, a.str(0)).set(a.str(1)),
    },
    pure: {
      'lookup': (f, a) => f.lookup(a.str(0)),
      'changed': (f, a) => f.lookup(a.str(0))?.changed ?? false,
      for (final String name in const ['getString', 'getBool', 'getInt', 'getStringSlice'])
        name: (f, a) => _flag(f, a.str(0)).value,
    },
    json: (f) => const <String, Object?>{},
  ),
  HostType<Flag>(
    'Flag',
    props: {
      'name': ((f) => f.name, null),
      'shorthand': ((f) => f.shorthand, null),
      'usage': ((f) => f.usage, null),
      'value': ((f) => f.value, null),
      'changed': ((f) => f.changed, null),
    },
    json: (f) => {'name': f.name, 'value': f.value},
  ),
];

Flag _flag(FlagSet f, String name) =>
    f.lookup(name) ?? (throw AppError('flag accessed but not defined: $name'));

RunFunc? _runFunc(JsFunction? f) => f == null ? null : (cmd, args) async => callChecked(f, [cmd, args]);

/// `new Command({...})`: the properties of cobra.Command that the console knows.
Object newCommand(Args a) {
  final Command c = Command(use: '');
  a.host.typeNamed('Command').assign(a.host, c, a.map(0));
  return c;
}

/// The function of a command for a script that calls it.
Function? _callRun(Command c, RunFunc? run) => run == null
    ? null
    : (Object? cmd, List<Object?>? args) =>
          run(cmd is Command ? cmd : c, [for (final Object? v in args ?? const []) toStringValue(v)]);

/// Sends to the connections that [to] describes (the SocketDestination of api.js).
void socketSend(BaseApp app, Map<String, Object?> to, Object frame) {
  List<String> list(Object? v) => (v! as List<Object?>).cast<String>();

  SocketDestination d = to['sender'] == null
      ? app.ws()
      : SocketHub.of(app).from(to['sender']! as String);
  if (to['local'] == true) d = d.local;
  if (to['of'] case final String path) d = d.of(path);
  if (to['rooms'] case final Object rooms) d = d.toRooms(list(rooms));
  if (to['users'] case [final String collection, final Object ids]) d = d.toUsers(list(ids), collection);
  if (to['socket'] case final String id) d = d.toSocket(id);
  for (final Object? room in to['except'] as List<Object?>? ?? const <Object?>[]) {
    d = d.except(room! as String);
  }
  for (final Object? user in to['exceptUsers'] as List<Object?>? ?? const <Object?>[]) {
    if (user case [final String collection, final String id]) d = d.exceptUser(id, collection);
  }
  d.send(frame);
}

// The same as cronAdd() and cronRemove(), which also tell the other isolates.
FutureOr<Object?> _addCron(Cron c, Args a) {
  final FutureOr<Object?> Function(Args a)? add = a.host.functions['cronAdd'];
  if (add != null) return add(a);
  c.add(a.str(0), a.str(1), cronFunc(a.host.app, a.str(0), a.of<JsFunction>(2)));
  return null;
}

void _removeCron(Cron c, Args a, String id) {
  final FutureOr<Object?> Function(Args a)? remove = a.host.functions['cronRemove'];
  remove == null ? c.remove(id) : remove(Args(a.host, <Object?>[id]));
}

String? _name(Args a) => a[2] == null ? null : a.str(2);

Duration _seconds(Args a) => Duration(milliseconds: (toDouble(a[0]) * 1000).round());

Future<void> Function() _hook(Args a) {
  final JsFunction f = a.of<JsFunction>(0);
  return () async => callChecked(f, const []);
}

Future<bool> Function() _filter(Args a) {
  final JsFunction f = a.of<JsFunction>(0);
  return () async => Args(a.host, <Object?>[await callChecked(f, const [])]).boolean(0);
}

/// Makes a task of Dox with [make]. It is added when the file is loaded, as everything else.
Object? _addTask(Cron c, Args a, ScheduledTask Function(Cron c) make) {
  final BaseApp app = a.host.app;
  final ScheduledTask task = make(
    Cron(
      onError: (String name, Object e, _) =>
          app.logger().error('[cron] failed to execute task', ['name', name, 'error', errorMessage(e)]),
    )..setTimezone(c.timezone),
  );
  final FutureOr<Object?> Function(Args a)? add = a.host.functions['cronTask'];
  if (add != null) return add(Args(a.host, <Object?>[task]));
  c.put(task);
  return task;
}

/// What a cron job runs. Its errors go to the logs.
Future<void> Function() cronFunc(BaseApp app, String jobId, JsFunction f) => () async {
  try {
    await callChecked(f, const []);
  } catch (e) {
    app.logger().error('[cronAdd] failed to execute cron job', ['jobId', jobId, 'error', errorMessage(e)]);
  }
};

/// `$app.store()`. JSON values are shared by all isolates of the server, so that a script sees the same store in
/// every request, like in Go. Dart objects can only stay in their isolate.
class AppStore {
  AppStore._(this._app);

  factory AppStore.of(BaseApp app) => _all[app.store()] ??= AppStore._(app);

  static final Expando<AppStore> _all = Expando<AppStore>();
  static const String _prefix = 'js:';

  final BaseApp _app;
  late final local = _app.store();
  late final _shared = _app.sharedStore();

  String? getShared(String key) => _shared.getRaw('$_prefix$key');

  void setShared(String key, String json) {
    local.remove(key);
    _shared.setRaw('$_prefix$key', json);
  }

  void addShared(String key, String json) => _shared.addRaw('$_prefix$key', json);

  void setLocal(String key, Object? value) {
    _shared.remove('$_prefix$key');
    local.set(key, value);
  }

  bool has(String key) => local.has(key) || getShared(key) != null;

  void remove(String key) {
    local.remove(key);
    _shared.remove('$_prefix$key');
  }

  List<String> sharedKeys() => [
    for (final String k in _shared.keys())
      if (k.startsWith(_prefix)) k.substring(_prefix.length),
  ];

  Set<String> keys() => {...local.keys(), ...sharedKeys()};
}
