// Finding the person the user means (spec 4): whole conversations over a made-up contact list, checked by what
// Karen asked, and what was opened and for whom.
import 'dart:convert';

import 'package:anvi/brain.dart';
import 'package:anvi/chats.dart';
import 'package:anvi/diag.dart';
import 'package:anvi/message_guard.dart';
import 'package:anvi/message_tools.dart';
import 'package:anvi/messages.dart';
import 'package:anvi/people.dart';
import 'package:anvi/planner.dart';
import 'package:anvi/store.dart';
import 'package:anvi/tools.dart';
import 'package:anvi/triage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scripted_brain.dart';

/// The people of recent WhatsApp chats, as the phone keeps them. Anything else asked of it fails the test.
class FakeChats implements MessageSource {
  final Map<String, DateTime> people;
  FakeChats(this.people);
  final asked = <Symbol>[];

  @override
  Future<List<RecentPerson>> peopleSeen() async => [for (final p in people.entries) RecentPerson(p.key, p.value)];
  @override
  dynamic noSuchMethod(Invocation invocation) {
    asked.add(invocation.memberName);
    throw StateError('not for finding a person: ${invocation.memberName}');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = Store.instance;
  final realOpen = PhoneActions.open, realContacts = Tools.contacts, realMessages = MessageTools.source;
  late ScriptedBrain ai;
  late Brain karen;
  late List<Uri> opened;
  late List<SavedContact>? saved;

  SavedContact contact(String name, String number, [String? second]) =>
      SavedContact(name, [SavedNumber(number), if (second != null) SavedNumber(second)]);

  setUp(() {
    opened = [];
    PhoneActions.open = (uri) async {
      opened.add(uri);
      return true;
    };
    saved = [contact('Amma', '9000000001'), contact('Nandan Sai', '98765 43210'), contact('Lakshmi Devi', '9000000002')];
    Tools.contacts = ({ask = true}) async => saved;
    MessageTools.source = FakeChats({});
    store
      ..brain = 'groq'
      ..planner = Planner()
      ..triage = TriageState()
      ..chats = ChatStore();
    store.protocols.clear();
    store.contacted.clear();
    store.knownPeople.clear();
    ai = ScriptedBrain();
    karen = ai.brain();
  });
  tearDown(() {
    PhoneActions.open = realOpen;
    Tools.contacts = realContacts;
    MessageTools.source = realMessages;
    store.contacted.clear();
    store.knownPeople.clear();
    store.chats = ChatStore();
    store.protocols.clear();
  });

  Say whatsapp(String to, [String? message, bool? confirmed]) =>
      Say.tool('whatsapp_message', {'number': to, 'message': ?message, 'confirmed': ?confirmed});
  Say call(String who) => Say.tool('call_number', {'number': who});
  Say whoIs(String called, [String? person, bool? forget]) =>
      Say.tool('who_is', {'called': called, 'person': ?person, 'forget': ?forget});
  Say lookUp(String who) => Say.tool('find_contact', {'name': who});

  Future<void> turn(String you, List<Say> steps) {
    ai.script.addAll(steps);
    return say(karen, you);
  }

  /// She knows nobody yet: neither whom the user wrote to, nor what they call anyone.
  void newUser() {
    store.contacted.clear();
    store.knownPeople.clear();
  }

  /// What the last tool call was answered with.
  Map told() => jsonDecode('${ai.sent.last.messages.last['content']}') as Map;

  const question = 'I didn\'t find Nandan, but I found Nandan Sai. Is that the right one? Shall I send "hi"?';

  test('"send hi to Nandan": she asks about Nandan Sai, and after a yes his chat opens with "hi"', () async {
    await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say(question)]);
    expect(opened, isEmpty);
    expect(told()['will_do'], contains(question));

    await turn('yes', [whatsapp('Nandan'), const Say('Tap send.')]);
    expect(opened.single.host, 'wa.me');
    expect(opened.single.path, '/919876543210');
    expect(opened.single.queryParameters['text'], 'hi');
  });

  test('the Brain is told what the yes was for, and it goes to exactly that person with exactly those words', () async {
    await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say(question)]);
    saved!.insert(0, contact('Nandan Reddy', '9111111111')); // saved in the meantime
    await turn('yes, send it', [whatsapp('Nandan', 'Hi Nandan! How are you?', true), const Say('Tap send.')]);
    expect(opened.single.path, '/919876543210');
    expect(opened.single.queryParameters['text'], 'hi');
    final note = ai.sent[2].messages.last['role'] == 'system' ? '${ai.sent[2].messages.last['content']}' : '';
    expect(note, allOf(contains('"Nandan Sai"'), contains('whatsapp_message'), contains('send hi to Nandan')));
  });

  test('the full saved name goes on without a question, also in another script or order, or with a title', () async {
    saved!.addAll([contact('రమేష్ బాబు', '9000000005'), contact('Suresh', '9000000006')]);
    for (final (you, who) in [
      ('send hi to Nandan Sai', 'Nandan Sai'), ('నందన్ సాయికి hi పంపు', 'Nandan Sai'), ('नंदन साई को hi भेजो', 'नंदन साई'),
      ('send hi to Ramesh Babu', 'Ramesh Babu'), ('send hi to Suresh anna', 'Suresh anna'), ('send hi to amma', 'Amma'), //
    ]) {
      opened.clear();
      await turn(you, [whatsapp(who, 'hi'), const Say('Tap send.')]);
      expect(opened, hasLength(1), reason: '$you: ${told()}');
    }
  });

  group('when she is not sure, nothing opens before a yes:', () {
    test('whatever the Brain tries in the same turn', () async {
      await turn('send hi to Nandan', [
        whatsapp('Nandan', 'hi'), whatsapp('Nandan Sai', 'hi', true), whatsapp('9876543210', 'hi', true), call('Nandan Sai'), //
        call('9876543210'), Say.tool('open_link', {'url': 'tel:9876543210'}), lookUp('Nandan Sai'), const Say(question),
      ]);
      expect(opened, isEmpty);
      expect('${ai.sent.last.messages}', isNot(contains('98765 43210')), reason: 'the number stays on the phone');
    });

    test('when the Brain fills in or corrects the name itself', () async {
      for (final (you, who) in [('send hi to Nandan', 'Nandan Sai'), ('send hi to Nandhan', 'Nandan Sai'), ('call him', 'Nandan Sai')]) {
        await turn(you, [you.startsWith('call') ? call(who) : whatsapp(who, 'hi'), const Say(question)]);
        expect(opened, isEmpty, reason: you);
        expect(told()['will_do'], contains('Nandan Sai'));
        await store.chats.startNew();
      }
      expect(told()['will_do'], contains('Do you mean Nandan Sai? Shall I call?'));
    });

    test('nor after a no, a change of subject, another answer first, or a new Chat', () async {
      Future<void> asked() => turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say(question)]);
      for (final said in ['no', "no, that's wrong", 'open YouTube', 'ok what is the time', 'hello', 'not him']) {
        await asked();
        await turn(said, [whatsapp('Nandan', 'hi', true), const Say('Okay.')]);
        expect(opened, isEmpty, reason: said);
      }
      await asked();
      await turn('what is the time', [const Say('Ten.')]);
      await turn('yes', [whatsapp('Nandan', 'hi', true), const Say('Yes?')]);
      expect(opened, isEmpty);
      await asked();
      await store.chats.startNew();
      await turn('yes', [whatsapp('Nandan Sai', 'hi', true), const Say('Yes?')]);
      await turn('Nandan Sai', [whatsapp('Nandan Sai', 'hi', true), const Say('Yes?')]);
      expect(opened, isEmpty);
    });

    test('nor after 3 minutes', () async {
      var clock = DateTime(2026, 12, 30, 20);
      MessageGuard.now = () => clock;
      addTearDown(() => MessageGuard.now = DateTime.now);
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say(question)]);
      clock = clock.add(const Duration(minutes: 4));
      await turn('yes', [whatsapp('Nandan', 'hi', true), const Say('Yes?')]);
      expect(opened, isEmpty);
    });

    test('nor when she never said the name', () async {
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say('Shall I send it?')]);
      await turn('yes', [whatsapp('Nandan', 'hi', true), const Say(question)]);
      expect(opened, isEmpty);
      await turn('yes', [whatsapp('Nandan', 'hi', true), const Say('Tap send.')]);
      expect(opened, hasLength(1));
    });

    test('and a yes to a call opens no message', () async {
      await turn('call Nandan', [call('Nandan'), const Say('I found Nandan Sai. Is that the right one? Shall I call?')]);
      await turn('yes', [whatsapp('Nandan', 'hi', true), const Say('Hm?')]);
      expect(opened, isEmpty);
    });
  });

  test('many ways to say yes count, in three languages', () async {
    for (final yes in ['yeah', "yes that's him", 'yes, that is the right one, please', "that's him", 'correct', 'yes Nandan Sai', 'Nandan Sai',
      'అవును', 'అవును పంపు', 'हाँ', 'हाँ भेजो', 'avunu', 'haan wahi']) {
      opened.clear();
      newUser();
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say('Nandan దొరకలేదు, నందన్ సాయి ఉన్నారు. "hi" పంపనా?')]);
      await turn(yes, [whatsapp('Nandan Sai', 'hi', true), const Say('Tap send.')]);
      expect(opened, hasLength(1), reason: yes);
    }
  });

  test('without words, the yes is for the person, and then she asks what to say', () async {
    const who = "I didn't find Nandan, but I found Nandan Sai. Is that the right one?";
    await turn('WhatsApp Nandan', [whatsapp('Nandan'), const Say(who)]);
    expect(told()['will_do'], endsWith(who));
    await turn('yes', [whatsapp('Nandan'), const Say('What should I say?')]);
    expect(opened, isEmpty);
    expect(told()['ask_user'], isNotNull);
    await turn("say I'm coming at 10", [whatsapp('Nandan', "I'm coming at 10"), const Say('Tap send.')]);
    expect(opened.single.queryParameters['text'], "I'm coming at 10");
  });

  test('the words may come with the yes', () async {
    await turn('WhatsApp Nandan', [whatsapp('Nandan'), const Say('I found Nandan Sai. Is that the right one?')]);
    await turn("yes, tell him I'll be there by ten in the morning", [whatsapp('Nandan', "I'll be there by ten in the morning"), const Say('Tap.')]);
    expect(opened.single.queryParameters['text'], "I'll be there by ten in the morning");
  });

  test('words Karen wrote are read out in the same question', () async {
    const draft = 'Congratulations on the new job, Nandan!';
    await turn('congratulate Nandan and send it on WhatsApp', [whatsapp('Nandan', draft), const Say('I found Nandan Sai. Shall I send "$draft"?')]);
    expect(opened, isEmpty);
    await turn('yes', [whatsapp('Nandan'), const Say('Tap send.')]);
    expect(opened.single.queryParameters['text'], draft);
  });

  test('calls, SMS and "what\'s the number?" ask in the same way', () async {
    await turn('call Nandan', [call('Nandan'), const Say('I found Nandan Sai. Is that the right one? Shall I call?')]);
    expect(opened, isEmpty);
    await turn('yes', [call('Nandan Sai'), const Say('Tap call.')]);
    expect(opened.single.toString(), 'tel:9876543210');

    opened.clear();
    newUser();
    await turn('text Nandan hi', [Say.tool('send_sms', {'number': 'Nandan', 'message': 'hi'}), const Say(question)]);
    await turn('yes', [Say.tool('send_sms', {'number': 'Nandan', 'confirmed': true}), const Say('Tap send.')]);
    expect(opened.single.scheme, 'sms');

    newUser();
    await turn("what's Nandan's number?", [lookUp('Nandan'), const Say('I found Nandan Sai. Is that the right one?')]);
    expect('${told()}', isNot(contains('98765')));
    await turn('yes', [lookUp('Nandan'), const Say('98765 43210')]);
    expect(told()['contacts'], [{'name': 'Nandan Sai', 'numbers': ['98765 43210']}]);
  });

  test('one yes is enough when the Brain looks the person up before it writes', () async {
    await turn('send hi to Nandan', [lookUp('Nandan'), const Say('I found Nandan Sai. Is that the right one?')]);
    await turn('yes', [lookUp('Nandan'), whatsapp('Nandan Sai', 'hi'), const Say('Tap send.')]);
    expect(opened.single.queryParameters['text'], 'hi');
  });

  test('without the permission she says so, not that there is nobody', () async {
    saved = null;
    for (final step in [whatsapp('Nandan', 'hi'), call('Nandan'), lookUp('Nandan')]) {
      await turn('send hi to Nandan', [step, const Say('I may not see your contacts.')]);
      expect(told()['error'], contains('permission is off'));
    }
    expect(opened, isEmpty);
  });

  test('nobody close: she says so and asks for another name, and the message is kept', () async {
    await turn('send hi to Zubair', [whatsapp('Zubair', 'hi'), const Say('Nobody like that. Another name?')]);
    expect(told()['error'], contains('Zubair'));
    expect(Diag.personSearch, '3 contacts with a number, nobody is close');
    await turn('Nandan Sai', [whatsapp('Nandan Sai', 'hi'), const Say('Tap send.')]);
    expect(opened.single.queryParameters['text'], 'hi');
  });

  test('several people: only their names go to the Brain, three at most, and nothing opens', () async {
    saved!.addAll([contact('Nandan Kumar', '9000000011'), contact('Nandan Rao', '9000000012'), contact('Nandan Iyer', '9000000013')]);
    await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say('Nandan Sai, Nandan Kumar or Nandan Rao?')]);
    expect(told()['choose'], ['Nandan Sai', 'Nandan Kumar', 'Nandan Rao']);
    expect('${ai.sent.last.messages}', allOf(isNot(contains('9000000011')), isNot(contains('Lakshmi')), isNot(contains('Iyer'))));
    expect(opened, isEmpty);
    await turn('Kumar', [whatsapp('Nandan Kumar', 'hi'), const Say('Tap send.')]);
    expect(opened.single.path, '/919000000011');
    expect(opened.single.queryParameters['text'], 'hi');
  });

  group('choosing between several people:', () {
    const which = 'I found Nandan Sai, Nandan Kumar and Nandan Rao. Which one shall I send "hi" to?';
    setUp(() => saved!.addAll([
          contact('Nandan Kumar', '9000000011'), contact('Nandan Rao', '9000000012'), contact('Nandan Iyer', '9000000013'), //
        ]));

    Future<void> asked([String karen = which]) {
      newUser(); // or the one from before would be meant
      return turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), Say(karen)]);
    }

    /// What the Brain was told together with the user's answer.
    String note() {
      final last = ai.sent.last.messages.lastWhere((m) => m['role'] != 'assistant' && m['role'] != 'tool');
      return last['role'] == 'system' ? '${last['content']}' : '';
    }

    test('she asks with the names and the words, and "the second one" opens that chat with them', () async {
      await asked();
      expect(told()['will_do'], contains(which));
      await turn('the second one', [whatsapp('Nandan Kumar'), const Say('Tap send.')]);
      expect(opened.single.path, '/919000000011');
      expect(opened.single.queryParameters['text'], 'hi');
    });

    test('the answer decides, not the Brain: a place, a name, or both, in three languages', () async {
      for (final (you, number) in [
        ('second', '9000000011'), ('2', '9000000011'), ('Number two, please.', '9000000011'), ('the first one', '9876543210'),
        ('the last one', '9000000012'), ('send it to the third one', '9000000012'), ('no, the second one', '9000000011'),
        ('రెండోది', '9000000011'), ('మొదటి వాడికి', '9876543210'), ('दूसरा वाला', '9000000011'), ('rendodi', '9000000011'),
        ('Kumar', '9000000011'), ('Nandan Kumar', '9000000011'), ('I mean Kumaar', '9000000011'), ('కుమార్', '9000000011'),
        ('not Sai, Rao', '9000000012'), ('yes, Rao', '9000000012'), //
      ]) {
        opened.clear();
        await store.chats.startNew();
        await asked();
        await turn(you, [whatsapp('Nandan Sai', 'Hello there!', true), const Say('Tap send.')]);
        expect(opened.map((u) => '${u.path} ${u.queryParameters['text']}'), ['/91$number hi'], reason: you);
      }
    });

    test('the place is the one in which she read them out', () async {
      await asked('Which one: Nandan Rao, Kumar, or Sai?');
      await turn('the first one', [whatsapp('Nandan Sai', 'hi'), const Say('Tap send.')]);
      expect(opened.single.path, '/919000000012');
    });

    test('nothing opens for a place she never read out, or an answer about something else', () async {
      for (final (karen, you) in [
        ('Which Nandan?', 'the second one'), (which, 'one second'), (which, 'the fourth one'), (which, 'yes'), (which, 'no'),
        (which, 'open YouTube on the second one'), (which, 'what is the time'), (which, 'not Sai'), //
      ]) {
        await store.chats.startNew();
        await asked(karen);
        await turn(you, [whatsapp('Nandan Kumar', 'hi', true), const Say('Hm?')]);
        expect(opened, isEmpty, reason: '$karen $you');
      }
    });

    test('"none of them" reads out the next', () async {
      await asked();
      await turn('none of them', [const Say('Do you mean Nandan Iyer? Shall I send "hi"?')]);
      expect(note(), contains('Do you mean Nandan Iyer? Shall I send "hi"?'));
      await turn('yes', [whatsapp('Nandan Iyer'), const Say('Tap send.')]);
      expect(opened.single.path, '/919000000013');
      expect(opened.single.queryParameters['text'], 'hi');
    });

    test('a name that still fits two is asked about again', () async {
      saved!.add(contact('Nandan Kumar Reddy', '9000000014'));
      saved!.removeWhere((c) => c.name == 'Nandan Rao' || c.name == 'Nandan Iyer');
      await asked('Nandan Sai, Nandan Kumar or Nandan Kumar Reddy?');
      await turn('Reddy', [whatsapp('Nandan'), const Say('Tap send.')]);
      expect(opened.single.path, '/919000000014');
    });

    test('words Karen wrote are kept through the choice too, once she has read them out', () async {
      const draft = 'Congratulations on the new job!';
      await turn('congratulate Nandan and send it on WhatsApp',
          [whatsapp('Nandan', draft), const Say('Nandan Sai, Nandan Kumar or Nandan Rao? Which one shall I send "$draft" to?')]);
      await turn('the third', [whatsapp('Nandan Rao'), const Say('Tap send.')]);
      expect(opened.single.path, '/919000000012');
      expect(opened.single.queryParameters['text'], draft);
    });

    test('other words may come with the choice', () async {
      await asked();
      await turn("the second one, tell him I'm late", [whatsapp('Nandan Kumar', "I'm late"), const Say('Tap send.')]);
      expect(opened.single.path, '/919000000011');
      expect(opened.single.queryParameters['text'], "I'm late");

      opened.clear();
      await asked();
      await turn("no, Rao. Tell him I'm late", [whatsapp('Nandan Rao', "I'm late"), const Say('Tap send.')]);
      expect(opened.single.path, '/919000000012');
      expect(opened.single.queryParameters['text'], "I'm late");

      opened.clear();
      await asked();
      await turn("the second one, and tell him that I can't come", [whatsapp('Nandan Kumar', 'I am coming!'), const Say('Shall I send "I am coming!"?')]);
      expect(opened, isEmpty, reason: 'not what they said, so she reads it out');
    });

    test('calls and "what\'s the number?" as well', () async {
      await turn('call Nandan', [call('Nandan'), const Say('Nandan Sai, Nandan Kumar or Nandan Rao?')]);
      expect(told()['will_do'], contains('Which one shall I call?'));
      await turn('the second one', [call('Nandan'), const Say('Tap call.')]);
      expect(opened.single.toString(), 'tel:9000000011');
      newUser();
      await turn("what's Nandan's number?", [lookUp('Nandan'), const Say('Nandan Sai, Nandan Kumar or Nandan Rao?')]);
      await turn('Rao', [lookUp('Nandan'), const Say('9000000012')]);
      expect(told()['contacts'], [{'name': 'Nandan Rao', 'numbers': ['9000000012']}]);
    });

    test('an exact full name wins without a question', () async {
      saved!.add(contact('Nandan', '9000000015'));
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say('Tap send.')]);
      expect(opened.single.path, '/919000000015');
    });
  });

  group('when it is not the right one:', () {
    Future<void> asked() {
      newUser();
      return turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say(question)]);
    }

    String note() => '${ai.sent.last.messages.lastWhere((m) => m['role'] == 'system')['content']}';

    test('"no, the other one" gives the next match, and the message is kept', () async {
      saved!.addAll([contact('Nandhan Kumar', '9000000011'), contact('Chandan', '9000000012')]);
      for (final no in ['no, the other one', 'another one', 'not him, someone else', 'కాదు, ఇంకొకరు', 'नहीं, दूसरा']) {
        opened.clear();
        await store.chats.startNew();
        await asked();
        await turn(no, [const Say('Do you mean Nandhan Kumar? Shall I send "hi"?')]);
        expect(note(), contains('Do you mean Nandhan Kumar? Shall I send "hi"?'), reason: no);
        expect(opened, isEmpty);
        await turn('yes', [whatsapp('Nandan'), const Say('Tap send.')]);
        expect(opened.map((u) => '${u.path} ${u.queryParameters['text']}'), ['/919000000011 hi'], reason: no);
      }
    });

    test('whatever the Brain calls after "the other one", nothing opens before a yes', () async {
      saved!.add(contact('Nandhan Kumar', '9000000011'));
      await asked();
      await turn('no, the other one', [
        whatsapp('Nandan Sai', 'hi', true), whatsapp('Nandhan Kumar', 'hi', true), call('Nandan'), //
        const Say('Do you mean Nandhan Kumar? Shall I send "hi"?'),
      ]);
      expect(opened, isEmpty);
      expect(told()['will_do'], contains('Nandhan Kumar'));
    });

    test('after the last match she says there is nobody else, and a name still goes on with the message', () async {
      await asked();
      await turn('no, the other one', [const Say('There is nobody else like that. What is the full name?')]);
      expect(note(), contains('nobody else'));
      await turn('Lakshmi Devi', [whatsapp('Lakshmi Devi'), const Say('Tap send.')]);
      expect(opened.single.path, '/919000000002');
      expect(opened.single.queryParameters['text'], 'hi');
    });

    test('"no, Nandan Kumar" goes to him, whatever name the Brain gives', () async {
      saved!.add(contact('Nandan Kumar', '9000000011'));
      Tools.contacts = ({ask = true}) async => [saved!.last, ...saved!.take(3)];
      for (final no in ['no, Nandan Kumar', 'No. Nandan Kumar.', 'Nandan Kumar', 'I said Nandan Kumar', 'नहीं, नंदन कुमार']) {
        opened.clear();
        await store.chats.startNew();
        await turn('send hi to Nandan Sai Teja', [whatsapp('Nandan Sai Teja', 'hi'), const Say(question)]);
        await turn(no, [whatsapp('Nandan Sai', 'hi', true), const Say('Tap send.')]);
        expect(opened.map((u) => '${u.path} ${u.queryParameters['text']}'), ['/919000000011 hi'], reason: no);
      }
    });

    test('"no, Ramesh" is asked about when he is saved as Ramesh Babu', () async {
      saved!.add(contact('Ramesh Babu', '9000000011'));
      await asked();
      await turn('no, Ramesh', [const Say('I found Ramesh Babu. Shall I send "hi"?')]);
      expect(note(), contains('I didn\'t find Ramesh, but I found Ramesh Babu. Is that the right one? Shall I send "hi"?'));
      expect(opened, isEmpty);
      await turn('yes', [whatsapp('Ramesh Babu'), const Say('Tap send.')]);
      expect(opened.single.queryParameters['text'], 'hi');
    });

    test('"no, Nandan Sai" and "call him" open nothing by themselves', () async {
      for (final (you, step) in [
        ('no, Nandan Sai', whatsapp('Nandan Sai', 'hi', true)), ('not Nandan Sai', whatsapp('Nandan Sai', 'hi', true)), ('call him', call('Nandan Sai')), //
      ]) {
        await store.chats.startNew();
        await asked();
        await turn(you, [step, const Say('Do you mean Nandan Sai?')]);
        expect(opened, isEmpty, reason: you);
      }
    });

    test('a new request right after the question is not taken for an answer', () async {
      saved!.add(contact('Ramesh Babu', '9000000011'));
      await turn("what's Nandan's number?", [lookUp('Nandan'), const Say('I found Nandan Sai. Is that the right one?')]);
      await turn('send hello to Ramesh Babu', [whatsapp('Ramesh Babu', 'hello'), const Say('Tap send.')]);
      expect(opened.single.queryParameters['text'], 'hello');
      opened.clear();
      await asked();
      await turn('send good night to Ramesh Babu', [whatsapp('Ramesh Babu', 'good night'), const Say('Tap send.')]);
      expect(opened.single.path, '/919000000011');
      expect(opened.single.queryParameters['text'], 'good night');
    });

    test('a plain no is no question about the same person again', () async {
      await asked();
      await turn('no', [whatsapp('Nandan', 'hi', true), const Say('Okay. Who then?')]);
      expect(opened, isEmpty);
      expect(told()['error'], contains('nobody else'));
    });

    test('the person of the request before is not used for another name', () async {
      saved!.add(contact('Nandan Kumar', '9000000011'));
      saved!.removeAt(1);
      saved!.add(contact('Nandan Sai', '9876543210'));
      await turn('WhatsApp Nandan Sai Teja', [whatsapp('Nandan Sai Teja'), const Say('Nandan Sai or Nandan Kumar?')]);
      await turn('Sai', [whatsapp('Nandan Sai'), const Say('What should I say to Nandan Sai?')]);
      await turn('say hi to Nandan Kumar', [whatsapp('Nandan Kumar', 'hi'), const Say('Tap send.')]);
      expect(opened.single.path, '/919000000011');
    });
  });

  group('recent chats first:', () {
    late FakeChats chats;
    void recently(List<String> names) =>
        MessageTools.source = chats = FakeChats({for (final (i, n) in names.indexed) n: DateTime.now().subtract(Duration(hours: i + 1))});
    setUp(() => saved!.addAll([contact('Nandan Kumar', '9000000011'), contact('Nandan Rao', '9000000012'), contact('Nandan Iyer', '9000000013')]));

    test('the Nandan of a recent chat is asked about before those the user never messages', () async {
      recently(['Nandan Rao', 'Amma']);
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say('I found Nandan Rao. Shall I send "hi"?')]);
      expect(told()['will_do'], contains('I found Nandan Rao. Is that the right one?'));
      expect(opened, isEmpty);
      await turn('no, the other one', [const Say('Do you mean Nandan Sai? Shall I send "hi"?')]);
      await turn('yes', [whatsapp('Nandan'), const Say('Tap send.')]);
      expect(opened.single.path, '/919876543210');
    });

    test('several recent ones: the latest is read out first, and the others come after them', () async {
      recently(['Nandan Iyer', 'Nandan Kumar']);
      await turn('call Nandan', [call('Nandan'), const Say('Nandan Iyer or Nandan Kumar?')]);
      expect(told()['choose'], ['Nandan Iyer', 'Nandan Kumar']);
      await turn('none of them', [const Say('Nandan Sai or Nandan Rao?')]);
      await turn('the first one', [call('Nandan'), const Say('Tap call.')]);
      expect(opened.single.toString(), 'tel:9876543210');
    });

    test('someone Karen called or messaged for the user counts as recent, also after a restart', () async {
      await turn('call Nandan Iyer', [call('Nandan Iyer'), const Say('Tap call.')]);
      await turn('send hi to Nandan Rao', [whatsapp('Nandan Rao', 'hi'), const Say('Tap send.')]);
      final kept = jsonEncode(store.contacted);
      store.contacted
        ..clear()
        ..addAll([for (final p in jsonDecode(kept) as List) RecentPerson.fromJson(p)]);
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say('Which one?')]);
      expect(told()['choose'], ['Nandan Rao', 'Nandan Iyer']);
    });

    test('a chat with someone who is not in the contacts: she has no number, and says so', () async {
      recently(['Harish Verma', 'Nandan Reddy']);
      for (final (who, name) in [('Harish', 'Harish Verma'), ('Nandan Reddy', 'Nandan Reddy')]) {
        for (final step in [whatsapp(who, 'hi'), call(who), lookUp(who)]) {
          await store.chats.startNew();
          await turn('message or call $who', [step, const Say('I have no number for them.')]);
          expect(told()['error'], allOf(contains(name), contains('no number')));
        }
      }
      expect(opened, isEmpty);
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say('Which one?')]);
      expect(told()['choose'], ['Nandan Sai', 'Nandan Kumar', 'Nandan Rao'], reason: 'those she can write to');
      await turn('no, Harish', [whatsapp('Harish', 'hi'), const Say('I have no number for Harish Verma. Who else?')]);
      expect(told()['error'], contains('Harish Verma'));
      await turn('Lakshmi Devi', [whatsapp('Lakshmi Devi'), const Say('Tap send.')]);
      expect(opened.single.path, '/919000000002');
      expect(opened.single.queryParameters['text'], 'hi');
    });

    test('no message is read for it, no chat is chosen, and it works without notification access', () async {
      recently(['Nandan Rao']);
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say('I found Nandan Rao. Shall I send "hi"?')]);
      await turn('yes', [whatsapp('Nandan Rao'), const Say('Tap send.')]);
      expect(opened, hasLength(1));
      expect(chats.asked, isEmpty);
      expect('${ai.sent.map((s) => s.messages)}', isNot(contains('Iyer')));

      MessageTools.source = realMessages; // nothing answers on the channel here
      newUser();
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say('Which one?')]);
      expect(told()['choose'], hasLength(3));
    });

    test('an exact full name still wins, and so does a better match', () async {
      recently(['Nandan Rao', 'Chandan']);
      saved!.addAll([contact('Nandan', '9000000015'), contact('Chandan', '9000000016')]);
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say('Tap send.')]);
      expect(opened.single.path, '/919000000015');
      final names = findPerson('Nandan', [saved![1], saved!.last], recent: [saved!.last]);
      expect((names as Close).person.name, 'Nandan Sai');
    });

    test('a recent name wins however the heard one is spelled', () {
      final old = contact('Nandhan Kumar', '1234567890'), met = contact('Nandan Sai', '1234567891');
      expect((findPerson('Nandhan', [old, met], recent: [met]) as Close).person, met);
      expect((findPerson('Nandhan', [old, met]) as Close).person, old);
    });
  });

  group('she remembers who is meant:', () {
    /// Karen is closed and opened again: only what is saved is left.
    void restart() {
      final kept = jsonEncode(store.knownPeople);
      store.knownPeople
        ..clear()
        ..addAll([for (final p in jsonDecode(kept) as List) KnownPerson.fromJson(p)]);
      karen = ai.brain();
    }

    Future<void> confirmed() async {
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say(question)]);
      await turn('yes', [whatsapp('Nandan'), const Say('Tap send.')]);
      expect(opened, hasLength(1));
      opened.clear();
      await store.chats.startNew();
    }

    test('the second "send hi to Nandan" does not ask, also after a restart', () async {
      saved!.add(contact('Nandan Kumar', '9000000011'));
      MessageTools.source = FakeChats({'Nandan Sai': DateTime.now()});
      await confirmed();
      MessageTools.source = FakeChats({'Nandan Kumar': DateTime.now()});
      for (final who in ['Nandan', 'Nandan Sai', '9876543210']) {
        opened.clear();
        await turn('send hi to Nandan', [whatsapp(who, 'hi'), const Say('Tap send.')]);
        expect(opened.map((u) => u.path), ['/919876543210'], reason: 'the Brain said $who');
      }
      opened.clear();
      restart();
      await turn('నందన్‌కి కాల్ చెయ్', [call('Nandan'), const Say('Tap call.')]);
      expect(opened.single.toString(), 'tel:9876543210');
    });

    test('a spelling that sounds the same is the same name, unless someone else is saved like that', () async {
      await confirmed();
      await turn('send hi to Nandhan', [whatsapp('Nandan', 'hi'), const Say('Tap send.')]);
      expect(opened, hasLength(1));
      saved!.add(contact('Nandhan', '9000000011'));
      await turn('send hi to Nandhan', [whatsapp('Nandhan', 'hi'), const Say('Tap send.')]);
      expect(opened.last.path, '/919000000011');
    });

    test('it settles who is meant, not whether to send: words Karen wrote are still read out', () async {
      await confirmed();
      const draft = 'Congratulations on the new job!';
      await turn('congratulate Nandan and send it on WhatsApp', [whatsapp('Nandan', draft), const Say('Shall I send Nandan Sai "$draft"?')]);
      expect(opened, isEmpty);
      expect(told()['will_do'], allOf(contains('Nandan Sai'), contains(draft)));
      await turn('WhatsApp Nandan', [whatsapp('Nandan', 'What would you like to say?'), const Say('What should I say?')]);
      expect(opened, isEmpty);
      await turn('what is the time', [whatsapp('Nandan', 'hi', true), const Say('Ten.')]);
      expect(opened, isEmpty);
    });

    test('someone else is not taken for them: a fuller name, or "the other Nandan"', () async {
      await confirmed();
      saved!.add(contact('Nandan Kumar', '9000000011'));
      await turn('send hi to Nandan Kumar', [whatsapp('Nandan', 'hi'), const Say('Which one?')]);
      expect(opened, isEmpty);
      for (final who in ['Nandan', 'the other Nandan']) {
        await store.chats.startNew();
        await turn('send hi to the other Nandan', [whatsapp(who, 'hi'), const Say('Do you mean Nandan Kumar? Shall I send "hi"?')]);
        expect(opened, isEmpty);
        expect(told()['will_do'], contains('Do you mean Nandan Kumar?'));
      }
      await turn('yes', [whatsapp('Nandan Kumar'), const Say('Tap send.')]);
      expect(opened.single.path, '/919000000011');
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say('Tap send.')]);
      expect(opened.last.path, '/919876543210', reason: 'he is still Nandan');
    });

    test('a correction with an answer counts from then on', () async {
      saved!.add(contact('Nandan Kumar', '9000000011'));
      MessageTools.source = FakeChats({'Nandan Sai': DateTime.now()});
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say(question)]);
      await turn('no, Nandan Kumar', [whatsapp('Nandan Kumar'), const Say('Tap send.')]);
      await turn('call Nandan', [call('Nandan'), const Say('Tap call.')]);
      expect(opened.last.toString(), 'tel:9000000011');
    });

    test('a name that was heard wrongly is not remembered for someone else', () async {
      await turn('send hi to Zubair', [whatsapp('Zubair', 'hi'), const Say('Nobody like that. Another name?')]);
      await turn('Nandan Sai', [whatsapp('Nandan Sai'), const Say('Tap send.')]);
      expect(opened, hasLength(1), reason: '${ai.sent.last.messages.skip(1)}');
      await turn('send hi to Zubair', [whatsapp('Zubair', 'hi'), const Say('Nobody like that.')]);
      expect(opened, hasLength(1));
    });

    test('when the contact is gone or has another name, she asks again', () async {
      await confirmed();
      saved![1] = contact('Nandan Reddy', '9876543210');
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say('I found Nandan Reddy. Is that the right one? Shall I send "hi"?')]);
      expect(told()['will_do'], contains("I didn't find Nandan, but I found Nandan Reddy. Is that the right one?"));
      expect(opened, isEmpty);
      await turn('yes', [whatsapp('Nandan'), const Say('Tap send.')]);
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say('Tap send.')]);
      expect(opened, hasLength(2));

      saved!.removeAt(1);
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say('Nobody like that.')]);
      expect(told()['error'], contains('Nandan'));
      expect(opened, hasLength(2));
    });

    test('the number the user picked is kept, until they ask for another', () async {
      saved = [
        SavedContact('Nandan Sai', const [SavedNumber('9876543210'), SavedNumber('9123456789'), SavedNumber('040 2345 6789', label: 'home')]),
      ];
      await turn('send hi to Nandan Sai', [whatsapp('Nandan Sai', 'hi'), const Say('The one ending 3210 or 6789?')]);
      await turn('the second one', [whatsapp('Nandan Sai'), const Say('Tap send.')]);
      await turn('send hi to Nandan Sai', [whatsapp('Nandan Sai', 'hi'), const Say('Tap send.')]);
      expect(opened.map((u) => u.path), ['/919123456789', '/919123456789']);
      await turn("call Nandan Sai's home number", [call('Nandan Sai'), const Say('Tap call.')]);
      expect(opened.last.toString(), 'tel:04023456789');
      await turn('send hi to Nandan Sai on his other number', [whatsapp('Nandan Sai', 'hi'), const Say('Which number?')]);
      expect(opened, hasLength(3));
      saved = [contact('Nandan Sai', '9876543210', '9000000099')];
      await turn('send hi to Nandan Sai', [whatsapp('Nandan Sai', 'hi'), const Say('Which number?')]);
      expect(told()['choose'], hasLength(2), reason: 'that number is gone');
    });

    group('told by the user:', () {
      setUp(() => saved!.removeAt(0)); // nobody is saved as Amma

      test('"Amma is Lakshmi" makes "call Amma" work, also after a restart', () async {
        await turn('Amma is Lakshmi', [whoIs('Amma', 'Lakshmi'), const Say("I didn't find Lakshmi, but I found Lakshmi Devi. Is that the right one?")]);
        expect(told()['will_do'], contains("I didn't find Lakshmi, but I found Lakshmi Devi. Is that the right one?"));
        await turn('call Amma', [call('Amma'), const Say('Nobody like that.')]);
        expect(opened, isEmpty, reason: 'not before a yes');

        await turn('Amma is Lakshmi', [whoIs('Amma', 'Lakshmi'), const Say('I found Lakshmi Devi. Is that the right one?')]);
        await turn('yes', [const Say('Okay, Amma is Lakshmi Devi.')]);
        expect('${ai.sent.last.messages.lastWhere((m) => m['role'] == 'system')['content']}', contains('"Amma" is "Lakshmi Devi"'));
        restart();
        for (final (you, who) in [('call Amma', 'Amma'), ('అమ్మకి కాల్ చెయ్', 'అమ్మ'), ('call my Amma', 'Lakshmi Devi')]) {
          opened.clear();
          await turn(you, [call(who), const Say('Tap call.')]);
          expect(opened.single.toString(), 'tel:9000000002', reason: you);
        }
      });

      test('the full name needs no question, and the number never goes to the Brain', () async {
        await turn('Amma is Lakshmi Devi, send her hi', [whoIs('Amma', 'Lakshmi Devi'), whatsapp('Amma', 'hi'), const Say('Tap send.')]);
        expect(opened.single.path, '/919000000002');
        expect('${ai.sent.last.messages}', isNot(contains('9000000002')));
        await turn('who is Amma?', [whoIs('Amma'), const Say('Lakshmi Devi.')]);
        expect(told(), {'Amma': 'Lakshmi Devi'});
      });

      test('when Lakshmi Devi is saved with another name now, she asks about that one, and one yes is enough', () async {
        await turn('Amma is Lakshmi Devi', [whoIs('Amma', 'Lakshmi Devi'), const Say('Okay.')]);
        saved!.last = contact('Home', '9000000002');
        await turn('call Amma', [call('Amma'), const Say("I didn't find Amma, but I found Home. Is that the right one?")]);
        expect(told()['will_do'], contains("I didn't find Amma, but I found Home. Is that the right one?"));
        expect(opened, isEmpty);
        await turn('yes', [call('Home'), const Say('Tap call.')]);
        await turn('call Amma', [call('Amma'), const Say('Tap call.')]);
        expect(opened, hasLength(2));
      });

      test('the Brain cannot make it up', () async {
        await turn('good morning', [whoIs('Amma', 'Lakshmi Devi'), const Say('Good morning.')]);
        expect(told()['error'], isNotNull);
        await turn('what is the time', [whoIs('time', 'Nandan Sai'), const Say('Ten.')]);
        expect(told()['needs_confirmation'], isTrue, reason: 'they never named him');
        expect(store.knownPeople, isEmpty);
      });

      test('someone who is not in the contacts is not remembered', () async {
        await turn('Amma is Zubaida', [whoIs('Amma', 'Zubaida'), const Say('Nobody is saved as Zubaida.')]);
        expect(told()['error'], contains('Zubaida'));
        await turn('Lakshmi Devi', [const Say('Okay.')]);
        await turn('call Amma', [call('Amma'), const Say('Tap call.')]);
        expect(opened, hasLength(1));
      });
    });

    test('"Nandan is someone else now": she asks who, and that one counts', () async {
      saved!.addAll([contact('Nandan Kumar', '9000000011'), contact('Ramesh Babu', '9000000012')]);
      for (final (step, answer, number) in [
        (whoIs('Nandan', null, true), 'Nandan Kumar', '9000000011'),
        (whoIs('Nandan', 'someone else'), 'Ramesh Babu', '9000000012'),
      ]) {
        newUser();
        MessageTools.source = FakeChats({'Nandan Sai': DateTime.now()});
        await confirmed();
        await turn('Nandan is someone else now', [step, const Say('Okay. Who is Nandan now?')]);
        expect(store.knownPeople, isEmpty);
        await turn(answer, [const Say('Okay.')]);
        await turn('call Nandan', [call('Nandan'), const Say('Tap call.')]);
        expect(opened.single.toString(), 'tel:$number');
        opened.clear();
      }
      await turn('Nandan is Nandan Sai now', [whoIs('Nandan', 'Nandan Sai'), const Say('Okay.')]);
      await turn('call Nandan', [call('Nandan'), const Say('Tap call.')]);
      expect(opened.single.toString(), 'tel:9876543210');
    });

    test('"forget who Nandan is": she asks again, also when the Brain takes the other tool', () async {
      for (final step in [whoIs('Nandan', null, true), Say.tool('forget', {'fact': 'who Nandan is'})]) {
        newUser();
        await confirmed();
        await turn('forget that Nandan likes tea', [Say.tool('forget', {'fact': 'Nandan likes tea'}), const Say('I had no such note.')]);
        expect(store.knownPeople, isNotEmpty);
        await turn('forget who Nandan is', [step, const Say('Forgotten.')]);
        expect(told()['forgot'], isNotNull);
        await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say(question)]);
        expect(told()['will_do'], contains(question));
        expect(opened, isEmpty);
        await store.chats.startNew();
      }
    });
  });

  group('numbers:', () {
    test('one number saved with and without +91 is one number, in one contact or two', () async {
      saved = [contact('Nandan Sai', '+91 98765 43210', '098765 43210'), contact('Nandan Sai', '9876543210'), contact('Nandan', '+919876543210')];
      await turn('send hi to Nandan Sai', [whatsapp('Nandan Sai', 'hi'), const Say('Tap send.')]);
      await turn('call Nandan Sai', [call('Nandan Sai'), const Say('Tap call.')]);
      expect(opened, hasLength(2));
    });

    test('a mobile is used for WhatsApp, never a landline', () async {
      saved = [contact('Nandan Sai', '040 2345 6789', '9876543210'), contact('Lab', '040 2345 6780'),
        SavedContact('Office', const [SavedNumber('0863 2345678', label: 'work')])];
      await turn('send hi to Nandan Sai', [whatsapp('Nandan Sai', 'hi'), const Say('Tap send.')]);
      expect(opened.single.path, '/919876543210');
      opened.clear();
      for (final who in ['Lab', 'Office']) {
        await turn('send hi to $who', [whatsapp(who, 'hi'), const Say('Only a landline.')]);
        expect(told()['error'], contains('landline'));
      }
      expect(opened, isEmpty);
    });

    test('a person with two mobiles: she asks which, by its ending', () async {
      saved = [contact('Nandan Sai', '9876543210', '9123456789')];
      await turn('send hi to Nandan', [whatsapp('Nandan', 'hi'), const Say(question)]);
      await turn('yes', [whatsapp('Nandan', 'hi', true), const Say('The one ending 3210 or 6789?')]);
      expect(told()['choose'], ['Nandan Sai (mobile ending 3210)', 'Nandan Sai (mobile ending 6789)']);
      expect(opened, isEmpty);
      await turn('the second one', [whatsapp('Nandan Sai'), const Say('Tap send.')]);
      expect(opened.single.path, '/919123456789');
      expect(opened.single.queryParameters['text'], 'hi');
    });

    test('a number the user gave, or one from the web, still works', () async {
      await turn('call 040 2345 6789', [call('04023456789'), const Say('Tap call.')]);
      await turn('call the nearest hospital', [call('0866 2345678'), const Say('Tap call.')]);
      await turn('call 108', [call('108'), const Say('Tap call.')]);
      expect(opened, hasLength(3));
    });
  });

  group('the finder', () {
    String found(String called, List<String> names) {
      var n = 0;
      return switch (findPerson(called, [for (final name in names) contact(name, '98765432${10 + n++}')])) {
        Exactly(:final person) => '= ${person.name}',
        Close(:final person) => '~ ${person.name}',
        Several(:final people) => people.map((p) => p.name).join(' | '),
        Nobody() => 'nobody',
      };
    }

    const book = ['Amma', 'Nandan Sai', 'Lakshmi Devi', 'కార్తీక్ రెడ్డి', 'प्रिया शर्मा', 'Rahul CSE', 'Saikumar K', 'Dr Anil Rao', 'Anu', 'Venkata Ramana'];

    test('knows a name by a part of it, its sound, or another script', () {
      const cases = {
        'Nandan': '~ Nandan Sai', 'nandan sai': '= Nandan Sai', 'Nandhan': '~ Nandan Sai', 'Nandhan Sai': '~ Nandan Sai',
        'Nanden': '~ Nandan Sai', 'నందన్': '~ Nandan Sai', 'నందన్‌కి': '~ Nandan Sai', 'నందన్కి': '~ Nandan Sai', 'नंदन': '~ Nandan Sai',
        'Nandan Kumar': '~ Nandan Sai', 'Laxmi': '~ Lakshmi Devi', 'లక్ష్మి': '~ Lakshmi Devi', 'लक्ष्मी देवी': '= Lakshmi Devi',
        'Karthik': '~ కార్తీక్ రెడ్డి', 'Karthik Reddy': '= కార్తీక్ రెడ్డి', 'Priya Sharma': '= प्रिया शर्मा', 'Priya': '~ प्रिया शर्मा',
        'Rahul anna': '~ Rahul CSE', "Rahul's number": '~ Rahul CSE', 'my friend Rahul': '~ Rahul CSE', 'Sai Kumar': '~ Saikumar K',
        'Anil sir': '~ Dr Anil Rao', 'అమ్మ': '= Amma', 'Ramana': '~ Venkata Ramana', 'Venkat': '~ Venkata Ramana', //
      };
      for (final MapEntry(:key, :value) in cases.entries) {
        expect(found(key, book), value, reason: key);
      }
    });

    test('is not fooled by short or different names', () {
      for (final name in ['Ana', 'Zubair', 'Suresh', 'Ravi', 'Om', '', 'Harish']) {
        expect(found(name, book), 'nobody', reason: name);
      }
    });

    test('prefers the better match, and first names', () {
      expect(found('Nandan', ['Nandini', 'Chandan', 'Nandan Sai']), '~ Nandan Sai');
      expect(found('Nandan', ['Rajesh Nandan', 'Nandan Sai']), 'Nandan Sai | Rajesh Nandan');
      expect(found('Nandan', ['Nandan Sai', 'Nandan']), '= Nandan');
      expect(found('Sai', ['Saikiran', 'Nandan Sai']), '~ Nandan Sai');
    });
  });
}
