// The Phone's assistant (see GLOSSARY.md): which app Android opens on the assistant gesture, and the voice tool
// that takes the user to the settings page where they pick it. Karen never picks herself: Android doesn't let an
// app ask for this, and the user may want to keep Gemini.
import 'package:flutter/services.dart';

import 'store.dart';

/// Whether the phone lets the user choose, whether Karen is the Phone's assistant, and if not, which app is.
typedef PhoneAssistantState = ({bool available, bool karen, String? app});

abstract class PhoneAssistantSettings {
  Future<PhoneAssistantState> state();

  /// Opens the nearest settings page Android has: `assistant` (where the assistant is picked), `default_apps` or
  /// `settings`. Null when none could be opened.
  Future<String?> open();
}

/// Through the `karen/screen` channel (ScreenChannel.kt and PhoneAssistant.kt).
class AndroidPhoneAssistant implements PhoneAssistantSettings {
  static const _channel = MethodChannel('karen/screen');

  @override
  Future<PhoneAssistantState> state() async {
    try {
      final r = await _channel.invokeMapMethod<String, Object?>('assistant') ?? {};
      return (available: r['available'] != false, karen: r['karen'] == true, app: r['app'] as String?);
    } on Exception {
      return (available: true, karen: false, app: null);
    }
  }

  @override
  Future<String?> open() async {
    try {
      return await _channel.invokeMethod<String>('openAssistant');
    } on Exception {
      return null;
    }
  }
}

class PhoneAssistantTools {
  static const name = 'phone_assistant';

  /// The phone's settings; tests swap in a fake.
  static PhoneAssistantSettings device = AndroidPhoneAssistant();

  static final tools = [
    {
      'type': 'function',
      'function': {
        'name': name,
        'description': "Which app the phone opens on its assistant gesture (a long-press of home or power, or a corner "
            "swipe, depending on the phone). choose_karen: 'be my phone's assistant'. choose_other: 'go back to "
            "Gemini'. which: 'which assistant is my phone using?'. You only open the settings page; the user picks.",
        'parameters': {
          'type': 'object',
          'properties': {
            'action': {
              'type': 'string',
              'enum': ['choose_karen', 'choose_other', 'which'],
            },
            'app': {'type': 'string', 'description': 'for choose_other: the app the user named, such as Gemini'},
          },
          'required': ['action'],
        },
      },
    },
  ];

  static String status(Map args) =>
      args['action'] == 'which' ? "checking your phone's assistant" : 'opening the assistant settings';

  static const _icon = 'Say "stay on screen" for your round icon instead: tap it and ask, from any app.';

  static Future<Map<String, dynamic>> run(Map<String, dynamic> args) async {
    final now = await device.state();
    final store = Store.instance;
    final switchedBack = store.phoneAssistant && !now.karen;
    if (store.phoneAssistant != now.karen) {
      store.phoneAssistant = now.karen;
      await store.save();
    }
    if (!now.available) {
      return {'error': "this phone doesn't let the user choose another assistant app; say so. $_icon"};
    }
    final current = now.karen ? 'you (Karen)' : now.app ?? 'another app, maybe Gemini or Google';
    switch (args['action']) {
      case 'which':
        return {
          'assistant': current,
          'gesture': 'Which press opens it (holding home, holding power or a corner swipe) depends on the phone.',
          if (switchedBack)
            'note': 'You were the assistant before: the phone switched back to $current, maybe after an update. '
                'Say how to choose you again if they want.',
        };
      case 'choose_karen':
        if (now.karen) return {'done': "You're already the phone's assistant."};
        return _open(now.app ?? 'Gemini', 'Karen', extra: ' On that page, turn on "Use text from screen" so I can '
            'answer about the screen without Accessibility access.');
      case 'choose_other':
        if (!now.karen) return {'done': '$current is already the phone\'s assistant, not you.'};
        final app = '${args['app'] ?? ''}'.trim();
        return _open('Karen', app.isEmpty ? 'the app they want, such as Gemini or Google' : app);
      default:
        return {'error': 'action must be choose_karen, choose_other or which'};
    }
  }

  static Future<Map<String, dynamic>> _open(String from, String to, {String extra = ''}) async {
    final where = switch (await device.open()) {
      'assistant' => 'Tap "Digital assistant app" and pick $to.',
      'default_apps' => 'Tap "Digital assistant app" (it may be called "Assist & voice input"), then pick $to.',
      'settings' => 'Open Apps, then Default apps, then "Digital assistant app", and pick $to. On some phones it is '
          'under Google or Assistant settings.',
      _ => null,
    };
    if (where == null) {
      return {'error': "couldn't open the settings; the user can find it in Settings, Apps, Default apps"};
    }
    return {
      'opened': 'the settings page',
      'tell_user': '$where $from stays until they do.$extra Which press opens the assistant depends on the phone; the '
          'page says.',
    };
  }
}
