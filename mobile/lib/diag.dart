/// What the voice loop is doing, for the diagnostics screen. Written from everywhere, never read by
/// the loop itself: hearing and speaking both fail silently, so this turns "it doesn't work" into a fact.
class Diag {
  static String heard = '';
  static DateTime? heardAt;
  static int sttMs = 0;
  static String wakeHeard = '';
  static int clipsPlayed = 0;
  static int clipsFailed = 0;
  static String lastError = '';
  static DateTime? lastErrorAt;
  static int bargeIns = 0;
  static int echoesIgnored = 0;
  static final wakeChecks = WakeChecks();

  static void error(Object e) {
    lastError = '$e';
    lastErrorAt = DateTime.now();
  }

  /// A sentence the cloud voice or the player failed on.
  static void clipFailed(Object e) {
    clipsFailed++;
    error(e);
  }

  static String ago(DateTime? t) {
    if (t == null) return 'never';
    final s = DateTime.now().difference(t).inSeconds;
    return s < 60 ? '${s}s ago' : '${s ~/ 60} min ago';
  }
}

/// The checks for her name while she sleeps: how many, and which ones failed or were slow. Never the words heard.
class WakeChecks {
  static const _kept = 5;
  int done = 0, withoutWords = 0;
  final _troubles = <(String, DateTime)>[]; // newest first

  void trouble(String what) {
    _troubles.insert(0, (what, DateTime.now()));
    if (_troubles.length > _kept) _troubles.removeLast();
  }

  void clear() {
    done = withoutWords = 0;
    _troubles.clear();
  }

  String get summary => done == 0 ? 'none yet' : '$done done${withoutWords > 0 ? ', $withoutWords without words' : ''}';

  /// The last few that failed or were slow, newest first, one on each line.
  String get troubles => [for (final (what, at) in _troubles) '$what · ${Diag.ago(at)}'].join('\n');
}
