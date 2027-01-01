// Three small faults: old memories that weren't found, alarms at midnight that nobody asked for, and codes on the screen.
import 'dart:convert';

import 'package:anvi/assistant.dart';
import 'package:anvi/chats.dart';
import 'package:anvi/config.dart';
import 'package:anvi/diag.dart';
import 'package:anvi/store.dart';
import 'package:anvi/tools.dart';
import 'package:anvi/triage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'assistant_test.dart' show FakeMic;
import 'fake_speaker.dart';
import 'scripted_brain.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = Store.instance;
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late ScriptedBrain ai;

  setUp(() {
    ai = ScriptedBrain();
    messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    store
      ..sounds = false
      ..memories.clear()
      ..triage = TriageState()
      ..chats = ChatStore();
    Diag.lastError = '';
  });
  tearDown(() => store
    ..language = 'english'
    ..memories.clear()
    ..protocols.clear()
    ..chats = ChatStore());

  group('memories', () {
    const old = [
      "The user's bike registration number is TS09 EA 4471.",
      "Amma's birthday is on 4 May.",
      'The user parked the scooter on level 2 of the mall.',
      'అమ్మ పుట్టినరోజు మే 4న.',
    ];
    setUp(() {
      old.forEach(store.remember);
      for (var i = 0; i < 60; i++) {
        store.remember('The user liked film number $i of the festival.');
      }
    });

    for (final (question, fact) in [
      ('what is my bike number', old[0]),
      ("when is Amma's birthday", old[1]),
      ('where did I park my scooter?', old[2]),
      ('అమ్మ పుట్టినరోజు ఎప్పుడు', old[3]),
    ]) {
      test('an old one goes with a question about it: "$question"', () async {
        await say(ai.brain(), question);
        expect(ai.sent.single.raw, contains(jsonEncode(fact).replaceAll('"', '')));
      });
    }

    test('only the few that fit the question go along, and the unchanging part stays the same', () async {
      final brain = ai.brain();
      await say(brain, 'what is my bike number');
      await say(brain, 'what is photosynthesis');
      final [bike, other] = ai.sent;
      expect(bike.raw, isNot(contains('scooter')));
      expect(other.raw, isNot(contains('TS09')));
      expect(other.raw, isNot(contains('film number 3 ')));
      expect(bike.system, other.system);
    });

    test('the Brain can look for one the words did not find', () async {
      ai.script.addAll([Say.tool('find_memory', {'about': 'mother birthday Amma'}), const Say('On 4 May.')]);
      await say(ai.brain(), 'when was my mother born');
      expect('${ai.sent.last.messages.last['content']}', contains(old[1]));
    });

    test('with 40 or fewer nothing is added', () async {
      store.memories.removeRange(0, 30);
      await say(ai.brain(), 'what is my bike number');
      expect(ai.sent.single.raw, isNot(contains('find_memory')));
    });

    test('nothing she was told is dropped after 200', () {
      for (var i = 0; i < 300; i++) {
        store.remember('fact number $i');
      }
      expect(store.memories.first['fact'], old[0]);
    });
  });

  group('an alarm or a timer', () {
    Future<Map<String, dynamic>> run(String tool, Map<String, dynamic> args, String said, {String karenSaid = ''}) {
      final cfg = AnviConfig();
      return Tools(cfg, ai.client).run(tool, args, said, 1, karenSaid);
    }

    for (final (what, tool, args, said) in <(String, String, Map<String, dynamic>, String)>[
      ('no hour', 'set_alarm', {'minute': 0}, 'set an alarm for the exam'),
      ('nothing at all', 'set_alarm', {}, 'wake me up early'),
      ('an hour that is no number', 'set_alarm', {'hour': 'morning', 'minute': 0}, 'wake me in the morning'),
      ('minutes that are no number', 'set_alarm', {'hour': 6, 'minute': 'something'}, 'alarm at six something'),
      ('an hour that does not exist', 'set_alarm', {'hour': 24, 'minute': 0}, 'alarm at 24'),
      ('midnight that nobody said', 'set_alarm', {'hour': 0, 'minute': 0}, 'wake me up for the exam'),
      ('a time the Brain made up', 'set_alarm', {'hour': 7, 'minute': 0}, 'Karen, please set an alarm'),
      ('a time the Brain made up, in Telugu', 'set_alarm', {'hour': 7, 'minute': 0}, 'అలారం పెట్టు'),
      ('no length', 'set_timer', {}, 'start a timer for the rice'),
      ('a length of nothing', 'set_timer', {'seconds': 0}, 'start a timer for the rice'),
      ('a length the Brain made up', 'set_timer', {'seconds': 300}, 'set a timer'),
    ]) {
      test('leads to a question with $what', () async {
        final r = await run(tool, {...args}, said);
        expect(r.keys, ['ask_user'], reason: 'nothing was set');
        expect('${r['ask_user']}', contains('Nothing was set'));
      });
    }

    for (final (tool, args, said, karenSaid) in <(String, Map<String, dynamic>, String, String)>[
      ('set_alarm', {'hour': 6, 'minute': 30}, 'wake me at 6:30', ''),
      ('set_alarm', {'hour': 6}, 'wake me at six', ''),
      ('set_alarm', {'hour': '6', 'minute': '15'}, 'wake me at quarter past six', ''),
      ('set_alarm', {'hour': 0, 'minute': 0}, 'set an alarm for midnight', ''),
      ('set_alarm', {'hour': 0, 'minute': 0}, '12 am alarm', ''),
      ('set_alarm', {'hour': 0, 'minute': 0}, 'అర్ధరాత్రి అలారం పెట్టు', ''),
      ('set_alarm', {'hour': 6, 'minute': 0}, 'set an alarm', 'Shall I set an alarm for 6?'),
      ('set_alarm', {'hour': 13, 'minute': 0}, 'set an alarm for one', ''),
      ('set_timer', {'seconds': 300}, 'five minute timer', ''),
    ]) {
      test('is set: "$said" $args', () async {
        final r = await run(tool, {...args}, said, karenSaid: karenSaid);
        expect(r['ask_user'], isNull);
        expect(r.containsKey('alarm_set') || r.containsKey('timer_started_seconds'), isTrue);
      });
    }

    test('is set for the time the user gave just before', () async {
      final brain = ai.brain();
      ai.script.addAll([
        const Say('Good idea. Shall I set an alarm?'),
        Say.tool('set_alarm', {'hour': 6, 'minute': 0}),
        const Say('Done.'),
      ]);
      await say(brain, 'I want to wake up at 6 tomorrow');
      await say(brain, 'yes, set an alarm');
      expect('${ai.sent.last.messages.last['content']}', contains('"alarm_set":"06:00"'));
    });

    test('midnight in a saved Protocol is the wish of the user', () async {
      store.saveProtocol('night mode', ['set an alarm for 12 am']);
      ai.script.addAll([
        Say.tool('run_protocol', {'name': 'night mode'}),
        Say.tool('set_alarm', {'hour': 0, 'minute': 0}),
        const Say('Done.'),
      ]);
      await say(ai.brain(), 'night mode');
      expect('${ai.sent.last.messages.last['content']}', contains('"alarm_set":"00:00"'));
    });
  });

  group('an error', () {
    /// What is shown when the recording, or the question, comes to [status] or [fails].
    Future<Assistant> listenTo({int status = 200, Object? fails, String host = 'api.deepgram.com'}) async {
      final mic = FakeMic();
      final karen = Assistant(
          AnviConfig()
            ..groqKey = 'g'
            ..deepgramKey = 'd',
          mic: mic,
          speaker: FakeSpeaker(),
          client: MockClient((request) async {
            if (request.url.host != host) return http.Response('{}', 404);
            if (fails != null) throw fails;
            return http.Response('{"err_code": "X", "err_msg": "nope"}', status);
          }))
        ..awake = true;
      addTearDown(karen.dispose);
      await karen.listen();
      mic.onUtterance!(Uint8List(4));
      while (karen.error == null) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      return karen;
    }

    test('in hearing is plain, and its code is in Diagnostics', () async {
      final karen = await listenTo(status: 401);
      expect(karen.error, "I couldn't hear that: Deepgram rejected the key on this phone. Scan the setup code again.");
      expect(Diag.lastError, contains('401'));
    });

    test('in hearing Telugu is plain too', () async {
      store.language = 'telugu';
      final karen = await listenTo(status: 413, host: 'api.groq.com');
      expect(karen.error, "I couldn't hear that: Groq couldn't take that recording. Please say it again.");
      expect(Diag.lastError, contains('413'));
    });

    test('nobody thought of is plain, and what it was is in Diagnostics, without the words in it', () async {
      final karen = await listenTo(fails: const FormatException('Unexpected character', 'my secret words'));
      expect(karen.error, 'Something went wrong on my side. Please try again.');
      expect(Diag.lastError, allOf(contains('Unexpected character'), isNot(contains('secret'))));
    });

    test('is shown whole, with what to do', () async {
      ai.script.addAll(List.filled(2, const Say.error(429, headers: {'retry-after': '90'})));
      store
        ..chats.open.private = true
        ..triage.startDay(DateTime.now())
        ..triage.spentToday = dailyCapRupees;
      final karen = Assistant(
          AnviConfig()
            ..groqKey = 'g'
            ..deepgramKey = 'd'
            ..openrouterKey = 'o',
          mic: FakeMic(), speaker: FakeSpeaker(), client: ai.client)
        ..awake = true;
      addTearDown(karen.dispose);
      await karen.ask('what did Arjun say');
      expect(karen.error, endsWith('Try again in about 2 minutes.'));
    });

    test('of a tool is told to the Brain without its code', () async {
      final before = PhoneActions.open;
      addTearDown(() => PhoneActions.open = before);
      PhoneActions.open = (_) async => throw PlatformException(code: 'E_42', message: 'ActivityNotFound {dat=secret}');
      ai.script.addAll([Say.tool('navigate_to', {'place': 'Charminar'}), const Say("I couldn't open it.")]);
      await say(ai.brain(), 'take me to Charminar');
      expect(ai.sent.last.raw, allOf(isNot(contains('E_42')), isNot(contains('Exception'))));
      expect(Diag.lastError, allOf(contains('navigate_to'), contains('E_42'), isNot(contains('secret'))));
    });

    test('of the speed test has no code either', () async {
      ai.web = (_) async => http.Response('', 503);
      ai.script.addAll([Say.tool('speed_test'), const Say('Not now.')]);
      await say(ai.brain(), 'run a speed test');
      expect('${ai.sent.last.messages.last['content']}', isNot(contains('503')));
      expect(Diag.lastError, contains('503'));
    });
  });
}
