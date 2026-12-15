// The voice tools for Chosen chats and email senders (specs 3 and 4): watch a chat said loosely, ask back
// when unsure, accept an email domain, stop, list, and forget saved messages only after a read-back.
import 'package:anvi/config.dart';
import 'package:anvi/message_tools.dart';
import 'package:anvi/messages.dart';
import 'package:anvi/tools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// Chats seen in notifications and the Chosen chats, kept in memory like the phone's listener keeps them.
class FakeMessageSource implements MessageSource {
  final List<String> seen;
  List<String> chosen;
  var forgotten = 0;
  FakeMessageSource({this.seen = const [], List<String>? chosen}) : chosen = [...?chosen];

  @override
  Future<List<String>> chatsSeen() async => [...seen];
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
}

void main() {
  late FakeMessageSource phone;
  void seen(List<String> chats, {List<String>? chosen}) =>
      MessageTools.source = phone = FakeMessageSource(seen: chats, chosen: chosen);

  test('a chat name said loosely is matched to the chat seen in notifications', () async {
    seen(['CSE-B class 2026', 'College memes', 'Amma']);

    final result = await MessageTools.run('watch_chat', {'who': 'CSE B'});

    expect(phone.chosen, ['CSE-B class 2026']);
    expect(result['watching'], 'CSE-B class 2026');
  });

  test('watching a chat that is already watched keeps a single entry', () async {
    seen(['CSE-B class 2026'], chosen: ['CSE-B class 2026']);

    final result = await MessageTools.run('watch_chat', {'who': 'CSE B'});

    expect(result['watching'], 'CSE-B class 2026');
    expect(phone.chosen, ['CSE-B class 2026']);
  });

  test('when several chats match, Karen asks which one and watches none yet', () async {
    seen(['CSE-B class 2026', 'CSE-B lab batch', 'Amma']);

    final result = await MessageTools.run('watch_chat', {'who': 'CSE B'});

    expect(result['choose'], ['CSE-B class 2026', 'CSE-B lab batch']);
    expect(phone.chosen, isEmpty);
  });

  test('a name that is only close to a chat (a misheard word) is asked back, not watched', () async {
    seen(['College memes', 'Amma']);

    final result = await MessageTools.run('watch_chat', {'who': 'Colege meme'});

    expect(result['choose'], ['College memes']);
    expect(phone.chosen, isEmpty);
  });

  test('an email domain or address is watched as said, even before any email from it was seen', () async {
    seen(['Amma']);

    expect((await MessageTools.run('watch_chat', {'who': 'Amrita.edu'}))['watching'], 'amrita.edu');
    expect((await MessageTools.run('watch_chat', {'who': 'meera@cb.amrita.edu'}))['watching'], 'meera@cb.amrita.edu');
    expect(phone.chosen, ['amrita.edu', 'meera@cb.amrita.edu']);
  });

  test('the user hears which chats are watched, and can stop one by a loose name', () async {
    seen(['CSE-B class 2026', 'College memes'], chosen: ['CSE-B class 2026', 'College memes', 'amrita.edu']);

    final stopped = await MessageTools.run('stop_watching', {'who': 'college meme'});
    final list = await MessageTools.run('watched_chats', {});

    expect(stopped['stopped'], 'College memes');
    expect(list['watching'], ['CSE-B class 2026', 'amrita.edu']);
  });

  test("stopping a chat that isn't watched changes nothing and says what is watched", () async {
    seen([], chosen: ['amrita.edu']);

    final result = await MessageTools.run('stop_watching', {'who': 'Amma'});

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

  test('every chat tool is offered to the Brain, shown with its own status, and runs on the phone', () async {
    final tools = Tools(AnviConfig(), http.Client());
    for (final name in ['watch_chat', 'stop_watching', 'watched_chats', 'forget_messages']) {
      seen(['CSE-B class 2026'], chosen: ['amrita.edu']);

      final result = await tools.run(name, {'who': 'amrita.edu'}, '', 0, '');

      expect(phoneTools.map((t) => t['function']['name']), contains(name));
      expect(toolStatus(name, {}), isNot(contains('PC')), reason: name);
      expect('$result', isNot(contains('error')), reason: '$name: $result');
    }
  });

  test("the user's pick after asking back is watched, even when it is part of another chat's name", () async {
    seen(['CSE-B', 'CSE-B class 2026']);

    final result = await MessageTools.run('watch_chat', {'who': 'cse-b'});

    expect(result['watching'], 'CSE-B');
    expect(phone.chosen, ['CSE-B']);
  });

  test("a chat Karen hasn't seen is read back first, and watched as said once the user agrees", () async {
    seen(['CSE-B class 2026', 'Amma']);

    final asked = await MessageTools.run('watch_chat', {'who': 'Hostel wing 3'});
    expect(asked['needs_confirmation'], isTrue);
    expect(asked['will_do'], contains('Hostel wing 3'));
    expect(phone.chosen, isEmpty);

    final result = await MessageTools.run('watch_chat', {'who': 'Hostel wing 3', 'confirmed': true});
    expect(result['watching'], 'Hostel wing 3');
    expect(phone.chosen, ['Hostel wing 3']);
  });
}
