import 'dart:async';
import 'dart:collection' show Queue;
import 'dart:io' show IOException, SocketException;
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import 'brain_routes.dart' show RouteFailure, Trouble;
import 'config.dart';
import 'diag.dart';
import 'store.dart';

class AnviError implements Exception {
  /// For the user: what is wrong, and what to do.
  final String message;

  /// For Diagnostics only: the code, when there is one.
  final String? detail;
  AnviError(this.message, [this.detail]);
  @override
  String toString() => message;
}

/// Why what was said couldn't be checked, in words for the status line.
enum HearingTrouble {
  offline('no internet'),
  slow('the internet is too slow'),
  service("the speech service isn't answering"),
  key("the speech service's key was rejected"),
  credit("the speech service's credit is finished");

  final String reason;
  const HearingTrouble(this.reason);

  factory HearingTrouble.ofStatus(int code) => switch (code) {
        401 || 403 => key,
        402 => credit,
        408 || 422 => slow, // the recording didn't get there in time, or only part of it
        _ => service,
      };

  factory HearingTrouble.ofError(Object e) => switch (e) {
        TimeoutException() => slow,
        http.ClientException() || IOException() => offline,
        _ => service,
      };
}

// ---------------------------------------------------------------------------
// Deepgram speech-to-text and text-to-speech
// ---------------------------------------------------------------------------
class Deepgram {
  final AnviConfig cfg;
  final http.Client client;
  Deepgram(this.cfg, this.client);

  /// Retry a request a couple of times when the connection is slow or drops, or the service is busy.
  static Future<http.Response> _withRetry(Future<http.Response> Function() send, {int attempts = 3}) async {
    for (var attempt = 1;; attempt++) {
      try {
        final r = await send();
        final busy = r.statusCode == 429 || r.statusCode >= 500;
        if (!busy || attempt >= attempts) return r;
        await Future.delayed(Duration(milliseconds: 800 * attempt));
      } on Exception catch (e) {
        final network = e is TimeoutException || e is SocketException || e is http.ClientException;
        if (!network || attempt >= attempts) {
          if (network) throw AnviError('The internet is slow right now. Please try again.');
          rethrow;
        }
        await Future.delayed(Duration(milliseconds: 800 * attempt));
      }
    }
  }

  /// How long a check for the wake word may take. Whoever says "Karen" and sees nothing happen says it again.
  static const wakeLimit = Duration(seconds: 5);

  /// What was said near a sleeping Karen, or null when the check failed. One quick try, always in English: a
  /// late answer is of no use, and something newer may be waiting.
  Future<String?> wakeCheck(Uint8List wav) async {
    final giveUp = Completer<void>();
    final watch = Stopwatch()..start();
    var slow = false;
    final slowly = Timer(const Duration(seconds: 2), () => slow = true);
    try {
      final req = http.AbortableRequest('POST', _listenUri, abortTrigger: giveUp.future)
        ..headers.addAll(_listenHeaders)
        ..bodyBytes = wav;
      final r = await client.send(req).then(http.Response.fromStream).timeout(wakeLimit);
      if (r.statusCode != 200) return _wakeFailed(HearingTrouble.ofStatus(r.statusCode), '${r.statusCode}');
      final text = _transcript(r);
      _checksFailed = 0;
      Diag.wakeChecks.worked(words: text.isNotEmpty, slowMs: slow ? watch.elapsedMilliseconds : null);
      if (text.isNotEmpty) Diag.wakeHeard = text;
      return text;
    } catch (e) {
      giveUp.complete(); // or what is left of it still takes up a slow connection
      return _wakeFailed(HearingTrouble.ofError(e),
          e is TimeoutException ? 'no answer in ${wakeLimit.inSeconds} s' : '${e.runtimeType}');
    } finally {
      slowly.cancel();
    }
  }

  int _checksFailed = 0; // in a row
  HearingTrouble? _lastTrouble;

  /// Why a sleeping Karen can't hear her name, once two checks in a row have failed. One failure can be chance.
  HearingTrouble? get wakeTrouble => _checksFailed >= 2 ? _lastTrouble : null;

  Null _wakeFailed(HearingTrouble trouble, String detail) {
    _checksFailed++;
    _lastTrouble = trouble;
    Diag.wakeChecks.failed('${trouble.reason} ($detail)');
  }

  /// English via Deepgram; Telugu/Hindi/any language via Groq Whisper.
  Future<String> transcribe(Uint8List wav) async {
    final watch = Stopwatch()..start();
    final text = await _transcribe(wav);
    Diag.sttMs = watch.elapsedMilliseconds;
    Diag.heard = text.isEmpty ? '(nothing — noise?)' : text;
    Diag.heardAt = DateTime.now();
    return text;
  }

  Future<String> _transcribe(Uint8List wav) async {
    final store = Store.instance;
    if (store.language != 'english') {
      final r = await _withRetry(() async {
        final req = http.MultipartRequest('POST', Uri.parse('https://api.groq.com/openai/v1/audio/transcriptions'))
          ..headers['Authorization'] = 'Bearer ${cfg.groqKey}'
          ..fields['model'] = 'whisper-large-v3'
          ..fields['response_format'] = 'json'
          ..fields['prompt'] = store.wakeWord
          ..files.add(http.MultipartFile.fromBytes('file', wav, filename: 'speech.wav'));
        final code = Store.languageCodes[store.language] ?? '';
        if (code.isNotEmpty) req.fields['language'] = code;
        return http.Response.fromStream(await client.send(req).timeout(const Duration(seconds: 45)));
      });
      if (r.statusCode != 200) throw _notHeard('Groq', r);
      return '${jsonDecode(utf8.decode(r.bodyBytes))['text'] ?? ''}'.trim();
    }
    final r = await _withRetry(() =>
        client.post(_listenUri, headers: _listenHeaders, body: wav).timeout(const Duration(seconds: 30)));
    if (r.statusCode != 200) throw _notHeard('Deepgram', r);
    _checksFailed = 0; // the same service, so it can hear her name again too
    return _transcript(r);
  }

  static AnviError _notHeard(String service, http.Response r) {
    final trouble = RouteFailure.of(r.statusCode, r.headers, r.body, DateTime.now()).trouble;
    return AnviError(
        "I couldn't hear that: ${trouble == Trouble.refused ? "$service couldn't take that recording. Please say it again." : '${trouble.at(service)}. ${trouble.advice(service)}'}",
        'speech-to-text at $service failed (${r.statusCode})');
  }

  Uri get _listenUri => Uri.https('api.deepgram.com', '/v1/listen', {
        'model': cfg.sttModel,
        'language': cfg.sttLanguage,
        'smart_format': 'true',
        'punctuate': 'true',
        if (cfg.sttModel.startsWith('nova-3')) 'keyterm': Store.instance.wakeWord,
      });
  Map<String, String> get _listenHeaders =>
      {'Authorization': 'Token ${cfg.deepgramKey}', 'Content-Type': 'audio/wav'};

  static String _transcript(http.Response r) {
    final data = jsonDecode(utf8.decode(r.bodyBytes));
    return '${data['results']?['channels']?[0]?['alternatives']?[0]?['transcript'] ?? ''}'.trim();
  }

  /// Telugu or Hindi script in [text] -> 'te-IN' / 'hi-IN', else ''.
  static String indicLanguage(String text) {
    if (RegExp(r'[\u0C00-\u0C7F]').hasMatch(text)) return 'te-IN';
    if (RegExp(r'[\u0900-\u097F]').hasMatch(text)) return 'hi-IN';
    return '';
  }

  /// MP3 bytes for [text] (see [cleanForSpeech]); Telugu/Hindi use Sarvam AI, which needs a key.
  /// Gives up sooner than listening does: the phone's own voice can take over (see [SpeechPlayer]).
  Future<Uint8List> speak(String text) async {
    final lang = indicLanguage(text);
    if (lang.isNotEmpty) {
      final r = await _withRetry(() => client
          .post(Uri.parse('https://api.sarvam.ai/text-to-speech'),
              headers: {'api-subscription-key': cfg.sarvamKey, 'Content-Type': 'application/json'},
              body: jsonEncode({
                'text': text,
                'language_code': lang,
                'model': 'bulbul:v3',
                'speaker': 'priya',
                'output_audio_codec': 'mp3',
              }))
          .timeout(const Duration(seconds: 12)), attempts: 2);
      if (r.statusCode != 200) throw AnviError('Telugu/Hindi voice failed (${r.statusCode})');
      return base64Decode((jsonDecode(r.body)['audios'] as List).first as String);
    }
    final r = await _withRetry(() => client
        .post(Uri.https('api.deepgram.com', '/v1/speak', {'model': Store.instance.voice}),
            headers: {'Authorization': 'Token ${cfg.deepgramKey}', 'Content-Type': 'application/json'},
            body: jsonEncode({'text': text}))
        .timeout(const Duration(seconds: 12)), attempts: 2);
    if (r.statusCode != 200) throw AnviError('voice failed (${r.statusCode})');
    return r.bodyBytes;
  }

  static String cleanForSpeech(String text) {
    var t = text.replaceAll(' ', ' ').replaceAll(' ', ' ');
    t = t.replaceAll(RegExp(r'\*\*|__|`|#+\s?'), '');
    t = t.replaceAll(RegExp(r'https?://\S+'), '');
    t = t.replaceAll(RegExp(r'^\s*[-*]\s+', multiLine: true), '');
    final (degrees, rupees) = switch (indicLanguage(t)) {
      'te-IN' => (' డిగ్రీలు', 'రూపాయలు '),
      'hi-IN' => (' डिग्री', 'रुपये '),
      _ => (' degrees', 'rupees '),
    };
    t = t.replaceAll('°C', degrees).replaceAll('°F', '$degrees Fahrenheit').replaceAll('°', degrees);
    t = t.replaceAll(RegExp(r'₹\s?'), rupees);
    t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length > 1900 ? t.substring(0, 1900) : t;
  }
}

/// Runs at most [limit] jobs at once; the rest wait their turn, in order.
class AtMost {
  final int limit;
  int _running = 0;
  final _waiting = Queue<Completer<void>>();
  AtMost(this.limit);

  Future<T> run<T>(Future<T> Function() job) async {
    if (_running >= limit) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future; // handed over by the job that finished, so _running stays as it is
    } else {
      _running++;
    }
    try {
      return await job();
    } finally {
      _waiting.isEmpty ? _running-- : _waiting.removeFirst().complete();
    }
  }
}

// ---------------------------------------------------------------------------
// Microphone with voice-activity detection
// ---------------------------------------------------------------------------
/// Streams 16 kHz mono PCM from the mic and calls [onUtterance] with a WAV
/// file each time someone finishes speaking.
///
/// Asleep, a take that gets long is cut: its start goes to [onUtterance] at once, so that her name is found while
/// the sentence is still going on. The listener keeps the whole of it until told what the start was: [giveWhole]
/// or [forget].
class MicListener {
  static const _rate = 16000;
  late final _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _sub;

  /// Asleep: only her name matters, so the start of a long take is enough.
  bool asleep = false;

  /// Karen is talking: only clearly louder, longer speech counts (she may hear herself).
  bool strict = false;
  void Function(Uint8List wav)? onUtterance;
  void Function()? onSpeechStart;
  void Function()? onFalseStart;
  double level = 0;

  final _chunks = <Uint8List>[];
  int _bytes = 0;
  double _floor = 0.004;
  int _voicedMs = 0, _silenceMs = 0, _totalVoicedMs = 0, _speechMs = 0;
  bool _speaking = false;
  double _loudest = 0; // in this take

  // How loud each of the last moments was, 80 ms each and 1.5 s in all. A fan or an engine stays about equally
  // loud all that time; speech never does.
  static const _moment = _rate * 80 ~/ 1000, _moments = 19;
  final _lately = Queue<double>();
  double _momentSum = 0;
  int _momentSamples = 0;
  bool _steady = false;
  int _steadyAgoMs = 60000;

  Uint8List? _cut; // the start of this take, when it was cut
  bool _wanted = false; // giveWhole was asked for this take
  (Uint8List start, Uint8List whole)? _whole; // a take that was cut and has ended since

  // The start of what is going on turned out not to be for her: someone talking on, a TV. Until it pauses, only
  // something clearly louder is heard, or every few seconds of it would be sent.
  bool _passing = false;
  double _passingLevel = 0;
  int _pausedMs = 0;

  bool get running => _sub != null;

  /// Someone is in the middle of saying something.
  bool get hearing => _speaking;

  // One at a time: a stop while the mic is still opening must not leave it open.
  final _oneAtATime = AtMost(1);
  Future<bool> start() => _oneAtATime.run(_start);
  Future<void> stop() => _oneAtATime.run(_stop);

  Future<bool> _start() async {
    if (_sub != null) return true;
    // Asked of Android itself: the recorder's own check says no whenever Karen's window isn't open, as after a
    // long-press that started her, or a tap on her icon once she was swiped away.
    if (!await Permission.microphone.isGranted) return false;
    final stream = await _recorder.startStream(const RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: _rate,
      numChannels: 1,
      echoCancel: true,
      noiseSuppress: true,
      autoGain: true,
      // voiceRecognition keeps the phone in normal audio mode, so replies play on the loudspeaker
      // never take the speaker: the mic opens just as a reply starts, and by default that stops the reply
      audioInterruption: AudioInterruptionMode.none,
      androidConfig: AndroidRecordConfig(audioSource: AndroidAudioSource.voiceRecognition),
    ));
    _reset();
    _sub = stream.listen(_onChunk);
    return true;
  }

  Future<void> _stop() async {
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
    if (await _recorder.isRecording()) await _recorder.stop();
    _reset();
    _lately.clear();
    _steady = false;
    _whole = null;
    _passing = false;
    level = 0;
  }

  /// [start] was cut from a longer take, and the whole of it is still here or still being said.
  bool isCut(Uint8List start) => identical(start, _cut) || identical(start, _whole?.$1);

  /// Sends all of the take that [start] was cut from to [onUtterance], as soon as it has ended.
  void giveWhole(Uint8List start) {
    if (identical(start, _cut)) _wanted = true;
    if (!identical(start, _whole?.$1)) return;
    final whole = _whole!.$2;
    _whole = null;
    onUtterance?.call(whole);
  }

  /// The take that [start] was cut from is of no interest.
  void forget(Uint8List start) {
    if (identical(start, _whole?.$1)) _whole = null;
    if (!identical(start, _cut)) return;
    _passOver();
    _reset();
  }

  /// What is being heard goes on, but isn't listened to: see [_passing].
  void _passOver() {
    _passing = true;
    _passingLevel = _soundLevel;
    _pausedMs = 0;
  }

  /// How loud it has been lately, on the whole.
  double get _soundLevel => _lately.isEmpty ? 0 : _lately.reduce((a, b) => a + b) / _lately.length;

  void _reset() {
    _chunks.clear();
    _bytes = 0;
    _voicedMs = _silenceMs = _totalVoicedMs = _speechMs = 0;
    _loudest = 0;
    _speaking = _wanted = false;
    _cut = null;
  }

  void _onChunk(Uint8List chunk) {
    final samples = chunk.length ~/ 2;
    if (samples == 0) return;
    final data = ByteData.sublistView(chunk);
    var sum = 0.0;
    for (var i = 0; i < samples; i++) {
      final s = data.getInt16(i * 2, Endian.little) / 32768.0;
      sum += s * s;
      _momentSum += s * s;
      if (++_momentSamples == _moment) _momentOver();
    }
    final rms = sqrt(sum / samples);
    level = rms;
    final dt = samples * 1000 ~/ _rate;

    _chunks.add(chunk);
    _bytes += chunk.length;
    if (!_speaking) {
      // keep ~0.5 s of lead-in so the first syllable isn't cut off
      while (_chunks.length > 1 && _bytes - _chunks.first.length > _rate) {
        _bytes -= _chunks.removeAt(0).length;
      }
      if (!_passing) _floor = _floor * 0.97 + min(rms, _floor * 3) * 0.03;
    }

    // steady sound is the room, not someone speaking: from now on only what is louder counts
    final steady = !strict && _steady;
    if (steady) _floor = max(0.001, _soundLevel);
    if (!_speaking || steady) _steadyAgoMs = steady ? 0 : _steadyAgoMs + dt;

    // over an even sound a voice stands out sooner than over one that goes up and down
    var threshold = strict ? max(0.03, _floor * 4) : max(0.012, _floor * (_steadyAgoMs < 3000 ? 2 : 3));
    if (_passing) {
      _pausedMs = rms > threshold ? 0 : _pausedMs + dt;
      if (steady || _pausedMs >= 600) _passing = false;
      if (!_speaking) _passingLevel = _passingLevel * 0.97 + min(rms, _passingLevel * 3) * 0.03;
      if (_passing) threshold = max(threshold, _passingLevel * 3);
    }
    if (rms > threshold) {
      _voicedMs += dt;
      _silenceMs = 0;
      if (_speaking) _totalVoicedMs += dt;
      if (!_speaking && _voicedMs >= (strict ? 280 : 160)) {
        onSpeechStart?.call();
        _speaking = true;
        _totalVoicedMs = _voicedMs;
      }
    } else {
      _voicedMs = max(0, _voicedMs - dt ~/ 2);
      if (_speaking) _silenceMs += dt;
    }
    if (!_speaking) return;
    _speechMs += dt;
    _loudest = max(_loudest, rms);

    if (asleep && _cut == null && !steady && _speechMs > 4500) {
      final start = _cut = _take(atMost: 6 * _rate); // 3 s of it: enough to begin with her name
      onUtterance?.call(start);
      return;
    }
    final maxLength = strict ? 10000 : 25000;
    if (!steady && _silenceMs < (asleep ? 600 : (strict ? 700 : 900)) && _speechMs <= maxLength) return;

    final start = _cut;
    final wanted = _wanted;
    final onlyNoise = steady && _loudest < _floor * 2;
    final tooShort = _totalVoicedMs < (strict ? 350 : 250);
    final goesOn = _speechMs > maxLength;
    final wav = (tooShort || onlyNoise) && start == null ? null : _take();
    if (asleep && goesOn) _passOver(); // or the rest of it would be a new take
    _reset();
    if (wav == null) {
      if (asleep && onlyNoise) Diag.wakeChecks.ignored();
      onFalseStart?.call();
    } else if (start == null || wanted) {
      onUtterance?.call(wav);
    } else {
      _whole = (start, wav);
    }
  }

  void _momentOver() {
    _lately.add(sqrt(_momentSum / _moment));
    _momentSum = 0;
    _momentSamples = 0;
    if (_lately.length > _moments) _lately.removeFirst();
    final levels = _lately.toList()..sort();
    // the quietest two may be chance; a single loud one may be her name
    _steady = levels.length == _moments && levels.last <= levels[2] * 2.5;
  }

  /// What was heard in this take so far, or the first [atMost] bytes of it, as a WAV: straight into one list,
  /// after room for the header.
  Uint8List _take({int? atMost}) {
    final wav = Uint8List(44 + min(_bytes, atMost ?? _bytes));
    var offset = 44;
    for (final c in _chunks) {
      if (offset + c.length > wav.length) {
        wav.setAll(offset, Uint8List.sublistView(c, 0, wav.length - offset));
        break;
      }
      wav.setAll(offset, c);
      offset += c.length;
    }
    return _wav(wav);
  }

  /// Writes the WAV header into the first 44 bytes of [wav], which holds the 16-bit samples after them.
  static Uint8List _wav(Uint8List wav) {
    final pcmLength = wav.length - 44;
    final header = ByteData.sublistView(wav, 0, 44);
    void ascii(int at, String s) {
      for (var i = 0; i < s.length; i++) {
        header.setUint8(at + i, s.codeUnitAt(i));
      }
    }

    ascii(0, 'RIFF');
    header.setUint32(4, 36 + pcmLength, Endian.little);
    ascii(8, 'WAVE');
    ascii(12, 'fmt ');
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little);
    header.setUint16(22, 1, Endian.little);
    header.setUint32(24, _rate, Endian.little);
    header.setUint32(28, _rate * 2, Endian.little);
    header.setUint16(32, 2, Endian.little);
    header.setUint16(34, 16, Endian.little);
    ascii(36, 'data');
    header.setUint32(40, pcmLength, Endian.little);
    return wav;
  }
}

// ---------------------------------------------------------------------------
// Speaker: says reply clips back to back on the loudspeaker
// ---------------------------------------------------------------------------
/// A piece of a reply: its words, and the cloud voice's MP3 of them when there is one.
class SpeechClip {
  final String text;
  final Uint8List? audio;
  const SpeechClip(this.text, [this.audio]);
}

/// The phone's two ways to make a sound: play a clip, or read text with its own voice.
abstract class Speaker {
  /// True when it played to the end, false when another app took the speaker part-way.
  /// Throws when the clip never started.
  Future<bool> play(Uint8List mp3);

  /// Reads [text] with the phone's own voice; throws when it can't.
  Future<void> say(String text);
  Future<void> stop();

  /// Quieter while checking whether the user is talking over Karen.
  void duck(bool on);

  /// The media volume is at zero, so nothing can be heard.
  Future<bool> get silenced;
}

class PhoneSpeaker implements Speaker {
  /// How long a clip may take to start, and how long it may stand still once started.
  final Duration startWait, stallWait;
  final _player = AudioPlayer();
  final PhoneVoice _voice;
  Completer<bool>? _current;

  PhoneSpeaker(
      {this.startWait = const Duration(seconds: 4),
      this.stallWait = const Duration(seconds: 10),
      Duration voiceIdle = const Duration(seconds: 30)})
      : _voice = PhoneVoice(idle: voiceIdle) {
    _player.setAudioContext(AudioContextConfig(
      route: AudioContextConfigRoute.speaker,
      focus: AudioContextConfigFocus.gain,
    ).build());
  }

  /// When Android refuses the speaker, or another app takes it, the player neither plays, completes nor
  /// fails. So the position is watched: without that, one refused clip silences every later reply.
  @override
  Future<bool> play(Uint8List mp3) async {
    final done = _current = Completer<bool>();
    void fail(Object e) => done.isCompleted ? null : done.completeError(e);
    void finish(bool toTheEnd) => done.isCompleted ? null : done.complete(toTheEnd);
    done.future.ignore(); // may fail while play() below is still being awaited
    final ended = _player.onPlayerComplete.listen((_) => finish(true), onError: fail);
    Timer? watch;
    try {
      await _player.play(BytesSource(mp3, mimeType: 'audio/mpeg')).timeout(startWait * 2);
      var at = Duration.zero;
      var movedAt = 0; // the timer's tick at which the position last moved
      final interval = startWait ~/ 8;
      watch = Timer.periodic(interval, (timer) async {
        final now = await _player.getCurrentPosition().catchError((_) => null) ?? Duration.zero;
        if (now > at) {
          at = now;
          movedAt = timer.tick;
          return;
        }
        final still = interval * (timer.tick - movedAt);
        if (at == Duration.zero && still >= startWait) {
          fail(AnviError("the phone didn't let me use the speaker"));
        } else if (at > Duration.zero && still >= stallWait) {
          _player.stop().catchError((_) {}); // or it resumes by itself when the other app is done
          finish(false);
        }
      });
      return await done.future;
    } catch (_) {
      await _player.stop().catchError((_) {}); // or it may start late, over the phone's own voice
      rethrow;
    } finally {
      watch?.cancel();
      ended.cancel();
    }
  }

  @override
  Future<void> say(String text) => _voice.say(text, Deepgram.indicLanguage(text));

  @override
  Future<void> stop() async {
    final current = _current;
    if (current != null && !current.isCompleted) current.complete(false);
    await _player.stop();
    await _voice.stop();
  }

  @override
  void duck(bool on) => _player.setVolume(on ? 0.3 : 1.0).catchError((_) {});

  @override
  Future<bool> get silenced async => await FlutterVolumeController.getVolume(stream: AudioStream.music) == 0;
}

/// The phone's own voice (Android's text-to-speech), over the `karen/voice` channel. Its engine is a second app
/// that stays in memory while Karen holds it, so it is started by the first line and let go after [idle] with
/// nothing to say.
class PhoneVoice {
  static const _channel = MethodChannel('karen/voice');
  static const _failed = "I couldn't speak that, so please read it on the screen.";
  final Duration idle;
  Timer? _close;

  PhoneVoice({this.idle = const Duration(seconds: 30)});

  /// Reads [text] in [lang] (a code such as te-IN; empty for English). Throws [AnviError] when it can't.
  Future<void> say(String text, String lang) async {
    _close?.cancel();
    try {
      // the engine may need a moment to start, and a slow reading speed is allowed for; then move on
      await _channel
          .invokeMethod('say', {'text': text, 'lang': lang})
          .timeout(Duration(seconds: 15 + text.length ~/ 6));
    } on PlatformException catch (e) {
      if (e.code == 'no_voice') {
        throw AnviError('There is no ${lang.startsWith('te') ? 'Telugu' : 'Hindi'} voice on this phone. Install one in its text-to-speech settings.');
      }
      throw AnviError(_failed);
    } on TimeoutException {
      throw AnviError(_failed);
    } on MissingPluginException {
      throw AnviError(_failed);
    } finally {
      _close = Timer(idle, () => _channel.invokeMethod('shutdown').catchError((_) => null));
    }
  }

  /// Stops the line being read (an engine that isn't running isn't started for it).
  Future<void> stop() async {
    try {
      await _channel.invokeMethod('stop');
    } catch (_) {}
  }
}

/// Says clips in order. A clip the cloud voice failed on is read by the phone's own voice, as is the rest of
/// a reply the player can't start (Android may refuse it while Karen is off screen). What can't be said at all goes to [onProblem]: Karen never just shows a reply in silence.
class SpeechPlayer {
  final Speaker speaker;
  final _queue = <SpeechClip>[];
  bool playing = false;
  int _run = 0; // stop() moves it on, which ends the loop that was speaking
  bool _refused = false; // the player failed in this reply: trying it again would pause before each sentence
  Completer<void>? _idle;
  void Function()? onStart;
  void Function(String)? onProblem;

  SpeechPlayer([Speaker? speaker]) : speaker = speaker ?? PhoneSpeaker();

  void duck(bool on) => speaker.duck(on);

  void add(SpeechClip clip) {
    _queue.add(clip);
    if (!playing) _speakQueue();
  }

  Future<void> _speakQueue() async {
    playing = true;
    final run = ++_run;
    _refused = false;
    _warnIfSilenced();
    while (_queue.isNotEmpty) {
      onStart?.call();
      final finished = await _speak(_queue.removeAt(0), run);
      if (run != _run) return;
      if (!finished) _queue.clear(); // a call or another app has the speaker: don't talk over it
    }
    playing = false;
    _idle?.complete();
    _idle = null;
  }

  Future<bool> _speak(SpeechClip clip, int run) async {
    final audio = clip.audio;
    if (audio != null && !_refused) {
      try {
        final finished = await speaker.play(audio);
        Diag.clipsPlayed++;
        return finished;
      } catch (e) {
        _refused = true;
        Diag.clipFailed(e);
      }
    }
    if (run != _run) return false;
    try {
      await speaker.say(clip.text);
    } catch (e) {
      if (run == _run) onProblem?.call(e is AnviError ? e.message : PhoneVoice._failed);
    }
    return true;
  }

  Future<void> _warnIfSilenced() async {
    try {
      if (await speaker.silenced) onProblem?.call("Your phone's media volume is at zero. Turn it up to hear me.");
    } catch (_) {}
  }

  /// Completes when everything queued so far has been said.
  Future<void> finished() {
    if (!playing && _queue.isEmpty) return Future.value();
    return (_idle ??= Completer<void>()).future;
  }

  Future<void> stop() async {
    _run++;
    _queue.clear();
    playing = false;
    _idle?.complete();
    _idle = null;
    duck(false);
    await speaker.stop();
  }
}
