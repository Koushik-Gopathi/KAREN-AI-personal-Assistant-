import 'dart:math' show log, min;

/// What the user asked Karen to remember. The newest go with every question; an older one goes along when the question
/// is about it.
class OldMemories {
  /// How many of the newest go with every question.
  static const always = 40;
  static const _most = 5, _room = 600; // characters

  /// The tool the Brain looks with when the words of the question found nothing: "my mother" for "Amma". Only sent when
  /// there are older ones.
  static const tool = 'find_memory';
  static final definition = {
    'type': 'function',
    'function': {
      'name': tool,
      'description': 'Look through the older things the user asked you to remember; you only see the newest. Use it before '
          "you say you don't know something about the user.",
      'parameters': {
        'type': 'object',
        'properties': {
          'about': {'type': 'string', 'description': 'words that may be in it, also other words for the same, in English and in the user\'s language'}
        },
        'required': ['about'],
      },
    },
  };

  /// The ones of [facts] that share words with [question], the best first. A word that few of them have counts for more.
  static List<String> about(String question, List<String> facts) {
    final asked = _words(question);
    if (asked.isEmpty || facts.isEmpty) return const [];
    final words = [for (final f in facts) _words(f)];
    final weight = {
      for (final a in asked) a: log(1 + facts.length / (1 + words.where((w) => w.any((x) => _same(a, x))).length)),
    };
    final found = [
      for (final (i, w) in words.indexed)
        if (asked.where((a) => w.any((x) => _same(a, x))) case final hits when hits.isNotEmpty)
          (facts[i], hits.fold(0.0, (n, a) => n + weight[a]!), i),
    ]..sort((a, b) => a.$2 == b.$2 ? b.$3.compareTo(a.$3) : b.$2.compareTo(a.$2));
    final kept = <String>[];
    var room = _room;
    for (final (fact, score, _) in found.take(_most)) {
      if (score < found.first.$2 / 2) break;
      if (kept.isNotEmpty && fact.length > room) continue;
      kept.add(fact.length > _room ? '${fact.substring(0, _room)}…' : fact);
      room -= fact.length;
    }
    return kept;
  }

  /// The same word but for its ending: park, parked, parking; study, studies.
  static bool _same(String a, String b) {
    if (a == b) return true;
    var n = 0;
    while (n < a.length && n < b.length && a.codeUnitAt(n) == b.codeUnitAt(n)) {
      n++;
    }
    return min(a.length, b.length) >= 3 && n >= 3 && n >= min(a.length, b.length) - 1 && a.length - n <= 3 && b.length - n <= 3 &&
        (n >= 4 || (a.length - n <= 1 && b.length - n <= 1 && min(a.length, b.length) == n));
  }

  static const _small = {
    'the', 'an', 'my', 'me', 'you', 'your', 'we', 'our', 'is', 'was', 'were', 'are', 'am', 'be', 'been', 'did', 'do', 'does',
    'what', 'when', 'which', 'who', 'whose', 'where', 'why', 'how', 'that', 'this', 'it', 'its', 'of', 'on', 'in', 'at', 'to',
    'for', 'from', 'by', 'and', 'or', 'not', 'with', 'about', 'has', 'have', 'had', 'can', 'could', 'will', 'would', 'should',
    'ask', 'asked', 'tell', 'told', 'said', 'say', 'know', 'remember', 'remembered', 'please', 'karen', 'user', 'like', 'likes',
    'any', 'some', 'there', 'he', 'she', 'his', 'her', 'they', 'their', 'much', 'many',
  };
  static Set<String> _words(String s) => {
        for (final m in RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true).allMatches(s.toLowerCase().replaceAll(RegExp(r"['’]s\b"), '')))
          if (m.group(0)! case final w when w.length > 1 && !_small.contains(w)) w,
      };
}
