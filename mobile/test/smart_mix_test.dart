// Smart mix: talk and small jobs stay on free Groq, work with several steps goes to Claude Haiku, and what Karen
// spends by herself stops at one rupee a day.
import 'dart:convert';
import 'dart:typed_data';

import 'package:anvi/brain.dart';
import 'package:anvi/chats.dart';
import 'package:anvi/config.dart';
import 'package:anvi/planner.dart';
import 'package:anvi/store.dart';
import 'package:anvi/triage.dart';
import 'package:anvi/vision.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scripted_brain.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = Store.instance;
  late ScriptedBrain ai;

  const groq = 'openai/gpt-oss-120b', haiku = 'anthropic/claude-haiku-5.5';
  const busy = Say.error(429, headers: {'retry-after': '90'});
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

  group('what Karen spends by herself', () {
    const work = 'set an alarm for 6 and send Ravi a message';

    test('is added up by the real cost', () async {
      ai.paidCost = 0.002;
      await say(ai.brain(), work);
      expect(store.triage.spentToday, closeTo(0.18, 1e-9));
    });

    test('never passes one rupee, and then free Groq goes on', () async {
      ai.paidCost = 0.002; // 18 paise
      final karen = ai.brain();
      for (var i = 0; i < 12; i++) {
        await say(karen, work);
      }
      expect(store.triage.spentToday, inInclusiveRange(0.7, dailyCapRupees));
      expect(asked().first, haiku);
      expect(asked().last, groq);
    });

    test('stops in the middle of a piece of work too', () async {
      ai.paidCost = 0.01; // 90 paise
      ai.script.addAll([battery, spent, const Say('Done.')]);
      expect(await say(ai.brain(), work), 'Done.');
      expect(asked(), [haiku, groq, groq]);
    });

    test('is one limit for Smart mix, private Chats and checking messages', () async {
      ai.paidCost = 0.01;
      final karen = ai.brain();
      await say(karen, work);
      store.chats.open.private = true;
      ai.sent.clear();
      ai.script.addAll([busy, busy]);
      await expectLater(say(karen, 'and what did Arjun say'), throwsA(anything));
      expect(asked().where((m) => m == haiku), isEmpty);
    });

    test('starts again on the next day', () async {
      ai.now = DateTime(2026, 12, 30, 23, 50);
      ai.paidCost = 0.01;
      final karen = ai.brain();
      await say(karen, work);
      ai.now = DateTime(2026, 12, 31, 0, 5);
      ai.sent.clear();
      await say(karen, work);
      expect(asked(), [haiku]);
      expect(store.triage.spentToday, closeTo(0.9, 1e-9));
    });

    test('is counted before an answer has come, so that two at once cannot pass the limit', () {
      final state = TriageState()..startDay(DateTime(2026, 12, 30));
      final now = DateTime(2026, 12, 30);
      state.hold(0.6);
      expect(state.canSpend(0.6, now), isFalse);
      state.settle(0.6, 0.1, now);
      expect(state.canSpend(0.6, now), isTrue);
      expect(state.spentToday, closeTo(0.1, 1e-9));
    });

    test('at the limit, a busy Groq is explained, and nothing is paid', () async {
      store.triage
        ..startDay(DateTime.now())
        ..spentToday = dailyCapRupees;
      ai.script.addAll([busy, busy]);
      await expectLater(say(ai.brain(), 'what is photosynthesis'),
          throwsA(predicate((e) => '$e'.contains("Groq is busy, and I've reached today's one rupee limit for paid answers"))));
      expect(asked().toSet(), {groq, 'openai/gpt-oss-20b'});
    });
  });

  group('the paid Brain the user chose', () {
    setUp(() {
      store.brain = 'openrouter';
      store.triage
        ..startDay(DateTime.now())
        ..spentToday = dailyCapRupees;
      ai.paidCost = 0.02; // ₹1.80
    });

    test('has no limit, and leaves the one rupee alone', () async {
      final karen = ai.brain();
      await say(karen, 'what is photosynthesis');
      await say(karen, 'what is osmosis');
      expect(asked(), [haiku, haiku]);
      expect(store.triage.spentToday, dailyCapRupees);
      expect(store.triage.chosenToday, closeTo(3.6, 1e-9));
    });

    test('is still limited in a private Chat, where she pays by herself', () async {
      store.chats.open.private = true;
      ai.script.addAll([busy, busy]);
      await expectLater(say(ai.brain(), 'what did Arjun say'), throwsA(anything));
      expect(asked(), isNot(contains(haiku)));
    });

    test('counts what looking at a photo costs', () async {
      final photo = Uint8List.fromList([1, 2, 3]);
      final cfg = AnviConfig()..openrouterKey = 'o';
      ai.plain = (_) => const Say('A door.', cost: 0.001);
      await PhoneVision.ask(cfg, ai.client, photo, 'what is this');
      expect(store.triage.chosenToday, closeTo(0.09, 1e-9));
      store.brain = 'mix';
      await PhoneVision.ask(cfg, ai.client, photo, 'what is this');
      expect(ai.plainSent.last.host, 'api.groq.com');
      expect(store.triage.chosenToday, closeTo(0.09, 1e-9));
    });

    test('is remembered after the app was closed', () {
      store.triage.chosenToday = 0.4;
      expect(TriageState.fromJson(jsonDecode(jsonEncode(store.triage.toJson()))).chosenToday, 0.4);
    });
  });

  group('"how much did you spend today?"', () {
    /// What the Brain was told, besides the Chat, when asked [text].
    Future<String> told(Brain karen, [String text = 'how much did you spend today?']) async {
      await say(karen, text);
      return [for (final m in ai.sent.last.messages) if (m['role'] == 'system') '${m['content']}'].join('\n');
    }

    test('nothing yet', () async {
      expect(await told(ai.brain()), contains('Spent today on paid Brains: nothing.'));
    });

    test('the real cost, and the limit', () async {
      ai.paidCost = 0.002;
      final karen = ai.brain();
      await say(karen, 'set an alarm for 6 and send Ravi a message');
      final facts = await told(karen);
      expect(facts, contains('Spent today on paid Brains: 18 paise.'));
      expect(facts, contains('₹1 a day'));
      expect(facts, isNot(contains('no limit')));
    });

    test('the paid Brain the user chose counts too, apart from the limit', () async {
      store.triage
        ..startDay(DateTime.now())
        ..spentToday = 0.18
        ..chosenToday = 1.8;
      final facts = await told(ai.brain());
      expect(facts, contains('Spent today on paid Brains: ₹1.98.'));
      expect(facts, allOf(contains('18 paise'), contains('₹1.80')));
    });

    test('yesterday does not count', () async {
      store.triage = TriageState(spendDay: '2026-12-01', spentToday: 0.5, chosenToday: 2);
      expect(await told(ai.brain()), contains('Spent today on paid Brains: nothing.'));
    });

    test('less than a paisa is said as that', () async {
      store.triage
        ..startDay(DateTime.now())
        ..spentToday = 0.004;
      expect(await told(ai.brain()), contains('Spent today on paid Brains: less than 1 paisa.'));
    });

    test('why she is on Groq once the rupee is used up', () async {
      store.triage
        ..startDay(DateTime.now())
        ..spentToday = dailyCapRupees;
      final karen = ai.brain();
      await say(karen, 'set an alarm for 6 and send Ravi a message');
      expect(await told(karen, 'why did you change your brain'),
          contains("came from Groq, the free one, because today's one rupee for paid answers is used up"));
    });
  });

  test('every paid Brain has a price, for when the service does not say the cost', () {
    for (final r in AnviConfig.routesOf('openrouter')) {
      expect(paidRoutes.map((p) => p.model), contains(r.model));
    }
  });
}
