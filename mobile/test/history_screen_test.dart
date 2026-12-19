// The Chat history screen: the list of Chats, reading one, carrying on with it, and deleting.
import 'package:anvi/assistant.dart';
import 'package:anvi/chats.dart';
import 'package:anvi/config.dart';
import 'package:anvi/screens.dart';
import 'package:anvi/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'assistant_test.dart' show FakeMic;
import 'fake_speaker.dart';

/// A store that reads Chats from memory: widget tests can't wait for real files.
class MemoryChats extends ChatStore {
  final _all = <String, Chat>{};
  var _clock = DateTime(2026, 12, 18, 9);
  late Chat _now = Chat('0');
  void add(String you, String karen) {
    final c = Chat('${_all.length + 1}')..turns.add(Turn(at: _clock = _clock.add(const Duration(hours: 1)), you: you, karen: karen));
    _all[c.id] = c;
  }

  @override
  Chat get open => _now;
  @override
  List<ChatInfo> list() => [for (final c in _all.values.toList().reversed) ChatInfo.of(c)];
  @override
  Future<Chat?> read(String id) async => _all[id];
  @override
  Future<bool> openChat(String id) async {
    _now = _all[id]!;
    return true;
  }

  @override
  Future<void> startNew() async => _now = Chat('new');
  @override
  Future<void> delete(String id) async => _all.remove(id);
  @override
  Future<void> clear() async => _all.clear();
}

void main() {
  late MemoryChats chats;
  late Assistant anvi;

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => HistoryScreen(anvi: anvi))),
          child: const Text('main screen'),
        ),
      ),
    ));
    await tester.tap(find.text('main screen'));
    await tester.pumpAndSettle();
  }

  setUp(() {
    Store.instance.chats = chats = MemoryChats()
      ..add('what is normalisation', 'Splitting tables.')
      ..add('gold rate', '₹15,458');
    anvi = Assistant(AnviConfig(), client: MockClient((_) async => http.Response('', 404)), mic: FakeMic(), speaker: FakeSpeaker());
  });
  tearDown(() => Store.instance.chats = ChatStore());

  testWidgets('lists Chats, and continuing one goes back to the main screen in that Chat', (tester) async {
    await show(tester);
    expect(tester.getTopLeft(find.text('Gold rate')).dy, lessThan(tester.getTopLeft(find.text('What is normalisation')).dy));
    await tester.tap(find.text('What is normalisation'));
    await tester.pumpAndSettle();
    expect(find.text('Splitting tables.'), findsOneWidget);
    await tester.tap(find.text('Continue this chat'));
    await tester.pumpAndSettle();
    expect(find.text('main screen'), findsOneWidget);
    expect(chats.open.turns.single.you, 'what is normalisation');
    expect((anvi.you, anvi.reply), ('what is normalisation', 'Splitting tables.'));
  });

  testWidgets('one Chat is deleted only after a yes', (tester) async {
    await show(tester);
    await tester.tap(find.text('Gold rate'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete this chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(chats.list(), hasLength(2));
    await tester.tap(find.byTooltip('Delete this chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Gold rate'), findsNothing);
    expect(find.text('What is normalisation'), findsOneWidget);
  });

  testWidgets('clears everything, and starts a new Chat', (tester) async {
    await show(tester);
    await tester.tap(find.byTooltip('Clear history'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('No conversations yet'), findsOneWidget);
    await tester.tap(find.byTooltip('New chat'));
    await tester.pumpAndSettle();
    expect(find.text('main screen'), findsOneWidget);
    expect(chats.open.turns, isEmpty);
  });
}
