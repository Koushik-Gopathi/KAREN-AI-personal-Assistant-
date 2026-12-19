// Words from the user's messages and notifications never reach a free OpenRouter model, whichever Brain is
// chosen in Settings, and codes and bank alerts reach no Brain at all.
import 'package:anvi/chats.dart';
import 'package:anvi/phone_skills.dart';
import 'package:anvi/planner.dart';
import 'package:anvi/planner_tools.dart';
import 'package:anvi/store.dart';
import 'package:anvi/triage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scripted_brain.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const share = MethodChannel('karen/share');
  const secret = 'are you coming to the lab tomorrow';
  late List<Map<String, Object?>> active;
  late ScriptedBrain ai;

  setUp(() {
    ai = ScriptedBrain();
    active = [
      {'packageName': 'com.whatsapp', 'title': 'Arjun', 'content': secret, 'onGoing': false, 'postTime': 1}
    ];
    messenger.setMockMethodCallHandler(share, (call) async => switch (call.method) {
          'notificationStatus' => 'running',
          'activeNotifications' => active,
          _ => null,
        });
    Store.instance
      ..planner = Planner()
      ..triage = TriageState()
      ..chats = ChatStore();
    PlannerTools.triageBrain = null;
  });
  tearDown(() {
    Store.instance.brain = 'groq';
    messenger.setMockMethodCallHandler(share, null);
  });

  for (final chosen in Store.brains.keys) {
    test('with the "$chosen" Brain, notification words only go to Groq', () async {
      Store.instance.brain = chosen;
      final brain = ai.brain();
      ai.script.addAll([Say.tool('read_notifications'), const Say('Arjun asks if you are coming.')]);
      await say(brain, 'read my notifications');
      await say(brain, 'what is photosynthesis');

      final withWords = ai.sent.where((s) => s.raw.contains(secret) || s.raw.contains('Arjun asks')).toList();
      expect(withWords, hasLength(2), reason: 'the answer, and the next question');
      expect({for (final s in withWords) s.host}, {'api.groq.com'});
    });
  }

  test('a reply Offer quotes a message, so it is just as private', () async {
    Store.instance.brain = 'openrouter_free';
    Store.instance.planner.addReplyOffer(who: 'Arjun', message: secret, draft: 'Yes', replyKey: 'k',
        postedAt: DateTime.now(), chat: 'Arjun', isGroup: false);
    ai.script.addAll([Say.tool('offers_waiting'), const Say('One thing.')]);
    await say(ai.brain(), 'anything for me?');
    expect(ai.sent.last.raw, contains(secret));
    expect(ai.sent.last.host, 'api.groq.com');
  });

  test('a conversation without messages keeps using the chosen Brain', () async {
    Store.instance.brain = 'openrouter_free';
    ai.script.addAll([Say.tool('offers_waiting'), const Say('Nothing.')]);
    final brain = ai.brain();
    await say(brain, 'anything for me?');
    await say(brain, 'what is photosynthesis');
    expect({for (final s in ai.sent) s.host}, {'openrouter.ai'});
  });

  test('starting over ends the private conversation', () async {
    Store.instance.brain = 'openrouter_free';
    final brain = ai.brain();
    ai.script.addAll([Say.tool('read_notifications'), const Say('Arjun wrote.')]);
    await say(brain, 'read my notifications');
    await Store.instance.chats.startNew();
    await say(brain, 'hello');
    expect(ai.sent.last.host, 'openrouter.ai');
    expect(ai.sent.last.raw, isNot(contains('Arjun')));
  });

  group('when Groq is busy', () {
    setUp(() => ai.script.addAll([
          Say.tool('read_notifications'),
          const Say.error(429),
          const Say.error(429),
          const Say('Arjun wrote.', cost: 0.002),
        ]));

    test('private words go to paid Haiku with zero retention, and count towards the daily limit', () async {
      await say(ai.brain(), 'read my notifications');
      final last = ai.sent.last;
      expect(last.model, 'anthropic/claude-haiku-5.5');
      expect(last.body['provider'], {'zdr': true, 'data_collection': 'deny'});
      expect(Store.instance.triage.spentToday, closeTo(0.18, 0.001));
    });

    test('not once the daily limit is reached', () async {
      Store.instance.triage
        ..startDay(DateTime.now())
        ..spentToday = dailyCapRupees;
      await say(ai.brain(), 'read my notifications');
      expect({for (final s in ai.sent) s.host}, {'api.groq.com'});
    });
  });

  test('codes and bank alerts are left out of notifications, and Karen is told how many', () async {
    active.addAll([
      for (final t in ['482913 is your OTP for login', 'Rs 500 debited from a/c XX12'])
        {'packageName': 'com.whatsapp', 'title': 'Bank', 'content': t, 'onGoing': false, 'postTime': 2}
    ]);
    final r = await PhoneSkills.readNotifications('');
    expect((r['notifications'] as List).map((n) => n['from']), ['Arjun']);
    expect('${r['left_out']}', contains('2'));
    expect('$r', isNot(contains('482913')));
  });
}
