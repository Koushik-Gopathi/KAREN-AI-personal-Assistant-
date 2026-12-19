// Karen never shows a reply in silence: what the speaker does when the cloud voice, Android or the phone's
// own voice lets her down.
import 'dart:async';

import 'package:anvi/config.dart';
import 'package:anvi/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_speaker.dart';

final mp3 = Uint8List.fromList([1, 2, 3]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('saying clips', () {
    late FakeSpeaker phone;
    late SpeechPlayer player;
    final problems = <String>[];
    setUp(() {
      phone = FakeSpeaker();
      problems.clear();
      player = SpeechPlayer(phone)..onProblem = problems.add;
    });

    test("a clip the player can't start is read by the phone's own voice, and the next ones still play", () async {
      phone.refuse = 1;
      player
        ..add(SpeechClip('first', mp3))
        ..add(SpeechClip('second', mp3));
      await player.finished();
      expect(phone.log, ['say first', 'play']);
      expect(problems, isEmpty);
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
        calls.add(call.method);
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

    PhoneSpeaker speaker() =>
        PhoneSpeaker(startWait: const Duration(milliseconds: 80), stallWait: const Duration(milliseconds: 160));

    test('a clip that plays to the end', () async {
      position = () => const Duration(milliseconds: 500);
      final played = speaker().play(mp3);
      Timer(const Duration(milliseconds: 60), () => event({'event': 'audio.onComplete'}));
      expect(await played, isTrue);
    });

    test('Android refusing the speaker is a failure, not an endless wait', () async {
      await expectLater(
          speaker().play(mp3).timeout(const Duration(seconds: 3)), throwsA(isA<AnviError>()));
      expect(calls.last, isNot('resume')); // stopped, so it can't start late
    });

    test('another app taking the speaker part-way is not waited for forever', () async {
      position = () => const Duration(milliseconds: 500);
      expect(await speaker().play(mp3).timeout(const Duration(seconds: 3)), isFalse);
    });
  });

  group('the cloud voice', () {
    test('asks again when the service is busy', () async {
      var asked = 0;
      final voice = Deepgram(AnviConfig()..deepgramKey = 'k',
          MockClient((_) async => ++asked == 1 ? http.Response('busy', 429) : http.Response.bytes([9], 200)));
      expect(await voice.speak('Hello there.'), [9]);
    });

    test('never asks for more than two sentences at once', () async {
      var open = 0, most = 0;
      final voice = Deepgram(AnviConfig()..deepgramKey = 'k', MockClient((_) async {
        open++;
        if (open > most) most = open;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        open--;
        return http.Response.bytes([9], 200);
      }));
      await Future.wait([for (var i = 0; i < 7; i++) voice.speak('Sentence $i.')]);
      expect(most, 2);
    });
  });
}
