// Asleep, each thing the mic heard is sent to be checked for her name: what a slow network or a failing speech
// service does to that, and how Karen shows it.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show HandshakeException, SocketException;
import 'dart:typed_data';

import 'package:anvi/assistant.dart';
import 'package:anvi/config.dart';
import 'package:anvi/diag.dart';
import 'package:anvi/orb.dart';
import 'package:anvi/store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'assistant_test.dart' show FakeMic;
import 'fake_speaker.dart';

/// What the speech service answers when it understood [words].
http.Response understood(String words) => http.Response(
    jsonEncode({
      'results': {
        'channels': [
          {
            'alternatives': [
              {'transcript': words}
            ]
          }
        ]
      }
    }),
    200);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeMic mic;
  late Assistant karen;
  late List<int> checked; // the first byte of each recording that was sent, so a test can tell which
  late Future<http.Response> Function(int recording) speech;
  Completer<void>? thinking;

  setUp(() {
    mic = FakeMic();
    checked = [];
    speech = (_) async => understood('');
    thinking = null;
    Diag.wakeChecks.clear();
    Store.instance
      ..sounds = false
      ..language = 'english'
      ..backgroundListening = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    karen = Assistant(
      AnviConfig()
        ..groqKey = 'g'
        ..deepgramKey = 'd',
      mic: mic,
      speaker: FakeSpeaker(),
      client: MockClient((request) async {
        if (request.url.path == '/v1/listen') {
          checked.add(request.bodyBytes.first);
          return speech(request.bodyBytes.first);
        }
        if (request.url.path.endsWith('/chat/completions')) await thinking?.future;
        return http.Response('', 404);
      }),
    );
  });

  /// Someone near the sleeping phone says something, recorded as [recording].
  void say(int recording) => mic.onUtterance!(Uint8List.fromList([recording]));

  testWidgets('asleep, a check is tried once and given up within seconds', (tester) async {
    speech = (_) => Completer<http.Response>().future; // no answer
    await karen.startPassive();
    say(1);
    await tester.pump(const Duration(seconds: 6));
    speech = (_) async => understood('Karen');
    say(2);
    await tester.pump();
    expect(checked, [1, 2]);
    expect(karen.awake, isTrue);
    karen.dispose();
  });
}
