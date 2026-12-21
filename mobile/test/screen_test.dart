// Karen over other apps: from a tap on her icon to what is said, shown, sent and saved.
import 'dart:async';
import 'dart:convert';

import 'package:anvi/assistant.dart';
import 'package:anvi/chats.dart';
import 'package:anvi/config.dart';
import 'package:anvi/orb.dart';
import 'package:anvi/planner.dart';
import 'package:anvi/screen.dart';
import 'package:anvi/screen_tools.dart';
import 'package:anvi/store.dart';
import 'package:anvi/triage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'assistant_test.dart' show FakeMic;
import 'fake_speaker.dart';
import 'scripted_brain.dart';

class FakeScreen implements ScreenReader {
  ScreenText now = const ScreenText('Third normal form removes transitive dependencies.');
  int reads = 0;
  @override
  Future<ScreenText> read() async {
    reads++;
    return now;
  }
}

class FakeIcon implements KarenIcon {
  late void Function(String) tell;
  bool shown = false, calling = false, allowed = true;
  ScreenAccess can = (supported: true, overlay: true, reading: true);
  String mode = 'waiting';
  bool ready = false;
  final opened = <String>[];
  @override
  set onEvent(void Function(String event) handler) => tell = handler;
  @override
  Future<bool> show() async => shown = allowed;
  @override
  Future<void> hide() async => shown = false;
  @override
  Future<void> state(String mode, {required bool ready}) async {
    this.mode = mode;
    this.ready = ready;
  }

  @override
  Future<bool> inCall() async => calling;
  @override
  Future<ScreenAccess> access() async => can;
  @override
  Future<bool> openSettings(String page) async {
    opened.add(page);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const words = 'transitive dependencies';
  const answer = 'It means every column depends only on the key.';
  final store = Store.instance;
  late FakeSpeaker phone;
  late FakeMic mic;
  late FakeScreen screen;
  late FakeIcon icon;
  late ScriptedBrain ai;
  late Assistant karen;
  late String heard; // what the microphone's recording says
  Completer<void>? slow; // holds the Brain's answers

  setUp(() async {
    phone = FakeSpeaker();
    mic = FakeMic();
    screen = FakeScreen();
    ScreenTools.device = icon = FakeIcon();
    ScreenTools.keepRunning = () async => true;
    ai = ScriptedBrain();
    slow = null;
    heard = 'explain this';
    store
      ..sounds = false
      ..brain = 'groq'
      ..backgroundListening = false
      ..screenIcon = true
      ..planner = Planner()
      ..triage = TriageState()
      ..chats = ChatStore();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    final client = MockClient.streaming((request, body) async {
      if (request.url.path == '/v1/listen') {
        return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({
              'results': {
                'channels': [
                  {
                    'alternatives': [
                      {'transcript': heard}
                    ]
                  }
                ]
              }
            }))),
            200);
      }
      if (request.url.host == 'api.deepgram.com') return http.StreamedResponse(const Stream.empty(), 402);
      final copy = http.Request(request.method, request.url)
        ..headers.addAll(request.headers)
        ..bodyBytes = await body.toBytes();
      if (request.url.path.endsWith('/chat/completions')) await slow?.future;
      return ai.client.send(copy);
    });
    karen = Assistant(
        AnviConfig()
          ..groqKey = 'g'
          ..deepgramKey = 'd'
          ..openrouterKey = 'o',
        client: client, mic: mic, speaker: phone, screen: screen, icon: icon);
    await karen.pause(); // the user is in another app
  });
  tearDown(() {
    karen.dispose();
    store
      ..screenIcon = false
      ..brain = 'groq'
      ..chats = ChatStore();
  });

  void askScreen([String reply = answer]) =>
      ai.script.addAll([Say.tool('screen_question', {'question': 'explain this'}), Say(reply)]);

  /// The user stops talking; completes when Karen is done.
  Future<void> speak() async {
    mic.onUtterance!(Uint8List(0));
    await pumpEventQueue(times: 200);
  }

  test('the icon shows when the user leaves Karen, and goes when they come back', () async {
    expect(icon.shown, isTrue);
    await karen.resume();
    expect(icon.shown, isFalse);
  });

  test('tap, ask, and the answer is spoken; the mic is only on while listening', () async {
    askScreen();
    expect(mic.on, isFalse);
    icon.tell('tapped');
    await pumpEventQueue();
    expect((mic.on, icon.mode), (true, 'listening'));
    await speak();
    expect(phone.log, ['say $answer']);
    expect((mic.on, icon.mode, icon.ready), (false, 'waiting', false));
    expect(screen.reads, 1);
  });

  test('screen words go only into one private call without tools, and are never saved', () async {
    for (final brain in Store.brains.keys) {
      store
        ..brain = brain
        ..chats = ChatStore();
      ai.sent.clear();
      askScreen();
      icon.tell('tapped');
      await pumpEventQueue();
      await speak();
      ai.script.add(const Say('You asked about this page.'));
      heard = 'what did I ask before';
      icon.tell('tapped');
      await pumpEventQueue();
      await speak();

      final withWords = ai.sent.where((s) => s.raw.contains(words)).toList();
      expect(withWords, hasLength(1), reason: brain);
      expect(withWords.single.host, 'api.groq.com', reason: brain);
      expect(withWords.single.body['tools'], isNull);
      // the answer is remembered, and stays away from free models
      expect(ai.sent.last.karenSaid, contains(answer));
      expect(ai.sent.last.host, 'api.groq.com', reason: brain);
      expect(store.chats.open.private, isTrue);
      expect(jsonEncode(store.chats.open), isNot(contains(words)));
      heard = 'explain this';
    }
  });

  test('an ordinary request from the icon works, and says nothing of the screen to the Brain', () async {
    ai.script.add(const Say('It is sunny.'));
    heard = 'how is the weather';
    icon.tell('tapped');
    await pumpEventQueue();
    await speak();
    expect(phone.log, ['say It is sunny.']);
    expect(ai.sent.single.raw, isNot(contains(words)));
    expect(store.chats.open.private, isFalse);
  });

  test('tapped while thinking, she finishes quietly; "Response is ready" is said when it is tapped', () async {
    askScreen();
    slow = Completer();
    icon.tell('tapped');
    await pumpEventQueue();
    await speak();
    expect(icon.mode, 'thinking');
    icon.tell('tapped');
    await pumpEventQueue();
    slow!.complete();
    await pumpEventQueue(times: 200);
    expect(phone.log, isEmpty);
    expect((icon.ready, icon.mode), (true, 'waiting'));
    icon.tell('readyTapped');
    await pumpEventQueue(times: 100);
    expect(phone.log, ['say $answer']);
    expect(icon.ready, isFalse);
  });

  test('a new question replaces an answer that was waiting', () async {
    askScreen();
    icon.calling = true;
    icon.tell('tapped');
    await pumpEventQueue();
    await speak();
    expect(phone.log, isEmpty, reason: 'she never talks during a call');
    expect(icon.ready, isTrue);
    icon.tell('tapped');
    await pumpEventQueue();
    expect(icon.ready, isFalse);
  });

  test('with the volume at zero the answer waits instead of being lost', () async {
    askScreen();
    phone.volumeIsZero = true;
    icon.tell('tapped');
    await pumpEventQueue();
    await speak();
    expect(icon.ready, isTrue);
  });

  test('tapped while listening, she stops listening', () async {
    icon.tell('tapped');
    await pumpEventQueue();
    icon.tell('tapped');
    await pumpEventQueue();
    expect((mic.on, icon.mode), (false, 'waiting'));
    expect(ai.sent, isEmpty);
    expect(screen.reads, 0);
  });

  test('tapped while speaking, she stops', () async {
    askScreen();
    phone.hold = Completer();
    phone.holdSay = true;
    icon.tell('tapped');
    await pumpEventQueue();
    await speak();
    expect(icon.mode, 'speaking');
    icon.tell('tapped');
    await pumpEventQueue();
    expect(icon.mode, 'waiting');
    phone.hold!.complete();
  });

  testWidgets('nothing said for 8 seconds closes the mic', (tester) async {
    icon.tell('tapped');
    await tester.pump(const Duration(seconds: 7));
    expect(mic.on, isTrue);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect((mic.on, icon.mode), (false, 'waiting'));
  });

  for (final (problem, says) in [('off', 'not allowed'), ('private', 'never read'), ('empty', 'no text')]) {
    test('a screen she cannot read ($problem) is explained, not guessed', () async {
      screen.now = ScreenText.none(problem);
      askScreen('I cannot read that.');
      icon.tell('tapped');
      await pumpEventQueue();
      await speak();
      expect('${ai.sent.last.messages.last['content']}', contains(says));
      expect(phone.log, ['say I cannot read that.']);
    });
  }

  test('a screen that was cut short is passed on as such', () async {
    screen.now = const ScreenText('A long page', cut: true);
    askScreen();
    icon.tell('tapped');
    await pumpEventQueue();
    await speak();
    expect(ai.sent.last.raw, contains('only the first part'));
  });

  test('leaving Karen while she thinks, with the icon on: the answer waits above it', () async {
    await karen.resume();
    ai.script.add(const Say('Plants make food from light.'));
    slow = Completer();
    final turn = karen.ask('what is photosynthesis');
    await pumpEventQueue();
    await karen.pause();
    slow!.complete();
    await turn;
    expect(phone.log, isEmpty);
    expect(icon.ready, isTrue);
  });

  test('"open WhatsApp" also leaves Karen, but that reply is spoken as before', () async {
    await karen.resume();
    ai.script.addAll([Say.tool('open_phone_app', {'name': 'WhatsApp'}), const Say('Opening it.')]);
    slow = Completer();
    final turn = karen.ask('open WhatsApp');
    await pumpEventQueue();
    slow!.complete();
    slow = null;
    await pumpEventQueue(times: 5);
    await karen.pause();
    await turn;
    expect(phone.log, ['say Opening it.']);
  });

  test('a failure is said aloud, because there is no screen to show it on', () async {
    ai.script.add(const Say.error(401));
    icon.tell('tapped');
    await pumpEventQueue();
    await speak();
    expect(phone.log.single, contains('refused'));
    expect(icon.mode, 'waiting');
  });

  test('a waiting answer can be read in Karen', () async {
    askScreen();
    icon.calling = true;
    icon.tell('tapped');
    await pumpEventQueue();
    await speak();
    await karen.resume();
    expect(karen.reply, answer);
    expect(karen.mode, isNot(OrbMode.thinking));
  });

  test('dragging the icon away is remembered', () async {
    icon.tell('removed');
    await pumpEventQueue();
    expect(store.screenIcon, isFalse);
    await karen.resume();
    await karen.pause();
    expect(icon.shown, isFalse);
  });

  group('by voice', () {
    test('"stay on screen" turns the icon on', () async {
      store.screenIcon = false;
      final r = await ScreenTools.run({'action': 'stay'});
      expect(r['done'], isNotNull);
      expect(r['ask'], isNull);
      expect(store.screenIcon, isTrue);
    });

    test('without permission to draw over apps, the settings page opens first', () async {
      store.screenIcon = false;
      icon.can = (supported: true, overlay: false, reading: false);
      final r = await ScreenTools.run({'action': 'stay'});
      expect(icon.opened, ['overlay']);
      expect('${r['tell_user']}', contains('stay on screen'));
      expect(store.screenIcon, isFalse);
    });

    test('reading the screen is offered, not forced: the icon works without it', () async {
      store.screenIcon = false;
      icon.can = (supported: true, overlay: true, reading: false);
      final r = await ScreenTools.run({'action': 'stay'});
      expect(r['ask'], contains('bank apps may complain'));
      expect(icon.opened, isEmpty);
      expect(store.screenIcon, isTrue);
      final yes = await ScreenTools.run({'action': 'allow_reading'});
      expect(icon.opened, ['reading']);
      expect('${yes['tell_user']}', contains('Allow restricted settings'));
    });

    test('an old Android is told so', () async {
      icon.can = (supported: false, overlay: false, reading: false);
      expect((await ScreenTools.run({'action': 'stay'}))['error'], contains('Android 8'));
    });

    test('"leave my screen" takes it away', () async {
      await ScreenTools.run({'action': 'leave'});
      expect((store.screenIcon, icon.shown), (false, false));
    });
  });
}
