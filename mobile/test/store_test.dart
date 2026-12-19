// Settings kept on the phone: background listening is off unless the user chose it.
import 'dart:convert';
import 'dart:io';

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

  test('turning it on is remembered', () async {
    await store.load();
    store.backgroundListening = true;
    await store.save();
    store.backgroundListening = false;
    await store.load();
    expect(store.backgroundListening, isTrue);
  });
}
