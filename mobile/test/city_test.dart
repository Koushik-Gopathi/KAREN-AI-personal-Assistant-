// The user's city: remembered on the phone, so no question waits for the service that guesses it.
import 'dart:async';
import 'dart:convert';

import 'package:anvi/brain.dart';
import 'package:anvi/chats.dart';
import 'package:anvi/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'scripted_brain.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = Store.instance;
  late ScriptedBrain ai;
  late Brain karen;
  late List<Uri> asked; // every address but the Brain's

  setUp(() {
    asked = [];
    ai = ScriptedBrain()..now = DateTime(2026, 12, 30, 9);
    karen = ai.brain();
    store
      ..brain = 'groq'
      ..chats = ChatStore();
  });

  void web(Future<http.Response> Function(Uri) answer) => ai.web = (address) {
        asked.add(address);
        return answer(address);
      };

  test('a location service that never answers holds nothing up', () async {
    web((_) => Completer<http.Response>().future);
    ai.script.add(const Say('Paris.'));
    expect(await say(karen, 'what is the capital of France').timeout(const Duration(seconds: 2)), 'Paris.');
  });
}
