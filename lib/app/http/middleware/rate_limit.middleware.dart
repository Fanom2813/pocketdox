// Ported from: apis/middlewares_rate_limit.go
//
// The counters are in the shared store, so a limit holds for all isolates together.
import 'dart:typed_data';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'package:pocketdox/src/native/shared.dart';
import 'package:pocketdox/src/tools/router/router.dart';
import 'package:pocketdox/src/tools/netip.dart';

const String defaultRateLimitMiddlewareId = 'pbRateLimit';
const int defaultRateLimitMiddlewarePriority = -1000;

const String _rateLimitersCronKey = '__pbRateLimitersCleanup__';
const String _keyPrefix = '@pbRateLimiters:';

/// rateLimit defines the global rate limit middleware.
///
/// This middleware is registered by default for all routes.
Handler<RequestEvent> rateLimit() => BeforeHandler<RequestEvent>(
  id: defaultRateLimitMiddlewareId,
  priority: defaultRateLimitMiddlewarePriority,
  before: (RequestEvent e) {
    checkPathRateLimit(e);
    return true;
  },
);

/// Counts [e] for the rule of its path, or for the one of other [labels], eg. `['POST /api/realtime']`.
void checkPathRateLimit(RequestEvent e, [List<String>? labels]) {
  if (_skipRateLimit(e)) return;
  final RateLimitRule? rule = e.app.settings().rateLimits.findRateLimitRule(
    labels ?? _defaultRateLimitLabels(e),
    _defaultRateLimitAudience(e),
  );
  if (rule != null) _checkRateLimit(e, rule.label + rule.audience, rule);
}

/// collectionPathRateLimit defines a rate limit middleware for the internal collection handlers.
Handler<RequestEvent> collectionPathRateLimit(String collectionPathParam, [List<String> baseTags = const <String>[]]) =>
    BeforeHandler<RequestEvent>(
      id: defaultRateLimitMiddlewareId,
      priority: defaultRateLimitMiddlewarePriority,
      before: (RequestEvent e) {
        final Collection collection;
        try {
          collection = e.app.findCachedCollectionByNameOrId(
            e.pathValue(collectionPathParam == '' ? 'collection' : collectionPathParam),
          );
        } on Exception catch (err) {
          throw e.notFoundError('Missing or invalid collection context.', err);
        }
        checkCollectionRateLimit(e, collection, baseTags);
        return true;
      },
    );

/// checkCollectionRateLimit checks whether the current request satisfy the
/// rate limit configuration for the specific collection.
///
/// Each baseTags entry will be prefixed with the collection name and its wildcard variant.
void checkCollectionRateLimit(RequestEvent e, Collection collection, List<String> baseTags) {
  if (_skipRateLimit(e)) return;

  final RateLimitRule? rule = e.app.settings().rateLimits.findRateLimitRule(<String>[
    // add first the primary labels (aka. ["collectionName:action1", "collectionName:action2"])
    for (final String tag in baseTags) '${collection.name}:$tag',
    // add the wildcard labels (aka. [..., "*:action1","*:action2", "*"])
    for (final String tag in baseTags) '*:$tag',
    ..._defaultRateLimitLabels(e),
  ], _defaultRateLimitAudience(e));

  if (rule != null) {
    _checkRateLimit(e, '${collection.id}${e.state.pattern}${baseTags.join()}${rule.audience}', rule);
  }
}

/// isIPInList checks if the specified IP is in a list of other individual IPs or subnets.
bool isIPInList(List<String> ipsOrSubnets, String ip) {
  if (ipsOrSubnets.isEmpty || ip == '') return false;

  // normalize
  final Uint8List? search = parseAddr(ip, allowZone: true);
  if (search == null) return false;

  for (final String item in ipsOrSubnets) {
    // subnet?
    final Prefix? prefix = Prefix.tryParse(item);
    if (prefix != null) {
      if (prefix.contains(search)) return true;
      continue;
    }
    // individual ip?
    final Uint8List? addr = parseAddr(item, allowZone: true);
    if (addr != null && addr.length == search.length && _sameBytes(addr, search)) return true;
  }
  return false;
}

bool _sameBytes(Uint8List a, Uint8List b) {
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

// -------------------------------------------------------------------

void _checkRateLimit(RequestEvent e, String rtId, RateLimitRule rule) {
  switch (rule.audience) {
    case rateLimitRuleAudienceGuest when e.auth != null:
    case rateLimitRuleAudienceAuth when e.auth == null:
      return;
  }
  final String client = e.realIP();
  if (client == '') {
    e.app.logger().warn('Empty rate limit client key');
    return;
  }
  if (!_allowed(e.app, client, rtId, rule)) {
    throw e.tooManyRequestsError('', AppError('triggered rate limit rule: $rule'));
  }
}

/// Like [_checkRateLimit], without the audience and without an error.
bool allowRate(RequestEvent e, String rtId, RateLimitRule rule) {
  final String client = e.realIP();
  return client == '' || _allowed(e.app, client, rtId, rule);
}

bool _allowed(App app, String client, String rtId, RateLimitRule rule) {
  // a change of the settings starts all counters again, so their version is part of the key
  final String key = '$_keyPrefix${app.settingsVersion.current}:${rule.duration}:$rtId:$client';
  return _consume(app.sharedStore(), key, rule.maxRequests, rule.duration);
}

/// consume decreases the current allowance with 1 (if not exhausted already).
///
/// It returns false if the allowance has been already exhausted and the user
/// has to wait until it resets back to its maxAllowed value.
///
/// It implements the fixed window rate limit strategy. The value is "start of the window:available".
bool _consume(SharedStore store, String key, int maxAllowed, int interval) {
  final int now = _unixNow();
  while (true) {
    final String? raw = store.getRaw(key);
    if (raw == null) {
      if (maxAllowed <= 0) return false;
      if (store.addRaw(key, '$now:${maxAllowed - 1}')) return true;
      continue;
    }
    final int colon = raw.indexOf(':');
    int start = int.parse(raw.substring(0, colon));
    int available = int.parse(raw.substring(colon + 1));
    if (now - start >= interval) {
      available = maxAllowed;
      start = now;
    }
    if (available <= 0) return false;
    // another isolate may have changed it in between
    if (store.swapRaw(key, raw, '$start:${available - 1}')) return true;
  }
}

int _unixNow() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

/// Removes the counters that are not used any more, once per hour.
///
/// Go adds the job with the first limited request, which can also be an OTP or a list with limits off. Only the
/// first isolate runs the jobs and it may not be the one with that request, so here the job is always there.
void bindRateLimitersCleanup(App app) {
  // offset a little since too many cleanup tasks execute at 00
  app.cron().mustAdd(_rateLimitersCronKey, '2 * * * *', () => cleanRateLimiters(app));
}

void cleanRateLimiters(App app, {int minDeleteInterval = 1800}) {
  final SharedStore store = app.sharedStore();
  final String current = '${app.settingsVersion.current}';
  final int now = _unixNow();
  for (final String key in store.keys()) {
    if (!key.startsWith(_keyPrefix)) continue;
    final List<String> parts = key.substring(_keyPrefix.length).split(':');
    final String? raw = store.getRaw(key);
    if (raw == null) continue;
    final int start = int.parse(raw.substring(0, raw.indexOf(':')));
    if (parts[0] != current || now - (start + int.parse(parts[1])) > minDeleteInterval) store.remove(key);
  }
}

bool _skipRateLimit(RequestEvent e) {
  final RateLimitsConfig limits = e.app.settings().rateLimits;
  return !limits.enabled ||
      e.hasSuperuserAuth() ||
      (limits.excludedIPs.isNotEmpty && isIPInList(limits.excludedIPs, e.realIP()));
}

const List<String> _defaultAuthAudience = <String>[rateLimitRuleAudienceAll, rateLimitRuleAudienceAuth];
const List<String> _defaultGuestAudience = <String>[rateLimitRuleAudienceAll, rateLimitRuleAudienceGuest];

List<String> _defaultRateLimitAudience(RequestEvent e) => e.auth != null ? _defaultAuthAudience : _defaultGuestAudience;

List<String> _defaultRateLimitLabels(RequestEvent e) {
  final String path = Uri.decodeFull(e.uri.path);
  return <String>['${e.request.method} $path', path];
}
