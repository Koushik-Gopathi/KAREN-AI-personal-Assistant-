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
  static String personSearch = ''; // what the last search in the contacts came to, without names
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

/// The checks for her name while she sleeps: how many, and which ones failed or were slow. Never what was
/// heard, but for a single word that may be her name misheard.
class WakeChecks {
  static const _kept = 5;
  int _worked = 0, _failed = 0, _slow = 0, _withoutWords = 0, _ignored = 0;
  final _troubles = <(String, DateTime)>[]; // newest first
  final _alike = <String>[]; // newest first

  /// A check was answered; [slowMs] is how long it took if that was too long.
  void worked({required bool words, int? slowMs}) {
    _worked++;
    if (!words) _withoutWords++;
    if (slowMs == null) return;
    _slow++;
    _note('slow: ${(slowMs / 1000).toStringAsFixed(1)} s');
  }

  void failed(String reason) {
    _failed++;
    _note('failed: $reason');
  }

  /// Steady noise, such as a fan, was not sent to be checked.
  void ignored() => _ignored++;

  /// [word] was heard where her name may have been said.
  void soundedAlike(String word) {
    _alike
      ..remove(word)
      ..insert(0, word);
    if (_alike.length > _kept) _alike.removeLast();
  }

  void _note(String what) {
    _troubles.insert(0, (what, DateTime.now()));
    if (_troubles.length > _kept) _troubles.removeLast();
  }

  void clear() {
    _worked = _failed = _slow = _withoutWords = _ignored = 0;
    _troubles.clear();
    _alike.clear();
  }

  String get summary => _worked + _failed + _ignored == 0
      ? 'none yet'
      : [
          '${_worked + _failed} done',
          if (_failed > 0) '$_failed failed',
          if (_slow > 0) '$_slow slow',
          if (_withoutWords > 0) '$_withoutWords without words',
          if (_ignored > 0) '$_ignored steady noise${_ignored == 1 ? '' : 's'} not sent',
        ].join(', ');

  String get alike => _alike.isEmpty ? '' : 'sounded a little like her name: ${_alike.join(', ')}';

  /// The last few that failed or were slow, newest first, one on each line.
  String get troubles => [for (final (what, at) in _troubles) '$what · ${Diag.ago(at)}'].join('\n');
}
