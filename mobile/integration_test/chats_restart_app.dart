// A small app for checking Chats on a real Android: each launch loads Karen's saved state, asks one question
// with a scripted Brain, logs what the Brain was sent, and shows the Chat history screen.
// Launch, force-stop, launch again: see tool/chats_restart.sh.
import 'dart:convert';

import 'package:anvi/assistant.dart';
import 'package:anvi/config.dart';
import 'package:anvi/screens.dart';
import 'package:anvi/store.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  void log(Object o) => debugPrint('[chat-loop] $o');
  await Store.instance.load();
  await Store.instance.save();
  final chats = Store.instance.chats;
  log('chats: ${[for (final c in chats.list()) '${c.title} (${c.turns})']}');
  final client = MockClient.streaming((request, body) async {
    final raw = utf8.decode(await body.toBytes());
    if (!request.url.path.endsWith('/chat/completions')) return http.StreamedResponse(const Stream.empty(), 404);
    final messages = jsonDecode(raw)['messages'] as List;
    log('sent: ${[for (final m in messages) if (m['role'] == 'user') m['content']]}');
    final chunk = jsonEncode({'choices': [{'delta': {'content': 'Splitting tables to avoid repeats.'}}]});
    return http.StreamedResponse(Stream.value(utf8.encode('data: $chunk\n\ndata: [DONE]\n\n')), 200);
  });
  final anvi = Assistant(AnviConfig()..groqKey = 'g'..deepgramKey = 'd', client: client);
  final turns = chats.open.turns.length;
  await anvi.brain.ask(turns == 0 ? 'what is normalisation' : 'what did I ask before? ($turns)').drain<void>();
  await chats.settled;
  log('saved');
  runApp(MaterialApp(theme: ThemeData.dark(), home: HistoryScreen(anvi: anvi)));
}
