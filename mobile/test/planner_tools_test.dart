// The voice tools for Offers and Deadlines: every tool the Brain sees is handled, and a Deadline told by
// voice comes back with an Offer to ask about straight away.
import 'dart:convert';

import 'package:anvi/message_tools.dart';
import 'package:anvi/messages.dart';
import 'package:anvi/people.dart';
import 'package:anvi/phone_skills.dart';
import 'package:anvi/planner.dart';
import 'package:anvi/planner_tools.dart';
import 'package:anvi/store.dart';
import 'package:anvi/triage.dart';
import 'package:flutter_test/flutter_test.dart';

final tue = DateTime(2026, 12, 15, 10, 30);

/// Messages the phone's listener kept, and the replies sent through it.
class FakePhone implements MessageSource {
  final kept = <SavedMessage>[];
  final sent = <(String, String)>[];
  bool replyGone = false; // the notification was cleared, so its reply action no longer works

  @override
  Future<List<SavedMessage>> newMessages(int afterId) async => kept.where((m) => m.id > afterId).toList();
  @override
  Future<List<String>> chatsSeen() async => [];
  @override
  Future<List<RecentPerson>> peopleSeen() async => [];
  @override
  Future<List<String>> chosenChats() async => [];
  @override
  Future<void> setChosenChats(List<String> chats) async {}
  @override
  Future<void> forgetMessages() async {}
  @override
  Future<ReplyOutcome> sendReply(String replyKey, String text) async {
    if (replyGone) return const ReplyOutcome(error: 'gone');
    sent.add((replyKey, text));
    return const ReplyOutcome(sent: true);
  }
  @override
  Future<void> setUserNames(List<String> names) async {}
}

/// A triage Brain that answers every message it is sent with the item [answer] gives for it.
class FakeTriageBrain implements TriageBrain {
  final Map<String, Object?> Function(Map<String, dynamic> message) answer;
  var calls = 0;
  FakeTriageBrain(this.answer);

  @override
  Future<TriageReply> complete(TriageRoute route, {required String system, required String user, required int maxTokens}) async {
    calls++;
    final messages = (jsonDecode(user)['messages'] as List).cast<Map<String, dynamic>>();
    return TriageReply(jsonEncode({'items': [for (final m in messages) answer(m)]}), inputTokens: 500, outputTokens: 100);
  }
}

Map<String, Object?> item(int id, String kind,
        {String title = '', String deadlineKind = 'other', String due = '', String draft = ''}) =>
    {'id': id, 'kind': kind, 'title': title, 'deadline_kind': deadlineKind, 'subject': '', 'due': due, 'deadline': '',
     'draft': draft};

late FakePhone phone;
late List<String> copiedAndOpened; // replies put on the clipboard with WhatsApp opened

SavedMessage arjunAsks(int id, String text) => SavedMessage(
    id: id, app: 'whatsapp', chat: 'Arjun', sender: 'Arjun', text: text, postedAt: tue, replyKey: 'arjun-key');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    Store.instance.planner = Planner();
    Store.instance.triage = TriageState();
    MessageTools.source = phone = FakePhone();
    copiedAndOpened = [];
    PlannerTools.copyAndOpenWhatsApp = (text) async => copiedAndOpened.add(text);
    PlannerTools.triageBrain = FakeTriageBrain((m) => item(m['id'] as int, 'ignore'));
  });

  test("'anything for me?' checks new messages first, so a Deadline from a Chosen chat is offered", () async {
    phone.kept.add(SavedMessage(
        id: 7, app: 'whatsapp', chat: 'CSE-B class 2026', sender: 'Ravi', text: 'DBMS exam on 20 Dec at 9:30',
        postedAt: tue, isGroup: true));
    PlannerTools.triageBrain = FakeTriageBrain(
        (m) => item(m['id'] as int, 'deadline', title: 'DBMS exam', deadlineKind: 'exam', due: '2026-12-20T09:30'));

    final result = await PlannerTools.run('offers_waiting', {}, at: tue);

    expect(result['count'], 2, reason: 'Reminders, and a Study plan for an exam 5 days away');
    expect(result['offers'][0]['say'], startsWith('DBMS exam is due Sun 20 Dec, 9:30 AM'));
    expect(Store.instance.planner.deadlines.single.sources, ['WhatsApp · CSE-B class 2026']);
    expect(Store.instance.triage.lastCheckedId, 7);
  });

  test("a person's question becomes a reply Offer, and 'send' replies through the notification", () async {
    phone.kept.add(arjunAsks(3, 'Are you coming to the lab tomorrow?'));
    PlannerTools.triageBrain = FakeTriageBrain((m) => item(m['id'] as int, 'reply', draft: "Yes, I'll be there."));

    final offers = await PlannerTools.run('offers_waiting', {}, at: tue);
    expect(offers['offers'][0]['say'],
        "Arjun asked: 'Are you coming to the lab tomorrow?'. I'd say: 'Yes, I'll be there.'. Send it?");

    final result = await PlannerTools.run('answer_offer', {'id': offers['offers'][0]['id'], 'decision': 'yes'}, at: tue);

    expect(phone.sent, [('arjun-key', "Yes, I'll be there.")]);
    expect(result['done'], "Sent to Arjun: 'Yes, I'll be there.'.");
  });

  test("when the notification was cleared, 'send' offers to open the chat with the text filled in", () async {
    phone.kept.add(arjunAsks(3, 'Are you coming to the lab tomorrow?'));
    phone.replyGone = true;
    PlannerTools.triageBrain = FakeTriageBrain((m) => item(m['id'] as int, 'reply', draft: "Yes, I'll be there."));
    final offers = await PlannerTools.run('offers_waiting', {}, at: tue);

    final result = await PlannerTools.run('answer_offer', {'id': offers['offers'][0]['id'], 'decision': 'yes'}, at: tue);

    expect(phone.sent, isEmpty);
    expect(result['done'], isNull, reason: 'nothing was sent, so Karen must not say it was');
    expect(result['offer_instead'], contains('whatsapp_message'));
    expect((result['number'], result['message']), ('Arjun', "Yes, I'll be there."));
  });

  test("when a group's notification was cleared, the reply is copied and WhatsApp opened, never a chat with the sender",
      () async {
    phone.kept.add(SavedMessage(
        id: 5, app: 'whatsapp', chat: 'CSE-B class 2026', sender: 'Priya', text: '@Koushik can you bring the charger?',
        postedAt: tue, isGroup: true, mentionsUser: true, replyKey: 'group-key'));
    phone.replyGone = true;
    PlannerTools.triageBrain = FakeTriageBrain((m) => item(m['id'] as int, 'reply', draft: 'Sure, I will.'));
    final offers = await PlannerTools.run('offers_waiting', {}, at: tue);

    final result = await PlannerTools.run('answer_offer', {'id': offers['offers'][0]['id'], 'decision': 'yes'}, at: tue);

    expect(phone.sent, isEmpty);
    expect(copiedAndOpened, ['Sure, I will.']);
    expect('$result', isNot(contains('whatsapp_message')));
    expect(result['number'], isNull);
    expect(result['not_sent'], isNotNull);
    expect(result['did_instead'], allOf(contains('copied'), contains('CSE-B class 2026')));
  });

  test("an email whose preview looks cut off is mentioned when the user asks 'anything for me?'", () async {
    phone.kept.add(SavedMessage(
        id: 8, app: 'outlook', chat: 'Prof. Meera', sender: 'Prof. Meera',
        text: 'Assignment 3 due 19 Dec. Submit the report on the portal and bring the printed copy to the…', postedAt: tue));
    PlannerTools.triageBrain = FakeTriageBrain((m) =>
        item(m['id'] as int, 'deadline', title: 'Assignment 3', deadlineKind: 'assignment', due: '2026-12-19'));

    final result = await PlannerTools.run('offers_waiting', {}, at: tue);

    expect(result['preview_note'], contains('I only see the preview'));
  });

  test('a reply with no reply key is never sent, and the chat is offered instead', () async {
    phone.kept.add(SavedMessage(
        id: 4, app: 'whatsapp', chat: 'Arjun', sender: 'Arjun', text: 'Coming?', postedAt: tue)); // no replyKey
    PlannerTools.triageBrain = FakeTriageBrain((m) => item(m['id'] as int, 'reply', draft: 'Yes.'));
    final offers = await PlannerTools.run('offers_waiting', {}, at: tue);

    final result = await PlannerTools.run('answer_offer', {'id': offers['offers'][0]['id'], 'decision': 'yes'}, at: tue);

    expect(phone.sent, isEmpty);
    expect(result['offer_instead'], contains('whatsapp_message'));
    expect(result['message'], 'Yes.');
  });

  test('a changed draft is read back first, and only the new draft is sent after a yes', () async {
    phone.kept.add(arjunAsks(3, 'Are you coming to the lab tomorrow?'));
    PlannerTools.triageBrain = FakeTriageBrain((m) => item(m['id'] as int, 'reply', draft: "Yes, I'll be there."));
    final id = (await PlannerTools.run('offers_waiting', {}, at: tue))['offers'][0]['id'];

    final readBack = await PlannerTools.run(
        'answer_offer', {'id': id, 'decision': 'yes', 'draft': "I'll be late, around 10"}, at: tue);
    expect(readBack['needs_confirmation'], isTrue);
    expect(readBack['will_do'], "So I'll send Arjun: 'I'll be late, around 10'. Send it?");
    expect(phone.sent, isEmpty);

    await PlannerTools.run(
        'answer_offer', {'id': id, 'decision': 'yes', 'draft': "I'll be late, around 10", 'confirmed': true}, at: tue);
    expect(phone.sent, [('arjun-key', "I'll be late, around 10")]);
  });

  test('the Briefing checks new messages first, so their Deadlines and Offers are counted', () async {
    phone.kept.add(SavedMessage(
        id: 7, app: 'gmail', chat: 'Prof. Meera', sender: 'Prof. Meera', text: 'Assignment 3 due 17 Dec',
        postedAt: tue));
    PlannerTools.triageBrain = FakeTriageBrain((m) =>
        item(m['id'] as int, 'deadline', title: 'Assignment 3', deadlineKind: 'assignment', due: '2026-12-17'));

    final briefing = await PhoneSkills.briefing(at: tue);

    expect(briefing['deadlines_soon'], [{'title': 'Assignment 3', 'due': 'Thu 17 Dec, 11:59 PM'}]);
    expect(briefing['offers_waiting'], 1);
  });

  test('every Offer and Deadline tool the Brain can call is handled', () async {
    for (final name in PlannerTools.names) {
      final result = await PlannerTools.run(name, {'what': 'nothing', 'kind': 'reminders'}, at: tue);
      expect('$result', isNot(contains('unknown tool')), reason: name);
    }
  });

  test('a Deadline told by voice is saved and its Reminders Offer is asked straight away', () async {
    final result = await PlannerTools.run(
        'add_deadline', {'title': 'Hostel fee', 'kind': 'fee', 'due': '2026-12-22'}, at: tue);

    expect(result['saved'], 'Hostel fee, Tue 22 Dec, 11:59 PM', reason: 'a date with no time means the end of that day');
    expect(result['ask_now']['say'], contains('Shall I remind you'));
    final waiting = await PlannerTools.run('offers_waiting', {}, at: tue);
    expect(waiting['count'], 1);
  });

  test('a changed answer comes back as needs_confirmation with what Karen will do', () async {
    await PlannerTools.run('add_deadline', {'title': 'Hostel fee', 'kind': 'fee', 'due': '2026-12-22'}, at: tue);
    final id = Store.instance.planner.waiting().single.id;

    final result = await PlannerTools.run('answer_offer', {'id': id, 'decision': 'yes', 'only_days_before': 1}, at: tue);

    expect(result['needs_confirmation'], isTrue);
    expect(result['will_do'], 'So: one reminder on Mon 21 Dec, 9:00 AM. Okay?');
  });

  test('the user can hear which kinds of Offer they turned off, and turn one back on', () async {
    await PlannerTools.run('add_deadline', {'title': 'Hostel fee', 'kind': 'fee', 'due': '2026-12-22'}, at: tue);
    await PlannerTools.run('answer_offer', {'id': Store.instance.planner.waiting().single.id, 'decision': 'never'}, at: tue);

    expect((await PlannerTools.run('never_offers', {}, at: tue))['never_offered'], ['reminders']);
    expect((await PlannerTools.run('never_offers', {'undo': 'reminders'}, at: tue))['never_offered'], isEmpty);
  });

  test("answering 'later' moves on to the next Offer", () async {
    await PlannerTools.run('add_deadline', {'title': 'Hostel fee', 'kind': 'fee', 'due': '2026-12-22'}, at: tue);
    await PlannerTools.run('add_deadline', {'title': 'Bus pass', 'kind': 'fee', 'due': '2026-12-28'}, at: tue);
    final first = Store.instance.planner.waiting().first.id;

    final result = await PlannerTools.run('answer_offer', {'id': first, 'decision': 'later'}, at: tue);

    expect(result['next']['say'], startsWith('Bus pass is due'));
  });
}
