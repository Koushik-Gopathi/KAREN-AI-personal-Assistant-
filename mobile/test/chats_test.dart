// Chats kept on the phone: carried on after a restart, opened again, searched and deleted for good.
import 'dart:convert';
import 'dart:io';

import 'package:anvi/chats.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  var clock = DateTime(2026, 12, 19, 10);
  setUp(() {
    dir = Directory.systemTemp.createTempSync('karen_chats_test');
    clock = DateTime(2026, 12, 19, 10);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<ChatStore> start({List<Object?> oldHistory = const []}) async {
    final store = ChatStore(now: () => clock);
    await store.load(dir, oldHistory: oldHistory);
    return store;
  }

  Future<Chat> talk(ChatStore store, String you, String karen, {bool private = false}) async {
    final chat = store.open;
    chat.turns.add(Turn(at: clock, you: you, karen: karen));
    if (private) chat.private = true;
    await store.save(chat);
    clock = clock.add(const Duration(minutes: 1));
    return chat;
  }

  String onDisk() => [
        for (final f in dir.listSync(recursive: true).whereType<File>()) f.readAsStringSync(),
      ].join('\n');

  test('the last Chat is still open after a restart', () async {
    await talk(await start(), 'what is normalisation', 'Splitting tables.');
    final again = await start();
    expect(again.open.turns.single.you, 'what is normalisation');
    expect(again.open.turns.single.karen, 'Splitting tables.');
    expect(again.open.turns.single.at, DateTime(2026, 12, 19, 10));
  });

  test('a new Chat is empty, stays empty after a restart, and keeps the old one', () async {
    final store = await start();
    await talk(store, 'what is normalisation', 'Splitting tables.');
    await store.startNew();
    expect(store.open.turns, isEmpty);
    final again = await start();
    expect(again.open.turns, isEmpty);
    expect(again.list().single.title, 'What is normalisation');
  });

  test('starting a new Chat twice leaves no empty Chats behind', () async {
    final store = await start();
    await store.startNew();
    await store.startNew();
    expect(store.list(), isEmpty);
  });

  test('Chats are listed newest first, and titled by their first question', () async {
    final store = await start();
    await talk(store, 'karen, what is normalisation in databases and why do people use it so much today', 'x');
    await store.startNew();
    await talk(store, 'gold rate', 'y');
    expect(store.list().map((c) => c.title),
        ['Gold rate', 'What is normalisation in databases and why do…']);
  });

  test('an old Chat can be opened and carried on', () async {
    final store = await start();
    final dbms = await talk(store, 'what is normalisation', 'Splitting tables.');
    await store.startNew();
    await talk(store, 'gold rate', 'y');
    expect(await store.openChat(dbms.id), isTrue);
    await talk(store, 'give an example', 'Students and marks.');
    final again = await start();
    expect(again.open.turns.map((t) => t.you), ['what is normalisation', 'give an example']);
    expect(again.list(), hasLength(2));
    expect(again.list().first.id, dbms.id);
  });

  test('a deleted Chat is gone for good, even if an answer was still on its way', () async {
    final store = await start();
    final chat = await talk(store, 'my secret plan', 'ok');
    chat.summary = 'secret summary';
    await store.save(chat);
    await store.delete(chat.id);
    expect(store.open.turns, isEmpty);
    await store.save(chat);
    expect(onDisk(), isNot(contains('secret')));
    expect((await start()).list(), isEmpty);
  });

  test('clearing leaves nothing behind', () async {
    final store = await start();
    await talk(store, 'secret one', 'ok');
    await store.startNew();
    await talk(store, 'secret two', 'ok');
    await store.clear();
    expect(onDisk(), isNot(contains('secret')));
    expect(store.list(), isEmpty);
    expect(store.open.turns, isEmpty);
  });

  test('search finds older questions in any Chat, newest first', () async {
    final store = await start();
    await talk(store, 'what is normalisation', 'Splitting tables.');
    await store.startNew();
    clock = DateTime(2026, 12, 20, 9);
    await talk(store, 'third normal form and normalisation', 'No transitive dependencies.');
    await talk(store, 'gold rate', '₹15,458');
    expect((await store.search('normalisation')).map((m) => m.turn.you),
        ['third normal form and normalisation', 'what is normalisation']);
    expect((await store.search('normalisation', day: DateTime(2026, 12, 19))).single.turn.you, 'what is normalisation');
    expect((await store.search('', day: DateTime(2026, 12, 20))), hasLength(2));
    expect(await store.search('photosynthesis'), isEmpty);
  });

  test('a Chat is found by what it is about', () async {
    final store = await start();
    await talk(store, 'what is normalisation in DBMS', 'x');
    await store.startNew();
    await talk(store, 'dbms exam tips', 'x');
    await store.startNew();
    await talk(store, 'gold rate', 'the DBMS of gold');
    expect((await store.about('my chat about gold')).map((c) => c.title), ['Gold rate']);
    expect((await store.about('dbms')), hasLength(2), reason: 'titles win over words inside a Chat');
    expect((await store.about('transitive')), isEmpty);
  });

  test('a private Chat stays private after a restart', () async {
    await talk(await start(), 'explain this', 'It is an offer letter.', private: true);
    final again = await start();
    expect(again.open.private, isTrue);
    expect((await again.search('offer letter')).single.private, isTrue);
  });

  test('words from messages are used while the app is open but never saved', () async {
    final store = await start();
    final turn = Turn(at: clock, you: 'anything for me?', karen: 'Read you your messages.')
      ..live = 'Arjun asks if you are coming to the lab';
    store.open.turns.add(turn);
    await store.save(store.open);
    expect(store.open.turns.single.forBrain, contains('Arjun'));
    expect(onDisk(), isNot(contains('Arjun')));
    expect((await start()).open.turns.single.forBrain, isNot(contains('Arjun')));
  });

  group('history from before Chats', () {
    Map<String, Object?> old(DateTime at, String you, {List<String> steps = const []}) =>
        {'at': at.millisecondsSinceEpoch, 'you': you, 'karen': 'answer to $you', 'steps': steps};

    test('becomes one Chat a day, with the last day open', () async {
      final store = await start(oldHistory: [
        old(DateTime(2026, 12, 17, 9), 'one'),
        old(DateTime(2026, 12, 17, 21), 'two', steps: ['checking the weather']),
        old(DateTime(2026, 12, 18, 9), 'three'),
      ]);
      expect(store.list().map((c) => c.turns), [1, 2]);
      expect(store.open.turns.single.you, 'three');
      final first = await store.read(store.list().last.id);
      expect(first!.turns.last.steps, ['checking the weather']);
      expect(first.private, isFalse);
    });

    test('skips damaged entries and keeps the rest', () async {
      final store = await start(oldHistory: ['nonsense', null, {'you': 5}, old(DateTime(2026, 12, 18), 'kept')]);
      expect(store.open.turns.single.you, 'kept');
    });

    test('is private where Karen had read messages aloud', () async {
      final store = await start(oldHistory: [old(DateTime(2026, 12, 18), 'read them', steps: ['reading notifications'])]);
      expect(store.open.private, isTrue);
    });
  });

  test('a damaged index is rebuilt from the Chats', () async {
    final store = await start();
    await talk(store, 'what is normalisation', 'x');
    await store.startNew();
    await talk(store, 'gold rate', 'y');
    File('${dir.path}/chats/index.json').writeAsStringSync('{broken');
    final again = await start();
    expect(again.list().map((c) => c.title), ['Gold rate', 'What is normalisation']);
    expect(again.open.turns.single.you, 'gold rate');
  });

  test('a damaged Chat does not stop the others', () async {
    final store = await start();
    final bad = await talk(store, 'one', 'x');
    await store.startNew();
    await talk(store, 'two', 'y');
    for (final end in ['', '.bak']) {
      File('${dir.path}/chats/${bad.id}.json$end').writeAsStringSync('{broken$end');
    }
    final again = await start();
    expect(await again.openChat(bad.id), isFalse);
    expect(again.open.turns.single.you, 'two');
    expect(await again.search('two'), hasLength(1));
    expect(onDisk(), allOf(contains('{broken\n'), contains('{broken.bak')), reason: 'set aside, not lost');
  });

  test('a damaged Chat is set aside and opened from its copy', () async {
    final chat = await talk(await start(), 'one', 'x');
    File('${dir.path}/chats/${chat.id}.json').writeAsStringSync('{broken');
    final again = await start();
    expect(again.open.turns.single.you, 'one');
    await talk(again, 'two', 'y');
    expect((await start()).open.turns.map((t) => t.you), ['one', 'two']);
    expect(onDisk(), contains('{broken'));
  });

  test('one bad turn does not drop the others', () async {
    final store = await start();
    await talk(store, 'one', 'x');
    await talk(store, 'two', 'y');
    final chat = await talk(store, 'three', 'z')
      ..summary = 'asked one and two'
      ..summed = 2;
    await store.save(chat);
    final file = File('${dir.path}/chats/${chat.id}.json');
    final json = jsonDecode(file.readAsStringSync()) as Map;
    (json['turns'] as List)[0] = {'at': 'then', 'you': 'one'};
    final words = jsonEncode(json);
    file.writeAsStringSync(words);
    final again = await start();
    expect(again.open.turns.map((t) => t.you), ['two', 'three']);
    expect(again.open.summed, 1, reason: 'three is not in the summary');
    await talk(again, 'four', 'w');
    expect(onDisk(), contains(words));
  });

  test('deleting takes the copy and what was set aside too', () async {
    var store = await start();
    final one = await talk(store, 'secret one', 'x');
    await store.startNew();
    await talk(store, 'secret two', 'y');
    File('${dir.path}/chats/${one.id}.json').writeAsStringSync('{"broken": "secret one"');
    store = await start();
    expect(await store.openChat(one.id), isTrue);
    await store.delete(one.id);
    expect(onDisk(), allOf(isNot(contains('secret one')), contains('secret two')));
    File('${dir.path}/chats/77.json').writeAsStringSync('"secret three'); // not in the list
    await store.clear();
    expect(onDisk(), isNot(contains('secret')));
  });

  test('saves that overlap all reach the disk', () async {
    final store = await start();
    final chat = store.open;
    final saves = <Future<void>>[];
    for (var i = 0; i < 20; i++) {
      chat.turns.add(Turn(at: clock, you: 'q$i', karen: 'a$i'));
      saves.add(store.save(chat));
    }
    await Future.wait(saves);
    expect((await start()).open.turns, hasLength(20));
    expect(jsonDecode(File('${dir.path}/chats/${chat.id}.json').readAsStringSync()), isA<Map>());
  });

  group('what is sent to the Brain', () {
    Chat chat(List<(String, String)> turns, {String summary = '', int summed = 0}) => Chat('1')
      ..summary = summary
      ..summed = summed
      ..turns.addAll([for (final (y, k) in turns) Turn(at: clock, you: y, karen: k)]);
    List<String> said(ChatContext c) => [for (final m in c.messages) '${m['role'] == 'user' ? 'U' : 'K'}:${m['content']}'];

    test('everything, when it fits', () {
      final c = ChatContext.of(chat([('a', 'b'), ('c', 'd')]), 'e', room: 2000);
      expect(said(c), ['U:a', 'K:b', 'U:c', 'K:d', 'U:e']);
      expect(c.leftOut, 0);
    });

    test("Karen's long older answers are shortened before any question is dropped", () {
      final long = 'word ' * 200;
      final c = ChatContext.of(chat([('first', long), ('second', long), ('third', long)]), 'what did I ask before?',
          room: 2200);
      expect(said(c).where((s) => s.startsWith('U:')), ['U:first', 'U:second', 'U:third', 'U:what did I ask before?']);
      expect(jsonEncode(c.messages).length, lessThan(2400));
    });

    test('oldest questions go last, and are counted as left out', () {
      final c = ChatContext.of(chat([for (var i = 0; i < 40; i++) ('question number $i', 'answer $i')]), 'now', room: 600);
      final said0 = said(c);
      expect(said0, contains('U:question number 39'));
      expect(said0, isNot(contains('U:question number 0')));
      expect(c.leftOut, greaterThan(0));
    });

    test('what the summary covers is not sent again', () {
      final c = ChatContext.of(chat([('old', 'x'), ('new', 'y')], summary: 'Asked about old.', summed: 1), 'z', room: 2000);
      expect(said(c), ['U:new', 'K:y', 'U:z']);
    });

    test('the question being asked is always there', () {
      expect(said(ChatContext.of(chat([('a', 'b')]), 'q', room: 0)), ['U:q']);
    });

    test('code in older answers is left out', () {
      const code = 'Here.\n```python a.py\nprint(1)\n```';
      final c = ChatContext.of(chat([('write code', code), ('thanks', code)]), 'q', room: 2000);
      expect(said(c)[1], 'K:Here.\n[code omitted]');
      expect(said(c)[3], contains('print(1)'), reason: 'the last answer is sent whole');
    });

    test('an interrupted answer is marked, so it is not carried on', () {
      final one = chat([])..turns.add(Turn(at: clock, you: 'a', karen: '', interrupted: true));
      expect(said(ChatContext.of(one, 'b', room: 2000))[1], contains('interrupted'));
    });
  });
}
