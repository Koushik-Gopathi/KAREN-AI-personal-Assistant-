// Smart mix: talk and small jobs stay on free Groq, work with several steps goes to Claude Haiku, and what Karen
// spends by herself stops at one rupee a day.
import 'dart:convert';

import 'package:anvi/brain.dart';
import 'package:anvi/chats.dart';
import 'package:anvi/planner.dart';
import 'package:anvi/store.dart';
import 'package:anvi/triage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scripted_brain.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = Store.instance;
  late ScriptedBrain ai;

  const groq = 'openai/gpt-oss-120b', haiku = 'anthropic/claude-haiku-5.5';
  const busy = Say.error(429, headers: {'retry-after': '30'});
  final battery = Say.tool('battery_status'), spent = Say.tool('list_protocols');

  setUp(() {
    ai = ScriptedBrain();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('karen/share'), (call) async => switch (call.method) {
              'notificationStatus' => 'running',
              'activeNotifications' => [
                  {'packageName': 'com.whatsapp', 'title': 'Arjun', 'content': 'lab at 5', 'onGoing': false, 'postTime': 1}
                ],
              _ => null,
            });
    store
      ..brain = 'mix'
      ..planner = Planner()
      ..triage = TriageState()
      ..protocols.clear()
      ..chats = ChatStore();
  });
  tearDown(() => store
    ..brain = 'groq'
    ..protocols.clear()
    ..triage = TriageState()
    ..chats = ChatStore());

  List<String> asked() => [for (final s in ai.sent) s.model];

  group('free Groq gets', () {
    for (final text in [
      'what is photosynthesis', 'tell me a joke', 'write a poem about rain', 'call Amma', 'open YouTube', //
      'set an alarm for 6', "what's the difference between copy and move", 'write a poem and make it funny',
      'send Ravi a message that I am late and hungry', 'how do I open and close a file in Python',
    ]) {
      test('"$text"', () async {
        await say(ai.brain(), text);
        expect(asked().first, groq);
      });
    }

    test('a job of one step to its end', () async {
      ai.script.addAll([battery, const Say('80 percent.')]);
      await say(ai.brain(), 'how much battery is left');
      expect(asked(), [groq, groq]);
    });

    test('a Protocol with one step', () async {
      store.saveProtocol('study mode', ['turn on the torch']);
      await say(ai.brain(), 'study mode');
      expect(asked().first, groq);
    });
  });

  group('Claude Haiku gets', () {
    for (final text in [
      'set an alarm for 6 and send Ravi a message that I am coming', 'open Spotify then turn the volume up', //
      'Karen, call Amma, and after that open Maps', 'find the cheapest phone and send it to Ravi',
      'can you create a file and then open it on my laptop',
    ]) {
      test('"$text"', () async {
        await say(ai.brain(), text);
        expect(asked().first, haiku);
      });
    }

    test('work that turns out to need another step', () async {
      ai.script.addAll([battery, spent, const Say('Done.')]);
      await say(ai.brain(), 'get my phone ready for a trip');
      expect(asked(), [groq, groq, haiku]);
    });

    test('but asking for missing tools is not a step', () async {
      ai.script.addAll([Say.tool('more_tools', {'groups': ['phone']}), battery, const Say('80 percent.')]);
      await say(ai.brain(), 'what is up');
      expect(asked(), [groq, groq, groq]);
    });

    test('a Protocol with several steps, also when the Brain starts it', () async {
      store.saveProtocol('study mode', ['turn on the torch', 'set a timer for 50 minutes']);
      await say(ai.brain(), 'study mode');
      expect(asked().first, haiku);
      ai.sent.clear();
      ai.script.addAll([Say.tool('run_protocol', {'name': 'study mode'}), const Say('Done.')]);
      await say(ai.brain(), 'time to hit the books');
      expect(asked(), [groq, haiku]);
    });

    test('talk while Groq is busy', () async {
      ai.script.addAll([busy, busy, const Say('In the leaves.')]);
      expect(await say(ai.brain(), 'where does photosynthesis happen'), 'In the leaves.');
      expect(asked().last, haiku);
    });
  });

  for (final (chosen, model) in [('groq', groq), ('openrouter_free', 'google/gemma-4-26b-a4b-it:free'), ('openrouter', haiku)]) {
    test('the single choice "$chosen" stays put, for talk and for work', () async {
      store.brain = chosen;
      ai.script.addAll([battery, spent]);
      final karen = ai.brain();
      await say(karen, 'set an alarm for 6 and send Ravi a message');
      await say(karen, 'what is photosynthesis');
      expect(asked().toSet(), {model});
    });
  }
}
