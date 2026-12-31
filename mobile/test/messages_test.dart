// Saved messages (spec 3, #28; spec 4, #29): the channel contract `karen/messages`, read through MessageSource.
import 'package:anvi/messages.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('karen/messages');
  final calls = <MethodCall>[];

  void answer(Object? Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return handler(call);
    });
  }

  setUp(calls.clear);
  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  test('new messages after an id come back as SavedMessages, with or without a reply key', () async {
    answer((_) => [
          {
            'id': 41, 'app': 'whatsapp', 'chat': 'CSE-B class 2026', 'sender': 'Ravi', 'text': 'DBMS exam on 20 Dec',
            'postedAt': DateTime(2026, 12, 15, 9).millisecondsSinceEpoch, 'isGroup': true, 'mentionsUser': false,
          },
          {
            'id': 42, 'app': 'gmail', 'chat': 'meera@amrita.edu', 'sender': 'Prof. Meera', 'text': 'Assignment 3 due 19 Dec',
            'postedAt': DateTime(2026, 12, 15, 9, 5).millisecondsSinceEpoch, 'isGroup': false, 'mentionsUser': false,
            'replyKey': 'k42',
          },
        ]);

    final got = await ChannelMessageSource().newMessages(40);

    expect(calls.single.method, 'newMessages');
    expect(calls.single.arguments, {'afterId': 40});
    expect(got.map((m) => m.id), [41, 42]);
    expect(got.first.chat, 'CSE-B class 2026');
    expect(got.first.isGroup, isTrue);
    expect(got.first.replyKey, isNull);
    expect(got.first.postedAt, DateTime(2026, 12, 15, 9));
    expect(got.last.isEmail, isTrue);
    expect(got.last.replyKey, 'k42');
  });

  test('the people of recent chats come with the time, and anything unreadable is left out', () async {
    answer((call) => call.method == 'peopleSeen'
        ? [{'name': 'Nandan Sai', 'at': DateTime(2026, 12, 30, 9).millisecondsSinceEpoch}, {'name': null, 'at': 1}, 'x']
        : null);
    final seen = await ChannelMessageSource().peopleSeen();
    expect([for (final p in seen) (p.name, p.at, p.isChat)], [('Nandan Sai', DateTime(2026, 12, 30, 9), true)]);
  });

  test('choosing chats, forgetting and sending a reply go through the channel', () async {
    answer((call) => switch (call.method) {
          'chatsSeen' => ['CSE-B class 2026', 'Amma'],
          'chosenChats' => ['Amma'],
          'sendReply' => {'error': 'the notification was cleared'},
          _ => null,
        });
    final source = ChannelMessageSource();

    expect(await source.chatsSeen(), ['CSE-B class 2026', 'Amma']);
    expect(await source.chosenChats(), ['Amma']);
    await source.setChosenChats(['Amma', 'CSE-B class 2026']);
    await source.forgetMessages();
    final sent = await source.sendReply('k7', "I'll be there by 10");

    expect(sent.sent, isFalse);
    expect(sent.error, 'the notification was cleared');
    expect(calls.map((c) => c.method),
        ['chatsSeen', 'chosenChats', 'setChosenChats', 'forgetMessages', 'sendReply']);
    expect(calls[2].arguments, {'chats': ['Amma', 'CSE-B class 2026']});
    expect(calls[4].arguments, {'replyKey': 'k7', 'text': "I'll be there by 10"});
  });
}
