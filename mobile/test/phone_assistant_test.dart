// The voice tools for the Phone's assistant (spec #40): Karen only opens Android's settings page and says what to
// tap there; she never picks herself. She also says which app the long-press opens now.
import 'package:anvi/phone_assistant.dart';
import 'package:anvi/store.dart';
import 'package:anvi/tools.dart';
import 'package:flutter_test/flutter_test.dart';

/// The phone's settings: which app is the assistant, and which page opens when Karen asks for one.
class FakeSettings implements PhoneAssistantSettings {
  PhoneAssistantState now = (available: true, karen: false, app: 'Gemini');
  String? page = 'assistant';
  int opened = 0;
  @override
  Future<PhoneAssistantState> state() async => now;
  @override
  Future<String?> open() async {
    opened++;
    return page;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeSettings phone;
  final store = Store.instance;

  setUp(() {
    PhoneAssistantTools.device = phone = FakeSettings();
    store.phoneAssistant = false;
  });

  Future<Map<String, dynamic>> run(String action, [String? app]) =>
      PhoneAssistantTools.run({'action': action, 'app': ?app});

  test('Karen can be asked by voice, and the Brain is told when to use it', () {
    final names = [for (final t in phoneTools) t['function']['name']];
    expect(names, contains(PhoneAssistantTools.name));
  });

  test('"be my phone\'s assistant" opens the page and says what to tap; Gemini stays until the user taps', () async {
    final r = await run('choose_karen');
    expect(phone.opened, 1);
    expect('${r['tell_user']}', allOf(contains('Digital assistant app'), contains('Karen')));
    expect(phone.now.karen, isFalse, reason: 'nothing changed by Karen herself');
  });

  test('when that page can\'t be opened, the nearest one opens and the menu is named', () async {
    phone.page = 'default_apps';
    expect('${(await run('choose_karen'))['tell_user']}', contains('Digital assistant app'));
    phone.page = 'settings';
    expect('${(await run('choose_karen'))['tell_user']}', contains('Default apps'));
    phone.page = null;
    expect((await run('choose_karen'))['error'], isNotNull);
  });

  test('already the assistant: nothing opens', () async {
    phone.now = (available: true, karen: true, app: null);
    final r = await run('choose_karen');
    expect(phone.opened, 0);
    expect('${r['done']}', contains('already'));
  });

  test('"go back to Gemini" opens the same page, and says to pick Gemini', () async {
    phone.now = (available: true, karen: true, app: null);
    final r = await run('choose_other', 'Gemini');
    expect(phone.opened, 1);
    expect('${r['tell_user']}', contains('Gemini'));
  });

  test('"which assistant is my phone using?"', () async {
    expect('${(await run('which'))['assistant']}', contains('Gemini'));
    phone.now = (available: true, karen: true, app: null);
    expect('${(await run('which'))['assistant']}', contains('you'));
  });

  test('a phone that doesn\'t allow another assistant: told so, and her icon suggested', () async {
    phone.now = (available: false, karen: false, app: null);
    final r = await run('choose_karen');
    expect(phone.opened, 0);
    expect('${r['error']}', contains('stay on screen'));
  });

  test('switched back by the phone, for example after an update: said when asked, once', () async {
    phone.now = (available: true, karen: true, app: null);
    await run('which');
    phone.now = (available: true, karen: false, app: 'Gemini');
    expect('${await run('which')}', contains('switched back'));
    expect('${await run('which')}', isNot(contains('switched back')));
  });
}
