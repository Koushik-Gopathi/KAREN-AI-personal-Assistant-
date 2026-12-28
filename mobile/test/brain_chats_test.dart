// What Karen remembers: whole conversations through the Brain and the Chat store, with "restart" meaning a
// new Brain and a new store on the same folder.
import 'dart:convert';
import 'dart:io';

import 'package:anvi/brain.dart';
import 'package:anvi/chats.dart';
import 'package:anvi/planner.dart';
import 'package:anvi/planner_tools.dart';
import 'package:anvi/store.dart';
import 'package:anvi/triage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scripted_brain.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const share = MethodChannel('karen/share');
  const message = 'are you coming to the lab tomorrow';
  final store = Store.instance;
  late Directory dir;
  late ScriptedBrain ai;

  Future<Brain> restart() async {
    await store.chats.settled;
    store.chats = ChatStore();
    await store.chats.load(dir);
    return ai.brain();
  }

  String onDisk() => [for (final f in dir.listSync(recursive: true).whereType<File>()) f.readAsStringSync()].join('\n');

  setUp(() {
    dir = Directory.systemTemp.createTempSync('karen_brain_test');
    ai = ScriptedBrain();
    store
      ..brain = 'groq'
      ..planner = Planner()
      ..triage = TriageState();
    PlannerTools.triageBrain = null;
    messenger.setMockMethodCallHandler(share, (call) async => switch (call.method) {
          'notificationStatus' => 'running',
          'activeNotifications' => [
              {'packageName': 'com.whatsapp', 'title': 'Arjun', 'content': message, 'onGoing': false, 'postTime': 1}
            ],
          _ => null,
        });
  });
  tearDown(() async {
    await store.chats.settled;
    store
      ..brain = 'groq'
      ..chats = ChatStore();
    messenger.setMockMethodCallHandler(share, null);
    dir.deleteSync(recursive: true);
  });

  test('"what did I ask before?" works after the app was closed', () async {
    ai.script.add(const Say('Splitting tables to avoid repeats.'));
    await say(await restart(), 'what is normalisation');
    await say(await restart(), 'what did I ask before?');
    expect(ai.sent.last.userSaid, ['what is normalisation', 'what did I ask before?']);
    expect(ai.sent.last.karenSaid, ['Splitting tables to avoid repeats.']);
  });

  test('"new chat" carries nothing over, and the command itself is not kept', () async {
    final brain = await restart();
    await say(brain, 'what is normalisation');
    ai.script.addAll([Say.tool('chats', {'action': 'new'}), const Say('New chat.')]);
    await say(brain, 'start a new chat');
    await say(brain, 'gold rate');
    expect(ai.sent.last.userSaid, ['gold rate']);
    expect(store.chats.list().map((c) => (c.title, c.turns)), [('Gold rate', 1), ('What is normalisation', 1)]);
  });

  test('a question asked together with "new chat" starts the new Chat', () async {
    final brain = await restart();
    await say(brain, 'what is normalisation');
    ai.script.addAll([Say.tool('chats', {'action': 'new'}), const Say('Plants make food from light.')]);
    await say(brain, 'new chat, what is photosynthesis');
    await say(brain, 'and where');
    expect(ai.sent.last.userSaid, ['new chat, what is photosynthesis', 'and where']);
  });

  test('an old Chat opened by voice is carried on', () async {
    final brain = await restart();
    ai.script.add(const Say('Splitting tables.'));
    await say(brain, 'what is normalisation');
    await store.chats.startNew();
    await say(brain, 'gold rate');
    ai.script.addAll([Say.tool('chats', {'action': 'open', 'what': 'normalisation'}), const Say('Opened it.')]);
    await say(brain, 'open my chat about normalisation');
    expect(ai.sent.last.raw, contains('Splitting tables.'));
    await say(brain, 'give an example');
    expect(ai.sent.last.userSaid, ['what is normalisation', 'give an example']);
    expect(store.chats.list().map((c) => c.turns), [2, 1]);
  });

  test('something asked in another Chat is found, and "not found" is said honestly', () async {
    final brain = await restart();
    ai.script.add(const Say('Splitting tables.'));
    await say(brain, 'what is normalisation');
    await store.chats.startNew();
    ai.script.addAll([Say.tool('chats', {'action': 'search', 'what': 'normalisation'}), const Say('You asked.')]);
    await say(brain, 'what did I ask about normalisation');
    final result = jsonDecode('${ai.sent.last.messages.last['content']}') as Map;
    expect(result['found'], hasLength(1), reason: 'not the question being answered now');
    expect(result['found'][0]['you_answered'], 'Splitting tables.');
    ai.script.addAll([Say.tool('chats', {'action': 'search', 'what': 'volcano'}), const Say('No.')]);
    await say(brain, 'did we talk about volcanoes');
    expect('${ai.sent.last.messages.last['content']}', contains('nothing like that'));
  });

  test('a Chat is deleted by voice only after a yes', () async {
    final brain = await restart();
    await say(brain, 'my secret plan');
    ai.script.addAll([Say.tool('chats', {'action': 'delete', 'what': 'this'}), const Say('Delete it?')]);
    await say(brain, 'delete this chat');
    expect(store.chats.list(), hasLength(1));
    ai.script.addAll([Say.tool('chats', {'action': 'delete', 'what': 'this', 'confirmed': true}), const Say('Gone.')]);
    await say(brain, 'yes');
    await store.chats.settled;
    expect(store.chats.list(), isEmpty);
    expect(onDisk(), isNot(contains('secret')));
  });

  group('a long Chat', () {
    final long = 'This is a long answer about the topic. ' * 20;
    Future<Brain> talkALot() async {
      final brain = await restart();
      for (var i = 0; i < 12; i++) {
        ai.script.add(Say(long));
        await say(brain, 'question number $i about databases');
      }
      return brain;
    }

    int tokens(Sent s) => jsonEncode(s.messages).length ~/ 3 + jsonEncode(s.body['tools']).length ~/ 4;

    test('fits the free limit and keeps the newest questions', () async {
      final brain = await talkALot();
      await say(brain, 'what did I ask before?');
      expect(tokens(ai.sent.last), lessThanOrEqualTo(5400));
      expect(ai.sent.last.userSaid, contains('question number 11 about databases'));
      expect(ai.sent.last.userSaid.length, greaterThan(5));
    });

    test('its older part is sent as a short summary, made by free Groq in one call', () async {
      final brain = await talkALot();
      ai.plain = (_) => const Say('The user asked 8 questions about databases.');
      await brain.tidy();
      expect(ai.plainSent, hasLength(1));
      expect(ai.plainSent.single.host, 'api.groq.com');
      expect(ai.plainSent.single.raw, contains('question number 0'));
      final covered = store.chats.open.summed;
      expect(covered, greaterThan(0));

      await say(await restart(), 'what did I ask before?');
      expect(ai.sent.last.system, contains('The user asked 8 questions about databases.'));
      expect(ai.sent.last.userSaid.first, isNot('question number 0 about databases'));
      expect(tokens(ai.sent.last), lessThanOrEqualTo(5400));
      expect(store.chats.open.turns.first.you, 'question number 0 about databases', reason: 'nothing is lost');
    });

    test('a failed summary loses nothing and is tried again', () async {
      final brain = await talkALot();
      ai.plain = (_) => const Say.error(429);
      await brain.tidy();
      expect(store.chats.open.summed, 0);
      ai.plain = (_) => const Say('Databases.');
      await brain.tidy();
      expect(store.chats.open.summary, 'Databases.');
    });

    test('no summary is made while everything fits', () async {
      final brain = await restart();
      await say(brain, 'hello');
      await brain.tidy();
      expect(ai.plainSent, isEmpty);
    });
  });

  test('a stopped answer keeps the question but is not carried on', () async {
    final brain = await restart();
    ai.script.add(const Say('A long story.'));
    await for (final _ in brain.ask('tell me a story')) {
      break; // the user interrupted
    }
    await say(brain, 'what did I ask');
    expect(ai.sent.last.userSaid, ['tell me a story', 'what did I ask']);
    expect(ai.sent.last.karenSaid.single, contains('interrupted'));
  });

  group('words from messages', () {
    Future<Brain> heard() async {
      store.brain = 'openrouter_free';
      final brain = await restart();
      ai.script.addAll([Say.tool('read_notifications'), const Say('Arjun asks: are you coming to the lab tomorrow?')]);
      await say(brain, 'read my notifications');
      return brain;
    }

    test('are used in the same conversation but never saved', () async {
      final brain = await heard();
      await say(brain, 'what did he say again');
      expect(ai.sent.last.karenSaid.first, contains('coming to the lab'));
      await store.chats.settled;
      expect(onDisk(), isNot(contains('coming to the lab')));
      expect(onDisk(), contains('read my notifications'));
    });

    test('are left out when a later answer repeats them, but other answers are kept', () async {
      final brain = await heard();
      ai.script.addAll([const Say('He wrote "are you coming to the lab tomorrow".'), const Say('It is made in leaves.')]);
      await say(brain, 'what did he say again');
      await say(brain, 'where does photosynthesis happen');
      await store.chats.settled;
      expect(onDisk(), isNot(contains('coming to the lab')));
      expect(onDisk(), contains('It is made in leaves.'));
    });

    test('keep the Chat private after a restart, until a new one is started', () async {
      await heard();
      final again = await restart();
      await say(again, 'thanks');
      expect(ai.sent.last.host, 'api.groq.com');
      await store.chats.startNew();
      await say(again, 'hello');
      expect(ai.sent.last.host, 'openrouter.ai');
    });

    test('found again from another Chat, they make that one private too', () async {
      final brain = await heard();
      await store.chats.startNew();
      ai.script.addAll([Say.tool('chats', {'action': 'search', 'what': 'notifications'}), const Say('You asked me to read them.')]);
      await say(brain, 'what did I ask yesterday');
      expect(ai.sent.last.host, 'api.groq.com');
    });

    test('"forget my messages" also clears them from the open conversation', () async {
      final brain = await heard();
      store.chats.forgetLive();
      await say(brain, 'what did he say');
      expect(ai.sent.last.raw, isNot(contains('coming to the lab')));
    });
  });

  group('when something can\'t be saved, she says so:', () {
    const path = MethodChannel('plugins.flutter.io/path_provider');
    late Brain karen;
    setUp(() async {
      messenger.setMockMethodCallHandler(path, (_) async => dir.path);
      store.chats = ChatStore();
      store.memories.clear();
      await store.load();
      karen = ai.brain();
    });
    tearDown(() async {
      await store.settled;
      store.memories.clear();
      messenger.setMockMethodCallHandler(path, null);
    });

    /// A folder where the new file should go: nothing can be written there.
    Directory block(String file) => Directory('${dir.path}/$file.tmp')..createSync();

    test('each time a memory is not kept, until there is room again', () async {
      final full = block('karen_state.json');
      for (final fact in ['likes tea', 'likes milk']) {
        ai.script.addAll([Say.tool('remember', {'fact': fact}), const Say("I'll remember.")]);
        expect(await say(karen, 'remember it $fact'), allOf(startsWith("I'll remember."), contains("couldn't save")));
      }
      ai.script.add(const Say('Hello.'));
      expect(await say(karen, 'hello there'), 'Hello.');

      full.deleteSync();
      ai.script.addAll([Say.tool('remember', {'fact': 'likes coffee'}), const Say("I'll remember.")]);
      expect(await say(karen, 'remember I like coffee'), "I'll remember.");
      store.memories.clear();
      await store.load();
      expect(store.memories.map((m) => m['fact']), ['likes tea', 'likes milk', 'likes coffee']);
    });

    test('a Chat that is not kept, once', () async {
      block('chats/index.json');
      ai.script.addAll(const [Say('One.'), Say('Two.'), Say('Three.')]);
      expect(await say(karen, 'what is one'), 'One.');
      await store.chats.settled;
      expect(await say(karen, 'what is two'), allOf(startsWith('Two.'), contains("couldn't save")));
      await store.chats.settled;
      expect(await say(karen, 'what is three'), 'Three.');
      expect(store.chats.open.turns.map((t) => t.karen), ['One.', 'Two.', 'Three.']);
    });
  });
}
