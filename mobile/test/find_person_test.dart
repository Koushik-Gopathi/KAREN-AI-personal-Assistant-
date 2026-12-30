// Finding the person the user means (spec 4): whole conversations over a made-up contact list, checked by what
// Karen asked, and what was opened and for whom.
import 'dart:convert';

import 'package:anvi/brain.dart';
import 'package:anvi/chats.dart';
import 'package:anvi/diag.dart';
import 'package:anvi/message_guard.dart';
import 'package:anvi/people.dart';
import 'package:anvi/planner.dart';
import 'package:anvi/store.dart';
import 'package:anvi/tools.dart';
import 'package:anvi/triage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scripted_brain.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = Store.instance;
  final realOpen = PhoneActions.open, realContacts = Tools.contacts;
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
    store
      ..brain = 'groq'
      ..planner = Planner()
      ..triage = TriageState()
      ..chats = ChatStore();
    store.protocols.clear();
    ai = ScriptedBrain();
    karen = ai.brain();
  });
  tearDown(() {
    PhoneActions.open = realOpen;
    Tools.contacts = realContacts;
    store.chats = ChatStore();
    store.protocols.clear();
  });

  Say whatsapp(String to, [String? message, bool? confirmed]) =>
      Say.tool('whatsapp_message', {'number': to, 'message': ?message, 'confirmed': ?confirmed});
  Say call(String who) => Say.tool('call_number', {'number': who});
  Say lookUp(String who) => Say.tool('find_contact', {'name': who});

  Future<void> turn(String you, List<Say> steps) {
    ai.script.addAll(steps);
    return say(karen, you);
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
    await turn('text Nandan hi', [Say.tool('send_sms', {'number': 'Nandan', 'message': 'hi'}), const Say(question)]);
    await turn('yes', [Say.tool('send_sms', {'number': 'Nandan', 'confirmed': true}), const Say('Tap send.')]);
    expect(opened.single.scheme, 'sms');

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
      await turn('the second one', [whatsapp('Nandan Sai (mobile ending 6789)', 'hi'), const Say('Tap send.')]);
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
