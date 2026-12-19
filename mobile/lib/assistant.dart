import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:wakelock_plus/wakelock_plus.dart';

import 'brain.dart';
import 'config.dart';
import 'diag.dart';
import 'orb.dart';
import 'sounds.dart';
import 'store.dart';
import 'tools.dart';
import 'voice.dart';

class CodeBlock {
  final String lang;
  final String? filename;
  final String code;
  CodeBlock(this.lang, this.filename, this.code);
}

// "Karen" as speech-to-text may spell it (Karen, Caren, Karan, Karin, Keren...)
final _karenRe = RegExp(r'\b[kc](?:a|e|ae|ai)r+(?:e|a|i|y)n+\b', caseSensitive: false);
RegExp? _customRe;
String _customFor = '';

/// Matches the wake word chosen in settings (fuzzy for "Karen").
RegExp get _wakeRe {
  final word = Store.instance.wakeWord.toLowerCase().replaceAll(RegExp(r'[^a-z\s]'), ' ').trim();
  if (word.isEmpty || word == 'karen') return _karenRe;
  if (word != _customFor) {
    _customFor = word;
    _customRe = RegExp('\\b${word.split(RegExp(r'\s+')).map(RegExp.escape).join(r'\s*')}\\b', caseSensitive: false);
  }
  return _customRe!;
}
const _sleepWords = {
  'hey', 'hi', 'ok', 'okay', 'go', 'to', 'sleep', 'bye', 'by', 'goodbye', 'good', 'night', 'stop', 'thanks', 'thank',
  'you', 'that', 's', 'all', 'please', 'now', 'shut', 'down', 'standby', 'pause', 'the', 'a'
};

String _normalize(String t) => ' ${t.toLowerCase().replaceAll(RegExp(r'[^a-z\s]'), ' ').replaceAll(RegExp(r'\s+'), ' ')} ';
bool hasWakeWord(String t) => _wakeRe.hasMatch(_normalize(t));

/// "Karen", "bye Karen", "Karen go to sleep" -> true;  "Karen what's the time" -> false
bool isSleepCommand(String t) {
  final n = _normalize(t);
  if (!_wakeRe.hasMatch(n)) return false;
  return n.replaceAll(_wakeRe, ' ').trim().split(' ').where((w) => w.isNotEmpty && !_sleepWords.contains(w)).isEmpty;
}

/// "Karen, what's the time?" -> "what's the time?"
String afterWakeWord(String t) {
  final m = _wakeRe.firstMatch(t);
  if (m == null) return '';
  final rest = t.substring(m.end).replaceFirst(RegExp(r'^[\s,.!?:;-]+'), '').trim();
  return rest.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length >= 2 ? rest : '';
}

/// Runs a conversation: wake word, listening, thinking, speaking.
class Assistant extends ChangeNotifier {
  final AnviConfig cfg;
  final http.Client client;
  late final Deepgram deepgram = Deepgram(cfg, client);
  late final Tools tools = Tools(cfg, client);
  late final Brain brain = Brain(cfg, client, tools);
  final MicListener mic;
  final SpeechPlayer player;

  OrbMode mode = OrbMode.sleep;
  bool awake = false;
  bool passive = false; // asleep but listening for "Karen"
  bool _offScreen = false;

  /// Off screen without background listening: the mic must stay off.
  bool get paused => _offScreen && !Store.instance.backgroundListening;
  String you = '';
  String reply = '';
  String detail = '';
  String? error;
  List<CodeBlock> code = [];
  final steps = <(String, String)>[]; // what Karen did this turn: (text, outcome)
  final _codeShown = StreamController<List<CodeBlock>>.broadcast();
  Stream<List<CodeBlock>> get onCode => _codeShown.stream;

  int _gen = 0;
  bool _checkingWake = false;
  Timer? _errorTimer;

  Assistant(this.cfg, {http.Client? client, MicListener? mic, Speaker? speaker})
      : client = client ?? http.Client(),
        mic = mic ?? MicListener(),
        player = SpeechPlayer(speaker) {
    player.onStart = () {
      if (mode == OrbMode.thinking) _setMode(OrbMode.speaking);
      _startBargeListening();
    };
    player.onProblem = _showError;
  }

  String get status {
    if (error != null) return error!;
    return switch (mode) {
      OrbMode.sleep => passive ? 'say “${Store.instance.wakeWord}” to wake' : 'tap to wake',
      OrbMode.listening => 'listening...',
      OrbMode.thinking => detail.isNotEmpty ? '${detail.replaceAll(RegExp(r'\.+$'), '')}...' : 'thinking...',
      OrbMode.speaking => 'speaking...',
    };
  }

  String get hint => switch (mode) {
        OrbMode.sleep => passive ? 'or tap the orb' : 'tap the orb',
        OrbMode.listening => 'speak naturally · say “${Store.instance.wakeWord}” to sleep',
        OrbMode.thinking => 'tap to cancel',
        OrbMode.speaking => 'tap to interrupt',
      };

  double get level => mic.level;

  void _setMode(OrbMode m) {
    mode = m;
    notifyListeners();
  }

  void _showError(String message) {
    Diag.error(message);
    Sounds.play('error');
    error = message.length > 90 ? '${message.substring(0, 90)}…' : message;
    notifyListeners();
    _errorTimer?.cancel();
    _errorTimer = Timer(const Duration(seconds: 4), () {
      error = null;
      notifyListeners();
    });
  }

  // --- sleep / wake ---------------------------------------------------------
  Future<void> startPassive() async {
    if (awake || paused) return;
    _plainMic();
    mic.asleep = true;
    mic.onUtterance = _onWakeCandidate;
    passive = await mic.start();
    if (!passive) _showError('${Store.instance.wakeWord} needs microphone permission');
    notifyListeners();
  }

  Future<void> _onWakeCandidate(Uint8List wav) async {
    if (awake || _checkingWake) return;
    _checkingWake = true;
    try {
      final text = await deepgram.transcribe(wav, wake: true);
      if (!awake && hasWakeWord(text) && !(isSleepCommand(text) && afterWakeWord(text).isNotEmpty)) {
        await wakeUp(afterWakeWord(text));
      }
    } catch (_) {
      // offline for a moment: keep listening
    } finally {
      _checkingWake = false;
    }
  }

  Future<void> wakeUp([String request = '']) async {
    if (awake) return;
    awake = true;
    passive = false;
    Sounds.play('wake');
    HapticFeedback.mediumImpact();
    WakelockPlus.enable().catchError((_) {}); // no screen when running in the background
    if (request.isNotEmpty) {
      await mic.stop();
      return ask(request);
    }
    await listen();
  }

  Future<void> goToSleep() async {
    _gen++;
    _stopResting();
    await player.stop();
    awake = false;
    detail = '';
    Sounds.play('sleep');
    HapticFeedback.lightImpact();
    WakelockPlus.disable().catchError((_) {});
    _setMode(OrbMode.sleep);
    await mic.stop();
    await startPassive();
  }

  Future<void> _afterTurn() async {
    if (awake) {
      await listen();
    } else {
      _setMode(OrbMode.sleep);
      await startPassive();
    }
  }

  /// Orb tap: interrupt, wake up, or go to sleep.
  Future<void> tap() async {
    if (mode == OrbMode.thinking || mode == OrbMode.speaking) {
      _gen++;
      await player.stop();
      return _afterTurn();
    }
    if (awake) return goToSleep();
    await mic.stop();
    return wakeUp();
  }

  // --- talking over Karen (barge-in) ---------------------------------------------
  bool _bargeChecking = false;
  static final _stopOnly = RegExp(
      r'^\s*(?:(?:hey|ok|okay|no|please|karen)[\s,.!]*)*(?:stop|wait|enough|shut up|be quiet|quiet|cancel|hold on|pause)'
      r'(?:[\s,.!]*(?:it|that|talking|please|karen))*[\s.!]*$',
      caseSensitive: false);
  static const _fillerLines = [
    'one sec let me check', 'let me look that up', 'give me a second', 'running a speed test this takes about 15 seconds',
    'on it', 'opening the camera',
  ];

  void _plainMic() {
    mic.strict = false;
    mic.onSpeechStart = null;
    mic.onFalseStart = null;
    player.duck(false);
  }

  /// While Karen talks, keep listening for the user talking over her.
  Future<void> _startBargeListening() async {
    if (!Store.instance.bargeIn || paused || _bargeChecking || mode != OrbMode.speaking) return;
    mic
      ..asleep = false
      ..strict = true
      ..onUtterance = _onBargeIn
      ..onSpeechStart = (() => player.duck(true))
      ..onFalseStart = (() => player.duck(false));
    await mic.start();
  }

  /// Words Karen herself is saying, picked up by the microphone.
  bool _isEcho(String text) {
    List<String> words(String t) =>
        RegExp(r'[a-z0-9\u0900-\u097f\u0c00-\u0c7f]{3,}').allMatches(t.toLowerCase()).map((m) => m.group(0)!).toList();
    final heard = words(text);
    if (heard.isEmpty) return true;
    final plain = text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (plain.isNotEmpty && _fillerLines.any((line) => line.contains(plain))) return true;
    final said = words(reply).toSet();
    return heard.where(said.contains).length / heard.length >= 0.6;
  }

  Future<void> _onBargeIn(Uint8List wav) async {
    if (mode != OrbMode.speaking || _bargeChecking) return;
    _bargeChecking = true;
    var text = '';
    try {
      text = await deepgram.transcribe(wav);
    } catch (_) {}
    _bargeChecking = false;
    final words = text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    final real = text.trim().isNotEmpty && !_isEcho(text) && (_stopOnly.hasMatch(text) || words >= 2);
    if (!real) {
      if (text.trim().isNotEmpty) Diag.echoesIgnored++;
      player.duck(false);
      return;
    }
    Diag.bargeIns++;
    _gen++;
    await player.stop();
    await mic.stop();
    _plainMic();
    if (isSleepCommand(text)) {
      you = text;
      reply = '';
      return goToSleep();
    }
    if (_stopOnly.hasMatch(text)) {
      you = text;
      notifyListeners();
      return _afterTurn();
    }
    await ask(text);
  }

  // --- listening --------------------------------------------------------------
  Future<void> listen() async {
    if (!awake) return;
    _setMode(OrbMode.listening);
    if (paused) return; // resume() starts the mic
    _resting ??= Timer(restAfter, _rest);
    _plainMic();
    mic.asleep = false;
    mic.onUtterance = _onUtterance;
    if (!await mic.start()) {
      _showError('${Store.instance.wakeWord} needs microphone permission');
      await goToSleep();
    }
  }

  /// Awake with nothing asked for this long, she goes back to sleep: being awake keeps the screen on and
  /// sends every sound nearby to be transcribed.
  static const restAfter = Duration(minutes: 2);
  Timer? _resting;

  void _rest() {
    // something is being said or checked right now: it may be a request, which cancels this
    if (mode != OrbMode.listening || mic.hearing) {
      _resting = Timer(const Duration(seconds: 5), _rest);
    } else {
      goToSleep();
    }
  }

  void _stopResting() {
    _resting?.cancel();
    _resting = null;
  }

  Future<void> _onUtterance(Uint8List wav) async {
    if (!awake || mode != OrbMode.listening) return;
    final gen = ++_gen;
    _setMode(OrbMode.thinking);
    await mic.stop(); // no echo, and replies play on the loudspeaker
    try {
      final text = await deepgram.transcribe(wav);
      if (gen != _gen) return;
      if (text.isEmpty) return listen();
      if (isSleepCommand(text)) {
        you = text;
        reply = '';
        return goToSleep();
      }
      await ask(text);
    } catch (e) {
      if (gen != _gen) return;
      _showError('$e');
      await listen();
    }
  }

  // --- a conversation turn ----------------------------------------------------
  final _clips = <Future<SpeechClip>>[];
  int _released = 0;
  bool _release = false, _filled = false;
  var _voices = AtMost(2); // the voice service refuses too many sentences at once
  Future<void> _pump = Future.value();

  void _queueSpeech(String sentence, [Future<Uint8List> Function(String)? synth]) {
    final text = Deepgram.cleanForSpeech(sentence);
    if (!Store.instance.speakReplies || !RegExp(r'[\w\u0900-\u097F\u0C00-\u0C7F]').hasMatch(text)) return;
    _clips.add(_clip(text, synth ?? deepgram.speak));
    _drain();
  }

  /// Without the cloud voice (no Telugu/Hindi key, or it failed) the clip has only its words, which the
  /// phone's own voice reads.
  Future<SpeechClip> _clip(String text, Future<Uint8List> Function(String) synth) async {
    if (Deepgram.indicLanguage(text).isNotEmpty && cfg.sarvamKey.isEmpty) return SpeechClip(text);
    final gen = _gen;
    try {
      return SpeechClip(text, await _voices.run(() async {
        if (gen != _gen) throw AnviError('interrupted'); // never played: don't spend a request on it
        return synth(text);
      }));
    } catch (e) {
      if (gen == _gen) Diag.clipFailed(e);
      return SpeechClip(text);
    }
  }

  void _drain() {
    if (!_release) return;
    final gen = _gen;
    while (_released < _clips.length) {
      final clip = _clips[_released++];
      _pump = _pump.then((_) async {
        final item = await clip;
        if (gen == _gen) player.add(item);
      });
    }
  }

  static const _fillers = ['One sec, let me check.', 'Let me look that up.', 'Give me a second.'];
  final _fillerCache = <String, Uint8List>{};

  Future<Uint8List> _filler(String text) async => _fillerCache[text] ??= await deepgram.speak(text);

  Future<void> ask(String text) async {
    final gen = ++_gen;
    _stopResting();
    you = text;
    reply = '';
    detail = '';
    steps.clear();
    _clips.clear();
    _released = 0;
    _release = false;
    _voices = AtMost(2); // not behind what's left of an interrupted reply
    _filled = false;
    _pump = Future.value();
    _setMode(OrbMode.thinking);
    await mic.stop();

    var full = '', spokenLen = 0, buffer = '', codeStarted = false;
    final sentenceEnd = RegExp(r'(?<=[.!?।…])["\x27)\]]*\s+');

    void feed(String more) {
      buffer += more;
      while (true) {
        final m = sentenceEnd.allMatches(buffer).where((m) => m.start >= 24).firstOrNull;
        if (m != null) {
          _queueSpeech(buffer.substring(0, m.end));
          buffer = buffer.substring(m.end);
          continue;
        }
        if (buffer.length > 260) {
          final cut = max(buffer.lastIndexOf(', ', 240), buffer.lastIndexOf(' ', 240));
          if (cut > 40) {
            _queueSpeech(buffer.substring(0, cut + 1));
            buffer = buffer.substring(cut + 1);
            continue;
          }
        }
        break;
      }
    }

    try {
      await for (final event in brain.ask(text)) {
        if (gen != _gen) return; // interrupted: leaving the loop cancels the stream
        switch (event) {
          case TextDelta(:final text):
            full += text;
            final (visible, hasCode) = visibleText(full, isFinal: false);
            if (visible.length > spokenLen) {
              feed(visible.substring(spokenLen));
              spokenLen = visible.length;
              reply = visible.replaceAll(RegExp(r'\s+'), ' ').trim();
            }
            if (hasCode && !codeStarted) {
              codeStarted = true;
              _queueSpeech(buffer); // say what came before the code now, not when the code is done
              buffer = '';
              detail = 'writing code';
              _release = true;
              _drain();
            }
            if (!hasCode && (visible.length > 160 || RegExp(r'[.!?]\s+[^\s`]').hasMatch(visible))) {
              _release = true;
              _drain();
            }
            notifyListeners();
          case ToolStarted(:final name, :final args):
            Sounds.play('tick');
            detail = toolStatus(name, args);
            if (!_filled && _clips.isEmpty && buffer.trim().isEmpty && Store.instance.language == 'english') {
              final filler = switch (name) {
                'web_search' || 'get_news' => _fillers[Random().nextInt(_fillers.length)],
                'speed_test' => 'Running a speed test, this takes about 15 seconds.',
                'look_with_camera' => args['source'] == 'gallery' ? null : 'Opening the camera.',
                'run_command' => 'On it.',
                _ => null,
              };
              if (filler != null) {
                _filled = true;
                _queueSpeech(filler, _filler);
              }
            }
            _release = true;
            _drain();
            notifyListeners();
          case StepDone(:final text, :final outcome):
            steps.add((text, outcome));
            if (steps.length > 6) steps.removeAt(0);
            notifyListeners();
          case StatusUpdate(:final text):
            detail = text;
            notifyListeners();
        }
      }
      if (gen != _gen) return;

      final (spoken, blocks) = splitCode(full);
      final (visible, _) = visibleText(full, isFinal: true); // everything but the code
      if (visible.length > spokenLen) feed(visible.substring(spokenLen));
      _queueSpeech(buffer);
      buffer = '';
      if (blocks.isNotEmpty) {
        code = blocks;
        _codeShown.add(blocks);
        final nothingSaid = _clips.length == (_filled ? 1 : 0);
        if (nothingSaid) _queueSpeech("Here's the code.");
      }
      _release = true;
      _drain();
      reply = spoken.isNotEmpty ? spoken : (blocks.isNotEmpty ? "Here's the code." : reply);
      notifyListeners();

      await _pump;
      await player.finished();
      if (gen != _gen) return;
      if (steps.isNotEmpty && steps.every((s) => s.$2 == 'done')) Sounds.play('done');
      unawaited(brain.tidy());
      await _afterTurn();
    } catch (e) {
      if (gen != _gen) return;
      _showError('$e');
      await _afterTurn();
    }
  }

  // --- app lifecycle ------------------------------------------------------------
  bool get _answering => mode == OrbMode.thinking || mode == OrbMode.speaking;

  Future<void> pause() async {
    _offScreen = true;
    if (!paused) return; // the foreground service keeps the mic alive
    passive = false;
    _stopResting();
    await mic.stop();
    // Finish the reply, with the mic off: "open WhatsApp" itself sends Karen off screen before she answers.
    if (_answering) return;
    _gen++;
    await player.stop();
    notifyListeners();
  }

  Future<void> resume() async {
    final wasPaused = paused;
    _offScreen = false;
    if (!wasPaused || _answering) return; // the turn goes back to listening when it ends
    await _afterTurn();
  }

  /// Starts a fresh Chat; the old one is kept.
  Future<void> newChat() async {
    you = '';
    reply = '';
    notifyListeners();
    await Store.instance.chats.startNew();
  }

  /// Goes back to an old Chat, with its last answer on screen; false when it can't be opened.
  Future<bool> continueChat(String id) async {
    if (!await Store.instance.chats.openChat(id)) return false;
    final last = Store.instance.chats.open.turns.last;
    you = last.you;
    reply = last.live ?? last.karen;
    notifyListeners();
    return true;
  }

  // --- code blocks ----------------------------------------------------------------
  static final _fence = RegExp(r'```([^\n`]*)\n(.*?)```', dotAll: true);

  static (String, bool) visibleText(String full, {required bool isFinal}) {
    var out = full.replaceAll(_fence, ' ');
    var hasCode = out != full;
    final open = out.indexOf('```');
    if (open >= 0) {
      out = out.substring(0, open);
      hasCode = true;
    } else if (!isFinal) {
      final trimmed = out.replaceFirst(RegExp(r'`{1,2}$'), '');
      out = trimmed;
    }
    return (out, hasCode);
  }

  static (String, List<CodeBlock>) splitCode(String text) {
    CodeBlock block(String info, String body) {
      final parts = info.replaceAll('title=', ' ').replaceAll(':', ' ').trim().split(RegExp(r'\s+'));
      final lang = parts.isNotEmpty && !parts.first.contains('.') ? parts.first.toLowerCase() : '';
      final filename = parts.where((p) => p.contains('.')).firstOrNull;
      return CodeBlock(lang, filename, body.trimRight());
    }

    final blocks = [for (final m in _fence.allMatches(text)) block(m.group(1)!, m.group(2)!)];
    var spoken = text.replaceAll(_fence, ' ');
    final open = spoken.indexOf('```');
    if (open >= 0) {
      final tail = spoken.substring(open + 3);
      final nl = tail.indexOf('\n');
      blocks.add(block(nl >= 0 ? tail.substring(0, nl) : tail, nl >= 0 ? tail.substring(nl + 1) : ''));
      spoken = spoken.substring(0, open);
    }
    return (spoken.replaceAll(RegExp(r'\s+'), ' ').trim(), blocks.where((b) => b.code.trim().isNotEmpty).toList());
  }

  @override
  void dispose() {
    _stopResting();
    mic.stop();
    player.stop();
    _codeShown.close();
    super.dispose();
  }
}
