// The voice tools for Offers and Deadlines: every tool the Brain sees is handled, and a Deadline told by
// voice comes back with an Offer to ask about straight away.
import 'dart:convert';

import 'package:anvi/message_tools.dart';
import 'package:anvi/messages.dart';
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
}

/// A triage Brain that answers every message it is sent with the item [answer] gives for it.
class FakeTriageBrain implements TriageBrain {
  final Map<String, Object?> Function(Map<String, dynamic> message) answer;
  var calls = 0;
  FakeTriageBrain(this.answer);

  @override
  Future<TriageReply> complete(BrainRoute route, {required String system, required String user, required int maxTokens}) async {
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

SavedMessage arjunAsks(int id, String text) => SavedMessage(
    id: id, app: 'whatsapp', chat: 'Arjun', sender: 'Arjun', text: text, postedAt: tue, replyKey: 'arjun-key');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    Store.instance.planner = Planner();
    Store.instance.triage = TriageState();
    MessageTools.source = phone = FakePhone();
    PlannerTools.triageBrain = FakeTriageBrain((m) => item(m['id'] as int, 'ignore'));
  });

  test("'anything for me?' checks new messages first, so a Deadline from a watched chat is offered", () async {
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
