// Settings kept on the phone: background listening is off unless the user chose it.
import 'dart:convert';
import 'dart:io';

import 'package:anvi/chats.dart';
import 'package:anvi/store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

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
  tearDown(() => dir.deleteSync(recursive: true));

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
}
