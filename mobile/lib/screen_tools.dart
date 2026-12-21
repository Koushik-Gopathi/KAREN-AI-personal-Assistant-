// Brain tools for Karen over other apps: her icon on or off, and Screen questions (see GLOSSARY.md).
import 'background.dart';
import 'screen.dart';
import 'store.dart';

class ScreenTools {
  static const icon = 'screen_icon';

  /// Only offered for a question asked from the icon; the Brain answers it itself, in a private call.
  static const question = 'screen_question';

  /// Karen's icon; tests swap in a fake.
  static KarenIcon device = AndroidScreen.instance;

  /// Keeps the app alive while the icon is on; tests swap in a fake.
  static Future<bool> Function() keepRunning = BackgroundListening.refresh;

  static Map<String, dynamic> _tool(String name, String description, Map<String, dynamic> props, List<String> required) => {
        'type': 'function',
        'function': {
          'name': name,
          'description': description,
          'parameters': {'type': 'object', 'properties': props, 'required': required},
        },
      };

  static final tools = [
    _tool(
        icon,
        "Your round icon on top of other apps. stay: for 'stay on screen'. leave: for 'leave my screen'. "
            'allow_reading: open the setting that lets you read the screen when asked, after a yes.',
        {
          'action': {
            'type': 'string',
            'enum': ['stay', 'leave', 'allow_reading'],
          },
        },
        ['action']),
  ];

  static final questionTool = _tool(
      question,
      'Answer a question about what is on the user\'s screen right now ("explain this", "summarise", "what does it '
          'say"). You get no text back: the answer is spoken for you.',
      {
        'question': {'type': 'string', 'description': "the user's question, complete"},
      },
      ['question']);

  static String status(String name, Map args) => name == question
      ? 'reading your screen'
      : args['action'] == 'leave'
          ? 'removing my icon'
          : 'putting my icon on your screen';

  static const _restricted = "If Android says the setting is restricted: open Karen's App info, tap the three dots at the "
      'top, choose "Allow restricted settings", then try again.';

  static Future<Map<String, dynamic>> run(Map<String, dynamic> args) async {
    switch (args['action']) {
      case 'stay':
        final can = await device.access();
        if (!can.supported) return {'error': 'this phone needs Android 8 or newer for the icon'};
        if (!can.overlay) {
          await device.openSettings('overlay');
          return {
            'needs': 'permission to show over other apps',
            'tell_user': 'I opened the page: turn on Karen there, come back, and say "stay on screen" again.',
          };
        }
        await set(true);
        if (!await keepRunning()) {
          await set(false);
          return {'error': "Android didn't allow it. Karen must be open on the screen to turn it on."};
        }
        return {
          'done': 'The icon shows when the user leaves Karen. Tap it and ask; drag it to the X to remove it.',
          if (!can.reading)
            'ask': "You can't read the screen yet. Ask if they want that: it needs Accessibility access, you read only "
                'when asked, passwords, codes and bank apps are left out, and some bank apps may complain while it is on. '
                'On a yes call allow_reading. The icon works without it for other questions.',
        };
      case 'leave':
        await set(false);
        await keepRunning();
        return {'done': 'The icon is gone.'};
      case 'allow_reading':
        if ((await device.access()).reading) return {'done': 'Reading the screen is already allowed.'};
        return await device.openSettings('reading')
            ? {'opened': 'Accessibility settings', 'tell_user': 'Find "Karen: read my screen" and turn it on. $_restricted'}
            : {'error': "couldn't open the settings; the user can find it under Settings > Accessibility"};
      default:
        return {'error': 'action must be stay, leave or allow_reading'};
    }
  }

  /// Remembers whether the icon is wanted, and takes it off the screen when it isn't.
  static Future<void> set(bool on) async {
    Store.instance.screenIcon = on;
    await Store.instance.save();
    if (!on) await device.hide();
  }

  /// What the Brain is told when there was nothing to read; it says this to the user in their language.
  static Map<String, dynamic> unreadable(String problem) => switch (problem) {
        'off' => {
            'error': 'reading the screen is not allowed on this phone (any more)',
            'tell_user': 'Open Karen and say "let me read the screen" to turn it on.',
          },
        'private' => {'error': 'this is a bank, payment or password app or page, which you never read; say so'},
        'locked' => {'error': 'the phone is locked, and you never read the screen from the lock screen; say so'},
        _ => {'error': "there is no text you can read on this screen (maybe a picture, a video or a game); say so, don't guess"},
      };
}
