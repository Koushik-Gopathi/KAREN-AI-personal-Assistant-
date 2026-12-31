/// Where a question can be sent, what can go wrong there, and how long that place is then left alone.
library;

import 'dart:convert';

import 'config.dart';

/// One model at one service. [provider] is a key of [AnviConfig.brains].
class BrainRoute {
  final String provider;
  final String model;
  const BrainRoute(this.provider, this.model);

  bool get onGroq => provider == 'groq';

  /// A free OpenRouter model, whose owner may keep what it is sent: never for private words.
  bool get keepsWords => model.endsWith(':free');
  bool get paid => !onGroq && !keepsWords;
  String get service => onGroq ? 'Groq' : 'OpenRouter';

  static const _spoken = {
    'openai/gpt-oss-120b': ('Groq', 'the free one'),
    'openai/gpt-oss-20b': ("Groq's smaller model", 'also free'),
    'google/gemma-4-26b-a4b-it:free': ('Gemma', 'a free one on OpenRouter'),
    'anthropic/claude-haiku-5.5': ('Claude Haiku', 'the paid one'),
    'google/gemini-3.1-flash-lite': ('Gemini', 'another paid one'),
  };

  /// As Karen says it: "Groq", and with what it costs, "Groq, the free one".
  String get shortName => _spoken[model]?.$1 ?? 'a model on $service';
  String get name => '$shortName, ${_spoken[model]?.$2 ?? (paid ? 'a paid one' : 'a free one')}';

  /// Claude Haiku 5.5 takes no temperature, and thinks before it answers unless told not to. Karen's answers
  /// are short, and thinking would use up the room for them.
  Map<String, dynamic> settings(double temperature) => model.startsWith('anthropic/')
      ? {'reasoning': {'effort': 'none'}}
      : {'temperature': temperature};

  @override
  String toString() => '$service ${model.split('/').last}';
}

/// The Brain that gave an answer, and why it was that one.
class Answerer {
  final BrainRoute route;

  /// Goes on from "because ...". About Brains only: never anything the user or a message said.
  final String why;
  const Answerer(this.route, this.why);

  @override
  String toString() => '${route.name}, because $why';

  Map<String, dynamic> toJson() => {'provider': route.provider, 'model': route.model, 'why': why};

  /// Null when it is missing or damaged: the turn it belongs to is still good.
  static Answerer? fromJson(Object? json) => switch (json) {
        {'provider': final String provider, 'model': final String model, 'why': final String why} =>
          Answerer(BrainRoute(provider, model), why),
        _ => null,
      };
}

enum Trouble {
  busy,
  down,
  unreachable,
  refused,
  dayLimit,
  credit,
  key,
  gone;

  /// In plain words, for the user.
  String at(String service) => switch (this) {
        busy => '$service is busy',
        down => "$service isn't working right now",
        unreachable => "I can't reach $service",
        refused => "$service couldn't take that question",
        dayLimit => "today's free $service limit is used up",
        credit => 'your $service credit is finished',
        key => '$service rejected the key on this phone',
        gone => '$service no longer has the model I use',
      };

  /// What the user can do about it.
  String advice(String service) => switch (this) {
        busy || down => 'Try again in a minute.',
        unreachable => 'Check the internet and try again.',
        refused => 'Try asking it another way.',
        dayLimit => 'Try again tomorrow.',
        credit => 'Add credit at $service.',
        key => 'Scan the setup code again.',
        gone => 'I need an update for that.',
      };

  /// Why [brain] didn't give an earlier answer, for the Brain to tell the user.
  String then(String brain) => switch (this) {
        busy => '$brain was busy',
        down => "$brain wasn't working",
        unreachable => "$brain couldn't be reached",
        refused => "$brain couldn't take that question",
        dayLimit => "today's free limit of $brain was used up",
        credit => "the user's OpenRouter credit was finished",
        key => 'the key for $brain was rejected',
        gone => '$brain was no longer offered',
      };
}

/// A route that couldn't answer, and until when it isn't worth asking again.
class RouteFailure implements Exception {
  final Trouble trouble;
  final int status;
  final DateTime until;

  /// The tool the model called without having been sent it.
  final String? missingTool;
  const RouteFailure(this.trouble, this.status, this.until, {this.missingTool});

  /// From an HTTP error, or from an error inside a stream ([error] is then its `error` object).
  factory RouteFailure.of(int status, Map<String, String> headers, String body, DateTime now) {
    final midnight = DateTime(now.year, now.month, now.day + 1);
    RouteFailure rest(Trouble trouble, Duration standard) =>
        RouteFailure(trouble, status, now.add(_retryAfter(headers, body) ?? standard));
    RouteFailure today(Trouble trouble) => RouteFailure(trouble, status, midnight);
    bool says(String pattern) => RegExp(pattern, caseSensitive: false).hasMatch(body);

    // Groq's own model wrote a tool call it couldn't read: asking again often works
    if (says('tool_use_failed')) {
      return RouteFailure(Trouble.refused, status, now.add(const Duration(seconds: 2)),
          missingTool: RegExp(r"call tool '(\w+)' which was not").firstMatch(body)?.group(1));
    }
    if (says(r'decommissioned|not a valid model|model_not_found|model_permission')) return today(Trouble.gone);
    switch (status) {
      case 402 when says('in_flight'): // too many at once, not an empty account
        return rest(Trouble.busy, const Duration(seconds: 20));
      case 402:
        return today(Trouble.credit);
      case 401:
        return today(Trouble.key);
      case 403 when says(r'moderation|flagged|network|region'): // this question or this place, not the key
        return rest(Trouble.refused, const Duration(minutes: 1));
      case 403 when says(r'\b(limit|budget|credits?)\b'):
        return today(Trouble.credit);
      case 403:
        return today(Trouble.key);
      case 404:
        return today(Trouble.gone);
      case 429 || 498 when says(r'per[ -]day|\([TR]PD\)|daily'):
        return RouteFailure(Trouble.dayLimit, status, _reset(headers, now) ?? midnight);
      case 429 || 498:
        return rest(Trouble.busy, const Duration(seconds: 20));
      case 413:
        return RouteFailure(Trouble.refused, status, now.add(const Duration(seconds: 2)));
      case 408 || >= 500:
        return rest(Trouble.down, const Duration(seconds: 15));
      default:
        return RouteFailure(Trouble.refused, status, now.add(const Duration(minutes: 1)));
    }
  }

  factory RouteFailure.inStream(Object error, DateTime now) {
    final code = error is Map ? error['code'] ?? error['status_code'] : null;
    final status = switch (code) {
      final num n => n.toInt(),
      'rate_limit_exceeded' => 429,
      _ => 500,
    };
    return RouteFailure.of(status, const {}, jsonEncode(error), now);
  }

  static Duration? _retryAfter(Map<String, String> headers, String body) {
    final header = double.tryParse(headers['retry-after'] ?? '');
    if (header != null) return Duration(milliseconds: (header * 1000).round());
    final m = RegExp(r'try again in (?:(\d+)h)?(?:(\d+)m)?([\d.]+)s').firstMatch(body);
    if (m == null) return null;
    final seconds = int.parse(m.group(1) ?? '0') * 3600 + int.parse(m.group(2) ?? '0') * 60 + double.parse(m.group(3)!);
    return Duration(milliseconds: (seconds * 1000).round());
  }

  /// When OpenRouter's day starts again (milliseconds since 1970). It isn't midnight in India.
  static DateTime? _reset(Map<String, String> headers, DateTime now) {
    final ms = int.tryParse(headers['x-ratelimit-reset'] ?? '');
    if (ms == null) return null;
    final at = DateTime.fromMillisecondsSinceEpoch(ms);
    return at.isAfter(now) && at.difference(now) <= const Duration(days: 1) ? at : null;
  }
}

/// The routes left alone for now. Kept only while the app runs, so opening it again after adding credit or
/// a new key tries them at once.
class RouteRests {
  final AnviConfig cfg;
  final _until = <String, RouteFailure>{};
  RouteRests(this.cfg);

  // Private calls go only to services that keep nothing, so one that is missing there may work for the rest.
  String _model(BrainRoute r, bool private) => '${r.model}${private && r.paid ? ' private' : ''}';
  String _key(BrainRoute r) => 'key ${cfg.keyFor(r.provider)}';
  String _credit(BrainRoute r) => 'credit ${cfg.keyFor(r.provider)}';

  /// A rejected key stops everything it opens, and finished credit every paid model; the rest is one model's trouble.
  void add(BrainRoute route, RouteFailure failure, {required bool private}) {
    _until[_model(route, private)] = failure;
    if (failure.trouble == Trouble.key) _until[_key(route)] = failure;
    if (failure.trouble == Trouble.credit) _until[_credit(route)] = failure;
  }

  /// Why [route] is left alone at [now], or null when it can be asked.
  RouteFailure? of(BrainRoute route, DateTime now, {required bool private}) {
    RouteFailure? longest;
    for (final id in [_model(route, private), _key(route), if (route.paid) _credit(route)]) {
      final f = _until[id];
      if (f != null && f.until.isAfter(now) && (longest == null || f.until.isAfter(longest.until))) longest = f;
    }
    return longest;
  }
}
