// Whole turns, from what the user asked to what is heard, with scripted services and a fake speaker and mic.
import 'dart:async';
import 'dart:convert';

import 'package:anvi/assistant.dart';
import 'package:anvi/config.dart';
import 'package:anvi/orb.dart';
import 'package:anvi/store.dart';
import 'package:anvi/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_speaker.dart';

class FakeMic extends MicListener {
  bool on = false;
  @override
  bool get running => on;
  @override
  Future<bool> start() async => on = true;
  @override
  Future<void> stop() async => on = false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeSpeaker phone;
  late FakeMic mic;
  late String reply;
  late int voiceStatus;
  Completer<void>? thinking;

  setUp(() {
    phone = FakeSpeaker();
    mic = FakeMic();
    reply = 'It is sunny today.';
    voiceStatus = 200;
    thinking = null;
    Store.instance
      ..sounds = false
      ..backgroundListening = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });

  Assistant karen() => Assistant(
        AnviConfig()
          ..groqKey = 'g'
          ..deepgramKey = 'd',
        mic: mic,
        speaker: phone,
        client: MockClient.streaming((request, _) async {
          if (request.url.host == 'api.deepgram.com') {
            return http.StreamedResponse(Stream.value([1, 2, 3]), voiceStatus);
          }
          if (!request.url.path.endsWith('/chat/completions')) return http.StreamedResponse(const Stream.empty(), 404);
          await thinking?.future;
          final chunk = jsonEncode({
            'choices': [
              {
                'delta': {'content': reply}
              }
            ]
          });
          return http.StreamedResponse(Stream.value(utf8.encode('data: $chunk\n\ndata: [DONE]\n\n')), 200);
        }),
      )..awake = true;

  test('a reply is spoken, then she listens again', () async {
    final k = karen();
    await k.ask('how is the weather');
    expect(k.reply, 'It is sunny today.');
    expect(phone.log, ['play']);
    expect(k.mode, OrbMode.listening);
    k.dispose();
  });

  test("when the cloud voice fails, the phone's own voice reads the reply", () async {
    voiceStatus = 402; // out of credit
    final k = karen();
    await k.ask('how is the weather');
    expect(phone.log, ['say It is sunny today.']);
    k.dispose();
  });

  test('a reply with code says the sentence before it, not the code', () async {
    voiceStatus = 402;
    reply = 'Here is a small script.\n```python hello.py\nprint("hi")\n```';
    final k = karen();
    await k.ask('write hello world');
    expect(phone.log, ['say Here is a small script.']);
    expect(k.code.single.filename, 'hello.py');
    k.dispose();
  });

  test("a reply that is only code says that it's there", () async {
    voiceStatus = 402;
    reply = '```python hello.py\nprint("hi")\n```';
    final k = karen();
    await k.ask('write hello world');
    expect(phone.log, ["say Here's the code."]);
    k.dispose();
  });

  test('leaving the app while she answers: the reply is still spoken, with the mic off until you return', () async {
    thinking = Completer<void>();
    final k = karen();
    final turn = k.ask('open WhatsApp');
    await pumpEventQueue();
    await k.pause();
    thinking!.complete();
    await turn;
    expect(phone.log, ['play']);
    expect(mic.on, isFalse);
    await k.resume();
    expect(mic.on, isTrue);
    expect(k.mode, OrbMode.listening);
    k.dispose();
  });

  test('leaving the app while she only listens turns the mic off', () async {
    final k = karen();
    await k.listen();
    expect(mic.on, isTrue);
    await k.pause();
    expect(mic.on, isFalse);
    k.dispose();
  });

  testWidgets('awake with nothing asked for two minutes, she goes back to sleep', (tester) async {
    final k = karen();
    await k.listen();
    await tester.pump(const Duration(seconds: 110));
    expect(k.awake, isTrue);
    await tester.pump(const Duration(seconds: 11));
    await tester.pump();
    expect(k.awake, isFalse);
    expect(k.passive, isTrue); // still wakes on her name while on screen
    k.dispose();
  });
}
