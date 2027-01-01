import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:http/http.dart' as http;
import 'package:wakelock_plus/wakelock_plus.dart';

import 'background.dart';
import 'brain.dart';
import 'config.dart';
import 'diag.dart';
import 'orb.dart';
import 'phone_assistant.dart';
import 'plain_error.dart';
import 'screen.dart';
import 'screen_tools.dart';
import 'shared.dart';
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

/// A word at the start that may be "Karen" misheard: she stays asleep, but Diagnostics shows it, so that the
/// spellings speech-to-text really gives can be added to [_karenRe].
final _alikeRe = RegExp(r'^ +(?:(?:hey|hi|hello|ok|okay) )*([kcgq][a-z]*r[a-z]*) ');

String _normalize(String t) => ' ${t.toLowerCase().replaceAll(RegExp(r'[^a-z\s]'), ' ').replaceAll(RegExp(r'\s+'), ' ')} ';
bool hasWakeWord(String t) => _wakeRe.hasMatch(_normalize(t));

/// "Karen", "bye Karen", "Karen go to sleep" -> true;  "Karen what's the time" -> false
bool isSleepCommand(String t) {
  final n = _normalize(t);
  if (!_wakeRe.hasMatch(n)) return false;
  return n.replaceAll(_wakeRe, ' ').trim().split(' ').where((w) => w.isNotEmpty && !_sleepWords.contains(w)).isEmpty;
}

/// A greeting at the start of what was heard: "hello", "hey", "hi", "hii", "hai", "namaste" (and "hey there").
final _greetingRe = RegExp(r'^\W*(?:hey+|hello+|helo|hallo|hi+|hai|namaste|namaskaram)\b(?:[\s,.!]*there\b)?[\s,.!]*',
    caseSensitive: false);

/// What to do with what was heard while Karen sleeps: null to stay asleep, or the request to wake up with ('' for
/// none). Her name always wakes her. While her app is open, a greeting at the start does too; in the background,
/// where the mic may pick up anyone, only her name does.
String? wakeRequest(String heard, {required bool onScreen}) {
  if (hasWakeWord(heard)) {
    final request = afterWakeWord(heard);
    return isSleepCommand(heard) && request.isNotEmpty ? null : request;
  }
  final greeting = onScreen ? _greetingRe.firstMatch(heard) : null;
  if (greeting == null) return null;
  final rest = heard.substring(greeting.end).trim();
  return rest.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length >= 2 ? rest : '';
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
  final ScreenReader screen;
  final KarenIcon icon;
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
  bool _closed = false; // disposed: what was still under way must not start the mic or a timer again

  Assistant(this.cfg, {http.Client? client, MicListener? mic, Speaker? speaker, ScreenReader? screen, KarenIcon? icon})
      : client = client ?? http.Client(),
        mic = mic ?? MicListener(),
        screen = screen ?? AndroidScreen.instance,
        icon = icon ?? AndroidScreen.instance,
        player = SpeechPlayer(speaker) {
    this.icon.onEvent = _onIcon;
    player.onStart = () {
      if (mode == OrbMode.thinking) _setMode(OrbMode.speaking);
      _startBargeListening();
    };
    player.onProblem = _showError;
  }

  String get status {
    if (error != null) return error!;
    return switch (mode) {
      OrbMode.sleep => !passive
          ? 'tap to wake'
          : switch (deepgram.wakeTrouble) {
              null => 'say “${Store.instance.wakeWord}” to wake',
              final trouble => "can't hear “${Store.instance.wakeWord}”: ${trouble.reason}",
            },
      OrbMode.listening => 'listening...',
      OrbMode.thinking => detail.isNotEmpty ? '${detail.replaceAll(RegExp(r'\.+$'), '')}...' : 'thinking...',
      OrbMode.speaking => 'speaking...',
    };
  }

  String get hint => switch (mode) {
        OrbMode.sleep => passive && deepgram.wakeTrouble == null ? 'or tap the orb' : 'tap the orb',
        OrbMode.listening => 'speak naturally · say “${Store.instance.wakeWord}” to sleep',
        OrbMode.thinking => 'tap to cancel',
        OrbMode.speaking => 'tap to interrupt',
      };

  double get level => mic.level;

  void _setMode(OrbMode m) {
    mode = m;
    _syncIcon();
    if (_answering) {
      StayOn.hold(_work);
    } else {
      _workOver();
    }
    notifyListeners();
  }

  static const _work = 'turn';

  /// Nothing is being thought about or said any more: what was saved gets onto the phone, then Karen may be stopped.
  Future<void> _workOver() async {
    _asked = null;
    if (_marked) {
      _marked = false;
      Store.instance.unfinished = null;
      unawaited(Store.instance.save());
    }
    if (!StayOn.held) return;
    await Store.instance.chats.settled;
    await Store.instance.settled;
    if (!_closed && !_answering) await StayOn.release(_work);
  }

  @override
  void notifyListeners() {
    if (!_closed) super.notifyListeners();
  }

  /// Shows what went wrong, and returns it, in plain words. The code or exception is only in Diagnostics.
  String _showTrouble(Object e) {
    final words = plainError(e);
    _showError(words, errorDetail(e));
    return words;
  }

  void _showError(String message, [String? detail]) {
    if (_closed) return;
    Diag.error(detail ?? message);
    Sounds.play('error');
    error = message.length > 220 ? '${message.substring(0, 220)}…' : message;
    notifyListeners();
    _errorTimer?.cancel();
    _errorTimer = Timer(Duration(seconds: 4 + message.length ~/ 40), () { // time to read it
      error = null;
      notifyListeners();
    });
  }

  // --- sleep / wake ---------------------------------------------------------
  Future<void> startPassive() async {
    if (_closed || awake || paused || _iconTurn) return;
    _plainMic();
    mic.asleep = true;
    mic.onUtterance = _onWakeCandidate;
    passive = await mic.start();
    if (!passive) _showError('${Store.instance.wakeWord} needs microphone permission. Tap the orb to allow it.');
    notifyListeners();
  }

  /// The newest thing heard while a check was under way, checked next.
  (Uint8List wav, int gen)? _nextWake;

  Future<void> _onWakeCandidate(Uint8List wav) async {
    if (awake) return;
    if (_nextWake case (final older, _)) mic.forget(older);
    _nextWake = (wav, _gen);
    if (_checkingWake) return;
    _checkingWake = true;
    for (var next = _nextWake; next != null; next = _nextWake) {
      _nextWake = null;
      final (wav, gen) = next;
      if (awake || gen != _gen) continue; // something else has happened since it was said
      final text = await deepgram.wakeCheck(wav);
      notifyListeners(); // it may have changed the status line
      if (awake || gen != _gen) continue;
      final request = text == null ? null : wakeRequest(text, onScreen: !_offScreen);
      if (request == null) {
        mic.forget(wav);
        if (text != null) _noteIfAlike(text);
        continue;
      }
      // not waited for: she may be asleep again, and listening, before that request is over
      unawaited(wakeUp(request, wav).catchError((Object e) => Diag.error('waking up: ${errorDetail(e)}')));
    }
    _checkingWake = false;
  }

  void _noteIfAlike(String text) {
    if (_wakeRe != _karenRe) return; // another name was chosen in settings
    final word = _alikeRe.firstMatch(_normalize(text))?.group(1);
    if (word != null) Diag.wakeChecks.soundedAlike(word);
  }

  /// [heard] is the recording that woke her. When it is only the start of a long sentence, she takes the request
  /// from the whole of it, which may still be going on.
  Future<void> wakeUp([String request = '', Uint8List? heard]) async {
    if (awake) return;
    awake = true;
    passive = false;
    Sounds.play('wake');
    HapticFeedback.mediumImpact();
    WakelockPlus.enable().catchError((_) {}); // no screen when running in the background
    if (heard != null && mic.isCut(heard)) {
      await listen();
      if (!awake || mode != OrbMode.listening) return;
      mic.onUtterance = (whole) => _onUtterance(whole, wokeHer: true);
      return mic.giveWhole(heard);
    }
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
    if (_iconTurn) return _endIconTurn();
    if (awake) {
      await listen();
    } else {
      _setMode(OrbMode.sleep);
      await startPassive();
    }
  }

  String? _asked; // the question being worked on, until its answer is over

  bool _marked = false; // Store.unfinished is of now; otherwise it is from last time, and still has to be said

  /// Remembers what she is working on while the user is away, in case Android stops her before it is done.
  void _markUnfinished() {
    // of something shared, only what it is: "I shared the file "notes.txt". Its text:" and then all of it
    final question = _asked?.split('\n').first.trim().replaceFirst(RegExp(r'(\. (Its text|What it shows))?:$'), '');
    if (question == null || !(_offScreen || _leavingScreen)) return;
    _marked = true;
    Store.instance.unfinished = question.length > 100 ? '${question.substring(0, 100).trimRight()}…' : question;
    unawaited(Store.instance.save());
  }

  /// When she starts: a question she was stopped in the middle of is named, once.
  Future<void> sayWhatWasStopped() async {
    final question = Store.instance.unfinished;
    if (question == null || _answering) return;
    Diag.error('stopped before the last answer was finished');
    final gen = ++_gen;
    await mic.stop();
    _marked = true; // said now, so forgotten when she is done
    _setMode(OrbMode.speaking);
    reply = 'I was stopped before I finished “$question”. Ask me again if you still need it.';
    notifyListeners();
    await _sayAloud(reply);
    if (gen == _gen) await _afterTurn();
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
    if (_closed || !awake) return;
    _setMode(OrbMode.listening);
    if (paused) return; // resume() starts the mic
    _resting ??= Timer(restAfter, _rest);
    _plainMic();
    mic.asleep = false;
    mic.onUtterance = _onUtterance;
    if (!await mic.start()) {
      _showError('${Store.instance.wakeWord} needs microphone permission. Tap the orb to allow it.');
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

  /// [wokeHer]: this is the whole of a sentence with her name in it, said while she slept.
  Future<void> _onUtterance(Uint8List wav, {bool wokeHer = false}) async {
    if (!awake || mode != OrbMode.listening) return;
    final gen = ++_gen;
    _setMode(OrbMode.thinking);
    await mic.stop(); // no echo, and replies play on the loudspeaker
    try {
      var text = await deepgram.transcribe(wav);
      if (gen != _gen) return;
      if (wokeHer) text = wakeRequest(text, onScreen: true) ?? text; // her name alone doesn't send her back to sleep
      if (text.isEmpty) return listen();
      if (isSleepCommand(text)) {
        you = text;
        reply = '';
        return goToSleep();
      }
      await ask(text);
    } catch (e) {
      if (gen != _gen) return;
      _showTrouble(e);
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
    if (_quiet || !Store.instance.speakReplies || !RegExp(r'[\w\u0900-\u097F\u0C00-\u0C7F]').hasMatch(text)) return;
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
    if (!_release || _quiet) return;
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

  /// Tools that open another app: leaving Karen is then what the user asked for, not a wish for a quiet answer.
  static const _leavesKaren = {
    'open_phone_app', 'open_link', 'call_number', 'send_sms', 'whatsapp_message', 'navigate_to', 'set_alarm',
    'set_timer', 'look_with_camera', 'open_phone_settings', ScreenTools.icon, PhoneAssistantTools.name,
  };
  bool _leaving = false;

  /// Something the user shared to Karen from another app: `text`, and `files` with a name, type and path.
  Future<void> askAboutShared(Map<String, dynamic> shared) async {
    final question = await SharedThings.question(shared, cfg, client, tools.pc, onStatus: (what) {
      detail = what;
      notifyListeners();
    });
    if (question != null) await ask(question, shared: true);
  }

  /// [shared]: [text] is what another app shared to Karen, not the user's own words.
  Future<void> ask(String text, {Future<ScreenText>? screen, bool shared = false}) async {
    if (_closed) return;
    final gen = ++_gen;
    _leaving = false;
    _readyAnswer = null;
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
    _asked = text;
    _markUnfinished();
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
      await for (final event in brain.ask(text, screen: screen, shared: shared)) {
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
            if (_leavesKaren.contains(name)) _leaving = true;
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
      if (_quiet) {
        _quiet = false;
        _readyAnswer = reply;
      }
      if (steps.isNotEmpty && steps.every((s) => s.$2 == 'done')) Sounds.play('done');
      unawaited(brain.tidy());
      await _afterTurn();
    } catch (e) {
      if (gen != _gen) return;
      final words = _showTrouble(e);
      if (_quiet) {
        _quiet = false;
        _readyAnswer = words;
      } else if (_iconTurn || _offScreen) {
        await _sayAloud(words); // there is no screen to show it on
        if (gen != _gen) return;
      }
      await _afterTurn();
    }
  }

  // --- Karen's icon over other apps ---------------------------------------------------
  bool _iconTurn = false; // from a tap on the icon (or a long-press) until Karen is done
  bool _pressTurn = false; // from a long-press until Karen is done, and any waiting answer has been heard
  bool _iconListening = false;
  bool _quiet = false; // finish without speaking; the answer then waits above the icon
  String? _readyAnswer;
  Timer? _iconSilence;
  (String, bool)? _iconShows;

  /// How long the mic stays open after a tap when nothing is said.
  static const iconPatience = Duration(seconds: 8);

  void _syncIcon() {
    if (!Store.instance.screenIcon && !_pressTurn) return;
    final now = (
      _iconListening
          ? 'listening'
          : switch (mode) {
              OrbMode.thinking => 'thinking',
              OrbMode.speaking => 'speaking',
              _ => 'waiting',
            },
      _readyAnswer != null
    );
    if (now == _iconShows) return;
    _iconShows = now;
    icon.state(now.$1, ready: now.$2);
  }

  Future<void> _onIcon(String event) async {
    if (_closed) return;
    switch (event) {
      case 'tapped':
        await _iconTapped();
      case 'pressed':
        await _pressed();
      case 'readyTapped':
        final answer = _readyAnswer;
        if (answer == null || _answering) return;
        _readyAnswer = null;
        _iconTurn = true;
        final gen = ++_gen;
        await mic.stop();
        _setMode(OrbMode.speaking);
        await _sayAloud(answer);
        if (gen == _gen) await _endIconTurn();
      case 'removed':
        await ScreenTools.set(false);
        await ScreenTools.keepRunning();
    }
  }

  /// The assistant gesture, such as a long-press, while Karen is the Phone's assistant: the same as a tap on her
  /// icon. When it starts a turn, her icon shows what she's doing until she is done, even if it is turned off, and
  /// her service keeps the mic usable meanwhile. It may have started her app, without her window.
  Future<void> _pressed() async {
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) _offScreen = true;
    if (!Store.instance.phoneAssistant) {
      Store.instance.phoneAssistant = true;
      unawaited(Store.instance.save());
    }
    if (!_pressTurn && !_iconTurn && !_answering) {
      _pressTurn = true;
      if (_offScreen) unawaited(icon.show());
      BackgroundListening.forPress = true;
      await ScreenTools.keepRunning(); // or Android gives her silence instead of the mic
    }
    return _iconTapped();
  }

  /// Karen is done with a long-press: back to how things were before it.
  Future<void> _endPress() async {
    if (!_pressTurn || _iconTurn || _readyAnswer != null) return;
    _pressTurn = false;
    if (!Store.instance.screenIcon || !_offScreen) await icon.hide();
    BackgroundListening.forPress = false;
    await ScreenTools.keepRunning();
    await icon.pressEnded();
  }

  /// Waiting: listen. Listening: cancel. Thinking: finish quietly. Speaking: stop.
  Future<void> _iconTapped() async {
    if (mode == OrbMode.thinking) {
      _quiet = true;
      return;
    }
    final stop = mode == OrbMode.speaking || _iconListening;
    final gen = ++_gen;
    if (stop) {
      await player.stop();
      return _endIconTurn();
    }
    _iconTurn = _iconListening = true;
    _readyAnswer = null;
    _stopResting();
    _setMode(OrbMode.listening);
    Sounds.play('wake');
    await mic.stop();
    if (gen != _gen) return;
    _plainMic();
    mic.asleep = false;
    mic.onUtterance = _onIconUtterance;
    if (!await mic.start()) {
      _showError('${Store.instance.wakeWord} needs microphone permission. Tap the orb to allow it.');
      await _sayAloud('I need microphone permission. Open me to allow it.');
      return _endIconTurn();
    }
    if (gen != _gen) return;
    _iconSilence = Timer(iconPatience, _iconGaveUp);
  }

  void _iconGaveUp() {
    if (!_iconListening) return;
    if (mic.hearing) {
      _iconSilence = Timer(const Duration(seconds: 1), _iconGaveUp);
    } else {
      _gen++;
      _endIconTurn();
    }
  }

  Future<void> _onIconUtterance(Uint8List wav) async {
    if (!_iconListening) return;
    _iconListening = false;
    _iconSilence?.cancel();
    final gen = ++_gen;
    _setMode(OrbMode.thinking);
    final seen = screen.read(); // now, while the user is still looking at it
    await mic.stop();
    try {
      final text = await deepgram.transcribe(wav);
      if (gen != _gen) return;
      if (text.isEmpty || isSleepCommand(text)) return _endIconTurn();
      if (await icon.inCall() || await player.speaker.silenced) _quiet = true;
      if (gen != _gen) return;
      await ask(text, screen: seen);
    } catch (e) {
      if (gen != _gen) return;
      final words = _showTrouble(e);
      if (!_quiet) await _sayAloud(words);
      _quiet = false;
      if (gen == _gen) await _endIconTurn();
    }
  }

  /// Back to how things were before the tap: the mic is off unless background listening is on.
  Future<void> _endIconTurn() async {
    _iconSilence?.cancel();
    _iconTurn = _iconListening = _quiet = false;
    await mic.stop();
    await _endPress();
    if (awake && !paused) return listen();
    _setMode(awake ? OrbMode.listening : OrbMode.sleep);
    await startPassive();
  }

  /// Says [text] outside a Brain turn, and completes when it has been said.
  Future<void> _sayAloud(String text) async {
    _clips.clear();
    _released = 0;
    _release = true;
    _pump = Future.value();
    var rest = splitCode(text).$1;
    final sentence = RegExp(r'^.{24,260}?[.!?।…]["\x27)\]]*\s+');
    while (rest.length > 260 || sentence.hasMatch(rest)) {
      final end = sentence.firstMatch(rest)?.end ?? max(rest.lastIndexOf(' ', 240), 40);
      _queueSpeech(rest.substring(0, end));
      rest = rest.substring(end);
    }
    _queueSpeech(rest);
    await _pump;
    await player.finished();
  }

  // --- app lifecycle ------------------------------------------------------------
  bool get _answering => mode == OrbMode.thinking || mode == OrbMode.speaking;

  bool _leavingScreen = false; // Recents or something else is in front; maybe the user comes back at once

  /// Her window lost the focus. For an app swiped away from Recents this can be the last thing it hears: many phones
  /// stop it right then.
  void leaving() {
    _leavingScreen = true;
    _markUnfinished();
  }

  Future<void> pause() async {
    _offScreen = true;
    _markUnfinished();
    if (Store.instance.screenIcon) {
      unawaited(icon.show());
      if (mode == OrbMode.thinking && !_leaving) _quiet = true; // minimized: the answer waits above the icon
      _iconShows = null;
      _syncIcon();
    }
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
    _offScreen = _leavingScreen = false;
    if (Store.instance.screenIcon) unawaited(icon.hide());
    _readyAnswer = null; // it is on screen now
    if (_iconListening) _gen++;
    if (!_answering) _iconTurn = _iconListening = false;
    _iconSilence?.cancel();
    await _endPress();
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
    _closed = true;
    _gen++;
    _stopResting();
    _errorTimer?.cancel();
    _iconSilence?.cancel();
    mic.stop();
    player.stop();
    StayOn.release(_work);
    _codeShown.close();
    super.dispose();
  }
}
