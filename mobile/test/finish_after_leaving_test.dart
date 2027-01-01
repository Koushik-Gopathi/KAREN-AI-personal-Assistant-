// Work goes on after the user leaves Karen's app: she stays on until it has been spoken or waits, then lets go.
import 'dart:async';
import 'dart:convert';

import 'package:anvi/assistant.dart';
import 'package:anvi/background.dart';
import 'package:anvi/chats.dart';
import 'package:anvi/config.dart';
import 'package:anvi/orb.dart';
import 'package:anvi/screen_tools.dart';
import 'package:anvi/store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'assistant_test.dart' show FakeMic;
import 'fake_speaker.dart';
import 'screen_test.dart' show FakeIcon, FakeScreen;
import 'scripted_brain.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final phone = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final store = Store.instance;
  late FakeSpeaker speaker;
  late FakeMic mic;
  late FakeIcon icon;
  late ScriptedBrain ai;
  late Assistant karen;
  late Assistant Function() newKaren;
  late bool stayingOn; // what Android was last told: keep Karen running when she isn't on screen
  Completer<String>? heard; // what the microphone's recording says
  Completer<void>? slow; // holds the Brain's answers

  setUp(() {
    speaker = FakeSpeaker();
    mic = FakeMic();
    ScreenTools.device = icon = FakeIcon();
    ai = ScriptedBrain();
    slow = null;
    stayingOn = false;
    store
      ..sounds = false
      ..brain = 'groq'
      ..backgroundListening = false
      ..screenIcon = false
      ..unfinished = null
      ..chats = ChatStore();
    phone
      ..setMockMethodCallHandler(SystemChannels.platform, (_) async => null)
      ..setMockMethodCallHandler(StayOn.channel, (call) async {
        stayingOn = call.method == 'hold';
        return null;
      });
    final client = MockClient.streaming((request, body) async {
      if (request.url.path == '/v1/listen') {
        final words = {'results': {'channels': [{'alternatives': [{'transcript': await heard!.future}]}]}};
        return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(words))), 200);
      }
      if (request.url.host == 'api.deepgram.com') return http.StreamedResponse(const Stream.empty(), 402);
      final copy = http.Request(request.method, request.url)
        ..headers.addAll(request.headers)
        ..bodyBytes = await body.toBytes();
      if (request.url.path.endsWith('/chat/completions')) await slow?.future;
      return ai.client.send(copy);
    });
    newKaren = () => Assistant(
        AnviConfig()
          ..groqKey = 'g'
          ..deepgramKey = 'd',
        client: client, mic: mic, speaker: speaker, screen: FakeScreen(), icon: icon);
    karen = newKaren()..awake = true;
  });
  tearDown(() {
    karen.dispose();
    store
      ..screenIcon = false
      ..backgroundListening = false
      ..unfinished = null
      ..chats = ChatStore();
  });

  test('she stays on until the answer has been spoken, then lets go', () async {
    slow = Completer<void>();
    speaker
      ..hold = Completer<void>()
      ..holdSay = true;
    ai.script.add(const Say('It is sunny today.'));
    expect(stayingOn, isFalse);
    final turn = karen.ask('how is the weather');
    await pumpEventQueue();
    await karen.pause();
    expect(stayingOn, isTrue, reason: 'thinking, off screen');
    slow!.complete();
    await pumpEventQueue();
    expect(karen.mode, OrbMode.speaking);
    expect(stayingOn, isTrue, reason: 'speaking, off screen');
    speaker.hold!.complete();
    await turn;
    await pumpEventQueue();
    expect(speaker.log, ['say It is sunny today.']);
    expect(stayingOn, isFalse);
    expect(mic.on, isFalse);
  });

  test('a task with several steps does all of them after she was left', () async {
    slow = Completer<void>();
    store.memories.clear();
    ai.script.addAll([
      Say.tool('remember', {'fact': 'the exam is on Monday'}),
      Say.tool('remember', {'fact': 'the hall is B4'}),
      Say.tool('remember', {'fact': 'take a calculator'}),
      const Say('I saved all three.'),
    ]);
    final turn = karen.ask('remember that the exam is on Monday, the hall is B4, and to take a calculator');
    await pumpEventQueue();
    await karen.pause();
    slow!.complete();
    await turn;
    expect([for (final m in store.memories) m['fact']], ['the exam is on Monday', 'the hall is B4', 'take a calculator']);
    expect(speaker.log, ['say I saved all three.']);
    await pumpEventQueue();
    expect(stayingOn, isFalse);
    store.memories.clear();
  });

  test('leaving while she only listens keeps nothing running', () async {
    await karen.listen();
    await karen.pause();
    await pumpEventQueue();
    expect(stayingOn, isFalse);
    expect(mic.on, isFalse);
  });

  test('stopped by a tap, she lets go', () async {
    slow = Completer<void>();
    unawaited(karen.ask('how is the weather'));
    await pumpEventQueue();
    expect(stayingOn, isTrue);
    await karen.tap();
    await pumpEventQueue();
    expect(stayingOn, isFalse);
  });

  test('when the answer fails off screen, she says so and lets go', () async {
    slow = Completer<void>();
    ai.script.addAll([for (var i = 0; i < 12; i++) const Say.unreachable()]);
    final turn = karen.ask('how is the weather');
    await pumpEventQueue();
    await karen.pause();
    slow!.complete();
    await turn;
    await pumpEventQueue();
    expect(stayingOn, isFalse);
    expect(speaker.log.join(' '), contains("couldn't reach the AI"));
  });

  test('with her icon on, the answer waits above it, and she lets go', () async {
    store.screenIcon = true;
    slow = Completer<void>();
    ai.script.add(const Say('It is sunny today.'));
    final turn = karen.ask('how is the weather');
    await pumpEventQueue();
    await karen.pause();
    slow!.complete();
    await turn;
    await pumpEventQueue();
    expect(speaker.log, isEmpty);
    expect(icon.ready, isTrue);
    expect(stayingOn, isFalse);
  });

  group('stopped in the middle, for example by swiping her away:', () {
    /// Everything of this Karen ends, as when Android stops the app, and she is opened again.
    Future<void> stoppedAndReopened() async {
      final left = store.unfinished;
      karen.dispose();
      store.unfinished = left;
      karen = newKaren();
      await karen.sayWhatWasStopped();
    }

    test('she says so the next time, once', () async {
      slow = Completer<void>();
      unawaited(karen.ask('compare the fees of the three colleges I told you about'));
      await pumpEventQueue();
      expect(store.unfinished, isNull, reason: 'she is on screen');
      await karen.pause();
      expect(store.unfinished, isNotNull);
      await stoppedAndReopened();
      expect(speaker.log.join(' '), allOf(contains('stopped'), contains('compare the fees of the three colleges')));
      expect(karen.reply, contains('compare the fees of the three colleges'));
      expect(store.unfinished, isNull);
      speaker.log.clear();
      await stoppedAndReopened();
      expect(speaker.log, isEmpty);
    });

    // swiped away from Recents, many phones stop an app at once: it only ever heard that it lost the focus
    test('stopped before Android said she was off screen, she says so too', () async {
      slow = Completer<void>();
      unawaited(karen.ask('compare the fees of the three colleges'));
      await pumpEventQueue();
      karen.leaving();
      expect(store.unfinished, 'compare the fees of the three colleges');
      await stoppedAndReopened();
      expect(karen.reply, contains('compare the fees of the three colleges'));
    });

    test('what she does before she could say so does not make her forget it', () async {
      store.unfinished = 'compare the fees of the three colleges';
      await karen.listen(); // for example started by a long-press, without her window
      await karen.goToSleep();
      await karen.sayWhatWasStopped();
      expect(karen.reply, contains('compare the fees of the three colleges'));
      expect(store.unfinished, isNull);
    });

    test('a finished answer leaves nothing to say', () async {
      slow = Completer<void>();
      final turn = karen.ask('how is the weather');
      await pumpEventQueue();
      await karen.pause();
      slow!.complete();
      await turn;
      await pumpEventQueue();
      expect(store.unfinished, isNull);
      speaker.log.clear();
      await stoppedAndReopened();
      expect(speaker.log, isEmpty);
    });

    test('left while her words are still being made out: the new question is the one named', () async {
      await karen.ask('how is the weather');
      await pumpEventQueue();
      speaker.log.clear();
      heard = Completer<String>();
      slow = Completer<void>();
      mic.onUtterance!(Uint8List(0));
      await pumpEventQueue();
      await karen.pause();
      expect(stayingOn, isTrue);
      expect(store.unfinished, isNull);
      heard!.complete('who won the match');
      await pumpEventQueue();
      expect(store.unfinished, 'who won the match');
      await stoppedAndReopened();
      expect(karen.reply, contains('who won the match'));
    });

    test('only the beginning of a long request is said', () async {
      slow = Completer<void>();
      unawaited(karen.ask('I shared the file "notes.txt". Its text:\n${'word ' * 2000}'));
      await pumpEventQueue();
      await karen.pause();
      await stoppedAndReopened();
      expect(karen.reply.length, lessThan(220));
      expect(karen.reply, contains('notes.txt'));
    });

    test('of a shared photo, only its name is said', () async {
      slow = Completer<void>();
      unawaited(karen.ask('I shared the photo "tree.jpg". What it shows:\n"""\nA tree.\n"""', shared: true));
      await pumpEventQueue();
      await karen.pause();
      expect(store.unfinished, 'I shared the photo "tree.jpg"');
      slow!.complete();
    });
  });
}
