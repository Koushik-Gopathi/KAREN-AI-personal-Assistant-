// The Brain tool for Chats (see GLOSSARY.md): a new one, back to an old one, finding something said before,
// and deleting one. What happens to them is up to [ChatStore].
import 'chats.dart';
import 'planner.dart' show Planner;
import 'store.dart';

class ChatTools {
  static const name = 'chats';

  /// On a result that repeats a private Chat; the Brain takes it out and treats the conversation as private.
  static const privateResult = '_private';

  static final tools = [
    {
      'type': 'function',
      'function': {
        'name': name,
        'description': "The user's saved Chats with you. search: what they asked or you answered before, when it isn't "
            "in this conversation; if nothing is found, say so. new: start a fresh Chat. open: go back to an old one. "
            'delete: read will_do out first.',
        'parameters': {
          'type': 'object',
          'properties': {
            'action': {
              'type': 'string',
              'enum': ['search', 'new', 'open', 'delete'],
            },
            'what': {'type': 'string', 'description': "topic words, or a Chat's id"},
            'day': {'type': 'string', 'description': 'search one day only, like 2026-12-19'},
            'confirmed': {'type': 'boolean', 'description': 'true only after a yes'},
          },
          'required': ['action'],
        },
      },
    },
  ];

  static String status(Map args) => switch (args['action']) {
        'new' => 'starting a new chat',
        'open' => 'opening the chat',
        'delete' => 'deleting the chat',
        _ => 'looking through our chats',
      };

  static Future<Map<String, dynamic>> run(Map<String, dynamic> args) async {
    final chats = Store.instance.chats;
    final what = '${args['what'] ?? ''}'.trim();
    switch (args['action']) {
      case 'new':
        await chats.startNew();
        return {'done': 'This is a new Chat now. The old one is kept.'};
      case 'open':
        final found = await _find(chats, what);
        if (found.length != 1) return _notOne(found, what);
        if (!await chats.openChat(found.single.id)) return {'error': 'that Chat is damaged and can\'t be opened'};
        final last = chats.open.turns.last;
        return {
          'opened': found.single.title,
          'last_question': _cut(last.you),
          'last_answer': _cut(last.karen),
          if (chats.open.private) privateResult: true,
        };
      case 'delete':
        final current = const {'', 'this', 'this chat', 'this one', 'current'}.contains(what.toLowerCase());
        final found = current
            ? chats.list().where((c) => c.id == chats.open.id).toList()
            : await _find(chats, what);
        if (found.length != 1) return _notOne(found, what);
        if (args['confirmed'] != true && '${args['confirmed']}' != 'true') {
          return {
            'needs_confirmation': true,
            'will_do': "I'll delete the chat \"${found.single.title}\" for good. Okay?",
            'id': found.single.id,
          };
        }
        await chats.delete(found.single.id);
        return {'deleted': found.single.title};
      case 'search':
        final day = DateTime.tryParse('${args['day'] ?? ''}');
        final found = await chats.search(what, day: day);
        if (found.isEmpty) return {'found': [], 'note': 'nothing like that in the saved Chats; tell the user so'};
        return {
          'found': [
            for (final m in found)
              {
                'when': Planner.spokenTime(m.turn.at),
                'chat': m.chat,
                'user_asked': _cut(m.turn.you),
                if (m.turn.karen.isNotEmpty) 'you_answered': _cut(m.turn.karen),
              }
          ],
          if (found.any((m) => m.private)) privateResult: true,
        };
      default:
        return {'error': 'action must be search, new, open or delete'};
    }
  }

  static Future<List<ChatInfo>> _find(ChatStore chats, String what) async {
    final exact = chats.list().where((c) => c.id == what).toList();
    return exact.isNotEmpty ? exact : await chats.about(what);
  }

  static Map<String, dynamic> _notOne(List<ChatInfo> found, String what) => found.isEmpty
      ? {'error': what.isEmpty ? 'say which Chat' : 'no Chat about "$what"'}
      : {
          'choose': [
            for (final c in found.take(4)) {'id': c.id, 'title': c.title, 'last_used': Planner.spokenTime(c.last)}
          ],
          'instruction': 'Ask the user which one, then call again with its id in what.',
        };

  static String _cut(String s) => s.length > 300 ? '${s.substring(0, 300)}…' : s;
}
