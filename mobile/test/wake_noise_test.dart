// What a sleeping Karen does with the sound of a real room: long sentences, a fan, traffic, a TV. The real mic
// listener hears sample sound, and every check for her name is counted: each one costs battery, data and credit.
import 'dart:convert';
import 'dart:math';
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

import 'fake_speaker.dart';
import 'wake_check_test.dart' show understood;

/// Sound arrives in pieces of 80 ms, as on most phones. A piece is its loudness and the word begun in it, if any.
typedef Piece = (double level, String word);
const pieceMs = 80, _samples = 16 * pieceMs;

/// The words of [text] at an ordinary speed, 400 ms each, with the ups and downs that speech has.
List<Piece> speech(String text, {double level = 0.06}) => [
      for (final word in text.split(' '))
        for (final (i, l) in const [1.1, 1.6, 0.9, 0.4, 0.1].indexed) (l * level, i == 0 ? word : ''),
    ];

/// Sound without words for [ms]: [level] at each moment, never quite even.
List<Piece> sound(int ms, double Function(int ms) level) {
  final random = Random(7);
  return [for (var t = 0; t < ms; t += pieceMs) (level(t) * (0.75 + random.nextDouble() * 0.5), '')];
}

List<Piece> quiet(int ms) => sound(ms, (_) => 0.002);
List<Piece> fan(int ms, {double level = 0.03}) => sound(ms, (_) => level);

/// Both at once.
List<Piece> over(List<Piece> noise, List<Piece> voice) => [
      for (final (i, (level, word)) in voice.indexed)
        (sqrt(level * level + noise[i].$1 * noise[i].$1), word),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Assistant karen;
  late String recorder;
  late List<String> words; // a word is its place in this list, written as the first sample of its piece
  late List<String> checked, asked; // what the speech service heard, and what the Brain was asked
  late Duration serviceTakes;

  setUp(() {
    words = [''];
    checked = [];
    asked = [];
    serviceTakes = Duration.zero;
    Diag.wakeChecks.clear();
    Store.instance
      ..sounds = false
      ..language = 'english'
      ..backgroundListening = false;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (call) async => call.method == 'checkPermissionStatus' ? 1 : null);
    messenger.setMockMethodCallHandler(const MethodChannel('com.llfbandit.record/messages'), (call) async {
      if (call.method == 'create') {
        final id = recorder = call.arguments['recorderId'];
        for (final name in ['events', 'eventsRecord']) {
          messenger.setMockMethodCallHandler(MethodChannel('com.llfbandit.record/$name/$id'), (_) async => null);
        }
      }
      return call.method == 'isRecording' ? true : null;
    });
    karen = Assistant(
      AnviConfig()
        ..groqKey = 'g'
        ..deepgramKey = 'd',
      speaker: FakeSpeaker(),
      client: MockClient((request) async {
        if (request.url.path == '/v1/listen') {
          final samples = ByteData.sublistView(request.bodyBytes, 44);
          final heard = [
            for (var at = 0; at < samples.lengthInBytes; at += _samples * 2) words[samples.getInt16(at, Endian.little)],
          ].where((w) => w.isNotEmpty).join(' ');
          checked.add(heard);
          await Future<void>.delayed(serviceTakes);
          return understood(heard);
        }
        if (request.url.path.endsWith('/chat/completions')) {
          asked.add('${(jsonDecode(request.body)['messages'] as List).last['content']}');
        }
        return http.Response('', 404);
      }),
    );
  });

  Uint8List recorded(Piece piece) {
    final (level, word) = piece;
    final data = ByteData(_samples * 2);
    for (var i = 1; i < _samples; i++) {
      data.setInt16(i * 2, (i.isEven ? level : -level) * 32767 ~/ 1, Endian.little);
    }
    if (word.isNotEmpty) {
      data.setInt16(0, words.length, Endian.little);
      words.add(word);
    }
    return data.buffer.asUint8List();
  }

  /// The mic hears [pieces]; without [inTime] the clock stands still, which is much quicker.
  Future<void> hears(WidgetTester tester, List<Piece> pieces, {bool inTime = true}) async {
    for (final (i, piece) in pieces.indexed) {
      await messenger.handlePlatformMessage('com.llfbandit.record/eventsRecord/$recorder',
          const StandardMethodCodec().encodeSuccessEnvelope(recorded(piece)), (_) {});
      if (!inTime) continue;
      await tester.pump(const Duration(milliseconds: pieceMs));
      // closing the mic waits for something outside the test's own time
      if (i % 5 == 0 || i > pieces.length - 5) await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    }
  }

  /// A test in which she sleeps and listens.
  void testAsleep(String what, Future<void> Function(WidgetTester tester) body) => testWidgets(what, (tester) async {
        await karen.startPassive();
        try {
          await body(tester);
        } finally {
          karen.dispose();
          for (var i = 0; i < 5; i++) {
            await tester.runAsync(() => Future<void>.delayed(Duration.zero)); // the mic is really closed
            await tester.pump(const Duration(minutes: 1));
          }
        }
      });

  const long = 'Karen, remind me to call my mother tomorrow at five and to buy some milk on the way home'; // 7 s

  testAsleep('a long sentence that begins with her name wakes her, and all of it is the request', (tester) async {
    await hears(tester, [...quiet(2000), ...speech(long)]);
    expect(karen.awake, isTrue); // while it was still being said
    expect(asked, isEmpty);
    await hears(tester, quiet(1500));
    expect(checked, hasLength(2)); // the start of it, then the whole
    expect(asked.first, contains('remind me to call my mother tomorrow at five and to buy some milk on the way home'));
  });

  testAsleep('a sentence that is over before its start was checked is not lost', (tester) async {
    serviceTakes = const Duration(seconds: 3);
    await hears(tester, [...quiet(2000), ...speech('Karen, tell me what the weather will be like in Hyderabad this evening')]);
    expect(karen.awake, isFalse);
    await hears(tester, quiet(6500));
    expect(asked.first, contains('in Hyderabad this evening'));
  });

  testAsleep('her name with a TV going on after it wakes her, and does not send her back to sleep', (tester) async {
    // the TV's words are too far away to be understood
    await hears(tester, [...quiet(2000), ...speech('Karen'), ...sound(5000, (t) => t ~/ 400 % 3 == 0 ? 0.01 : 0.04)]);
    expect(karen.awake, isTrue);
    await hears(tester, quiet(2000));
    expect(checked.last, 'Karen');
    expect(karen.mode, OrbMode.listening);
    await hears(tester, [...speech('what is the time'), ...quiet(1500)]);
    expect(asked.first, contains('what is the time'));
  });

  testAsleep('a long talk with someone else is checked once, and her name after it is heard', (tester) async {
    await hears(tester, [...quiet(2000), ...speech(List.filled(75, 'word').join(' '))]); // 30 s
    expect(checked, hasLength(1));
    expect(karen.awake, isFalse);
    await hears(tester, [...quiet(800), ...speech('Karen'), ...quiet(1000)]);
    expect(checked, hasLength(2));
    expect(karen.awake, isTrue);
  });

  testAsleep('a fan that was just switched on is not sent, and her name over it wakes her', (tester) async {
    await hears(tester, [...quiet(2000), ...fan(4000)]);
    expect(checked, isEmpty);
    expect(Diag.wakeChecks.summary, contains('1 steady noise not sent'));
    await hears(tester, [...over(fan(400), speech('Karen', level: 0.2)), ...fan(1000)]);
    expect(checked, ['Karen']);
    expect(karen.awake, isTrue);
  });

  testAsleep('her name said just as a fan starts still counts', (tester) async {
    await hears(tester, [...quiet(2000), ...fan(400), ...over(fan(400), speech('Karen', level: 0.15)), ...fan(2500)]);
    expect(checked, ['Karen']);
    expect(karen.awake, isTrue);
  });

  testAsleep('over a TV that never pauses, a louder "Karen" wakes her', (tester) async {
    await hears(tester, [...quiet(2000), ...speech(List.filled(50, 'word').join(' '), level: 0.02)]);
    expect(checked, hasLength(1));
    await hears(tester, [...speech('Karen', level: 0.15), ...speech('word word word word', level: 0.02)]);
    expect(checked, [startsWith('word'), contains('Karen')]);
    expect(karen.awake, isTrue);
  });

  testAsleep('Diagnostics keeps a word that may be her name misheard, and no other', (tester) async {
    for (final heard in ['Current', 'Okay Gareth, open it', 'my secret career plan', 'Current']) {
      await hears(tester, [...quiet(1000), ...speech(heard), ...quiet(1000)]);
    }
    expect(checked, hasLength(4));
    expect(karen.awake, isFalse);
    expect(Diag.wakeChecks.alike, 'sounded a little like her name: current, gareth');
  });

  // Ten minutes of each. "before" is how many checks the listener made of the same sound before long takes were cut.
  for (final (what, before, most, noise) in <(String, int, int, List<Piece>)>[
    ('a quiet room', 0, 0, quiet(600000)),
    ('a fan', 0, 0, [...quiet(3000), ...fan(600000)]),
    ('a loud fan', 0, 0, [...quiet(3000), ...fan(600000, level: 0.1)]),
    ('a fan that goes on and off', 30, 0, sound(600000, (t) => t ~/ 10000 % 2 == 0 ? 0.03 : 0.002)),
    ('a fan that swings to and fro', 1, 0, sound(600000, (t) => 0.03 + 0.02 * sin(t / 8000 * 2 * pi))),
    ('cars going by', 0, 0, sound(600000, (t) => 0.003 + 0.06 * pow(max(0, sin(t / 15000 * 2 * pi)), 3))),
    // one for each sentence: any of them may begin with her name
    ('talk on TV, 90 sentences', 73, 90, [
      for (var i = 0; i < 90; i++) ...[...speech(List.filled(4 + i % 15, 'word').join(' '), level: 0.04), ...quiet(1000)],
    ]),
    ('talk on TV without a pause', 0, 1, speech(List.filled(1500, 'word').join(' '), level: 0.04)),
  ]) {
    testAsleep('ten minutes of $what: at most $most checks ($before before)', (tester) async {
        await hears(tester, noise, inTime: false);
      expect(checked.length, lessThanOrEqualTo(most));
      expect(karen.awake, isFalse);
      });
  }
}
