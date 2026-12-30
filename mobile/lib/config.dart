import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'brain_routes.dart';
import 'store.dart';

/// Settings for the phone app. Filled in by scanning the setup QR code that the
/// PC shows (📱 button → "Android app"), or typed in by hand.
class AnviConfig {
  String groqKey = '';
  String deepgramKey = '';
  String tavilyKey = '';
  String sarvamKey = ''; // Telugu/Hindi voice (optional)
  String openrouterKey = ''; // pay-as-you-go brain (optional)

  /// Pairing secret + addresses of Karen on the PC, used for PC actions.
  String pairToken = '';
  String lanUrl = '';
  String publicUrl = '';

  String groqModel = 'openai/gpt-oss-120b';
  String fallbackModel = 'openai/gpt-oss-20b';

  /// The brains Karen can think with. Groq is free but limited; OpenRouter needs the key from the
  /// setup code, and its paid models are much better at long multi-step jobs.
  static const brains = {
    'groq': {
      'label': 'Groq (free)',
      'spoken': 'Groq, the free one',
      'url': 'https://api.groq.com/openai/v1/chat/completions',
      'models': ['openai/gpt-oss-120b', 'openai/gpt-oss-20b'],
      'vision': 'qwen/qwen3.8-27b',
    },
    'openrouter_free': {
      'label': 'OpenRouter (free models)',
      'spoken': 'the free models on OpenRouter',
      'url': 'https://openrouter.ai/api/v1/chat/completions',
      'models': ['google/gemma-4-26b-a4b-it:free'],
      'vision': 'google/gemma-4-26b-a4b-it:free',
    },
    'mix': {
      'label': 'Smart mix (free chat, Haiku for work)',
      'spoken': 'Smart mix, free Groq for talk and paid Claude Haiku for work',
      'url': 'https://openrouter.ai/api/v1/chat/completions',
      'models': <String>[], // chosen per request by turnModels()
      'vision': 'qwen/qwen3.8-27b',
    },
    'openrouter': {
      'label': 'OpenRouter (paid, best)',
      'spoken': 'Claude Haiku, the paid one',
      'url': 'https://openrouter.ai/api/v1/chat/completions',
      'models': ['anthropic/claude-haiku-5.5', 'google/gemini-3.1-flash-lite'],
      'vision': 'google/gemini-3.1-flash-lite',
    },
  };

  /// The chosen brain, falling back to Groq when OpenRouter has no key.
  String get brainName {
    final chosen = Store.instance.brain;
    if (chosen != 'groq' && openrouterKey.isEmpty) return 'groq';
    return brains.containsKey(chosen) ? chosen : 'groq';
  }

  Map<String, dynamic> get brain => brains[brainName]!;

  static List<BrainRoute> routesOf(String name) =>
      [for (final m in (brains[name]!['models'] as List).cast<String>()) BrainRoute(name, m)];

  /// Where to send this turn, best first. The smart mix keeps free Groq for chat and pays for Claude only
  /// when the user asked for something to be done; each is the other's fallback. A single choice comes first
  /// and is left only when it can't answer, and then only for a free Brain: nobody is moved to a paid one.
  List<BrainRoute> turnRoutes(bool wantsAction) {
    final groq = routesOf('groq');
    return switch (brainName) {
      'mix' when wantsAction => [...routesOf('openrouter'), ...groq],
      'mix' => [...groq, ...routesOf('openrouter')],
      'groq' => [...groq, if (openrouterKey.isNotEmpty) ...routesOf('openrouter_free')],
      final name => [...routesOf(name), ...groq],
    };
  }

  /// The models of a choice, in the order they are asked, for Settings.
  static String modelsOf(String name) {
    String list(String name) => (brains[name]!['models'] as List).join(', then ');
    return name == 'mix' ? 'For talk: ${list('groq')}. For work: ${list('openrouter')}' : list(name);
  }

  String urlFor(String provider) => '${brains[provider]!['url']}';
  String keyFor(String provider) => provider == 'groq' ? groqKey : openrouterKey;
  List<String> get brainModels => [for (final r in turnRoutes(true)) r.model];
  String get brainUrl => urlFor(brainName == 'mix' ? 'groq' : brainName);
  String get brainKey => keyFor(brainName == 'mix' ? 'groq' : brainName);
  String get visionModel => '${brain['vision']}';
  String sttModel = 'nova-3';
  String sttLanguage = 'en-IN';
  String voice = 'aura-asteria-en';

  bool get ready => groqKey.isNotEmpty && deepgramKey.isNotEmpty;
  bool get hasPc => pairToken.isNotEmpty && (lanUrl.isNotEmpty || publicUrl.isNotEmpty);

  static const _fields = ['groqKey', 'deepgramKey', 'tavilyKey', 'sarvamKey', 'openrouterKey', 'pairToken', 'lanUrl',
      'publicUrl'];

  static Future<AnviConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    final c = AnviConfig();
    c._set(Map.fromEntries(_fields.map((f) => MapEntry(f, prefs.getString(f) ?? ''))));
    return c;
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    final values = _values();
    for (final f in _fields) {
      await prefs.setString(f, values[f]!);
    }
  }

  /// Returns false if [raw] isn't a Karen setup code.
  bool applySetupCode(String raw) {
    try {
      final data = jsonDecode(raw);
      if (data is! Map || data['anvi'] != 1) return false;
      groqKey = '${data['groq'] ?? ''}'.trim();
      deepgramKey = '${data['deepgram'] ?? ''}'.trim();
      tavilyKey = '${data['tavily'] ?? ''}'.trim();
      sarvamKey = '${data['sarvam'] ?? ''}'.trim();
      openrouterKey = '${data['openrouter'] ?? ''}'.trim();
      pairToken = '${data['token'] ?? ''}'.trim();
      lanUrl = _trimUrl('${data['lan'] ?? ''}');
      publicUrl = _trimUrl('${data['public'] ?? ''}');
      return ready;
    } catch (_) {
      return false;
    }
  }

  static String _trimUrl(String url) => url.trim().replaceAll(RegExp(r'/+$'), '');

  Map<String, String> _values() => {
        'groqKey': groqKey,
        'deepgramKey': deepgramKey,
        'tavilyKey': tavilyKey,
        'sarvamKey': sarvamKey,
        'openrouterKey': openrouterKey,
        'pairToken': pairToken,
        'lanUrl': lanUrl,
        'publicUrl': publicUrl,
      };

  void _set(Map<String, String> v) {
    groqKey = v['groqKey']!;
    deepgramKey = v['deepgramKey']!;
    tavilyKey = v['tavilyKey']!;
    sarvamKey = v['sarvamKey']!;
    openrouterKey = v['openrouterKey']!;
    pairToken = v['pairToken']!;
    lanUrl = v['lanUrl']!;
    publicUrl = v['publicUrl']!;
  }
}
