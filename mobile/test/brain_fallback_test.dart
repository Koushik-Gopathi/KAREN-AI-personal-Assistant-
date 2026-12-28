// When a Brain can't answer, the next one does, in the same answer; the one that failed is left alone for a while.
import 'dart:async';
import 'dart:io';

import 'package:anvi/assistant.dart';
import 'package:anvi/brain.dart';
import 'package:anvi/chats.dart';
import 'package:anvi/config.dart';
import 'package:anvi/planner.dart';
import 'package:anvi/screens.dart';
import 'package:anvi/store.dart';
import 'package:anvi/triage.dart';
import 'package:anvi/voice.dart' show AnviError;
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
      ..planner = Planner()
      ..triage = TriageState()
      ..chats = ChatStore()
      ..creditFinishedSaid = false;
  });
  tearDown(() => store.brain = 'groq');

  List<String> asked() => [for (final s in ai.sent) s.model];

  for (final (status, what) in [(402, 'out of credit'), (401, 'a rejected key'), (404, 'a missing model'), (500, 'a server error')]) {
    test('$what ($status) moves on to the next Brain in the same answer', () async {
      store.brain = 'openrouter';
      ai.script.addAll([Say.error(status), const Say('In the leaves.')]);
      expect(await say(ai.brain(), 'where does photosynthesis happen'), startsWith('In the leaves.'));
      expect(asked().first, 'anthropic/claude-haiku-5.5');
      expect(ai.sent, hasLength(2));
    });
  }

  group('a Brain that failed is left alone', () {
    const groqDay = 'Rate limit reached for model `openai/gpt-oss-120b` in organization `org_x` service tier `on_demand` '
        'on tokens per day (TPD): Limit 200000, Used 199000, Requested 5000. Please try again in 28m48s.';
    final morning = DateTime(2026, 12, 28, 10);

    /// The first Brain asked after [chosen]'s own first one failed with [failure], [later] on.
    Future<String> firstAsked(String chosen, Say failure, Duration later) async {
      store.brain = chosen;
      ai.now = morning;
      final brain = ai.brain();
      ai.script.add(failure);
      await say(brain, 'what is photosynthesis');
      ai.sent.clear();
      ai.now = morning.add(later);
      await say(brain, 'what is osmosis');
      return ai.sent.first.model;
    }

    const evening = Duration(hours: 12);
    const nextDay = Duration(hours: 14, minutes: 1);
    for (final (what, chosen, failure, next) in [
      ('credit is gone', 'openrouter', const Say.error(402, message: 'Insufficient credits'), 'openai/gpt-oss-120b'),
      ('the key is rejected', 'openrouter', const Say.error(401, message: 'User not found.'), 'openai/gpt-oss-120b'),
      ('the model is missing', 'openrouter', const Say.error(404, message: 'No endpoints found'), 'google/gemini-3.1-flash-lite'),
      ('the model is unknown', 'openrouter', const Say.error(400, message: 'x is not a valid model ID'), 'google/gemini-3.1-flash-lite'),
      ('the daily limit is used up', 'groq', const Say.error(429, message: groqDay, headers: {'retry-after': '1728'}), 'openai/gpt-oss-20b'),
    ]) {
      test('for the rest of the day when $what', () async {
        expect(await firstAsked(chosen, failure, evening), next);
        final first = chosen == 'groq' ? 'openai/gpt-oss-120b' : 'anthropic/claude-haiku-5.5';
        ai = ScriptedBrain();
        expect(await firstAsked(chosen, failure, nextDay), first);
      });
    }

    for (final (what, failure) in [
      ('busy', const Say.error(429, headers: {'retry-after': '20'})),
      ('on a server error', const Say.error(500, headers: {})),
      ('when too many requests share the credit',
          const Say.error(402, message: 'openrouter_in_flight_budget', headers: {'retry-after': '5'})),
    ]) {
      test('only briefly $what', () async {
        expect(await firstAsked('openrouter', failure, const Duration(seconds: 2)), 'google/gemini-3.1-flash-lite');
        ai = ScriptedBrain();
        expect(await firstAsked('openrouter', failure, const Duration(minutes: 1)), 'anthropic/claude-haiku-5.5');
      });
    }

    test('until its own day starts again, when the service says when that is', () async {
      final reset = morning.add(const Duration(hours: 3));
      final failure = Say.error(429, message: 'Rate limit exceeded: free-models-per-day',
          headers: {'x-ratelimit-reset': '${reset.millisecondsSinceEpoch}'});
      expect(await firstAsked('openrouter_free', failure, const Duration(hours: 2)), 'openai/gpt-oss-120b');
      ai = ScriptedBrain();
      expect(await firstAsked('openrouter_free', failure, const Duration(hours: 4)), 'google/gemma-4-26b-a4b-it:free');
    });
  });

  /// What Karen says when no Brain could answer, and the waits she mentioned before that.
  Future<(String, List<String>)> gaveUp(String chosen, List<Say> script, {String openrouterKey = 'o'}) async {
    store.brain = chosen;
    ai.script.addAll(script);
    final waits = <String>[];
    try {
      await for (final e in ai.brain(openrouterKey: openrouterKey).ask('what is photosynthesis')) {
        if (e is StatusUpdate) waits.add(e.text);
      }
    } catch (e) {
      return ('$e', waits);
    }
    fail('she answered');
  }

  group('an answer that has already begun', () {
    test('is not started again on another Brain', () async {
      final (said, _) = await gaveUp('openrouter', [const Say.breaksAfter('It happens in')]);
      expect(ai.sent, hasLength(1));
      expect(said, allOf(contains('OpenRouter'), contains('middle'), isNot(contains('{'))));
    });

    test('is not started again when the connection drops', () async {
      final (said, _) = await gaveUp('openrouter', [const Say.dropsAfter('It happens in')]);
      expect(ai.sent, hasLength(1));
      expect(said, allOf(contains('middle'), isNot(contains('ClientException'))));
    });

    test('has not begun while nothing was said: the next Brain answers', () async {
      store.brain = 'openrouter';
      ai.script.addAll([const Say.breaksAfter(''), const Say('In the leaves.')]);
      expect(await say(ai.brain(), 'where does photosynthesis happen'), 'In the leaves.');
      expect(asked(), ['anthropic/claude-haiku-5.5', 'google/gemini-3.1-flash-lite']);
    });
  });

  test('a service that cannot be reached is skipped for the other one', () async {
    ai.script.addAll([const Say.unreachable(), const Say('In the leaves.')]);
    final brain = ai.brain();
    expect(await say(brain, 'where does photosynthesis happen'), 'In the leaves.');
    expect([for (final s in ai.sent) s.host], ['api.groq.com', 'openrouter.ai']);
    await say(brain, 'and why');
    expect(ai.sent.last.host, 'openrouter.ai', reason: 'Groq is left alone for a moment');
    expect(ai.sent, hasLength(3));
  });

  test('without internet she says so, and does not blame a Brain', () async {
    final (said, waits) = await gaveUp('groq', List.filled(9, const Say.unreachable()));
    expect(said, contains('internet'));
    expect(waits.first, startsWith('reconnecting'));
  });

  for (final status in [402, 401, 404, 429, 500]) {
    test('someone on free Groq is never moved to a paid Brain ($status)', () async {
      ai.script.addAll(List.filled(9, Say.error(status, headers: const {'retry-after': '90'})));
      await expectLater(say(ai.brain(), 'send a message on WhatsApp'), throwsA(isA<AnviError>()));
      expect(asked().toSet(), {
        'openai/gpt-oss-120b',
        if (status != 401) 'openai/gpt-oss-20b', // the same rejected key
        'google/gemma-4-26b-a4b-it:free',
      });
    });
  }

  group('finished credit', () {
    const finished = Say.error(402, message: 'Insufficient credits');

    test('is said once, also after the app was closed', () async {
      store.brain = 'openrouter';
      final brain = ai.brain();
      ai.script.addAll([finished, const Say('In the leaves.')]);
      expect(await say(brain, 'where does photosynthesis happen'),
          'In the leaves. By the way, your OpenRouter credit is finished, so I answered with free Groq.');
      expect(await say(brain, 'and why'), 'Okay.');
      ai.script.addAll([finished, const Say('In the leaves.')]);
      expect(await say(ai.brain(), 'where does it happen'), 'In the leaves.');
    });

    test('is said again only after paid answers worked in between', () async {
      store.brain = 'openrouter';
      ai.script.addAll([finished, const Say('One.'), const Say('Two.'), finished, const Say('Three.')]);
      expect(await say(ai.brain(), 'one'), contains('credit'));
      expect(await say(ai.brain(), 'two'), 'Two.');
      expect(await say(ai.brain(), 'three'), contains('credit'));
    });

    test('is not written into the Chat as part of the answer', () async {
      store.brain = 'openrouter';
      ai.script.addAll([finished, const Say('In the leaves.')]);
      await say(ai.brain(), 'where does photosynthesis happen');
      expect(store.chats.open.turns.single.karen, 'In the leaves.');
    });
  });

  group('when no Brain can answer she says why', () {
    const later = {'retry-after': '90'};
    const busy = Say.error(429, headers: later);

    test('busy Groq', () async {
      final (said, _) = await gaveUp('groq', [busy, busy], openrouterKey: '');
      expect(said, 'Groq is busy. Try again in about 2 minutes.');
    });

    test('a wait names the service', () async {
      store.brain = 'groq';
      ai.script.addAll([const Say.error(429), const Say.error(429), const Say('In the leaves.')]);
      final waits = [
        await for (final e in ai.brain(openrouterKey: '').ask('where')) if (e is StatusUpdate) e.text
      ];
      expect(waits, ['Groq is busy, continuing in 1s']);
    });

    test('both services, each with its own reason', () async {
      final (said, _) = await gaveUp('openrouter', [const Say.error(402, message: 'Insufficient credits'), busy, busy]);
      expect(said, 'Your OpenRouter credit is finished, and Groq is busy. Try again in about 2 minutes.');
    });

    test('a used-up day', () async {
      const day = Say.error(429, message: 'on tokens per day (TPD): Limit 200000', headers: later);
      final (said, _) = await gaveUp('groq', [day, day], openrouterKey: '');
      expect(said, "Today's free Groq limit is used up. Try again tomorrow.");
    });

    test('a rejected key', () async {
      final (said, _) = await gaveUp('groq', [const Say.error(401)], openrouterKey: '');
      expect(said, 'Groq rejected the key on this phone. Scan the setup code again.');
    });

    test('a server error', () async {
      const down = Say.error(500, headers: later);
      final (said, _) = await gaveUp('groq', [down, down], openrouterKey: '');
      expect(said, "Groq isn't working right now. Try again in about 2 minutes.");
    });

    test('private words, once the daily limit is reached', () async {
      store.triage
        ..startDay(DateTime.now())
        ..spentToday = dailyCapRupees;
      store.chats.open.private = true;
      final (said, _) = await gaveUp('groq', [busy, busy]);
      expect(said, "Groq is busy, and I've reached today's one rupee limit for private answers. Try again in about 2 minutes.");
    });
  });

  for (final chosen in Store.brains.keys) {
    for (final status in [402, 401, 404, 429, 500]) {
      test('with "$chosen", private words never go to a free OpenRouter model after a $status', () async {
        store.brain = chosen;
        final brain = ai.brain();
        ai.script.addAll([Say.tool('read_notifications'), ...List.filled(9, Say.error(status, headers: const {'retry-after': '90'}))]);
        await expectLater(say(brain, 'read my notifications'), throwsA(isA<AnviError>()));
        final private = ai.sent.where((s) => s.raw.contains('lab at 5')).toList();
        expect(private, isNotEmpty);
        expect(private.where((s) => s.model.endsWith(':free')), isEmpty);
      });
    }
  }

  test('a question about a photo in a private Chat goes to Groq, not to a free OpenRouter model', () async {
    final photo = File('${Directory.systemTemp.createTempSync('karen_photo').path}/p.jpg')..writeAsBytesSync([1, 2, 3]);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/image_picker'), (_) async => photo.path);
    store.brain = 'openrouter_free';
    ai.plain = (_) => const Say('A lab door.');
    final brain = ai.brain();
    final look = Say.tool('look_with_camera', {'question': 'is this the lab?', 'source': 'gallery'});
    ai.script.addAll([look, const Say('Yes.')]);
    await say(brain, 'look at my photo');
    expect((ai.plainSent.last.host, ai.plainSent.last.model), ('openrouter.ai', 'google/gemma-4-26b-a4b-it:free'));
    store.chats.open.private = true;
    ai.script.addAll([look, const Say('Yes.')]);
    await say(brain, 'look at my photo');
    expect((ai.plainSent.last.host, ai.plainSent.last.model), ('api.groq.com', 'qwen/qwen3.8-27b'));
  });

  testWidgets('Settings names the models of the Smart mix', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'), (_) => Completer<Object?>().future);
    store.brain = 'mix';
    final karen = Assistant(
        AnviConfig()
          ..groqKey = 'g'
          ..openrouterKey = 'o',
        client: ai.client, mic: FakeMic(), speaker: FakeSpeaker());
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(anvi: karen, onRescan: () {})));
    expect(
        find.text('For talk: openai/gpt-oss-120b, then openai/gpt-oss-20b. '
            'For work: anthropic/claude-haiku-5.5, then google/gemini-3.1-flash-lite'),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('Haiku 5.5 is asked without a temperature and without thinking first', () async {
    store.brain = 'openrouter';
    await say(ai.brain(), 'where does photosynthesis happen');
    expect(ai.sent.single.body.containsKey('temperature'), isFalse);
    expect(ai.sent.single.body['reasoning'], {'effort': 'none'});
  });
}
