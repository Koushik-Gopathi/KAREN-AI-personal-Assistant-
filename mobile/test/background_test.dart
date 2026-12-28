// Staying on when Karen isn't on screen: her listening service and her work share it, and neither ends the other's.
import 'package:anvi/background.dart';
import 'package:anvi/store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final phone = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final store = Store.instance;
  late bool listening; // the listening service runs
  late String title;
  late List<String> work; // what Android was told about her work

  setUp(() {
    listening = false;
    title = '';
    work = [];
    FlutterForegroundTask.skipServiceResponseCheck = true;
    store
      ..backgroundListening = false
      ..screenIcon = false;
    phone
      ..setMockMethodCallHandler(const MethodChannel('flutter_foreground_task/methods'), (call) async {
        switch (call.method) {
          case 'isRunningService':
            return listening;
          case 'checkNotificationPermission':
            return 0; // granted
          case 'startService':
            listening = true;
          case 'stopService':
            listening = false;
        }
        if (call.arguments case {'notificationContentTitle': final String t}) title = t;
        return null;
      })
      ..setMockMethodCallHandler(StayOn.channel, (call) async {
        work.add(call.method);
        return null;
      });
  });
  tearDown(() async {
    await StayOn.release('turn');
    await StayOn.release('look');
    store
      ..backgroundListening = false
      ..screenIcon = false;
  });

  test('two kinds of work: she may be stopped only when both are done', () async {
    await StayOn.hold('turn');
    await StayOn.hold('look');
    await StayOn.release('turn');
    expect(work, ['hold']);
    await StayOn.release('look');
    await StayOn.release('look');
    expect(work, ['hold', 'release']);
  });

  test('"stop listening in the background" while she works: the service stays until she is done', () async {
    store.backgroundListening = true;
    await BackgroundListening.refresh();
    expect(listening, isTrue);
    await StayOn.hold('turn');
    store.backgroundListening = false; // Android wouldn't let another service start now, if she is off screen
    expect(await BackgroundListening.refresh(), isTrue);
    expect(listening, isTrue);
    expect(title, 'Karen is still working');
    await StayOn.release('turn');
    expect(listening, isFalse);
    expect(work.last, 'release');
  });

  test('background listening that is on goes on after the work', () async {
    store.backgroundListening = true;
    await BackgroundListening.refresh();
    await StayOn.hold('turn');
    await StayOn.release('turn');
    expect(listening, isTrue);
    expect(title, 'Karen is listening');
  });
}
