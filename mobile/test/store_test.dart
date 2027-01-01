// Settings kept on the phone: background listening is off unless the user chose it.
import 'dart:convert';
import 'dart:io';

import 'package:anvi/chats.dart';
import 'package:anvi/message_tools.dart';
import 'package:anvi/people.dart';
import 'package:anvi/planner.dart';
import 'package:anvi/store.dart';
import 'package:anvi/triage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'message_tools_test.dart' show FakeMessageSource;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  final store = Store.instance;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('karen_store_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    store.backgroundListening = false;
  });
  void empty() => store
    ..memories.clear()
    ..knownPeople.clear()
    ..protocols.clear()
    ..planner = Planner()
    ..triage = TriageState()
    ..chats = ChatStore();
  tearDown(() {
    empty();
    dir.deleteSync(recursive: true);
  });

  File state() => File('${dir.path}/karen_state.json');
  List<Object?> facts() => [for (final m in store.memories) m['fact']];

  /// Everything in Karen's folder, as it is on the phone.
  List<String> onDisk() =>
      [for (final f in dir.listSync(recursive: true).whereType<File>()) f.readAsStringSync()];

  /// Karen is closed and opened again: only what is on the phone is left.
  Future<void> restart() async {
    empty();
    await store.load();
  }

  test('"on" saved as the old default is turned off once; other settings stay', () async {
    File('${dir.path}/karen_state.json').writeAsStringSync(jsonEncode({
      'settings': {'background_listening': true, 'wake_word': 'Jarvis'}
    }));
    await store.load();
    expect(store.backgroundListening, isFalse);
    expect(store.wakeWord, 'Jarvis');
    store.wakeWord = 'Karen';
  });

  test('chat history from an older version moves into Chats, once', () async {
    final state = File('${dir.path}/karen_state.json')
      ..writeAsStringSync(jsonEncode({
        'memories': [{'fact': 'likes tea', 'added': 'today'}],
        'history': [{'at': DateTime(2026, 12, 18, 9).millisecondsSinceEpoch, 'you': 'gold rate', 'karen': '₹15,458', 'steps': []}],
      }));
    store.chats = ChatStore();
    await store.load();
    await store.save();
    expect(store.chats.open.turns.single.you, 'gold rate');
    expect(state.readAsStringSync(), isNot(contains('gold rate')));
    store.chats = ChatStore();
    store.memories.clear();
    await store.load();
    expect(store.chats.list(), hasLength(1));
    expect(store.memories, hasLength(1));
    store.memories.clear();
    store.chats = ChatStore();
  });

  test('history that cannot be moved is kept for next time', () async {
    final state = File('${dir.path}/karen_state.json')
      ..writeAsStringSync(jsonEncode({
        'history': [{'at': 1, 'you': 'gold rate', 'karen': 'x', 'steps': []}],
      }));
    File('${dir.path}/chats').writeAsStringSync('in the way'); // no folder can be made here
    store.chats = ChatStore();
    await store.load();
    await store.save();
    expect(state.readAsStringSync(), contains('gold rate'));
    store.chats = ChatStore();
  });

  test('turning it on is remembered', () async {
    await store.load();
    store.backgroundListening = true;
    await store.save();
    store.backgroundListening = false;
    await store.load();
    expect(store.backgroundListening, isTrue);
  });

  test('the question she was stopped in the middle of is remembered, until she is done with it', () async {
    await store.load();
    store.unfinished = 'compare the three colleges';
    await store.save();
    store.unfinished = null;
    await restart();
    expect(store.unfinished, 'compare the three colleges');
    store.unfinished = null;
    await store.save();
    store.unfinished = 'something else';
    await restart();
    expect(store.unfinished, isNull);
  });

  test('many saves at once all succeed, and the newest state is kept', () async {
    await store.load();
    final saves = <Future<bool>>[];
    for (var i = 1; i <= 30; i++) {
      store.memories.add({'fact': 'fact $i', 'added': 'today'});
      saves.add(store.save());
    }
    expect(await Future.wait(saves), everyElement(isTrue));
    await restart();
    expect(facts(), [for (var i = 1; i <= 30; i++) 'fact $i']);
  });

  test('a damaged file is set aside and the last good copy is loaded', () async {
    await store.load();
    store.memories.add({'fact': 'likes tea', 'added': 'today'});
    await store.save();
    const damaged = '{"memories": [{"fact": "likes te';
    state().writeAsStringSync(damaged);
    await restart();
    expect(facts(), ['likes tea']);
    store.memories.add({'fact': 'likes milk', 'added': 'today'});
    await store.save();
    expect(onDisk(), contains(damaged), reason: 'the damaged file is still there');
    await restart();
    expect(facts(), ['likes tea', 'likes milk']);
  });

  test('nothing damaged is ever written over, even when the copy is damaged too', () async {
    await store.load();
    store.memories.add({'fact': 'likes tea', 'added': 'today'});
    await store.save();
    state().writeAsStringSync('');
    File('${state().path}.bak').writeAsStringSync('also cut sho');
    await restart();
    expect(facts(), isEmpty);
    expect(await store.save(), isTrue);
    expect(onDisk(), containsAll(['', 'also cut sho']));
  });

  test('a crash while saving leaves what was saved before', () async {
    await store.load();
    store.memories.add({'fact': 'likes tea', 'added': 'today'});
    await store.save();
    File('${state().path}.tmp').writeAsStringSync('{"memories": [{"fa');
    await restart();
    expect(facts(), ['likes tea']);
    state().deleteSync();
    await restart();
    expect(facts(), ['likes tea']);
  });

  /// What version 1.2.3 writes.
  Map<String, dynamic> saved123() => {
        'settings': {
          'version': 2, 'wake_word': 'Jarvis', 'voice': 'aura-luna-en', 'language': 'telugu', 'speak_replies': false,
          'background_listening': true, 'screen_icon': true, 'phone_assistant': true, 'barge_in': false,
          'sounds': false, 'brain': 'mix',
        },
        'memories': [
          {'fact': 'likes tea', 'added': '1/12/2026'},
          {'fact': 'bike service on Friday', 'added': '2/12/2026'},
        ],
        'protocols': {
          'study mode': {'name': 'Study Mode', 'steps': ['turn on do not disturb', 'volume 20'], 'saved': '1/12/2026', 'runs': 3},
          'good night': {'name': 'Good night', 'steps': ['flashlight off'], 'saved': '1/12/2026', 'runs': 0},
        },
        'planner': {
          'next_id': 9,
          'never': ['study plan'],
          'deadlines': [
            {'id': 'd1', 'title': 'DBMS exam', 'kind': 'exam', 'subject': 'DBMS', 'due': '2027-01-10T09:30:00.000',
             'sources': ['you'], 'done': false},
            {'id': 'd3', 'title': 'Hostel fee', 'kind': 'fee', 'subject': '', 'due': '2027-01-05T23:59:00.000',
             'sources': ['Office', 'you'], 'done': false},
          ],
          'offers': [
            {'id': 2, 'kind': 'reminders', 'deadline': 'd1', 'times': ['2027-01-09T09:00:00.000'], 'new_due': null,
             'source': '', 'status': 'waiting', 'closed_at': null},
            {'id': 5, 'kind': 'date change', 'deadline': 'd3', 'times': [], 'new_due': '2027-01-07T23:59:00.000',
             'source': 'Office', 'status': 'done', 'closed_at': '2026-12-27T10:00:00.000'},
            {'id': 8, 'kind': 'reply', 'deadline': null, 'times': [], 'new_due': null, 'source': 'CSE B',
             'status': 'waiting', 'closed_at': null, 'who': 'Meera', 'message': 'coming?', 'draft': 'Yes',
             'reply_key': 'k1', 'posted_at': '2026-12-27T10:00:00.000', 'group': true, 'read_back': null},
          ],
          'calendar': [
            {'deadline': 'd1', 'at': '2027-01-09T09:00:00.000', 'kind': 'reminder', 'event': '1|22'},
          ],
        },
        'triage': {'last_checked_id': 41, 'spend_day': '2026-12-27', 'spent_today': 0.25},
      };

  /// Puts the settings back for the other tests.
  void defaults() => store
    ..wakeWord = 'Karen'
    ..voice = 'aura-asteria-en'
    ..language = 'english'
    ..speakReplies = true
    ..backgroundListening = false
    ..screenIcon = false
    ..phoneAssistant = false
    ..bargeIn = true
    ..sounds = true
    ..brain = 'groq';

  test('what version 1.2.3 saved loads unchanged', () async {
    addTearDown(defaults);
    state().writeAsStringSync(jsonEncode(saved123()));
    await restart();
    defaults();
    await restart();
    expect(await store.save(), isTrue);
    final now = jsonDecode(state().readAsStringSync()) as Map;
    (now['settings'] as Map).remove('credit_finished_said'); // new since 1.2.3
    expect(now, saved123());
    expect(dir.listSync().map((f) => f.path), everyElement(isNot(contains('damaged'))));
  });

  test('whom the user means by a name is still known after a restart, and a bad entry harms nothing', () async {
    await store.load();
    final nandan = SavedContact('Nandan Sai', const [SavedNumber('98765 43210'), SavedNumber('9123456789')]);
    store
      ..knows('Nandan', nandan)
      ..knows('Nandan Sai', nandan.withOnly(nandan.numbers.last));
    await store.settled;
    await restart();
    expect(store.knownPeople.map((k) => '${k.called} ${k.name} ${k.numbers} ${k.picked}'),
        ['Nandan Nandan Sai [919876543210, 919123456789] false', 'Nandan Sai Nandan Sai [919123456789] true']);

    final saved = jsonDecode(state().readAsStringSync()) as Map;
    (saved['known_people'] as List).insert(0, {'called': 'Amma'});
    state().writeAsStringSync(jsonEncode(saved));
    await restart();
    expect(store.knownPeople, hasLength(2));
  });

  test('one bad entry does not drop the others, and is not lost either', () async {
    addTearDown(defaults);
    final saved = jsonDecode(jsonEncode(saved123())) as Map<String, dynamic>;
    (saved['settings'] as Map)['wake_word'] = 5;
    (saved['memories'] as List).insertAll(0, ['nonsense', {'added': 'no fact'}]);
    (saved['protocols'] as Map<String, dynamic>).addAll({'bad': 'x', 'no steps': {'name': 'No steps'}});
    final planner = saved['planner'] as Map;
    planner['next_id'] = 'x';
    (planner['deadlines'] as List).insert(0, {'id': 'd4', 'title': 'No date'});
    (planner['offers'] as List).insertAll(0, [
      {'id': 6, 'kind': 'date change', 'deadline': 'd3', 'status': 'waiting'},
      null,
    ]);
    (planner['calendar'] as List).insert(0, {'deadline': 'd1', 'at': 'soon'});
    (saved['triage'] as Map)['spent_today'] = 'much';
    final words = jsonEncode(saved);
    state().writeAsStringSync(words);
    await restart();

    expect(facts(), ['likes tea', 'bike service on Friday']);
    expect(store.protocols.keys, ['study mode', 'good night']);
    expect(store.planner.deadlines.map((d) => d.title), ['DBMS exam', 'Hostel fee']);
    expect(store.planner.offers.map((o) => o.id), [2, 5, 8]);
    expect(store.planner.calendar.single.eventKey, '1|22');
    expect(store.triage.lastCheckedId, 41);
    expect(store.wakeWord, 'Karen');
    expect(store.language, 'telugu');
    // new ones don't get the number of an old one
    final fresh = store.planner.addDeadline(title: 'Lab record', kind: 'submission', due: DateTime(2027, 2), source: 'you', now: DateTime(2027));
    expect(fresh.id, 'd9');
    await store.save();
    expect(onDisk(), contains(words));
  });

  test('"forget my messages" leaves none of their words, in the copy or in what was set aside', () async {
    MessageTools.source = FakeMessageSource();
    await store.load();
    store.planner.addReplyOffer(
        who: 'Meera', message: 'secret plan', draft: 'Yes', replyKey: 'k', postedAt: DateTime.now());
    await store.save();
    state().writeAsStringSync('{"message": "secret pl');
    await restart();
    expect(store.planner.offers.single.message, 'secret plan');
    await MessageTools.run('forget_messages', {'confirmed': true});
    expect(onDisk().join(), isNot(contains('secret')));
  });
}
