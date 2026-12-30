// The user's city: remembered on the phone, so no question waits for the service that guesses it.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anvi/brain.dart';
import 'package:anvi/chats.dart';
import 'package:anvi/store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'scripted_brain.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = Store.instance;
  late ScriptedBrain ai;
  late Brain karen;
  late List<Uri> asked; // every address but the Brain's
  late Directory dir;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('karen_city_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    store.city = null;
    await store.load();
    asked = [];
    ai = ScriptedBrain()..now = DateTime(2026, 12, 30, 9);
    karen = ai.brain();
    store
      ..brain = 'groq'
      ..chats = ChatStore();
  });

  tearDown(() async {
    await store.chats.settled;
    await store.settled;
    store
      ..city = null
      ..chats = ChatStore();
    dir.deleteSync(recursive: true);
  });

  /// Karen is closed and opened again: only what is on the phone is left.
  Future<void> restart() async {
    await store.settled;
    store.city = null;
    await store.load();
    karen = ai.brain();
  }

  void web(Future<http.Response> Function(Uri) answer) => ai.web = (address) {
        asked.add(address);
        return answer(address);
      };

  /// The location service guesses [city]; null: it fails. The other services answer as they really do.
  void guess(String? city) => web((address) async => switch (address.host) {
        'ipwho.is' => city == null
            ? http.Response(jsonEncode({'success': false, 'message': 'You have exceeded the limit'}), 200)
            : http.Response(jsonEncode({'success': true, 'city': city, 'country': 'India', 'latitude': 13.08, 'longitude': 80.27}), 200),
        'geocoding-api.open-meteo.com' => http.Response(
            jsonEncode({
              if (address.queryParameters['name'] == 'Hyderabad')
                'results': [
                  {'name': 'Hyderabad', 'admin1': 'Telangana', 'country': 'India', 'latitude': 17.38, 'longitude': 78.46}
                ],
            }),
            200),
        'api.open-meteo.com' => http.Response(
            jsonEncode({
              'current': {
                'time': '2026-12-30T09:00', 'temperature_2m': 24.5, 'apparent_temperature': 25, 'relative_humidity_2m': 60,
                'weather_code': 0, 'wind_speed_10m': 5, //
              },
              'hourly': {
                'time': ['2026-12-30T09:00'], 'temperature_2m': [24.5], 'precipitation_probability': [0], 'weather_code': [0], //
              },
              'daily': {
                'time': ['2026-12-30'], 'weather_code': [0], 'temperature_2m_max': [30], 'temperature_2m_min': [18],
                'precipitation_probability_max': [0], 'sunset': ['2026-12-30T17:50'], //
              },
            }),
            200),
        _ => http.Response('', 404),
      });
  int guesses() => asked.where((a) => a.host == 'ipwho.is').length;

  /// What the Brain is told about where the user is, with the last question.
  String told() => RegExp(r"User's location: (.*?)\.").firstMatch(ai.sent.last.raw)!.group(1)!;

  /// What a tool gave back to the Brain last.
  String result() => '${ai.sent.last.messages.lastWhere((m) => m['role'] == 'tool')['content']}';

  Future<void> ask([String text = 'what is the capital of France']) async {
    await say(karen, text);
    await pumpEventQueue();
  }

  test('a location service that never answers holds nothing up', () async {
    web((_) => Completer<http.Response>().future);
    ai.script.add(const Say('Paris.'));
    expect(await say(karen, 'what is the capital of France').timeout(const Duration(seconds: 2)), 'Paris.');
  });

  test('the guessed city goes with the next questions, and is kept after a restart', () async {
    guess('Chennai');
    await ask();
    expect(told(), 'unknown');
    await ask();
    expect(told(), startsWith('Chennai, India'));
    await restart();
    await ask();
    expect(told(), startsWith('Chennai, India'));
    expect(guesses(), 1);
  });

  test('it is guessed again after a day, while the question goes with the old one', () async {
    guess('Chennai');
    await ask();
    await restart();
    guess('Vellore');
    ai.now = DateTime(2026, 12, 31, 8);
    await ask();
    expect(guesses(), 1);
    ai.now = DateTime(2026, 12, 31, 10);
    await ask();
    expect(told(), startsWith('Chennai'));
    await ask();
    expect(told(), startsWith('Vellore'));
    expect(guesses(), 2);
  });

  test('a failed guess keeps the last city and rests for an hour', () async {
    guess('Chennai');
    await ask();
    guess(null);
    ai.now = DateTime(2027, 1, 2, 9);
    await ask();
    await ask();
    ai.now = DateTime(2027, 1, 2, 9, 50);
    await ask();
    expect(told(), startsWith('Chennai'));
    expect(guesses(), 2);
    ai.now = DateTime(2027, 1, 2, 10, 5);
    await ask();
    expect(guesses(), 3);
  });

  test('questions while a guess is on its way do not start another', () async {
    web((_) => Completer<http.Response>().future);
    await ask();
    await ask();
    expect(guesses(), 1);
  });

  group('"I\'m in Hyderabad"', () {
    Future<void> inHyderabad() async {
      ai.script.addAll([Say.tool('set_city', {'city': 'Hyderabad'}), const Say('Okay, Hyderabad.')]);
      await ask("no, I'm in Hyderabad");
    }

    test('wins over the guess, for good', () async {
      guess('Chennai');
      await ask();
      await inHyderabad();
      await restart();
      ai.now = DateTime(2027, 2, 1);
      await ask();
      await ask();
      expect(told(), startsWith('Hyderabad'));
      expect(guesses(), 1);
    });

    test('wins over a guess that comes back later', () async {
      final answer = Completer<http.Response>();
      web((_) => answer.future);
      await ask();
      await inHyderabad();
      answer.complete(http.Response(
          jsonEncode({'success': true, 'city': 'Chennai', 'country': 'India', 'latitude': 13.08, 'longitude': 80.27}), 200));
      await pumpEventQueue();
      await ask();
      expect(told(), startsWith('Hyderabad'));
    });

    test('gives the weather there from then on', () async {
      guess('Chennai');
      await ask();
      await inHyderabad();
      for (var i = 0; i < 2; i++) {
        ai.script.addAll([Say.tool('get_weather'), const Say('Clear.')]);
        await ask('how is the weather');
        expect(result(), allOf(contains('Hyderabad, Telangana'), contains('24.5')));
        expect(asked.last.queryParameters['latitude'], '17.38');
        await restart();
      }
      expect(asked.where((a) => a.host.startsWith('geocoding')), hasLength(1));
    });

    test('until they say another', () async {
      guess('Chennai');
      await inHyderabad();
      ai.script.addAll([Say.tool('set_city', {'city': 'Vizag'}), const Say('Okay.')]);
      await ask('I live in Vizag now');
      await ask();
      expect(told(), 'Vizag');
    });
  });

  test('weather without a place uses the remembered city, also when the location service is down', () async {
    guess('Chennai');
    await ask();
    await restart();
    ai.now = DateTime(2027, 1, 5);
    guess(null);
    ai.script.addAll([Say.tool('get_weather'), const Say('Clear.')]);
    await ask('how is the weather');
    expect(result(), contains('Chennai, India'));
    expect(asked.last.queryParameters['latitude'], '13.08');
  });

  test('weather as the very first question waits for the guess, or asks for the city', () async {
    guess('Chennai');
    ai.script.addAll([Say.tool('get_weather'), const Say('Clear.')]);
    await ask('how is the weather');
    expect(result(), contains('Chennai, India'));
    expect(guesses(), 1);

    store.city = null;
    guess(null);
    ai.script.addAll([Say.tool('get_weather'), const Say('Which city are you in?')]);
    await ask('how is the weather');
    expect(result(), contains('ask for a city'));
  });

  test('a damaged city is left out, and nothing else is lost', () async {
    await store.settled;
    File('${dir.path}/karen_state.json').writeAsStringSync(jsonEncode({
      'city': {'name': 5},
      'memories': [
        {'fact': 'the car is blue', 'added': '1/1/2026'}
      ],
    }));
    store.memories.clear();
    await restart();
    expect(store.city, isNull);
    expect(store.memories.single['fact'], 'the car is blue');
    store.memories.clear();
  });
}
