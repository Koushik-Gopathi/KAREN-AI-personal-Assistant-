// Asleep, each thing the mic heard is sent to be checked for her name: what a slow network or a failing speech
// service does to that, and how Karen shows it.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show HandshakeException, SocketException;

import 'package:anvi/assistant.dart';
import 'package:anvi/config.dart';
import 'package:anvi/diag.dart';
import 'package:anvi/orb.dart';
import 'package:anvi/screens.dart';
import 'package:anvi/store.dart';
import 'package:flutter/material.dart';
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

  testWidgets('what is said during a slow check is not lost: the newest is checked next', (tester) async {
    final slow = Completer<http.Response>();
    speech = (recording) async => recording == 1 ? slow.future : understood('Karen');
    await karen.startPassive();
    for (final recording in [1, 2, 3]) {
      say(recording);
      await tester.pump(const Duration(seconds: 1));
    }
    expect(checked, [1]); // one at a time
    slow.complete(understood('')); // the first was only noise
    await tester.pump();
    expect(checked, [1, 3]);
    expect(karen.awake, isTrue);
    karen.dispose();
  });

  testWidgets('once she is awake, what else was waiting is not checked', (tester) async {
    final slow = Completer<http.Response>();
    speech = (_) => slow.future;
    await karen.startPassive();
    say(1);
    say(2);
    slow.complete(understood('Karen'));
    await tester.pump();
    expect(karen.awake, isTrue);
    expect(checked, [1]);
    karen.dispose();
  });

  testWidgets('a late check does not wake her again after she was put to sleep', (tester) async {
    final slow = Completer<http.Response>();
    speech = (_) => slow.future;
    await karen.startPassive();
    say(1);
    await karen.tap(); // tired of waiting, the user taps the orb
    await karen.tap(); // and is done
    expect(karen.mode, OrbMode.sleep);
    slow.complete(understood('Karen'));
    await tester.pump();
    expect(karen.awake, isFalse);
    karen.dispose();
  });

  testWidgets('put to sleep while the Brain is still busy, she hears her name', (tester) async {
    thinking = Completer<void>();
    speech = (recording) async => understood(recording == 1 ? 'Karen, how is the weather today?' : 'Karen');
    await karen.startPassive();
    say(1);
    await tester.pump();
    expect(karen.mode, OrbMode.thinking);
    await karen.tap(); // cancels
    await karen.tap(); // sleeps
    say(2);
    await tester.pump();
    expect(karen.awake, isTrue);
    karen.dispose();
    thinking!.complete();
    await tester.pump(const Duration(seconds: 1));
  });

  const normal = 'say “Karen” to wake';
  Future<http.Response> Function(int) answers(int code) => (_) async => http.Response('{}', code);
  for (final (what, how, reason) in <(String, Future<http.Response> Function(int), String)>[
    ('no internet', (_) async => throw const SocketException('Failed host lookup'), 'no internet'),
    ('a dropped connection', (_) async => throw http.ClientException('Connection closed'), 'no internet'),
    ('a Wi-Fi that wants a login first', (_) async => throw const HandshakeException('bad certificate'), 'no internet'),
    ('no answer in time', (_) => Completer<http.Response>().future, 'the internet is too slow'),
    ('an upload the service gave up on', answers(408), 'the internet is too slow'),
    ('a rejected key', answers(401), "the speech service's key was rejected"),
    ('a key without access', answers(403), "the speech service's key was rejected"),
    ('no credit left', answers(402), "the speech service's credit is finished"),
    ('too many requests', answers(429), "the speech service isn't answering"),
    ('a broken service', answers(503), "the speech service isn't answering"),
    ('an answer that makes no sense', (_) async => http.Response('<html>', 200), "the speech service isn't answering"),
  ]) {
    testWidgets('$what: after two failed checks in a row the status line says so', (tester) async {
      speech = how;
      await karen.startPassive();
      say(1);
      await tester.pump(const Duration(seconds: 6));
      expect(karen.status, normal);
      expect(Diag.wakeChecks.troubles, contains(reason));
      say(2);
      await tester.pump(const Duration(seconds: 6));
      expect(karen.status, "can't hear “Karen”: $reason");
      expect(karen.hint, 'tap the orb');
      karen.dispose();
    });
  }

  testWidgets('the reason goes away when a check works again, and the screen is told', (tester) async {
    var shown = '';
    karen.addListener(() => shown = karen.status);
    speech = answers(503);
    await karen.startPassive();
    for (final recording in [1, 2]) {
      say(recording);
      await tester.pump();
    }
    expect(shown, contains("isn't answering"));
    speech = (_) async => understood('somebody else talking');
    say(3);
    await tester.pump();
    expect(shown, normal);
    speech = answers(503);
    say(4);
    await tester.pump();
    expect(shown, normal); // counted from the start again
    karen.dispose();
  });

  testWidgets('a request understood while awake also takes the reason away', (tester) async {
    speech = answers(503);
    await karen.startPassive();
    for (final recording in [1, 2]) {
      say(recording);
      await tester.pump();
    }
    await karen.tap();
    expect(karen.status, 'listening...');
    speech = (_) async => understood('bye Karen');
    say(3);
    await tester.pump();
    expect(karen.mode, OrbMode.sleep);
    expect(karen.status, normal);
    karen.dispose();
  });

  testWidgets('Diagnostics counts the checks and names the failed and slow ones, without what was heard', (tester) async {
    await karen.startPassive();
    speech = (_) => Future.delayed(const Duration(seconds: 3), () => understood('my secret plan'));
    say(1);
    await tester.pump(const Duration(seconds: 3));
    speech = answers(402);
    say(2);
    await tester.pump();
    speech = (_) async => understood('');
    say(3);
    await tester.pump();
    expect(Diag.wakeChecks.summary, '3 done, 1 failed, 1 slow, 1 without words');
    final lines = Diag.wakeChecks.troubles.split('\n');
    expect(lines, hasLength(2));
    expect(lines.first, startsWith("failed: the speech service's credit is finished (402)"));
    expect(lines.last, startsWith('slow: '));
    expect(Diag.wakeChecks.troubles, isNot(contains('secret')));
    karen.dispose();
  });

  testWidgets('the Diagnostics page shows them', (tester) async {
    await karen.startPassive();
    speech = answers(401);
    say(1);
    await tester.pump();
    await tester.pumpWidget(MaterialApp(home: DiagnosticsScreen(anvi: karen, granted: const {})));
    expect(find.textContaining('1 done, 1 failed'), findsOneWidget);
    expect(find.textContaining('key was rejected (401)'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 21)); // the page's own checks of the services end
    karen.dispose();
  });
}
