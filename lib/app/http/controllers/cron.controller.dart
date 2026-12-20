// Ported from: apis/cron.go
import 'dart:async';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/tools/cron/cron.dart';

/// /api/crons
abstract final class CronController {
  static void index(RequestEvent e) {
    final List<Job> jobs = e.app.cron().jobs();
    // the system jobs are last, in the order they were added
    bool isSystem(Job j) => j.id().startsWith('__pb');
    e.json(200, <Job>[
      ...jobs.where((Job j) => !isSystem(j)).toList()..sort((Job a, Job b) => a.id().compareTo(b.id())),
      ...jobs.where(isSystem),
    ]);
  }

  static void run(RequestEvent e) {
    final String cronId = e.pathValue('id');
    final Job? job = e.app.cron().jobs().where((Job j) => j.id() == cronId).firstOrNull;
    if (job == null) throw e.notFoundError('Missing or invalid cron job');

    final App app = e.app;
    unawaited(
      Future<void>(job.run).catchError((Object err) {
        app.logger().error('Cron job failed', <Object?>['id', cronId, 'error', err]);
      }),
    );
    e.noContent(204);
  }
}
