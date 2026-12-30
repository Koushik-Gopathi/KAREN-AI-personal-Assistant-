// "Which Brain are you using?": the Brain is told, as a fact, which one really answered and why, and changes it when
// the user says so.
import 'dart:convert';

import 'package:anvi/assistant.dart';
import 'package:anvi/brain.dart';
import 'package:anvi/chats.dart';
import 'package:anvi/config.dart';
import 'package:anvi/planner.dart';
import 'package:anvi/screens.dart';
import 'package:anvi/store.dart';
import 'package:anvi/triage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'assistant_test.dart' show FakeMic;
import 'fake_speaker.dart';
import 'scripted_brain.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = Store.instance;
  late ScriptedBrain ai;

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
      ..brain = 'groq'
      ..planner = Planner()
      ..triage = TriageState()
      ..chats = ChatStore();
  });
  tearDown(() => store
    ..brain = 'groq'
    ..chats = ChatStore());

  /// What the Brain was told besides the Chat, in the last request.
  String told() => [for (final m in ai.sent.last.messages) if (m['role'] == 'system') '${m['content']}'].join('\n');

  Future<String> askWhich(Brain karen) async {
    await say(karen, 'which Brain are you using?');
    return told();
  }

  const smartMix = 'mix';

  test('the last answer is told with a plain name', () async {
    final karen = ai.brain();
    await say(karen, 'what is photosynthesis');
    expect(await askWhich(karen), contains('Your last answer came from Groq, the free one, because the user chose it.'));
  });

  test('a backup that took over is named, with the reason', () async {
    final karen = ai.brain();
    ai.script.addAll([const Say.error(429), const Say.error(429), const Say('In the leaves.')]);
    await say(karen, 'where does photosynthesis happen');
    expect(ai.sent.last.model, contains('gemma'));
    expect(await askWhich(karen),
        contains('Your last answer came from Gemma, a free one on OpenRouter, because Groq was busy.'));
  });

  test('a backup that takes over this very question is named too', () async {
    final karen = ai.brain();
    await say(karen, 'what is photosynthesis');
    ai.script.addAll([const Say.error(500), const Say.error(500)]);
    final facts = await askWhich(karen);
    expect(facts, contains("This question went to Gemma, a free one on OpenRouter, because Groq wasn't working."));
    expect(facts, contains('Your last answer came from Groq, the free one'));
  });

  test('a paid Brain without credit gives way to Groq, and she knows why', () async {
    store.brain = 'openrouter';
    final karen = ai.brain();
    ai.script.add(const Say.error(402, message: 'Insufficient credits'));
    await say(karen, 'what is photosynthesis');
    expect(await askWhich(karen),
        contains("came from Groq, the free one, because the user's OpenRouter credit was finished."));
  });

  test('she can say what she changed from, also after another answer', () async {
    store.brain = smartMix;
    final karen = ai.brain();
    ai.script.add(const Say('Done.'));
    await say(karen, 'open Spotify and turn the volume up');
    expect(ai.sent.last.model, contains('haiku'));
    await say(karen, 'what is photosynthesis');
    await say(karen, 'what is osmosis');
    final facts = await askWhich(karen);
    expect(facts, contains('Your last answer came from Groq, the free one, because Smart mix uses it for talk and small jobs.'));
    expect(facts,
        contains('Before that you used Claude Haiku, the paid one, because Smart mix uses it for work with several steps.'));
  });

  test('private words stay on Groq, and that is the reason she gives', () async {
    store.brain = 'openrouter';
    final karen = ai.brain();
    ai.script.addAll([Say.tool('read_notifications'), const Say('Arjun has written.')]);
    await say(karen, 'read my notifications');
    expect(await askWhich(karen),
        contains('came from Groq, the free one, because this Chat has private words, which go to Groq first.'));
  });

  test('without an OpenRouter key she says why her choice cannot be used', () async {
    store.brain = 'openrouter';
    expect(await askWhich(ai.brain(openrouterKey: '')),
        contains('This question went to Groq, the free one, because there is no OpenRouter key on this phone.'));
  });

  test('who answered is kept with each turn, for after a restart', () async {
    store.brain = 'openrouter';
    await say(ai.brain(), 'what is photosynthesis');
    final turn = Turn.fromJson(jsonDecode(jsonEncode(store.chats.open.turns.single.toJson())));
    store.chats.open.turns
      ..clear()
      ..add(turn);
    expect(await askWhich(ai.brain()), contains('Your last answer came from Claude Haiku, the paid one, because the user chose it.'));
  });

  test('a new Chat does not make her forget it', () async {
    final karen = ai.brain();
    await say(karen, 'what is photosynthesis');
    await store.chats.startNew();
    expect(await askWhich(karen), contains('Your last answer came from Groq'));
  });

  test('before any answer she says so instead of guessing', () async {
    expect(await askWhich(ai.brain()), contains('You have not answered anything else yet.'));
  });

  test('an ordinary question is not made longer by it', () async {
    final karen = ai.brain();
    await say(karen, 'what is photosynthesis');
    expect(ai.sent.last.raw, isNot(contains('the free one')));
  });

  test('the facts reach a Brain that asked for the tools itself', () async {
    final karen = ai.brain();
    await say(karen, 'what is photosynthesis');
    ai.script.addAll([Say.tool('more_tools', {'groups': ['brain']}), const Say('Groq, the free one.')]);
    await say(karen, 'what is thinking');
    expect(told(), contains('Your last answer came from Groq'));
  });

  test('she is told never to guess or search for it', () async {
    expect(await askWhich(ai.brain()), contains('never guess or search the web'));
  });

  group('searching the web', () {
    List<String> tools() => [for (final t in ai.sent.last.body['tools'] as List) '${t['function']['name']}'];

    for (final text in [
      'which Brain are you using?', 'why did you change your brain', 'use smart mix', 'Karen, stay on Groq', //
      'are you ChatGPT', 'how much did you spend today', 'can you use Claude', 'what model are you running on',
      'నువ్వు ఏ బ్రెయిన్ వాడుతున్నావు', 'तुम कौन सा ब्रेन इस्तेमाल कर रही हो', 'nuvvu ye brain vaadutunnav',
    ]) {
      test('is not possible for "$text"', () async {
        await say(ai.brain(), text);
        expect(tools(), allOf(contains('choose_brain'), isNot(contains('web_search'))));
      });
    }

    for (final text in [
      'what is Claude Haiku', 'search for the best AI model', 'can you tell me about Groq', 'how does the brain work', //
      'what do you think about Claude Haiku', 'which brain are you using and who won the match', 'is Groq free',
      'which free AI is good for students', 'did you hear the latest news about ChatGPT', 'what is photosynthesis',
      'can you search what GPT means',
    ]) {
      test('still is for "$text"', () async {
        await say(ai.brain(), text);
        expect(tools(), contains('web_search'));
      });
    }

    test('is refused when the Brain tries it anyway', () async {
      ai.script.addAll([Say.tool('web_search', {'query': 'which AI is Karen'}), const Say('Groq, the free one.')]);
      await say(ai.brain(), 'which brain are you using');
      final answer = '${ai.sent.last.messages.lastWhere((m) => m['role'] == 'tool')['content']}';
      expect(answer, contains('facts about your Brain'));
    });
  });

  test('every Brain she can use has a plain name', () {
    for (final name in AnviConfig.brains.keys) {
      expect(AnviConfig.brains[name]!['spoken'], isNotNull);
      for (final route in AnviConfig.routesOf(name)) {
        expect(route.name, isNot(anyOf(contains('a model on'), contains('/'), matches(r'\d'))), reason: route.model);
      }
    }
  });

  group('changing it by voice', () {
    /// Asks [text]; the Brain calls the tool with [args]. Returns what the tool answered.
    Future<Map> choose(String text, Map<String, dynamic> args, {String openrouterKey = 'o'}) async {
      ai.script.addAll([Say.tool('choose_brain', args), const Say('Okay.')]);
      await say(ai.brain(openrouterKey: openrouterKey), text);
      return jsonDecode('${ai.sent.last.messages.lastWhere((m) => m['role'] == 'tool')['content']}');
    }

    testWidgets('"use Smart mix" and "stay on Groq" change what the Settings screen shows', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (_) async => 0);
      final karen = Assistant(AnviConfig()
        ..groqKey = 'g'
        ..openrouterKey = 'o', client: ai.client, mic: FakeMic(), speaker: FakeSpeaker());
      Future<void> shows(String label) async {
        await tester.pumpWidget(MaterialApp(home: SettingsScreen(anvi: karen, onRescan: () {})));
        final picker = tester.widget<DropdownButton<String>>(find.byType(DropdownButton<String>).first);
        expect(Store.brains[picker.value], label);
        await tester.pumpWidget(const SizedBox());
      }

      await tester.runAsync(() => choose('use Smart mix', {'brain': 'mix'}));
      await shows('Smart mix (free chat, Haiku for work)');
      await tester.runAsync(() => choose('stay on Groq', {'brain': 'groq'}));
      await shows('Groq (free)');
    });

    test('it counts from the next request on', () async {
      final result = await choose('use Claude', {'brain': 'openrouter'});
      expect(result['changed_to'], 'Claude Haiku, the paid one');
      expect(ai.sent.last.model, 'anthropic/claude-haiku-5.5');
      expect(told(), contains("The user's choice in Settings: Claude Haiku, the paid one."));
    });

    test('the paid one, which has no daily limit, needs a yes unless the user named it', () async {
      expect((await choose('use a better brain', {'brain': 'openrouter'}))['needs_confirmation'], isTrue);
      expect(store.brain, 'groq');
      await choose('yes', {'brain': 'openrouter', 'confirmed': true});
      expect(store.brain, 'openrouter');
    });

    test('without an OpenRouter key nothing changes, and she says what is missing', () async {
      final result = await choose('use Smart mix', {'brain': 'mix'}, openrouterKey: '');
      expect(result['error'], contains('OpenRouter key'));
      expect(store.brain, 'groq');
    });
  });
}
