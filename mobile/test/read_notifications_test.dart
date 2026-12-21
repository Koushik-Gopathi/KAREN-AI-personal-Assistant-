// "Read my notifications": what Karen gets from Android in each state of notification access.
// The fake answers the way the native side does (NotificationAccess.kt).
import 'package:anvi/phone_skills.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const share = MethodChannel('karen/share');
  late String status;
  late bool rebindWorks;
  late int rebinds;
  late List<Map<String, Object?>> active;

  setUp(() {
    status = 'running';
    rebindWorks = true;
    rebinds = 0;
    active = [];
    PhoneSkills.listenerWait = const Duration(milliseconds: 60);
    messenger.setMockMethodCallHandler(share, (call) async {
      switch (call.method) {
        case 'notificationStatus':
          return status;
        case 'activeNotifications':
          return status == 'running' ? active : null;
        case 'rebindNotifications':
          rebinds++;
          if (rebindWorks) status = 'running';
          return true;
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(share, null));

  Map<String, Object?> whatsapp(String title, String? text, {bool ongoing = false}) =>
      {'packageName': 'com.whatsapp', 'title': title, 'content': text, 'onGoing': ongoing, 'postTime': 1};

  test('reads the notifications that are on the phone', () async {
    active = [whatsapp('Rahul', 'lab record due Friday'), whatsapp('Backup', 'in progress', ongoing: true)];
    final r = await PhoneSkills.readNotifications('');
    expect(r['notifications'], [
      {'app': 'WhatsApp', 'from': 'Rahul', 'text': 'lab record due Friday'}
    ]);
  });

  test('one already cleared from the shade is read too, and one still showing is read once', () async {
    // Android's listener answers with the recent notifications first (newest first), then the ones showing.
    active = [whatsapp('Amma', 'call me'), whatsapp('Rahul', 'lab record due Friday'), whatsapp('Amma', 'call me')];
    final r = await PhoneSkills.readNotifications('');
    expect(r['notifications'], [
      {'app': 'WhatsApp', 'from': 'Amma', 'text': 'call me'},
      {'app': 'WhatsApp', 'from': 'Rahul', 'text': 'lab record due Friday'},
    ]);
  });

  test('a notification without text does not stop the others being read', () async {
    active = [whatsapp('Photo', null), whatsapp('Amma', 'call me')];
    final r = await PhoneSkills.readNotifications('whatsapp');
    expect((r['notifications'] as List).single['from'], 'Amma');
  });

  test('an empty notification shade is "no new notifications", not a fault', () async {
    final r = await PhoneSkills.readNotifications('');
    expect(r['error'], isNull);
    expect(r['notifications'], isEmpty);
    expect(rebinds, 0);
  });

  test('access given but listener not started: starts it, then reads', () async {
    status = 'not_started';
    active = [whatsapp('Rahul', 'hi')];
    final r = await PhoneSkills.readNotifications('');
    expect(rebinds, 1);
    expect(r['notifications'], hasLength(1));
  });

  test('says so when Android will not start the listener', () async {
    status = 'not_started';
    rebindWorks = false;
    final r = await PhoneSkills.readNotifications('');
    expect(r['error'], contains('OFF and ON'));
  });

  test("access to Karen's current listener is off: says so, and does not count as working", () async {
    status = 'off';
    final r = await PhoneSkills.readNotifications('');
    expect(r['error'], contains('notification access is off'));
    expect(await PhoneSkills.notificationsAllowed(), isFalse);
    expect(await PhoneSkills.notificationsWorking(), isFalse);
  });
}
