// The voice tools for Chosen chats and email senders (specs 3 and 4): choose a chat said loosely, ask back
// when unsure, accept an email domain, unchoose, list, and forget Saved messages only after a read-back.
import 'package:anvi/config.dart';
import 'package:anvi/message_tools.dart';
import 'package:anvi/messages.dart';
import 'package:anvi/people.dart';
import 'package:anvi/planner.dart';
import 'package:anvi/store.dart';
import 'package:anvi/tools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// Chats seen in notifications and the Chosen chats, kept in memory like the phone's listener keeps them.
class FakeMessageSource implements MessageSource {
  final List<String> seen;
  List<String> chosen;
  var forgotten = 0;
  List<String>? userNames;
  FakeMessageSource({this.seen = const [], List<String>? chosen}) : chosen = [...?chosen];

  @override
  Future<List<String>> chatsSeen() async => [...seen];
  @override
  Future<List<RecentPerson>> peopleSeen() async => [];
  @override
  Future<List<String>> chosenChats() async => [...chosen];
  @override
  Future<void> setChosenChats(List<String> chats) async => chosen = [...chats];
  @override
  Future<void> forgetMessages() async => forgotten++;
  @override
  Future<List<SavedMessage>> newMessages(int afterId) async => [];
  @override
  Future<ReplyOutcome> sendReply(String replyKey, String text) async => const ReplyOutcome(sent: true);
  @override
  Future<void> setUserNames(List<String> names) async => userNames = [...names];
}

void main() {
  late FakeMessageSource phone;
  void seen(List<String> chats, {List<String>? chosen}) =>
      MessageTools.source = phone = FakeMessageSource(seen: chats, chosen: chosen);

  test('a chat name said loosely is matched to the chat seen in notifications', () async {
    seen(['CSE-B class 2026', 'College memes', 'Amma']);

    final result = await MessageTools.run('choose_chat', {'who': 'CSE B'});

    expect(phone.chosen, ['CSE-B class 2026']);
    expect(result['watching'], 'CSE-B class 2026');
  });

  test('choosing a chat that is already chosen keeps a single entry', () async {
    seen(['CSE-B class 2026'], chosen: ['CSE-B class 2026']);

    final result = await MessageTools.run('choose_chat', {'who': 'CSE B'});

    expect(result['watching'], 'CSE-B class 2026');
    expect(phone.chosen, ['CSE-B class 2026']);
  });

  test('when several chats match, Karen asks which one and chooses none yet', () async {
    seen(['CSE-B class 2026', 'CSE-B lab batch', 'Amma']);

    final result = await MessageTools.run('choose_chat', {'who': 'CSE B'});

    expect(result['choose'], ['CSE-B class 2026', 'CSE-B lab batch']);
    expect(phone.chosen, isEmpty);
  });

  test('a name that is only close to a chat (a misheard word) is asked back, not chosen', () async {
    seen(['College memes', 'Amma']);

    final result = await MessageTools.run('choose_chat', {'who': 'Colege meme'});

    expect(result['choose'], ['College memes']);
    expect(phone.chosen, isEmpty);
  });

  test('an email domain or address is chosen as said, even before any email from it was seen', () async {
    seen(['Amma']);

    expect((await MessageTools.run('choose_chat', {'who': 'Amrita.edu'}))['watching'], 'amrita.edu');
    expect((await MessageTools.run('choose_chat', {'who': 'meera@cb.amrita.edu'}))['watching'], 'meera@cb.amrita.edu');
    expect(phone.chosen, ['amrita.edu', 'meera@cb.amrita.edu']);
  });

  test('the user hears which chats are chosen, and can unchoose one by a loose name after a read-back', () async {
    seen(['CSE-B class 2026', 'College memes'], chosen: ['CSE-B class 2026', 'College memes', 'amrita.edu']);

    final asked = await MessageTools.run('unchoose_chat', {'who': 'college meme'});
    expect(asked['needs_confirmation'], isTrue);
    expect(asked['will_do'], allOf(contains('College memes'), contains('delete')));
    expect(phone.chosen, hasLength(3), reason: 'unchoosing deletes Saved messages, so nothing happens before a yes');

    final stopped = await MessageTools.run('unchoose_chat', {'who': 'college meme', 'confirmed': true});
    final list = await MessageTools.run('chosen_chats', {});

    expect(stopped['stopped'], 'College memes');
    expect(list['watching'], ['CSE-B class 2026', 'amrita.edu']);
  });

  test("unchoosing a chat that isn't chosen changes nothing and says what is chosen", () async {
    seen([], chosen: ['amrita.edu']);

    final result = await MessageTools.run('unchoose_chat', {'who': 'Amma'});

    expect(result['error'], contains('Amma'));
    expect(result['watching'], ['amrita.edu']);
    expect(phone.chosen, ['amrita.edu']);
  });

  test('forgetting saved messages is read back first, and done only after the user agrees', () async {
    seen([], chosen: ['CSE-B class 2026']);

    final asked = await MessageTools.run('forget_messages', {});
    expect(asked['needs_confirmation'], isTrue);
    expect(asked['will_do'], contains('delete every message'));
    expect(phone.forgotten, 0);

    final result = await MessageTools.run('forget_messages', {'confirmed': true});
    expect(result['done'], isNotNull);
    expect(phone.forgotten, 1);
    expect(phone.chosen, ['CSE-B class 2026'], reason: 'forgetting messages keeps the Chosen chats');
  });

  test('forgetting messages also removes every reply Offer, since each holds a message', () async {
    seen([], chosen: ['Arjun']);
    Store.instance.planner = Planner()
      ..addReplyOffer(who: 'Arjun', message: 'Coming to the lab?', draft: 'Yes.', replyKey: 'k', postedAt: DateTime.now());

    Store.instance.contacted.add(RecentPerson('Arjun', DateTime.now(), number: '919000000001'));
    Store.instance.knows('Amma', SavedContact('Lakshmi', const [SavedNumber('9000000002')]));
    addTearDown(Store.instance.knownPeople.clear);
    await MessageTools.run('forget_messages', {'confirmed': true});

    expect(Store.instance.planner.offers, isEmpty);
    expect(Store.instance.contacted, isEmpty, reason: 'nor whom she wrote to for them');
    expect(Store.instance.knownPeople, hasLength(1), reason: 'who Amma is comes from the user, not from a message');
  });

  test("the user tells Karen the names they go by, so Chosen groups' mentions of them are noticed", () async {
    seen([]);

    final result = await MessageTools.run('set_my_names', {'names': 'Koushik, KG'});

    expect(phone.userNames, ['Koushik', 'KG']);
    expect('$result', isNot(contains('error')));
  });

  test('every chat tool is offered to the Brain, shown with its own status, and runs on the phone', () async {
    final tools = Tools(AnviConfig(), http.Client());
    for (final name in ['choose_chat', 'unchoose_chat', 'chosen_chats', 'forget_messages', 'set_my_names']) {
      seen(['CSE-B class 2026'], chosen: ['amrita.edu']);

      final result = await tools.run(name, {'who': 'amrita.edu', 'names': 'Koushik'}, '', 0, '');

      expect(phoneTools.map((t) => t['function']['name']), contains(name));
      expect(toolStatus(name, {}), isNot(contains('PC')), reason: name);
      expect('$result', isNot(contains('error')), reason: '$name: $result');
    }
  });

  test("the user's pick after asking back is chosen, even when it is part of another chat's name", () async {
    seen(['CSE-B', 'CSE-B class 2026']);

    final result = await MessageTools.run('choose_chat', {'who': 'cse-b'});

    expect(result['watching'], 'CSE-B');
    expect(phone.chosen, ['CSE-B']);
  });

  test("a chat Karen hasn't seen is read back first, and chosen as said once the user agrees", () async {
    seen(['CSE-B class 2026', 'Amma']);

    final asked = await MessageTools.run('choose_chat', {'who': 'Hostel wing 3'});
    expect(asked['needs_confirmation'], isTrue);
    expect(asked['will_do'], contains('Hostel wing 3'));
    expect(phone.chosen, isEmpty);

    final result = await MessageTools.run('choose_chat', {'who': 'Hostel wing 3', 'confirmed': true});
    expect(result['watching'], 'Hostel wing 3');
    expect(phone.chosen, ['Hostel wing 3']);
  });
}
