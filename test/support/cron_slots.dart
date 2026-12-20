// Dart only: the slots of a cron expression, as the JSON of Go's `Schedule`.
import 'package:dox_scheduler/dox_scheduler.dart' show CronExpression;
import 'package:pocketdox/src/tools/cron/cron.dart';

Map<String, Object> cronSlots(String expression) {
  final CronExpression c = parseCron(expression);
  Map<String, Object> slots(Set<int> s) => <String, Object>{for (final int i in s) '$i': const <String, Object>{}};
  return <String, Object>{
    'minutes': slots(c.minutes),
    'hours': slots(c.hours),
    'days': slots(c.daysOfMonth),
    'months': slots(c.months),
    'daysOfWeek': slots(c.daysOfWeek),
  };
}
