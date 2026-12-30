/// "Which Brain are you using?": who answered and why, as facts for the Brain, and the tool that changes the choice.
library;

import 'brain_routes.dart';
import 'config.dart';
import 'store.dart';

class BrainTools {
  static const name = 'choose_brain';

  static final tools = [
    {
      'type': 'function',
      'function': {
        'name': name,
        'description': 'Change which Brain (AI) you think with, the same choice as in Settings, when the user says so: "use '
            'Smart mix" (free Groq for talk, paid Claude Haiku for work with several steps), "stay on Groq", "use the paid one". Which one you '
            'use now, why you changed, and what you spent today are in the facts about your Brain: never guess them or search '
            'the web for them.',
        'parameters': {
          'type': 'object',
          'properties': {
            'brain': {
              'type': 'string',
              'enum': [...Store.brains.keys],
              'description': 'openrouter is the paid one',
            },
            'confirmed': {'type': 'boolean', 'description': 'true only after a yes'},
          },
          'required': ['brain'],
        },
      },
    },
  ];

  static const status = 'changing my Brain';

  static String _choice(String brain) => '${AnviConfig.brains[brain]!['spoken']}';

  static Future<Map<String, dynamic>> run(Map<String, dynamic> args, AnviConfig cfg, String userText) async {
    final store = Store.instance;
    final brain = '${args['brain'] ?? ''}';
    if (!Store.brains.containsKey(brain)) return {'error': 'brain must be one of: ${Store.brains.keys.join(', ')}'};
    if (brain != 'groq' && cfg.openrouterKey.isEmpty) {
      return {
        'error': 'nothing changed: ${_choice(brain)} needs an OpenRouter key, and this phone has none',
        'tell_user': 'Add the key to Karen on the laptop, then scan the setup code again.',
      };
    }
    if (store.brain == brain) return {'already': _choice(brain)};
    // the only choice without a daily limit
    final agreed = '${args['confirmed']}' == 'true' || _namesPaid.hasMatch(userText);
    if (brain == 'openrouter' && !agreed) {
      return {
        'needs_confirmation': true,
        'will_do': "I'll use ${_choice(brain)} for everything. It is paid from your OpenRouter credit. Okay?",
      };
    }
    store.brain = brain;
    await store.save();
    return {'changed_to': _choice(brain)};
  }

  static final _namesPaid = RegExp(r'\b(?:paid|claude|haiku)\b', caseSensitive: false);

  /// What is true about the Brain that gets this question. [answers] are the earlier ones, oldest first.
  static String facts(Answerer now, List<Answerer> answers, DateTime time) {
    final last = answers.lastOrNull;
    final before = answers.reversed.where((a) => a.route.name != last!.route.name).firstOrNull;
    return ' The AI Brain you run on, for when the user asks (true and complete: never guess or search the web for it; '
        'say these names): This question went to $now. '
        '${last == null ? 'You have not answered anything else yet. ' : 'Your last answer came from $last. '}'
        '${before == null ? '' : 'Before that you used $before. '}'
        "The user's choice in Settings: ${_choice(Store.instance.brain)}. ${_spending(time)}";
  }

  static String _spending(DateTime time) {
    final spent = Store.instance.triage..startDay(time);
    final own = spent.spentToday, chosen = spent.chosenToday;
    return 'Spent today on paid Brains: ${_money(own + chosen)}. '
        '${own > 0 && chosen > 0 ? '${_money(own)} of it you spent by yourself, and ${_money(chosen)} because the user chose the '
            'paid Brain, which has no limit. ' : chosen > 0 ? 'The user chose the paid Brain, which has no limit. ' : ''}'
        'What you pay for by yourself (Smart mix, private Chats, checking messages) stops at ₹1 a day; then you go on with '
        'free Groq. This is only what you spent on this phone, not the voice services or the laptop.';
  }

  static String _money(double rupees) => switch ((rupees * 100).round()) {
        _ when rupees <= 0 => 'nothing',
        0 => 'less than 1 paisa',
        1 => '1 paisa',
        final paise when paise < 100 => '$paise paise',
        _ => '₹${rupees.toStringAsFixed(2)}',
      };
}
