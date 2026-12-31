// Karen never shows a reply in silence: what the speaker does when the cloud voice, Android or the phone's
// own voice lets her down.
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:anvi/config.dart';
import 'package:anvi/voice.dart';
import 'package:audioplayers/audioplayers.dart' show AudioPlayer;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_speaker.dart';

final mp3 = Uint8List.fromList([1, 2, 3]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // the audio plugin sets itself up once for all players: outside the tests' own time, or it ends with one test
  setUpAll(() {
    for (final name in ['xyz.luan/audioplayers.global', 'xyz.luan/audioplayers.global/events']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    return AudioPlayer.global.ensureInitialized();
  });

  group('saying clips', () {
    late FakeSpeaker phone;
    late SpeechPlayer player;
    final problems = <String>[];
    setUp(() {
      phone = FakeSpeaker();
      problems.clear();
      player = SpeechPlayer(phone)..onProblem = problems.add;
    });

    test("a reply the player can't start is read by the phone's own voice, and the next reply plays", () async {
      phone.refuse = 1;
      player
        ..add(SpeechClip('first', mp3))
        ..add(SpeechClip('second', mp3));
      await player.finished();
      expect(phone.log, ['say first', 'say second']);
      expect(problems, isEmpty);
      player.add(SpeechClip('third', mp3));
      await player.finished();
      expect(phone.log.last, 'play');
    });

    test("words without a clip are read by the phone's own voice", () async {
      player.add(const SpeechClip('hello'));
      await player.finished();
      expect(phone.log, ['say hello']);
    });

    test("says why when the phone's voice fails too", () async {
      phone.voiceError = AnviError('no Telugu voice installed on this phone');
      player.add(const SpeechClip('నమస్తే'));
      await player.finished();
      expect(problems, ['no Telugu voice installed on this phone']);
    });

    test('another app taking the speaker ends the reply, but not the next one', () async {
      phone.taken = 1;
      player
        ..add(SpeechClip('one', mp3))
        ..add(SpeechClip('two', mp3));
      await player.finished();
      expect(phone.log, isEmpty);
      player.add(SpeechClip('three', mp3));
      await player.finished();
      expect(phone.log, ['play']);
    });

    test('stopping ends it at once and leaves nothing to say', () async {
      phone.hold = Completer<void>();
      player
        ..add(SpeechClip('one', mp3))
        ..add(SpeechClip('two', mp3));
      final finished = player.finished();
      await player.stop();
      await finished;
      phone.hold!.complete();
      await Future<void>.delayed(Duration.zero);
      expect(phone.log, ['play']);
      expect(player.playing, isFalse);
    });

    test('media volume at zero is said on the screen', () async {
      phone.volumeIsZero = true;
      player.add(SpeechClip('hi', mp3));
      await player.finished();
      expect(problems.single, contains('volume'));
    });
  });

  // The audio plugin as Android drives it: it only reports "complete" for a clip that really played.
  group('playing on Android', () {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('xyz.luan/audioplayers');
    late Duration Function() position;
    late String playerId;
    final calls = <String>[];

    Future<void> event(Map<String, Object?> e) => messenger.handlePlatformMessage(
        'xyz.luan/audioplayers/events/$playerId', const StandardMethodCodec().encodeSuccessEnvelope(e), (_) {});

    setUp(() {
      calls.clear();
      position = () => Duration.zero;
      for (final name in ['xyz.luan/audioplayers.global', 'flutter_tts']) {
        messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => 1);
      }
      messenger.setMockMethodCallHandler(const MethodChannel('xyz.luan/audioplayers.global/events'), (_) async => null);
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'getCurrentPosition') calls.add(call.method); // asked all the time
        playerId = call.arguments['playerId'];
        if (call.method == 'create') {
          messenger.setMockMethodCallHandler(MethodChannel('xyz.luan/audioplayers/events/$playerId'), (_) async => null);
        }
        if (call.method == 'setSourceBytes') {
          Timer(Duration.zero, () => event({'event': 'audio.onPrepared', 'value': true}));
        }
        return call.method == 'getCurrentPosition' ? position().inMilliseconds : null;
      });
    });

    // All in the test's own time, with the waits the phone has: a slow computer changes nothing.
    /// Plays a clip, and tells how it ended: true, false or the error; null while it is still being waited for.
    Future<Object? Function()> play(WidgetTester tester) async {
      Object? ended;
      PhoneSpeaker().play(mp3).then<void>((toTheEnd) => ended = toTheEnd, onError: (Object e) => ended = e);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero)); // the plugin's own setup
      return () => ended;
    }

    Future<void> seconds(WidgetTester tester, int n) async {
      for (var i = 0; i < n * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    testWidgets('a clip that plays to the end, however long', (tester) async {
      var at = Duration.zero;
      position = () => at += const Duration(milliseconds: 100);
      final ended = await play(tester);
      await seconds(tester, 30);
      expect(ended(), isNull);
      await event({'event': 'audio.onComplete'});
      await tester.pump();
      expect(ended(), isTrue);
    });

    testWidgets('Android refusing the speaker is a failure, not an endless wait', (tester) async {
      final ended = await play(tester);
      await seconds(tester, 3);
      expect(ended(), isNull); // it may still start
      await seconds(tester, 3);
      expect(ended(), isA<AnviError>());
      expect(calls.last, isNot('resume')); // stopped, so it can't start late
    });

    testWidgets('another app taking the speaker part-way is not waited for forever', (tester) async {
      position = () => const Duration(milliseconds: 500);
      final ended = await play(tester);
      await seconds(tester, 9);
      expect(ended(), isNull); // a slow moment is not the end
      await seconds(tester, 3);
      expect(ended(), isFalse);
      expect(calls.last, 'stop'); // so it doesn't resume by itself later
    });
  });

  // Android's own voice engine is a second app: Karen starts it for a line and lets it go when she is quiet.
  group("the phone's own voice", () {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const voice = MethodChannel('karen/voice');
    late List<String> calls;
    late bool hasTelugu;
    setUp(() {
      calls = [];
      hasTelugu = true;
      messenger.setMockMethodCallHandler(const MethodChannel('xyz.luan/audioplayers.global'), (_) async => 1);
      messenger.setMockMethodCallHandler(const MethodChannel('xyz.luan/audioplayers.global/events'), (_) async => null);
      messenger.setMockMethodCallHandler(const MethodChannel('xyz.luan/audioplayers'), (call) async {
        if (call.method == 'create') {
          final events = MethodChannel('xyz.luan/audioplayers/events/${call.arguments['playerId']}');
          messenger.setMockMethodCallHandler(events, (_) async => null);
        }
        return null;
      });
      messenger.setMockMethodCallHandler(voice, (call) async {
        final lang = call.arguments is Map ? '${call.arguments['lang']}' : '';
        calls.add(call.method == 'say' ? 'say $lang'.trim() : call.method);
        if (call.method == 'say' && lang.startsWith('te') && !hasTelugu) {
          throw PlatformException(code: 'no_voice');
        }
        return null;
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(voice, null));

    PhoneSpeaker speaker() => PhoneSpeaker();

    testWidgets('is not started until Karen first needs it', (tester) async {
      final phone = await tester.runAsync(() async {
        final phone = speaker();
        await phone.stop();
        return phone;
      }) as PhoneSpeaker;
      await tester.pump(const Duration(seconds: 40));
      expect(calls.where((c) => c.startsWith('say') || c == 'shutdown'), isEmpty);
      await phone.say('hello');
      expect(calls.last, 'say');
      await tester.pump(const Duration(seconds: 31));
    });

    testWidgets('is closed after a quiet spell, and started again for the next line', (tester) async {
      final phone = speaker();
      await phone.say('one');
      await phone.say('two');
      expect(calls, ['say', 'say']); // still open between lines
      await tester.pump(const Duration(seconds: 31));
      expect(calls.last, 'shutdown');
      await phone.say('three');
      expect(calls.last, 'say');
      await tester.pump(const Duration(seconds: 31));
    });

    test('reads Telugu with a Telugu voice, and says so when the phone has none', () async {
      final phone = speaker();
      await phone.say('నమస్తే');
      expect(calls.last, startsWith('say te'));
      hasTelugu = false;
      await expectLater(
          phone.say('నమస్తే'), throwsA(isA<AnviError>().having((e) => e.message, 'message', contains('Telugu'))));
    });
  });

  group('the microphone', () {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<MethodCall> calls;
    late String recorder;
    late String microphone; // what Android says about the permission
    setUp(() {
      calls = [];
      microphone = 'granted';
      // permission_handler: 1 is granted, 0 denied
      messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'),
          (call) async => call.method == 'checkPermissionStatus' ? (microphone == 'granted' ? 1 : 0) : null);
      messenger.setMockMethodCallHandler(const MethodChannel('com.llfbandit.record/messages'), (call) async {
        calls.add(call);
        if (call.method == 'create') {
          final id = recorder = call.arguments['recorderId'];
          for (final name in ['events', 'eventsRecord']) {
            messenger.setMockMethodCallHandler(MethodChannel('com.llfbandit.record/$name/$id'), (_) async => null);
          }
        }
        if (call.method == 'startStream') await Future<void>.delayed(const Duration(milliseconds: 20));
        // the plugin says no whenever Karen's window isn't open, whatever Android allows
        if (call.method == 'hasPermission') return false;
        return call.method == 'isRecording' ? true : null;
      });
    });

    test("opens without taking the speaker from Karen's own voice", () async {
      final mic = MicListener();
      expect(await mic.start(), isTrue);
      final args = calls.firstWhere((c) => c.method == 'startStream').arguments as Map;
      expect(args['audioInterruption'], 0); // AudioInterruption.NONE on Android
      await mic.stop();
    });

    // 100 ms of 16 kHz mono 16-bit sound: a loud tone, or silence
    Uint8List chunk(bool loud) {
      final data = ByteData(3200);
      for (var i = 0; i < 1600; i++) {
        data.setInt16(i * 2, loud ? (sin(i / 3) * 9000).round() : 0, Endian.little);
      }
      return data.buffer.asUint8List();
    }

    test('what was said comes out as a WAV of exactly what the mic heard', () async {
      final mic = MicListener();
      final takes = <Uint8List>[];
      mic.onUtterance = takes.add;
      await mic.start();
      final heard = [for (var i = 0; i < 5; i++) chunk(true), for (var i = 0; i < 9; i++) chunk(false)];
      for (final c in heard) {
        await messenger.handlePlatformMessage('com.llfbandit.record/eventsRecord/$recorder',
            const StandardMethodCodec().encodeSuccessEnvelope(c), (_) {});
      }
      await Future<void>.delayed(Duration.zero); // the last chunk reaches the listener
      await mic.stop();

      final wav = takes.single;
      final header = ByteData.sublistView(wav, 0, 44);
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(wav.sublist(8, 16)), 'WAVEfmt ');
      expect(header.getUint32(4, Endian.little), wav.length - 8);
      expect(header.getUint32(24, Endian.little), 16000);
      expect(header.getUint32(40, Endian.little), 14 * 3200);
      expect(wav.sublist(44), [for (final c in heard) ...c]);
    });

    test("opens without Karen's window (after a long-press, or once she was swiped away)", () async {
      final mic = MicListener();
      expect(await mic.start(), isTrue);
      expect(calls.map((c) => c.method), contains('startStream'));
      await mic.stop();
    });

    test('stays closed when Android has not allowed the microphone', () async {
      microphone = 'denied';
      final mic = MicListener();
      expect(await mic.start(), isFalse);
      expect(calls.map((c) => c.method), isNot(contains('startStream')));
    });

    test('a stop while it is still opening leaves it closed', () async {
      final mic = MicListener();
      final opening = mic.start();
      await mic.stop();
      await opening;
      expect(mic.running, isFalse);
      expect(calls.last.method, 'stop');
    });
  });

  group('the cloud voice', () {
    test('asks again when the service is busy', () async {
      var asked = 0;
      final voice = Deepgram(AnviConfig()..deepgramKey = 'k',
          MockClient((_) async => ++asked == 1 ? http.Response('busy', 429) : http.Response.bytes([9], 200)));
      expect(await voice.speak('Hello there.'), [9]);
    });
  });
}
