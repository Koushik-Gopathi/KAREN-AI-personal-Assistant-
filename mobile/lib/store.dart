import 'dart:convert';

import 'package:path_provider/path_provider.dart';

import 'chats.dart';
import 'city.dart';
import 'diag.dart';
import 'memories.dart';
import 'people.dart';
import 'planner.dart';
import 'safe_file.dart';
import 'triage.dart';

/// Karen's saved state on the phone: settings and long-term memory in one JSON file in the app's private
/// storage, and Chats in files of their own.
class Store {
  Store._();
  static final Store instance = Store._();

  // --- settings ----------------------------------------------------------------
  String wakeWord = 'Karen';
  String voice = 'aura-asteria-en';
  String language = 'english'; // english | telugu | hindi | auto
  bool speakReplies = true;
  bool backgroundListening = false; // keeps listening in Recents / after swiping the app away; the biggest battery use
  bool screenIcon = false; // Karen's icon on top of other apps, until the user removes it
  bool phoneAssistant = false; // Karen was the Phone's assistant when last seen, to tell if the phone switched it back
  bool bargeIn = true; // talking while Karen speaks interrupts her
  bool sounds = true;
  String brain = 'groq'; // groq | openrouter_free | openrouter

  /// Karen has said that the OpenRouter credit is finished; false again once a paid answer works.
  bool creditFinishedSaid = false;

  /// The question Karen was working on when the user left her app; null once she is done with it. Still here when
  /// she starts, it was stopped in the middle.
  String? unfinished;

  static const voices = {
    'aura-asteria-en': 'Asteria (US, female)',
    'aura-luna-en': 'Luna (US, female)',
    'aura-stella-en': 'Stella (US, female)',
    'aura-athena-en': 'Athena (UK, female)',
    'aura-hera-en': 'Hera (US, female)',
    'aura-orion-en': 'Orion (US, male)',
    'aura-arcas-en': 'Arcas (US, male)',
    'aura-perseus-en': 'Perseus (US, male)',
    'aura-angus-en': 'Angus (Irish, male)',
    'aura-orpheus-en': 'Orpheus (US, male)',
    'aura-helios-en': 'Helios (UK, male)',
    'aura-zeus-en': 'Zeus (US, male)',
  };
  static const brains = {'groq': 'Groq (free)', 'openrouter_free': 'OpenRouter (free models)',
      'mix': 'Smart mix (free chat, Haiku for work)', 'openrouter': 'OpenRouter (paid, best)'};
  static const languages = {'english': 'English', 'telugu': 'Telugu', 'hindi': 'Hindi', 'auto': 'Same as I speak'};
  static const languageCodes = {'english': 'en', 'telugu': 'te', 'hindi': 'hi', 'auto': ''};

  // --- memory & history ----------------------------------------------------------
  final memories = <Map<String, dynamic>>[]; // {fact, added}
  ChatStore chats = ChatStore();
  List<Object?> _oldHistory = []; // from before Chats, only while it couldn't be moved into them
  final contacted = <RecentPerson>[]; // whom Karen called or messaged for the user, the latest last
  final knownPeople = <KnownPerson>[]; // whom the user means by a name: "Amma" is Lakshmi Devi
  final protocols = <String, Map<String, dynamic>>{}; // key -> {name, steps, saved, runs}
  City? city; // where the user is; null until they said it or it was guessed
  Planner planner = Planner(); // Offers and Deadlines (specs 1 and 2)
  TriageState triage = TriageState(); // the last message checked and today's spend (specs 3 and 4)

  /// 2: background listening became off unless chosen, so a "true" saved as the old default doesn't count.
  static const _settingsVersion = 2;

  SafeFile? _file;

  Future<void> load() async {
    final dir = await getApplicationDocumentsDirectory();
    await _writing;
    _file = SafeFile('${dir.path}/karen_state.json');
    _oldHistory = [];
    final data = await _file!.read((json) => json as Map) ?? {}; // empty on the first run: keep the defaults
    var bad = 0;
    Map section(String name) {
      if (data[name] is! Map?) bad++;
      return data[name] is Map ? data[name] : {};
    }

    final s = section('settings');
    T setting<T>(String name, T now) => s[name] is T ? s[name] : now;
    wakeWord = setting('wake_word', wakeWord);
    voice = voices.containsKey(s['voice']) ? s['voice'] : voice;
    language = languages.containsKey(s['language']) ? s['language'] : language;
    speakReplies = setting('speak_replies', speakReplies);
    if (setting<num>('version', 1) >= 2) backgroundListening = setting('background_listening', backgroundListening);
    screenIcon = setting('screen_icon', screenIcon);
    phoneAssistant = setting('phone_assistant', phoneAssistant);
    bargeIn = setting('barge_in', bargeIn);
    sounds = setting('sounds', sounds);
    brain = brains.containsKey(s['brain']) ? s['brain'] : brain;
    creditFinishedSaid = s['credit_finished_said'] == true;
    memories.addAll(readEach(data['memories'], (m) {
      if (m['fact'] is! String) throw const FormatException('no fact');
      return Map<String, dynamic>.from(m);
    }, () => bad++));
    unfinished = data['unfinished'] is String ? data['unfinished'] : null;
    try {
      if (data['city'] != null) city = City.fromJson(data['city'] as Map);
    } catch (_) {
      bad++;
    }
    contacted.addAll(readEach(data['contacted'], RecentPerson.fromJson, () => bad++));
    knownPeople.addAll(readEach(data['known_people'], KnownPerson.fromJson, () => bad++));
    if (data['history'] is List) _oldHistory = data['history'];
    section('protocols').forEach((key, p) {
      if (p is Map && p['name'] is String && p['steps'] is List) {
        protocols['$key'] = {...Map<String, dynamic>.from(p), if (p['runs'] is! num) 'runs': 0};
      } else {
        bad++;
      }
    });
    if (data.containsKey('planner')) planner = Planner.fromJson(section('planner'), onBad: () => bad++);
    if (data.containsKey('triage')) triage = TriageState.fromJson(section('triage'));
    if (bad > 0) {
      Diag.error("saved data: $bad entries couldn't be read");
      _file!.keepOriginal();
    }
    try {
      if (await chats.load(dir, oldHistory: _oldHistory)) _oldHistory = [];
    } catch (_) {
      // no room on the phone: this Chat works, but isn't kept
    }
  }

  Future<void> _writing = Future.value();
  Future<bool>? _waiting; // a save that hasn't begun yet: it will write whatever is newest by then

  /// Saves the state as it is when its turn comes, one save after another. False when it couldn't be saved.
  Future<bool> save() {
    if (_file == null) return Future.value(true); // not loaded: nothing is kept
    return _waiting ??= _saveNext();
  }

  Future<bool> _saveNext() {
    final done = _writing.then((_) async {
      _waiting = null;
      try {
        await _file!.write(_state());
        _tellNotSaved = false; // the whole state is written each time, so nothing is missing now
        return true;
      } catch (e) {
        Diag.error('saving: $e');
        _tellNotSaved = true;
        return false;
      }
    });
    _writing = done;
    return done;
  }

  bool _tellNotSaved = false;

  /// What Karen says when something couldn't be saved since this was last asked; null when all is well. For Chats,
  /// which are saved after every answer, only when it begins.
  String? takeNotSaved() {
    final tell = _tellNotSaved || chats.tellNotSaved;
    _tellNotSaved = chats.tellNotSaved = false;
    return tell ? notSaved : null;
  }

  static const notSaved = "I couldn't save on your phone just now, so what's new may be lost when I'm closed. "
      'The storage may be full: please free some space.';

  /// Deletes the damaged files that were set aside: they may hold words from messages.
  Future<void> forgetDamaged() async {
    await _writing;
    await _file?.forgetDamaged();
  }

  /// Completes when everything saved so far is on the phone, or has failed.
  Future<void> get settled => _writing;

  String _state() => jsonEncode({
      'settings': {
        'version': _settingsVersion,
        'wake_word': wakeWord,
        'voice': voice,
        'language': language,
        'speak_replies': speakReplies,
        'background_listening': backgroundListening,
        'screen_icon': screenIcon,
        'phone_assistant': phoneAssistant,
        'barge_in': bargeIn,
        'sounds': sounds,
        'brain': brain,
        'credit_finished_said': creditFinishedSaid,
      },
      'memories': memories,
      if (unfinished != null) 'unfinished': unfinished,
      if (_oldHistory.isNotEmpty) 'history': _oldHistory,
      if (contacted.isNotEmpty) 'contacted': contacted,
      if (knownPeople.isNotEmpty) 'known_people': knownPeople,
      'city': ?city?.toJson(),
      'protocols': protocols,
      'planner': planner.toJson(),
      'triage': triage.toJson(),
    });

  String? setWakeWord(String word) {
    final clean = word.replaceAll(RegExp(r'[^A-Za-z ]'), '').trim();
    if (clean.length < 2 || clean.length > 20) return 'wake word must be 2-20 letters';
    wakeWord = clean[0].toUpperCase() + clean.substring(1);
    return null;
  }

  // --- people ----------------------------------------------------------------------
  /// Karen opened a call or a message for the user to [person], so they are among the first she thinks of next time.
  void hasContacted(RecentPerson person) {
    contacted
      ..removeWhere((p) => p.number == person.number)
      ..add(person);
    if (contacted.length > 50) contacted.removeAt(0);
    save();
  }

  /// The user calls [person] this, from now on.
  void knows(String called, SavedContact person) {
    final known = KnownPerson(called, person);
    knownPeople.removeWhere((k) => k.isFor(called));
    if (!known.isPlain) knownPeople.add(known);
    if (knownPeople.length > 200) knownPeople.removeAt(0);
    save();
  }

  /// The user no longer calls that person this. Returns who it was, null when she didn't know.
  String? forgetPerson(String called) {
    final known = knownAs(called, knownPeople)?.person;
    if (known == null) return null;
    knownPeople.removeWhere((k) => identical(k, known) || (k.picked && k.name == known.name));
    save();
    return known.name;
  }

  // --- memory ----------------------------------------------------------------------
  Map<String, dynamic> remember(String fact) {
    final f = fact.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (f.isEmpty) return {'error': 'nothing to remember'};
    if (memories.any((m) => '${m['fact']}'.toLowerCase() == f.toLowerCase())) return {'already_remembered': f};
    final now = DateTime.now();
    memories.add({'fact': f, 'added': '${now.day}/${now.month}/${now.year}'});
    if (memories.length > 1000) memories.removeAt(0);
    save();
    return {'remembered': f};
  }

  Map<String, dynamic> forget(String fact) {
    final words = RegExp(r'\w+').allMatches(fact.toLowerCase()).map((m) => m.group(0)!).where((w) => w.length > 2);
    final removed = memories
        .where((m) => words.isNotEmpty && words.every('${m['fact']}'.toLowerCase().contains))
        .map((m) => '${m['fact']}')
        .toList();
    // "who Nandan is", but not "Nandan likes tea"
    bool isWho(KnownPerson k) =>
        k.isFor(fact) || (saidWholeName(k.called, fact) && (RegExp(r'\bwho\b', caseSensitive: false).hasMatch(fact) || saidWholeName(k.name, fact)));
    final person = removed.isEmpty ? knownPeople.where(isWho).lastOrNull : null;
    if (person != null) return {'forgot': 'that ${person.called} is ${forgetPerson(person.called)}'};
    if (removed.isEmpty) return {'error': "nothing remembered matches '$fact'"};
    memories.removeWhere((m) => removed.contains('${m['fact']}'));
    save();
    return {'forgot': removed};
  }

  // --- protocols: named routines ("study mode") started by saying the name ---------------
  static String _protocolKey(String name) =>
      name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  Map<String, dynamic> saveProtocol(String name, Object? rawSteps) {
    final key = _protocolKey(name);
    if (key.length < 2 || key.length > 40) return {'error': "a protocol name must be 2-40 letters, like 'study mode'"};
    final parts = rawSteps is List
        ? rawSteps.map((x) => '$x')
        : '${rawSteps ?? ''}'.split(RegExp(r'\s*(?:\n|;|\bthen\b)\s*'));
    final steps = parts
        .map((x) => x.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((x) => x.isNotEmpty)
        .map((x) => x.length > 200 ? x.substring(0, 200) : x)
        .take(15)
        .toList();
    if (steps.isEmpty) return {'error': 'a protocol needs at least one step'};
    final replaced = protocols.containsKey(key);
    final now = DateTime.now();
    protocols[key] = {
      'name': name.trim(),
      'steps': steps,
      'saved': '${now.day}/${now.month}/${now.year}',
      'runs': protocols[key]?['runs'] ?? 0,
    };
    save();
    return {'saved': name.trim(), 'steps': steps, 'replaced': replaced, 'how_to_use': "say '${name.trim()}' to run it"};
  }

  Map<String, dynamic> deleteProtocol(String name) {
    final removed = protocols.remove(_protocolKey(name));
    if (removed == null) {
      return {'error': "no protocol called '$name'", 'saved_protocols': [for (final p in protocols.values) p['name']]};
    }
    save();
    return {'deleted': removed['name']};
  }

  Map<String, dynamic>? protocol(String name) => protocols[_protocolKey(name)];

  void markProtocolRun(String name) {
    final p = protocol(name);
    if (p == null) return;
    p['runs'] = (p['runs'] ?? 0) + 1;
    save();
  }

  /// The protocol a request names ("Karen, study mode please" -> study mode), if any.
  Map<String, dynamic>? protocolIn(String text) {
    final words = ' ${_protocolKey(text)} ';
    if (RegExp(r'\b(save|create|make|add|delete|remove|forget|edit|change|list|what|show)\b').hasMatch(words)) {
      return null; // talking about protocols, not starting one
    }
    Map<String, dynamic>? best;
    for (final p in protocols.values) {
      final key = _protocolKey('${p['name']}');
      if (words.contains(' $key ') && (best == null || key.length > _protocolKey('${best['name']}').length)) best = p;
    }
    return best;
  }

  String protocolPrompt() {
    if (protocols.isEmpty) return '';
    final names = protocols.values.map((p) => "'${p['name']}' (${(p['steps'] as List).length} steps)").join(', ');
    return 'Saved protocols the user triggers by saying their name: $names. When the user says one, call run_protocol '
        'and then carry out every step. ';
  }

  /// More is remembered than goes with every question.
  bool get hasOldMemories => memories.length > OldMemories.always;

  /// The older memories that [question] is about.
  List<String> oldMemories(String question) => !hasOldMemories
      ? const []
      : OldMemories.about(question,
          [for (final m in memories.take(memories.length - OldMemories.always)) '${m['fact']} (saved ${m['added']})']);

  String memoryPrompt() {
    if (memories.isEmpty) return '';
    final recent = memories.skip(hasOldMemories ? memories.length - OldMemories.always : 0);
    return 'Things the user asked you to remember: ${recent.map((m) => '${m['fact']} (saved ${m['added']})').join('; ')}. ';
  }
}
