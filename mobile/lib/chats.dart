/// Chats (see GLOSSARY.md): conversations with Karen, kept on the phone and carried on after the app is closed.
///
/// [ChatStore] keeps one file per Chat and a small index, and holds only the open Chat in memory.
/// [ChatContext] picks what of a Chat is sent to the Brain with the next question.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'brain_routes.dart' show Answerer;
import 'safe_file.dart';

/// One question and Karen's answer.
class Turn {
  final DateTime at;
  final String you;

  /// The answer as it is saved. Empty while she is still answering, or when she was stopped first.
  String karen;

  /// What she did for it, for the Chat history screen.
  List<String> steps;
  bool interrupted;

  /// The Brain that gave the answer; null when there was none, or it is from before this was kept.
  Answerer? by;

  /// The answer as it was spoken, when it repeated words from the user's messages: those are used while the
  /// app is open and never saved.
  String? live;

  Turn({required this.at, required this.you, this.karen = '', this.steps = const [], this.interrupted = false,
      this.by});

  /// Still being answered.
  bool get pending => karen.isEmpty && !interrupted;

  String get forBrain =>
      interrupted ? '[interrupted before replying; do not act on that request again unless asked]' : live ?? karen;

  Map<String, dynamic> toJson() => {
        'at': at.millisecondsSinceEpoch,
        'you': you,
        'karen': karen,
        if (steps.isNotEmpty) 'steps': steps,
        if (interrupted || pending) 'interrupted': true,
        if (by != null) 'by': by!.toJson(),
      };

  static Turn fromJson(Map json) => Turn(
        at: DateTime.fromMillisecondsSinceEpoch(json['at'] as int),
        you: json['you'] as String,
        karen: '${json['karen'] ?? ''}',
        steps: [for (final s in json['steps'] as List? ?? []) '$s'],
        interrupted: json['interrupted'] == true,
        by: Answerer.fromJson(json['by']),
      );
}

class Chat {
  final String id;
  final turns = <Turn>[];

  /// The first [summed] turns in short; later turns are sent as they were said.
  String summary = '';
  int summed = 0;

  /// Holds private answers, so nothing of it goes to a Brain that may not see them.
  bool private = false;

  /// Messages Karen repeated in this Chat since the app opened. Never saved.
  final heard = <String>[];

  /// Whether [answer] repeats one of those messages: four of its words in a row, or all of a short one.
  bool repeatsMessage(String answer) {
    final said = ' ${_plain(answer)} ';
    return heard.any((message) {
      final words = _plain(message).split(' ');
      if (words.length < 4) return words.length > 1 && said.contains(' ${words.join(' ')} ');
      return [for (var i = 0; i + 4 <= words.length; i++) words.sublist(i, i + 4).join(' ')].any((w) => said.contains(' $w '));
    });
  }

  static String _plain(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true), ' ').trim();

  Chat(this.id);

  /// The first question, shortened.
  String get title => turns.isEmpty ? 'New chat' : _title(turns.first.you);

  static String _title(String question) {
    var t = question.replaceAll(RegExp(r'\s+'), ' ').trim();
    t = t.replaceFirst(RegExp(r'^(?:(?:hey|ok|okay|hi)[\s,]+)?kar[ae]n[\s,.!]+(?=\S)', caseSensitive: false), '');
    if (t.length > 48) {
      final cut = t.lastIndexOf(' ', 48);
      t = '${t.substring(0, cut > 20 ? cut : 48)}…';
    }
    return t.isEmpty ? 'Chat' : t[0].toUpperCase() + t.substring(1);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'private': private,
        'summary': summary,
        'summed': summed,
        'turns': [for (final t in turns) t.toJson()],
      };

  /// Turns that can't be read are left out and counted by [onBad].
  static Chat fromJson(Map json, {void Function()? onBad}) {
    final chat = Chat(json['id'] as String)
      ..private = json['private'] == true
      ..summary = '${json['summary'] ?? ''}';
    final turns = json['turns'] as List;
    final summed = json['summed'] is num ? (json['summed'] as num).toInt().clamp(0, turns.length) : 0;
    chat.turns.addAll(readEach(turns.sublist(0, summed), Turn.fromJson, onBad));
    chat.summed = chat.turns.length;
    chat.turns.addAll(readEach(turns.sublist(summed), Turn.fromJson, onBad));
    if (chat.turns.isEmpty) throw const FormatException('nothing in it');
    return chat;
  }
}

/// A Chat in the list, without its words.
class ChatInfo {
  final String id, title;
  final DateTime started, last;
  final int turns;
  final bool private;
  const ChatInfo(this.id, this.title, this.started, this.last, this.turns, this.private);

  static ChatInfo of(Chat c) => ChatInfo(c.id, c.title, c.turns.first.at, c.turns.last.at, c.turns.length, c.private);

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'started': started.millisecondsSinceEpoch,
        'last': last.millisecondsSinceEpoch,
        'turns': turns,
        'private': private,
      };

  static ChatInfo fromJson(Map json) => ChatInfo(
      json['id'] as String,
      json['title'] as String,
      DateTime.fromMillisecondsSinceEpoch(json['started'] as int),
      DateTime.fromMillisecondsSinceEpoch(json['last'] as int),
      json['turns'] as int,
      json['private'] == true);
}

/// A turn found by [ChatStore.search].
class ChatMatch {
  final String chat; // its title
  final Turn turn;
  final bool private;
  const ChatMatch(this.chat, this.turn, this.private);
}

class ChatStore {
  final DateTime Function() now;
  ChatStore({this.now = DateTime.now});

  Directory? _dir; // null until loaded: then nothing is saved
  final _infos = <String, ChatInfo>{};
  final _deleted = <String>{}; // an answer still on its way must not bring one back
  late Chat _open = _fresh();

  /// The Chat the user is in. It is empty, and not in [list], until something is said.
  Chat get open => _open;

  /// Every saved Chat, the last used first.
  List<ChatInfo> list() => _infos.values.toList()..sort((a, b) => b.last.compareTo(a.last));

  // --- loading -------------------------------------------------------------------
  /// Reads the Chats kept in [dir] and opens the last one. [oldHistory] (questions and answers from before
  /// Chats) becomes one Chat a day. True when it is safely saved, so the old copy can go.
  Future<bool> load(Directory dir, {List<Object?> oldHistory = const []}) async {
    final folder = _dir = Directory('${dir.path}/chats');
    await folder.create(recursive: true);
    _infos.clear();
    _deleted.clear();
    String? openId;
    try {
      final index = jsonDecode(await File('${folder.path}/index.json').readAsString()) as Map;
      for (final c in index['chats'] as List) {
        final info = ChatInfo.fromJson(c as Map);
        _infos[info.id] = info;
      }
      openId = index['open'] as String?;
    } catch (_) {
      await _rebuild(folder); // first run, or a damaged index
      openId = list().firstOrNull?.id;
    }
    var moved = true;
    if (oldHistory.isNotEmpty) {
      try {
        openId = await _moveIn(oldHistory) ?? openId;
      } catch (_) {
        moved = false;
      }
    }
    _open = (openId == null ? null : await _readFile(openId)) ?? _fresh();
    await _saveIndex();
    return moved;
  }

  Future<void> _rebuild(Directory folder) async {
    _infos.clear();
    await for (final f in folder.list()) {
      final name = f.uri.pathSegments.last;
      if (f is! File || !name.endsWith('.json') || name == 'index.json') continue;
      final chat = await _readFile(name.substring(0, name.length - 5));
      if (chat != null && chat.turns.isNotEmpty) _infos[chat.id] = ChatInfo.of(chat);
    }
  }

  /// One Chat for each day of the old history; returns the last day's. Doing it twice gives the same Chats.
  Future<String?> _moveIn(List<Object?> old) async {
    final days = <String, Chat>{};
    for (final entry in old) {
      final Turn turn;
      try {
        turn = Turn.fromJson(entry as Map);
      } catch (_) {
        continue; // damaged
      }
      final day = DateTime(turn.at.year, turn.at.month, turn.at.day);
      final chat = days.putIfAbsent('day${day.millisecondsSinceEpoch}', () => Chat('day${day.millisecondsSinceEpoch}'));
      chat.turns.add(turn);
      // these answers may repeat messages
      if (turn.steps.any(const {'reading notifications', 'checking what I can do for you', 'on it'}.contains)) {
        chat.private = true;
      }
    }
    for (final chat in days.values) {
      if (_infos.containsKey(chat.id)) continue; // moved before, and maybe carried on since
      if (await _readFile(chat.id) case final before?) {
        _infos[chat.id] = ChatInfo.of(before);
        continue;
      }
      await _write(chat.id, jsonEncode(chat));
      final back = await _readFile(chat.id);
      if (back?.turns.length != chat.turns.length) throw const FileSystemException('not saved');
      _infos[chat.id] = ChatInfo.of(chat);
    }
    return days.isEmpty ? null : list().first.id;
  }

  // --- changing ------------------------------------------------------------------
  /// Saves [chat] as it is now. An empty or deleted Chat is not saved.
  Future<void> save(Chat chat) async {
    if (chat.turns.isEmpty || _deleted.contains(chat.id)) return;
    _infos[chat.id] = ChatInfo.of(chat);
    final words = jsonEncode(chat);
    try {
      await Future.wait([_write(chat.id, words), _saveIndex()]);
      _failing = tellNotSaved = false;
    } catch (_) {
      if (!_failing) tellNotSaved = true;
      _failing = true;
      rethrow;
    }
  }

  bool _failing = false;

  /// Chats have stopped being saved, and the user hasn't been told yet.
  bool tellNotSaved = false;

  Future<void> startNew() async {
    if (_open.turns.isEmpty) return;
    _open = _fresh();
    await _saveIndex();
  }

  /// Opens a saved Chat to carry on with; false when it can't be read.
  Future<bool> openChat(String id) async {
    final chat = await read(id);
    if (chat == null) return false;
    _open = chat;
    await _saveIndex();
    return true;
  }

  Future<void> delete(String id) async {
    _deleted.add(id);
    _infos.remove(id);
    if (_open.id == id) _open = _fresh();
    await Future.wait([_write(id, null), _saveIndex()]);
  }

  Future<void> clear() async {
    for (final id in {..._infos.keys, _open.id}) {
      await delete(id);
    }
    final dir = _dir;
    if (dir == null) return;
    await _next(() async {
      await for (final f in dir.list()) {
        // damaged ones, which aren't in the list
        final id = f.uri.pathSegments.last.split('.').first;
        if (f is File && id != 'index' && !_infos.containsKey(id)) await f.delete();
      }
    });
  }

  /// Forgets the message words held for the open Chat ("forget my messages").
  void forgetLive() {
    _open.heard.clear();
    for (final t in _open.turns) {
      t.live = null;
    }
  }

  // --- reading -------------------------------------------------------------------
  /// A Chat by id, without opening it; null when it is gone or damaged.
  Future<Chat?> read(String id) async => id == _open.id ? _open : await _readFile(id);

  /// Saved turns that mention [text], newest first: all of its words, or else any. [day] keeps to one day,
  /// and with no words gives everything from that day.
  Future<List<ChatMatch>> search(String text, {DateTime? day, int limit = 5}) async {
    final words = _words(text);
    if (words.isEmpty && day == null) return [];
    final from = day == null ? null : DateTime(day.year, day.month, day.day);
    final to = from == null ? null : DateTime(from.year, from.month, from.day + 1);
    final all = <ChatMatch>[], some = <ChatMatch>[];
    for (final info in list()) {
      if (from != null && (info.last.isBefore(from) || !info.started.isBefore(to!))) continue;
      final chat = await read(info.id);
      if (chat == null) continue;
      for (final t in chat.turns) {
        if (t.pending || (from != null && (t.at.isBefore(from) || !t.at.isBefore(to!)))) continue;
        final said = '${t.you} ${t.karen}'.toLowerCase();
        final hits = words.where(said.contains).length;
        if (hits == words.length) {
          all.add(ChatMatch(chat.title, t, chat.private));
        } else if (hits > 0) {
          some.add(ChatMatch(chat.title, t, chat.private));
        }
      }
    }
    final found = all.isNotEmpty ? all : some;
    found.sort((a, b) => b.turn.at.compareTo(a.turn.at));
    return found.take(limit).toList();
  }

  /// The Chats [said] could mean ("my chat about DBMS"): by title, or else by what was said in them.
  Future<List<ChatInfo>> about(String said) async {
    final words = _words(said);
    if (words.isEmpty) return [];
    final titled = list().where((c) => words.every(c.title.toLowerCase().contains)).toList();
    if (titled.isNotEmpty) return titled;
    final found = <ChatInfo>[];
    for (final info in list()) {
      final chat = await read(info.id);
      if (chat == null) continue;
      final all = [for (final t in chat.turns) '${t.you} ${t.karen}'].join(' ').toLowerCase();
      if (words.every(all.contains)) found.add(info);
    }
    return found;
  }

  static const _small = {
    'the', 'a', 'an', 'my', 'me', 'i', 'you', 'we', 'is', 'was', 'were', 'are', 'did', 'do', 'does', 'what', 'when',
    'which', 'that', 'this', 'it', 'of', 'on', 'in', 'to', 'for', 'and', 'or', 'with', 'about', 'ask', 'asked', 'tell',
    'told', 'said', 'say', 'chat', 'chats', 'conversation', 'question', 'questions', 'open', 'old', 'last', 'karen',
  };
  static List<String> _words(String s) => RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true)
      .allMatches(s.toLowerCase())
      .map((m) => m.group(0)!)
      .where((w) => !_small.contains(w))
      .toSet()
      .toList();

  // --- files ---------------------------------------------------------------------
  Chat _fresh() {
    var id = now().microsecondsSinceEpoch;
    while (_infos.containsKey('$id') || _deleted.contains('$id')) {
      id++;
    }
    return Chat('$id');
  }

  Future<Chat?> _readFile(String id) async {
    final dir = _dir;
    if (dir == null) return null;
    return _next(() => SafeFile('${dir.path}/$id.json').read((json) {
          var bad = false;
          final chat = Chat.fromJson(json as Map, onBad: () => bad = true);
          if (bad) _partly.add(id);
          return chat;
        }));
  }

  final _partly = <String>{}; // Chats with turns that couldn't be read: their file is kept before it is replaced

  Future<void> _saveIndex() => _write(
      'index',
      jsonEncode({
        'open': _open.turns.isEmpty ? null : _open.id,
        'chats': [for (final c in _infos.values) c.toJson()],
      }));

  Future<void> _writing = Future.value();

  /// Completes when everything saved so far is on the phone.
  Future<void> get settled => _writing;

  /// Runs [job] when the files are free: one at a time, in order.
  Future<T> _next<T>(Future<T> Function() job) {
    final done = _writing.then((_) => job());
    _writing = done.then((_) {}, onError: (_) {}); // one failed save must not stop the next
    return done;
  }

  /// Writes a file whole, or deletes it when [words] is null.
  Future<void> _write(String name, String? words) {
    final dir = _dir;
    if (dir == null) return Future.value();
    final path = '${dir.path}/$name.json';
    return _next(() async {
      if (words == null) return SafeFile(path).delete();
      if (_deleted.contains(name)) return;
      // the index can be made again from the Chats, so it needs no copy
      if (name == 'index') return SafeFile.replace(File(path), words);
      final file = SafeFile(path);
      if (_partly.contains(name)) file.keepOriginal();
      await file.write(words);
      _partly.remove(name);
    });
  }
}

/// What of a Chat goes to the Brain with the next question, within [room] characters.
class ChatContext {
  final List<Map<String, dynamic>> messages;

  /// How many turns, from where the summary ends, lost their question or answer for lack of room: the next
  /// summary should cover them.
  final int leftOut;
  const ChatContext(this.messages, this.leftOut);

  static final _fence = RegExp(r'```([^\n`]*)\n(.*?)```', dotAll: true);
  static const _shortAnswer = 240, _shortQuestion = 300, _lastAnswer = 1200;

  static Map<String, dynamic> _user(String text) => {'role': 'user', 'content': text};
  static Map<String, dynamic> _karen(String text) => {'role': 'assistant', 'content': text};
  static int _size(Map<String, dynamic> m) => jsonEncode(m).length;
  static String _cut(String text, int at) => text.length > at ? '${text.substring(0, at)}…' : text;

  /// Everything since the summary when it fits. Otherwise Karen's last answer, then the user's questions, then
  /// her older answers in short, each newest first until the room runs out.
  /// [before] leaves out that turn, the one being answered.
  static ChatContext of(Chat chat, String question, {required int room, Turn? before}) {
    final turns = chat.turns.sublist(chat.summed).where((t) => !t.pending && !identical(t, before)).toList();
    final asked = _user(question);
    final last = turns.length - 1;
    String answer(int i) => i == last ? turns[i].forBrain : turns[i].forBrain.replaceAll(_fence, '[code omitted]');

    final full = [
      for (final (i, t) in turns.indexed) ...[_user(t.you), _karen(answer(i))],
    ];
    var left = room - _size(asked);
    if (full.fold(0, (n, m) => n + _size(m)) <= left) return ChatContext([...full, asked], 0);

    final questions = List<Map<String, dynamic>?>.filled(turns.length, null);
    final answers = List<Map<String, dynamic>?>.filled(turns.length, null);
    bool put(List<Map<String, dynamic>?> into, int i, Map<String, dynamic> m) {
      if (_size(m) > left) return false;
      into[i] = m;
      left -= _size(m);
      return true;
    }

    if (turns.isNotEmpty) {
      put(questions, last, _user(_cut(turns[last].you, _shortQuestion)));
      put(answers, last, _karen(_cut(answer(last), _lastAnswer))) ||
          put(answers, last, _karen(_cut(answer(last), _shortAnswer)));
    }
    for (var i = last - 1; i >= 0; i--) {
      if (!put(questions, i, _user(_cut(turns[i].you, _shortQuestion)))) break;
    }
    for (var i = last - 1; i >= 0; i--) {
      if (questions[i] == null || !put(answers, i, _karen(_cut(answer(i), _shortAnswer)))) break;
    }
    var leftOut = 0;
    for (var i = 0; i < turns.length; i++) {
      if (questions[i] == null || answers[i] == null) leftOut = i + 1;
    }
    return ChatContext([
      for (var i = 0; i < turns.length; i++) ...[?questions[i], ?answers[i]],
      asked,
    ], leftOut);
  }
}
