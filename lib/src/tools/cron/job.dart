// Ported from: tools/cron/job.go
import 'dart:async';

import 'package:dox_annotation/dox_annotation.dart';

import 'schedule.dart';

/// A single registered cron job.
class Job implements JsonWritable {
  Job(this._id, this._schedule, this._fn);

  final String _id;
  final Schedule _schedule;
  final FutureOr<void> Function() _fn;

  /// The cron job id.
  String id() => _id;

  /// The plain cron job schedule expression.
  String expression() => _schedule.rawExpr;

  /// Whether the job has to run at [moment].
  bool isDue(Moment moment) => _schedule.isDue(moment);

  /// Runs the cron job function.
  FutureOr<void> run() => _fn();

  Map<String, String> toJson() => <String, String>{
    'id': id(),
    'expression': expression(),
  };

  @override
  void writeJson(JsonWriter writer) {
    writer
      ..startObject()
      ..key('id')
      ..string(id())
      ..key('expression')
      ..string(expression())
      ..endObject();
  }
}
