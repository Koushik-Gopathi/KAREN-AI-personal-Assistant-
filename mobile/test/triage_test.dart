// Triage of saved messages (#31; specs 3 and 4): pure Dart with a fake Brain and a fake MessageSource.
import 'dart:convert';

import 'package:anvi/messages.dart';
import 'package:anvi/planner.dart';
import 'package:anvi/triage.dart';
import 'package:flutter_test/flutter_test.dart';

final tue = DateTime(2026, 12, 15, 10, 30); // Tuesday 15 Dec 2026, 10:30 AM

class FakeSource implements MessageSource {
  final List<SavedMessage> kept;
  FakeSource(this.kept);

  @override
  Future<List<SavedMessage>> newMessages(int afterId) async => kept.where((m) => m.id > afterId).toList();
  @override
  Future<List<String>> chatsSeen() async => [];
  @override
  Future<List<String>> chosenChats() async => [];
  @override
  Future<void> setChosenChats(List<String> chats) async {}
  @override
  Future<void> forgetMessages() async {}
  @override
  Future<ReplyOutcome> sendReply(String replyKey, String text) async => const ReplyOutcome(sent: true);
}

/// A Brain that answers from a script: per provider, a reply (JSON text) or null for "unavailable".
class FakeBrain implements TriageBrain {
  final Map<String, String? Function(List<Map<String, dynamic>> sent)> answers;
  final calls = <(BrainRoute, String)>[]; // route and user prompt of every call made
  FakeBrain(this.answers);

  /// The messages in a call's prompt.
  static List<Map<String, dynamic>> sentIn(String user) =>
      (jsonDecode(user)['messages'] as List).cast<Map<String, dynamic>>();

  @override
  Future<TriageReply> complete(BrainRoute route, {required String system, required String user, required int maxTokens}) async {
    calls.add((route, user));
    final reply = answers[route.provider]?.call(sentIn(user));
    if (reply == null) throw const BrainUnavailable('busy');
    return TriageReply(reply, inputTokens: 2000, outputTokens: 500);
  }
}

String items(List<Map<String, Object?>> items) => jsonEncode({'items': items});
Map<String, Object?> ignore(int id) =>
    {'id': id, 'kind': 'ignore', 'title': '', 'deadline_kind': 'other', 'subject': '', 'due': '', 'deadline': '', 'draft': ''};

SavedMessage msg(int id, String text,
        {String app = 'whatsapp', String chat = 'CSE-B class 2026', String sender = 'Ravi', bool group = true,
         bool mentions = false, String? replyKey}) =>
    SavedMessage(id: id, app: app, chat: chat, sender: sender, text: text, postedAt: tue, isGroup: group,
        mentionsUser: mentions, replyKey: replyKey);

void main() {
  test('free filters drop noise and keep Deadlines, questions to the user and mentions, in one Brain call', () async {
    final source = FakeSource([
      msg(1, 'lol 😂'),
      msg(2, 'DBMS exam on 20 Dec, syllabus units 1-3'),
      msg(3, 'good morning everyone'),
      msg(4, 'Are you coming to the lab tomorrow?', chat: 'Arjun', sender: 'Arjun', group: false),
      msg(5, 'ok', chat: 'Arjun', sender: 'Arjun', group: false),
      msg(6, '@Koushik can you bring the charger', mentions: true),
      msg(7, 'Your Amazon order has shipped', app: 'gmail', chat: 'amazon.in', sender: 'Amazon', group: false),
      msg(8, 'Assignment 3 due 19 Dec', app: 'gmail', chat: 'meera@amrita.edu', sender: 'Prof. Meera', group: false),
      msg(9, 'Can you send me the report?', app: 'outlook', chat: 'hod@amrita.edu', sender: 'HOD', group: false),
      msg(10, 'Your OTP for the exam fee payment is 482913, valid till 20 Dec', chat: 'Arjun', sender: 'Arjun', group: false),
    ]);
    final brain = FakeBrain({'groq': (sent) => items([for (final m in sent) ignore(m['id'] as int)])});

    final result = await checkMessages(source: source, brain: brain, planner: Planner(), state: TriageState(), now: tue);

    expect(brain.calls, hasLength(1));
    expect(FakeBrain.sentIn(brain.calls.single.$2).map((m) => m['id']), [2, 4, 6, 8]);
    expect(result.newMessages, 10);
    expect(result.sentToBrain, 4);
  });

  test('Deadlines from messages go into the Planner with where they came from, and get the usual Reminders Offer', () async {
    final source = FakeSource([
      msg(1, 'DBMS exam on 20 Dec, syllabus units 1-3'),
      msg(2, 'Assignment 3 due 19 Dec', app: 'gmail', chat: 'meera@amrita.edu', sender: 'Prof. Meera', group: false),
    ]);
    final brain = FakeBrain({
      'groq': (_) => items([
            {'id': 1, 'kind': 'deadline', 'title': 'DBMS exam', 'deadline_kind': 'exam', 'subject': 'DBMS',
             'due': '2026-12-20', 'deadline': '', 'draft': ''},
            {'id': 2, 'kind': 'deadline', 'title': 'Assignment 3', 'deadline_kind': 'assignment', 'subject': '',
             'due': '2026-12-19T17:00', 'deadline': '', 'draft': ''},
          ]),
    });
    final planner = Planner();

    final result = await checkMessages(source: source, brain: brain, planner: planner, state: TriageState(), now: tue);

    expect([for (final d in planner.deadlines) (d.title, d.kind, d.due, d.sources.join(', '))], [
      ('DBMS exam', 'exam', DateTime(2026, 12, 20, 23, 59), 'WhatsApp · CSE-B class 2026'),
      ('Assignment 3', 'assignment', DateTime(2026, 12, 19, 17), 'Gmail · Prof. Meera'),
    ]);
    expect(result.deadlines.map((d) => d.title), ['DBMS exam', 'Assignment 3']);
    expect(planner.waiting().map((o) => o.kind), containsAll(['reminders', 'study plan']));
  });

  test('a message that moves a known Deadline becomes a date-change Offer, never a silent change', () async {
    final planner = Planner();
    final exam = planner.addDeadline(
        title: 'DBMS exam', kind: 'exam', subject: 'DBMS', due: DateTime(2026, 12, 20, 9, 30), source: 'you', now: tue);
    final source = FakeSource([msg(1, 'DBMS exam postponed to 28 Dec, same time')]);
    final brain = FakeBrain({
      'groq': (_) => items([
            {'id': 1, 'kind': 'date_change', 'title': 'DBMS exam', 'deadline_kind': 'exam', 'subject': 'DBMS',
             'due': '2026-12-28T09:30', 'deadline': 'DBMS exam', 'draft': ''},
          ]),
    });

    final result = await checkMessages(source: source, brain: brain, planner: planner, state: TriageState(), now: tue);

    expect(exam.due, DateTime(2026, 12, 20, 9, 30));
    final change = planner.waiting().where((o) => o.kind == 'date change').single;
    expect(change.deadlineId, exam.id);
    expect(change.newDue, DateTime(2026, 12, 28, 9, 30));
    expect(change.source, 'WhatsApp · CSE-B class 2026');
    expect(result.dateChanges, 1);
    expect(planner.deadlines, hasLength(1));
  });

  test('reply drafts come back as data for questions from people, never for email or unmentioned groups', () async {
    final source = FakeSource([
      msg(1, 'Are you coming to the lab tomorrow?', chat: 'Arjun', sender: 'Arjun', group: false, replyKey: 'k1'),
      msg(2, 'Lab record due tomorrow, can someone share theirs?'),
      msg(3, 'Can you resubmit assignment 3 by 19 Dec?', app: 'gmail', chat: 'meera@amrita.edu', sender: 'Prof. Meera',
          group: false),
    ]);
    Map<String, Object?> reply(int id, String draft) =>
        {...ignore(id), 'kind': 'reply', 'draft': draft};
    final brain = FakeBrain({
      'groq': (_) => items([reply(1, "Yes, I'll be there by 9."), reply(2, 'Sure'), reply(3, 'Yes, I will.')]),
    });

    final result = await checkMessages(source: source, brain: brain, planner: Planner(), state: TriageState(), now: tue);

    expect(result.replies, hasLength(1));
    expect(result.replies.single.message.id, 1);
    expect(result.replies.single.message.replyKey, 'k1');
    expect(result.replies.single.draft, "Yes, I'll be there by 9.");
  });

  test('the last checked id advances, so the same messages are not checked twice', () async {
    final source = FakeSource([msg(1, 'hi'), msg(2, 'DBMS exam on 20 Dec'), msg(3, 'ok bye')]);
    final brain = FakeBrain({'groq': (sent) => items([for (final m in sent) ignore(m['id'] as int)])});
    final state = TriageState();

    await checkMessages(source: source, brain: brain, planner: Planner(), state: state, now: tue);
    expect(state.lastCheckedId, 3);

    final again = await checkMessages(source: source, brain: brain, planner: Planner(), state: state, now: tue);
    expect(again.newMessages, 0);
    expect(brain.calls, hasLength(1));
  });

  group('routing and the daily cap', () {
    final dbms = {'id': 1, 'kind': 'deadline', 'title': 'DBMS exam', 'deadline_kind': 'exam', 'subject': 'DBMS',
                  'due': '2026-12-20', 'deadline': '', 'draft': ''};

    test('Groq is tried first; when it is busy, Haiku 5.5 on OpenRouter answers and what it cost is counted', () async {
      final brain = FakeBrain({'groq': (_) => null, 'openrouter': (_) => items([dbms])});
      final state = TriageState();
      final planner = Planner();

      await checkMessages(
          source: FakeSource([msg(1, 'DBMS exam on 20 Dec')]), brain: brain, planner: planner, state: state, now: tue);

      expect([for (final (r, _) in brain.calls) '$r'], ['groq openai/gpt-oss-20b', 'openrouter anthropic/claude-haiku-5.5']);
      expect(planner.deadlines.single.title, 'DBMS exam');
      // 2,000 tokens in at ₹9 a million and 500 out at ₹45 a million
      expect(state.spentToday, closeTo(0.0405, 1e-9));
      expect(state.spendDay, '2026-12-15');
    });

    test('Karen never sends message text to free OpenRouter models', () {
      expect(triageRoutes.first.provider, 'groq');
      expect(triageRoutes.where((r) => r.provider == 'openrouter').map((r) => r.model), ['anthropic/claude-haiku-5.5']);
      expect(triageRoutes.any((r) => r.model.endsWith(':free')), isFalse);
    });

    test('at ₹1 spent today no paid call is made: triage says it hit today\'s limit and keeps the messages', () async {
      final brain = FakeBrain({'groq': (_) => null, 'openrouter': (_) => items([dbms])});
      final state = TriageState(lastCheckedId: 0, spendDay: '2026-12-15', spentToday: 1.0);
      final planner = Planner();

      final result = await checkMessages(
          source: FakeSource([msg(1, 'DBMS exam on 20 Dec')]), brain: brain, planner: planner, state: state, now: tue);

      expect([for (final (r, _) in brain.calls) r.provider], ['groq']);
      expect(result.hitLimit, isTrue);
      expect(result.say, contains("today's limit"));
      expect(planner.deadlines, isEmpty);
      expect(state.lastCheckedId, 0, reason: 'checked again tomorrow');
    });

    test('the free Brain still works at the cap, and the counter starts again the next day', () async {
      final free = FakeBrain({'groq': (_) => items([dbms])});
      final capped = TriageState(spendDay: '2026-12-15', spentToday: 1.0);
      expect((await checkMessages(source: FakeSource([msg(1, 'DBMS exam on 20 Dec')]), brain: free, planner: Planner(),
              state: capped, now: tue)).hitLimit, isFalse);

      final paid = FakeBrain({'groq': (_) => null, 'openrouter': (_) => items([dbms])});
      final yesterday = TriageState(spendDay: '2026-12-14', spentToday: 1.0);
      final result = await checkMessages(
          source: FakeSource([msg(1, 'DBMS exam on 20 Dec')]), brain: paid, planner: Planner(), state: yesterday, now: tue);
      expect(result.hitLimit, isFalse);
      expect(paid.calls, hasLength(2));
      expect(yesterday.spendDay, '2026-12-15');
      expect(yesterday.spentToday, closeTo(0.0405, 1e-9));
    });

    test('when no Brain can be reached, nothing changes and the messages are checked next time', () async {
      final brain = FakeBrain({});
      final state = TriageState();

      final result = await checkMessages(
          source: FakeSource([msg(1, 'DBMS exam on 20 Dec')]), brain: brain, planner: Planner(), state: state, now: tue);

      expect(brain.calls, hasLength(2));
      expect(result.hitLimit, isFalse);
      expect(result.say, isNotNull);
      expect(state.lastCheckedId, 0);
    });
  });

  group('the Brain\'s JSON', () {
    test('JSON that can\'t be read falls back to the next Brain; JSON in a code fence is fine', () async {
      final brain = FakeBrain({
        'groq': (_) => 'Sure! Here are the deadlines: DBMS exam',
        'openrouter': (_) => '```json\n${items([{'id': 1, 'kind': 'deadline', 'title': 'DBMS exam', 'deadline_kind': 'exam',
              'subject': 'DBMS', 'due': '2026-12-20', 'deadline': '', 'draft': ''}])}\n```',
      });
      final planner = Planner();

      await checkMessages(source: FakeSource([msg(1, 'DBMS exam on 20 Dec')]), brain: brain, planner: planner,
          state: TriageState(), now: tue);

      expect(planner.deadlines.single.title, 'DBMS exam');
    });

    test('malformed answers and bad items are skipped without crashing, and those messages are not re-sent', () async {
      final brain = FakeBrain({
        'groq': (_) => '{"items": [',
        'openrouter': (_) => jsonEncode({
              'items': [
                'not an item',
                {'id': 'one', 'kind': 'deadline'},
                {'id': 1, 'kind': 'deadline', 'title': 'DBMS exam', 'deadline_kind': 'exam', 'due': 'next week'},
                {'id': 99, 'kind': 'deadline', 'title': 'Made up', 'deadline_kind': 'exam', 'due': '2026-12-20'},
                {'id': 2, 'kind': 'deadline', 'title': 'Hostel fee', 'deadline_kind': 'rent', 'due': '2026-12-22'},
              ]
            }),
      });
      final planner = Planner();
      final state = TriageState();

      final result = await checkMessages(
          source: FakeSource([msg(1, 'DBMS exam on 20 Dec'), msg(2, 'Hostel fee last date 22 Dec')]),
          brain: brain, planner: planner, state: state, now: tue);

      expect([for (final d in planner.deadlines) (d.title, d.kind)], [('Hostel fee', 'other')]);
      expect(result.deadlines, hasLength(1));
      expect(state.lastCheckedId, 2);
    });

    test('when no Brain gives readable JSON, Karen says so and moves on', () async {
      final brain = FakeBrain({'groq': (_) => 'nope', 'openrouter': (_) => '{"answer": 42}'});
      final state = TriageState();

      final result = await checkMessages(source: FakeSource([msg(1, 'DBMS exam on 20 Dec')]), brain: brain,
          planner: Planner(), state: state, now: tue);

      expect(result.say, isNotNull);
      expect(result.deadlines, isEmpty);
      expect(state.lastCheckedId, 1, reason: 'the same text would fail the same way, and cost again');
    });
  });

  test('many messages go in batches of 20, one Brain call each', () async {
    final source = FakeSource([for (var i = 1; i <= 25; i++) msg(i, 'Quiz $i on 20 Dec')]);
    final brain = FakeBrain({'groq': (sent) => items([for (final m in sent) ignore(m['id'] as int)])});
    final state = TriageState();

    final result = await checkMessages(source: source, brain: brain, planner: Planner(), state: state, now: tue);

    expect([for (final (_, user) in brain.calls) FakeBrain.sentIn(user).length], [20, 5]);
    expect(result.sentToBrain, 25);
    expect(state.lastCheckedId, 25);
  });
}
