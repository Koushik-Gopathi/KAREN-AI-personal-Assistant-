// Brain tools for Chosen chats and email senders (specs 3 and 4, see GLOSSARY.md). The user says which
// chats, people and email senders Karen may read; everything goes through [MessageSource].
import 'messages.dart';
import 'planner_tools.dart';
import 'store.dart';

Map<String, dynamic> _tool(String name, String description,
        [Map<String, dynamic> props = const {}, List<String> required = const []]) =>
    {
      'type': 'function',
      'function': {
        'name': name,
        'description': description,
        'parameters': {'type': 'object', 'properties': props, 'required': required},
      },
    };

Map<String, dynamic> _str(String d) => {'type': 'string', 'description': d};

class MessageTools {
  /// Where Chosen chats live; tests swap in a fake.
  static MessageSource source = ChannelMessageSource();

  static final tools = [
    _tool(
        'choose_chat',
        "Let Karen read a WhatsApp chat or person, or emails from a sender or domain ('watch the CSE-B class "
            "group', 'watch emails from amrita.edu'); by yourself you read only these. If it returns choose, ask which one; if it returns "
            'needs_confirmation, read will_do out and call again with confirmed true only after a yes.',
        {
          'who': _str("the chat, person, email sender or domain, in the user's words"),
          'confirmed': _confirmed,
        },
        ['who']),
    _tool(
        'unchoose_chat',
        "Stop reading a chat, person or email sender and delete what was kept from it ('stop watching College "
            "memes'). Read will_do out first.",
        {'who': _str("which one, in the user's words"), 'confirmed': _confirmed},
        ['who']),
    _tool('chosen_chats', "The chats, people and email senders Karen reads ('which chats are you watching?')."),
    _tool('set_my_names', "The names the user goes by, so Karen notices when a chosen group mentions them ('my name "
        "is Koushik', 'in groups they call me KG').", {'names': _str('comma-separated, e.g. "Koushik, KG"')}, ['names']),
    _tool('forget_messages',
        "Delete every message Karen kept from chats and email ('forget my messages'). Read will_do out first.", {
      'confirmed': _confirmed,
    }),
  ];

  static const _confirmed = {'type': 'boolean', 'description': 'true only after the user agreed to the read-back'};

  static final names = {for (final t in tools) t['function']['name'] as String};

  static String status(String name) => switch (name) {
        'choose_chat' => 'choosing the chat',
        'unchoose_chat' => 'stopping that chat',
        'chosen_chats' => 'checking which chats I read',
        'set_my_names' => 'noting your name',
        'forget_messages' => 'forgetting your messages',
        _ => name.replaceAll('_', ' '),
      };

  static Future<Map<String, dynamic>> run(String name, Map<String, dynamic> args) async {
    String arg(String k) => '${args[k] ?? ''}'.trim();
    bool flag(String k) => args[k] == true || arg(k) == 'true';
    switch (name) {
      case 'choose_chat':
        final who = arg('who');
        if (who.isEmpty) return {'error': 'say which chat, person or email sender to watch'};
        // An email address or domain is taken as said: the listener matches senders against it.
        if (_emailLike.hasMatch(who)) return _watch(who.toLowerCase());
        final seen = await source.chatsSeen();
        final (found, sure) = _find(who, seen);
        if (found.length > 1 || (found.isNotEmpty && !sure)) {
          return {'choose': found, 'instruction': 'Ask the user which one they mean, then call choose_chat with that name.'};
        }
        if (found.isEmpty && !flag('confirmed')) {
          return {
            'needs_confirmation': true,
            'will_do': "I haven't seen a chat called $who in your notifications yet. Shall I watch for it anyway?",
          };
        }
        return _watch(found.isEmpty ? who : found.single);
      case 'unchoose_chat':
        final chosen = await source.chosenChats();
        final (found, sure) = _find(arg('who'), chosen);
        if (found.isEmpty) return {'error': "not watching anything like \"${arg('who')}\"", 'watching': chosen};
        if (found.length > 1 || !sure) {
          return {'choose': found, 'instruction': 'Ask the user which one they mean, then call unchoose_chat with that name.'};
        }
        if (!flag('confirmed')) {
          return {
            'needs_confirmation': true,
            'will_do': "I'll stop reading ${found.single} and delete the messages I kept from it. Okay?",
          };
        }
        await source.setChosenChats([...chosen]..remove(found.single));
        return {'stopped': found.single};
      case 'chosen_chats':
        return {'watching': await source.chosenChats()};
      case 'set_my_names':
        final names = arg('names').split(RegExp(r'\s*(?:,|\band\b|\bor\b)\s*')).where((n) => n.isNotEmpty).toList();
        if (names.isEmpty) return {'error': 'say the name the user goes by'};
        await source.setUserNames(names);
        return {'noted': names};
      case 'forget_messages':
        if (!flag('confirmed')) {
          return {
            'needs_confirmation': true,
            'will_do': "I'll delete every message I've kept from your chats and email senders, at once. "
                "I'll keep watching the same chats. Okay?",
          };
        }
        await source.forgetMessages();
        Store.instance.contacted.clear();
        Store.instance.chats.forgetLive();
        Store.instance.planner.forgetReplies(); // each reply Offer holds a message too
        await PlannerTools.saveAndShowCount();
        await Store.instance.forgetDamaged();
        return {'done': "Done. I've deleted every message I kept."};
      default:
        return {'error': 'unknown tool $name'};
    }
  }

  /// "amrita.edu", "meera@amrita.edu" or "@amrita.edu": no spaces, ending in a dot and letters.
  static final _emailLike = RegExp(r'^[^\s@]*@?[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}$', caseSensitive: false);

  static Future<Map<String, dynamic>> _watch(String chat) async {
    final chosen = await source.chosenChats();
    if (!chosen.contains(chat)) await source.setChosenChats([...chosen, chat]);
    return {'watching': chat};
  }

  /// The chats [said] could mean, and whether Karen is sure. The same name wins outright; otherwise every
  /// chat whose words the user's words start ("CSE B" → "CSE-B class 2026"); failing that, chats that are
  /// only close (a misheard word), which are never sure.
  static (List<String>, bool) _find(String said, List<String> chats) {
    final key = _words(said).join(' ');
    final same = chats.where((c) => _words(c).join(' ') == key);
    if (same.isNotEmpty) return ([same.first], true);
    final starts = chats.where((c) => _matches(said, c, _starts)).toList();
    if (starts.isNotEmpty) return (starts, true);
    return (chats.where((c) => _matches(said, c, _close)).toList(), false);
  }

  static List<String> _words(String s) =>
      s.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((w) => w.isNotEmpty).toList();

  /// Every word said fits a different word of the chat's name.
  static bool _matches(String said, String chat, bool Function(String said, String word) fits) {
    final left = _words(chat);
    final words = _words(said);
    if (words.isEmpty) return false;
    for (final w in words) {
      final i = left.indexWhere((c) => fits(w, c));
      if (i < 0) return false;
      left.removeAt(i);
    }
    return true;
  }

  static bool _starts(String said, String word) => word.startsWith(said);

  /// One letter off the start of [word] ("colege" → "college"), for words of four letters or more.
  static bool _close(String said, String word) {
    if (_starts(said, word)) return true;
    if (said.length < 4) return false;
    for (var n = said.length - 1; n <= said.length + 1; n++) {
      if (n <= word.length && _distance(said, word.substring(0, n)) <= 1) return true;
    }
    return false;
  }

  /// Levenshtein distance.
  static int _distance(String a, String b) {
    var row = [for (var j = 0; j <= b.length; j++) j];
    for (var i = 1; i <= a.length; i++) {
      final next = [i];
      for (var j = 1; j <= b.length; j++) {
        final swap = row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1);
        next.add([row[j] + 1, next[j - 1] + 1, swap].reduce((x, y) => x < y ? x : y));
      }
      row = next;
    }
    return row[b.length];
  }
}
