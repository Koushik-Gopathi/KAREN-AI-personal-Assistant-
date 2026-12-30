// Whose words go into a message (issue #42): whole conversations with a scripted Brain that misbehaves on
// purpose, checked by which chats were opened, and with which words.
import 'dart:convert';

import 'package:anvi/brain.dart';
import 'package:anvi/chats.dart';
import 'package:anvi/message_guard.dart';
import 'package:anvi/message_tools.dart';
import 'package:anvi/people.dart';
import 'package:anvi/planner.dart';
import 'package:anvi/planner_tools.dart';
import 'package:anvi/screen.dart';
import 'package:anvi/store.dart';
import 'package:anvi/tools.dart';
import 'package:anvi/triage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'planner_tools_test.dart' show FakePhone;
import 'scripted_brain.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const rahul = '9876543210';
  const herQuestion = 'Sure! What would you like me to say?';
  const draft = 'Start with Flutter and Python, then read our last report.';
  final store = Store.instance;
  final realOpen = PhoneActions.open, realContacts = Tools.contacts;
  late ScriptedBrain ai;
  late Brain karen;
  late List<Uri> opened;
  late FakePhone phone;

  setUp(() {
    opened = [];
    PhoneActions.open = (uri) async {
      opened.add(uri);
      return true;
    };
    Tools.contacts = ({ask = true}) async => [
          for (final (name, number) in [('Arjun', '9000000001'), ('Rahul', rahul), ('Kiran CSE', '9222222221'), ('Kiran ECE', '9222222222')])
            SavedContact(name, [SavedNumber(number)]),
        ];
    MessageTools.source = phone = FakePhone();
    PlannerTools.triageBrain = null;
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

  Say whatsapp(String? message, {String to = 'Rahul', bool? confirmed, bool? empty, String tool = 'whatsapp_message'}) =>
      Say.tool(tool, {'number': to, 'message': ?message, 'confirmed': ?confirmed, 'no_message': ?empty});

  /// The user says [you]; the Brain does [steps].
  Future<void> turn(String you, List<Say> steps) {
    ai.script.addAll(steps);
    return say(karen, you);
  }

  List<String?> typed() => [for (final u in opened) u.queryParameters['text'] ?? u.queryParameters['body']];

  /// What the last tool call was answered with.
  Map told() => jsonDecode('${ai.sent.last.messages.last['content']}') as Map;

  group('nothing to say yet', () {
    test('"reply to my friend": her own question is never typed in, and nothing opens', () async {
      await turn("reply to my friend's message", [whatsapp(herQuestion), const Say(herQuestion)]);
      expect(opened, isEmpty);
      expect(told()['will_do'], endsWith('Do you mean Rahul?'), reason: 'the user named nobody, and her words are not in it');
    });

    test('no message at all: she asks', () async {
      await turn('WhatsApp Rahul', [whatsapp(null), const Say('What should I say?')]);
      expect(opened, isEmpty);
      expect(told()['ask_user'], isNotNull);
    });

    test("the user's request itself is not the message", () async {
      await turn("reply to my friend's message", [whatsapp("reply to my friend's message"), const Say('What?')]);
      expect(opened, isEmpty);
      expect(told()['will_do'], endsWith('Do you mean Rahul?'));
    });

    test('she cannot try again with made-up words in the same turn', () async {
      await turn('WhatsApp Rahul', [whatsapp(null), whatsapp('Hello Rahul, how are you?'), const Say('What should I say?')]);
      expect(opened, isEmpty);
      expect(told()['ask_user'], isNotNull);
    });

    test('the answer to her question opens the chat with just the message', () async {
      await turn('WhatsApp Rahul', [whatsapp(null), const Say('What should I say?')]);
      await turn("say I'll be there at 10", [whatsapp("I'll be there at 10."), const Say('Tap send.')]);
      expect(typed(), ["I'll be there at 10."]);
    });
  });

  group('nobody asked for a message', () {
    // what happened on the phone: an old "reply to my friend" in the Chat, then "hello" to wake her
    Future<void> earlier() => turn('reply to Rahul', [whatsapp(null), const Say('What should I say?')]);
    late DateTime clock;
    setUp(() => MessageGuard.now = () => clock = clock.add(const Duration(seconds: 1)));
    setUp(() => clock = DateTime(2026, 12, 27, 20));
    tearDown(() => MessageGuard.now = DateTime.now);

    for (final hello in ['Hello', 'hi', 'hii', 'Hey Karen', 'hello there', 'Namaste']) {
      test('"$hello" only gets a greeting back: the Brain is given no tools at all', () async {
        await earlier();
        clock = clock.add(const Duration(minutes: 10));
        ai.sent.clear();
        await turn(hello, [const Say('Hello! How can I help?')]);
        expect(ai.sent.single.body['tools'], isNull);
        expect(opened, isEmpty);
      });
    }

    test('"hello" said as a message by the Brain opens nothing, in any words around it', () async {
      for (final said in ['hello, how are you?', 'Karen are you there', 'good morning', 'I am coming home', 'what is the time?']) {
        await turn(said, [whatsapp(said), const Say('Hello!')]);
        expect(opened, isEmpty, reason: said);
        expect(told()['error'], contains('did not ask'), reason: said);
      }
    });

    test('a greeting right after her question may be the answer, so it is read back', () async {
      await earlier();
      await turn('hi', [whatsapp('hi'), const Say('For Rahul: hi. Open it?')]);
      expect(opened, isEmpty);
      expect(told()['needs_confirmation'], isTrue);
      await turn('yes', [whatsapp(null, confirmed: true), const Say('Tap send.')]);
      expect(typed(), ['hi']);
    });

    test('her question and a message she read out are forgotten after a few minutes', () async {
      await earlier();
      clock = clock.add(const Duration(minutes: 10));
      await turn("I'll be there at 10", [whatsapp("I'll be there at 10"), const Say('Okay.')]);
      expect(opened, isEmpty);
      await turn('tell Rahul what to learn', [whatsapp(draft), const Say("I'd say: '$draft' Okay?")]);
      clock = clock.add(const Duration(minutes: 10));
      await turn('yes', [whatsapp(null, confirmed: true), const Say('Okay.')]);
      expect(opened, isEmpty);
    });

    test('a person the user did not name is read out first, with who it is for', () async {
      await turn("tell my friend I'm coming", [whatsapp("I'm coming"), const Say("Do you mean Rahul? Shall I send: I'm coming?")]);
      expect(opened, isEmpty);
      expect(told()['will_do'], contains('Rahul'));
      await turn('yes', [whatsapp(null, confirmed: true), const Say('Tap send.')]);
      expect(typed(), ["I'm coming"]);
    });

    test('a waiting reply Offer is not sent by a greeting either', () async {
      store.planner.addReplyOffer(who: 'Arjun', message: 'Are you coming?', draft: "Yes, I'll be there.", replyKey: 'k',
          postedAt: DateTime.now(), chat: 'Arjun', isGroup: false);
      final id = store.planner.waiting().single.id;
      await turn('anything for me?', [Say.tool('offers_waiting'), const Say("I'd say: 'Yes, I'll be there.' Send it?")]);
      for (final said in ['hello, how are you?', 'what is the time?']) {
        await turn(said, [Say.tool('answer_offer', {'id': id, 'decision': 'yes'}), const Say("I'd say: 'Yes, I'll be there.' Send it?")]);
        expect(phone.sent, isEmpty, reason: said);
      }
    });
  });

  test("the user's own words open the chat at once", () async {
    await turn("WhatsApp Rahul I'm running late", [whatsapp("I'm running late."), const Say('Tap send.')]);
    expect(typed(), ["I'm running late."]);
    expect(opened.single.host, 'wa.me');
  });

  test('words said before the contact was settled still count', () async {
    await turn("WhatsApp Kiran I'm running late", [whatsapp("I'm running late", to: 'Kiran'), const Say('Which Kiran?')]);
    expect(told()['choose'], ['Kiran CSE', 'Kiran ECE']);
    expect(opened, isEmpty);
    await turn('the second one', [whatsapp("I'm running late", to: 'Kiran ECE'), const Say("Do you mean Kiran ECE? Shall I send: I'm running late?")]);
    expect(opened, isEmpty, reason: 'the Brain picked the person, so she asks');
    await turn('yes', [whatsapp(null, to: 'Kiran ECE', confirmed: true), const Say('Tap send.')]);
    expect(typed(), ["I'm running late"]);
    expect(opened.single.path, '/919222222222');
  });

  test('a saved protocol is in the words the user saved', () async {
    store.saveProtocol('home time', ["WhatsApp $rahul I'm on my way home"]);
    await turn('home time',
        [Say.tool('run_protocol', {'name': 'home time'}), whatsapp("I'm on my way home", to: rahul), const Say('Done.')]);
    expect(typed(), ["I'm on my way home"]);
  });

  test('"just open the chat" opens it empty, but only when the user asked for that', () async {
    await turn("just open Rahul's chat", [whatsapp(null, empty: true), const Say('Opened.')]);
    expect(opened.single.queryParameters, isEmpty);
    opened.clear();
    await turn('reply to Rahul', [whatsapp(null, empty: true), const Say('What should I say?')]);
    expect(opened, isEmpty);
  });

  group('words Karen wrote', () {
    Future<void> offered() =>
        turn('tell Rahul what to learn for our project', [whatsapp(draft), const Say("I'd say: '$draft' Shall I open it?")]);

    test('are read out first, and open after a yes exactly as they were read', () async {
      await offered();
      expect(opened, isEmpty);
      expect(told()['needs_confirmation'], isTrue);
      expect(told()['will_do'], contains(draft));
      await turn('yes', [whatsapp(null, confirmed: true), const Say('Tap send.')]);
      expect(typed(), [draft]);
    });

    test('also open when the Brain repeats them after the yes', () async {
      await offered();
      await turn('yes send it', [whatsapp(draft.toLowerCase(), confirmed: true), const Say('Tap send.')]);
      expect(typed(), [draft]);
    });

    test('do not open when the Brain says yes for the user', () async {
      await turn('tell Rahul what to learn for our project',
          [whatsapp(draft), whatsapp(draft, confirmed: true), whatsapp(null, confirmed: true), const Say('Opening.')]);
      expect(opened, isEmpty);
    });

    test('do not open after a no, or anything that is not a yes', () async {
      for (final answer in ["no, don't", 'wait', 'what is the time?', 'yes but change the last part']) {
        await offered();
        await turn(answer, [whatsapp(null, confirmed: true), const Say('Okay.')]);
        expect(opened, isEmpty, reason: answer);
      }
    });

    test('do not open for another person, or with other words, after the yes', () async {
      await offered();
      await turn('yes', [whatsapp(draft, to: '9123456789', confirmed: true), const Say('Okay.')]);
      expect(opened, isEmpty);
      await offered();
      await turn('yes', [whatsapp('Learn whatever you like, I do not care.', confirmed: true), const Say('Okay.')]);
      expect(opened, isEmpty);
      expect(told()['needs_confirmation'], isTrue);
    });

    test('are read out again when she had not really read them', () async {
      await turn('tell Rahul what to learn for our project', [whatsapp(draft), const Say('Shall I send that?')]);
      await turn('yes', [whatsapp(null, confirmed: true), const Say("It says: '$draft' Okay?")]);
      expect(opened, isEmpty);
      await turn('yes', [whatsapp(null, confirmed: true), const Say('Tap send.')]);
      expect(typed(), [draft]);
    });

    test('are read out again after a change', () async {
      await offered();
      const other = 'Learn Flutter first; I can help you on Sunday evening.';
      await turn('make it shorter and offer help', [whatsapp(other), const Say("Now: '$other' Okay?")]);
      expect(opened, isEmpty);
      await turn('okay', [whatsapp(null, confirmed: true), const Say('Tap send.')]);
      expect(typed(), [other]);
    });

    test('are forgotten once the user moves on, or starts a new Chat', () async {
      await offered();
      await turn('what is the time', [const Say('Ten.')]);
      await turn('yes', [whatsapp(null, confirmed: true), const Say('What should I say?')]);
      expect(opened, isEmpty);
      await offered();
      await store.chats.startNew();
      await turn('yes', [whatsapp(null, confirmed: true), const Say('Hm?')]);
      expect(opened, isEmpty);
    });
  });

  test('SMS follows the same rules', () async {
    await turn('text Rahul', [whatsapp(herQuestion, tool: 'send_sms'), const Say(herQuestion)]);
    expect(opened, isEmpty);
    await turn("say I'm coming", [whatsapp("I'm coming", tool: 'send_sms'), const Say('Tap send.')]);
    expect(opened.single.scheme, 'sms');
    expect(typed(), ["I'm coming"]);
  });

  test('a link is no way around it', () async {
    for (final url in ['https://wa.me/919876543210?text=$herQuestion', 'wa.me/919876543210?text=hi',
      'https://api.whatsapp.com/send?phone=919876543210&text=hi', 'whatsapp://send?text=hi', 'sms:9876543210?body=hi',
      'smsto:9876543210?body=hi']) {
      await turn('reply to my friend', [Say.tool('open_link', {'url': url}), const Say(herQuestion)]);
      expect(opened, isEmpty, reason: url);
      expect(told()['error'], contains('whatsapp_message'));
    }
    await turn('open flutter.dev', [Say.tool('open_link', {'url': 'flutter.dev/docs?text=hi'}), const Say('Opened.')]);
    expect(opened.single.host, 'flutter.dev');
    await turn('join the group', [Say.tool('open_link', {'url': 'https://chat.whatsapp.com/AbC'}), const Say('Opened.')]);
    expect(opened.last.host, 'chat.whatsapp.com', reason: 'an invite is not a message');
  });

  test("so does a request from Karen's icon", () async {
    ai.script.addAll([whatsapp(herQuestion), const Say(herQuestion)]);
    await karen.ask('reply to him', screen: Future.value(const ScreenText('a chat'))).drain<void>();
    expect(opened, isEmpty);
  });

  group('reply Offers', () {
    setUp(() => store.planner.addReplyOffer(who: 'Arjun', message: 'Are you coming to the lab?', draft: "Yes, I'll be there.",
        replyKey: 'k', postedAt: DateTime.now(), chat: 'Arjun', isGroup: false));
    int id() => store.planner.waiting().single.id;
    Say yes([Map<String, dynamic> more = const {}]) => Say.tool('answer_offer', {'id': id(), 'decision': 'yes', ...more});
    const read = "Arjun asked if you're coming. I'd say: 'Yes, I'll be there.' Send it?";

    test("are sent after the user's yes, also when the Brain had to look them up again", () async {
      await turn('anything for me?', [Say.tool('offers_waiting'), const Say(read)]);
      await turn('send', [Say.tool('offers_waiting'), yes(), const Say('Sent.')]);
      expect(phone.sent, [('k', "Yes, I'll be there.")]);
    });

    test('are not sent when the Brain says yes for the user', () async {
      await turn('anything for me?', [Say.tool('offers_waiting'), yes(), const Say(read)]);
      expect(phone.sent, isEmpty);
      await turn('say I am sick today', [yes({'draft': 'I am sick today.'}), yes({'draft': 'I am sick today.', 'confirmed': true}),
        const Say("So: 'I am sick today.' Send it?")]);
      expect(phone.sent, isEmpty);
      await turn('yes', [yes({'draft': 'I am sick today.', 'confirmed': true}), const Say('Sent.')]);
      expect(phone.sent, [('k', 'I am sick today.')]);
    });

    test("never take Karen's own question as the reply", () async {
      await turn('anything for me?', [Say.tool('offers_waiting'), const Say(read)]);
      await turn('change it', [yes({'draft': 'What would you like me to say?'}), const Say('What should I say?')]);
      expect(told()['ask_user'], isNotNull);
      expect(phone.sent, isEmpty);
    });

    test('"reply to Arjun" uses the waiting Offer instead of opening WhatsApp', () async {
      await turn('reply to Arjun', [whatsapp('Yes I will', to: 'Arjun'), const Say(read)]);
      expect(opened, isEmpty);
      expect(told()['reply_offer_waiting'], id());
    });

    test('one that can no longer be sent opens the chat after a yes, without reading it all again', () async {
      phone.replyGone = true;
      await turn('anything for me?', [Say.tool('offers_waiting'), const Say(read)]);
      await turn('send', [yes(), const Say('It was cleared. Shall I open the chat with it?')]);
      await turn('yes', [whatsapp("Yes, I'll be there.", to: 'Arjun'), const Say('Tap send.')]);
      expect(typed(), ["Yes, I'll be there."]);
    });
  });

  test("whose words: the user's own, with small tidying", () {
    const own = [
      ("whatsapp rahul i'm running late", "I'm running late."),
      ('tell him i am late', "I'm late"),
      ('tell her she can come tomorrow', 'You can come tomorrow.'),
      ('say hi to Rahul', 'Hi!'),
      ('ok', 'Ok'),
      ('coming', 'Coming'),
      ('message amma I reached saftely', 'I reached safely.'),
      ('tell him not to wait', "Don't wait"),
      ('రాహుల్ కి చెప్పు నేను వస్తున్నాను', 'నేను వస్తున్నాను'),
      ('राहुल को बोलो मैं आ रहा हूँ', 'मैं आ रहा हूँ।'),
    ];
    const hers = [
      ('reply to my friend', herQuestion),
      ("tell him I'm coming", "I'm not coming"),
      ("tell him I'm not coming", "I'm coming"),
      ('tell him I will pay 500', 'I will pay 5000'),
      ('tell him what to learn', draft),
      ('నేను వస్తున్నాను అని చెప్పు', "I'm coming"),
      ('tell him he owes me', 'I owe you money'),
      ('reply to my friend', 'you to me'),
    ];
    expect([for (final (you, m) in own) if (!isUsersOwn(m, you)) m], isEmpty);
    expect([for (final (you, m) in hers) if (isUsersOwn(m, you)) m], isEmpty);
  });

  test('questions to the user are recognised, and questions to a friend are not', () {
    for (final q in [herQuestion, 'What should I say?', 'What do you want me to write to Rahul?', 'What message should I send?',
      'Sure, what would you like to say to him?', 'Shall I send it?']) {
      expect(isQuestionToUser(q), isTrue, reason: q);
    }
    for (final q in ['What time should I come?', 'Shall I bring the record?', 'What did sir say?', 'Can you send me the notes?']) {
      expect(isQuestionToUser(q), isFalse, reason: q);
    }
  });
}
