import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:android_intent_plus/android_intent.dart';
import 'package:http/io_client.dart';
import 'package:url_launcher/url_launcher.dart';

import 'brain_tools.dart';
import 'chat_tools.dart';
import 'city.dart';
import 'config.dart';
import 'diag.dart';
import 'memories.dart';
import 'message_guard.dart';
import 'message_tools.dart';
import 'messages.dart' show messageWords;
import 'people.dart';
import 'phone_assistant.dart';
import 'phone_skills.dart';
import 'plain_error.dart';
import 'planner_tools.dart';
import 'screen_tools.dart';
import 'store.dart';
import 'vision.dart';
import 'voice.dart' show AnviError;

const _browserUa =
    'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36';
const _headers = {'User-Agent': _browserUa, 'Accept-Language': 'en-IN,en;q=0.9'};

// ---------------------------------------------------------------------------
// Tool definitions sent to the model
// ---------------------------------------------------------------------------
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

final phoneTools = [
  _tool(
      'web_search',
      'Search the internet and read the top pages. Use for anything current or uncertain: prices/rates, news, '
          "sports, events, releases, people's current roles, how-to questions.",
      {'query': _str("search query; add city/country and 'today' when relevant")},
      ['query']),
  _tool('get_news', 'Latest news headlines, optionally on a topic.', {'topic': _str('topic, or empty for top stories')}),
  _tool('get_weather', 'Real weather and forecast.', {'location': _str("city; empty = user's location")}),
  _tool(
      'set_city',
      'Remember the city the user says they are in or live in, in place of the guessed one: "I\'m in Hyderabad", "no, I live in '
          'Vizag". Not a place they only ask about or are going to.',
      {'city': _str('the city alone, in English')},
      ['city']),
  _tool('speed_test', "Measure this phone's internet download/upload speed and ping (takes ~15 s)."),
  _tool('open_link', 'Open a website, app link or search on the phone.', {'url': _str('URL, or text to search Google')},
      ['url']),
  _tool('call_number', "Open the phone's dialer ready to call a contact or number (the user taps call).",
      {'number': _str("the name as the user said it, or a phone number")}, ['number']),
  _tool('send_sms', 'Open an SMS with the message filled in; the user taps send. Same rules as whatsapp_message.', {
    'number': _str('the name as the user said it, or a phone number'),
    'message': {'type': 'string'},
    'confirmed': {'type': 'boolean'},
    'no_message': {'type': 'boolean'},
  }, ['number']),
  _tool(
      'whatsapp_message',
      'Open a WhatsApp chat with the message filled in; the user taps send. '
          "If the user hasn't said what to write, leave message out. Never put your words to the user in it.",
      {
        'number': _str('the name as the user said it, or a number with country code'),
        'message': _str("in the user's words where they gave them"),
        'confirmed': {'type': 'boolean', 'description': 'true only after a yes to what you read out'},
        'no_message': {'type': 'boolean', 'description': 'true only to just open the chat'},
      },
      ['number']),
  _tool(
      whoIsTool,
      'Whom the user means by a name, for calls and messages: "Amma is Lakshmi", "Nandan is someone else now", "forget who Nandan '
          'is", "who is Amma?". For this use it instead of remember and forget.',
      {
        'called': _str('what the user calls them, in their word: Amma'),
        'person': _str('the name in the contacts as the user said it: Lakshmi. Leave out to only ask'),
        'forget': {'type': 'boolean', 'description': 'true to forget it, or when it is someone else now'},
      },
      ['called']),
  _tool('set_alarm', 'Set an alarm on the phone, at a time the user gave; without one, ask.', {
    'hour': {'type': 'integer', 'description': '0-23'},
    'minute': {'type': 'integer', 'description': '0-59'},
    'label': _str('alarm label'),
  }, ['hour', 'minute']),
  _tool('set_timer', 'Start a countdown timer on the phone, for as long as the user said; else ask.',
      {'seconds': {'type': 'integer', 'description': 'length in seconds'}, 'label': _str('timer label')}, ['seconds']),
  _tool('navigate_to', 'Open Google Maps directions to a place.', {'place': _str('destination')}, ['place']),
  _tool(
      'look_with_camera',
      "Open the phone camera (or the gallery) so the user takes a photo, then answer a question about it: read a "
          'bill, notice, label, prescription or handwritten notes, identify an object, solve what is written. Use when '
          'the user asks you to look at / read / see something. The user taps the shutter.',
      {
        'question': _str('what the user wants to know about the photo'),
        'source': {
          'type': 'string',
          'enum': ['camera', 'gallery'],
          'description': 'gallery when the user means a photo they already have'
        },
      }),
  ...PhoneSkills.tools,
  ...PlannerTools.tools,
  ...MessageTools.tools,
  ...ChatTools.tools,
  ...BrainTools.tools,
  ...ScreenTools.tools,
  ...PhoneAssistantTools.tools,
];

String toolStatus(String name, Map args) => name == ChatTools.name ? ChatTools.status(args) : name == BrainTools.name ? BrainTools.status : name == PhoneAssistantTools.name ? PhoneAssistantTools.status(args) : name == ScreenTools.icon || name == ScreenTools.question ? ScreenTools.status(name, args) : PlannerTools.names.contains(name) ? PlannerTools.status(name) : MessageTools.names.contains(name) ? MessageTools.status(name) : PhoneSkills.names.contains(name) ? PhoneSkills.status(name, args) : switch (name) {
      'web_search' => 'searching: ${args['query'] ?? ''}',
      'get_news' => 'checking the news',
      'get_weather' => 'checking the weather',
      'set_city' => 'remembering your city',
      'speed_test' => 'running a speed test',
      'open_link' => 'opening link',
      'call_number' => 'opening dialer',
      'send_sms' || 'whatsapp_message' => 'preparing message',
      whoIsTool => args['forget'] == true ? 'forgetting who that is' : 'checking who that is',
      'set_alarm' => 'setting alarm',
      'set_timer' => 'starting timer',
      OldMemories.tool => 'looking through what I remember',
      'navigate_to' => 'opening maps',
      'look_with_camera' => args['source'] == 'gallery' ? 'opening your gallery' : 'opening the camera',
      'run_command' => 'running a command on your PC',
      'open_app' => 'opening ${args['name'] ?? 'app'} on your PC',
      _ => '${name.replaceAll('_', ' ')} on your PC',
    };

// ---------------------------------------------------------------------------
// Runs tools: web/news/weather on the phone, PC actions through Karen on the PC
// ---------------------------------------------------------------------------
class _Person {
  final String name;
  final SavedNumber? _number; // null when it isn't clear yet which of theirs
  final SavedContact? contact;
  final bool sure; // the user named them, or said yes to them
  final String called; // what the user called them, '' when they gave no name
  final List<SavedContact> others; // who else it may be
  _Person(this.name, this._number, this.contact, {required this.sure, required this.called, this.others = const []});

  /// With the country code, as WhatsApp needs it.
  String get number => _number?.international ?? '';
  String get dial => _number?.number ?? '';
}

class Tools {
  final AnviConfig cfg;
  final http.Client client;
  late final PcBridge pc = PcBridge(cfg);
  final _guard = MessageGuard(learned: Store.instance.knows);

  /// Whether what the user says in [turn] may answer Karen's question about a message.
  bool expectingWords(int turn) => _guard.expecting(turn);

  /// A new Chat has begun: Karen's questions from the one before are dropped.
  void startOver() => _guard.startOver();

  /// What the Brain should do now if the user just answered Karen's question about the person: go on with the one they
  /// mean, or ask about the next.
  Future<String?> goOn(int turn, String said, String lastReply) => _guard.answer(turn, said, lastReply, (name) async {
        final everyone = [for (final c in await contacts(ask: false) ?? <SavedContact>[]) if (c.numbers.isNotEmpty) c];
        final known = knownAs(name, Store.instance.knownPeople);
        if (known != null && !known.bySound) {
          if (known.person.among(everyone) case final person?) return Exactly(person);
        }
        return findPerson(name, everyone, recent: contactsOf(await _recent(), everyone));
      });

  /// Whom the user wrote with or called lately, by name: from notifications, where they are allowed, and what Karen
  /// opened for them. No message is read for this.
  static Future<List<RecentPerson>> _recent() async {
    var chats = const <RecentPerson>[];
    try {
      chats = await MessageTools.source.peopleSeen().timeout(const Duration(seconds: 2));
    } catch (_) {
      // without them she looks in the contacts only
    }
    return [...chats, ...Store.instance.contacted];
  }

  /// The phone's contacts, or null when Karen may not see them; with [ask] she asks for that. Tests swap in a fake.
  static Future<List<SavedContact>?> Function({bool ask}) contacts = PhoneSkills.contacts;
  Tools(this.cfg, this.client, {this.now = DateTime.now});

  final DateTime Function() now;

  /// [saying] is what Karen has said so far in this turn.
  Future<Map<String, dynamic>> run(String name, Map<String, dynamic> args, String userText, int turn,
      String lastReply, {String saying = ''}) async {
    args.removeWhere((_, v) => v == null || v == '');
    String arg(String k) => '${args[k] ?? ''}';
    bool flag(String k) => args[k] == true || arg(k) == 'true';
    int number(String k) => (args[k] is num) ? (args[k] as num).round() : int.tryParse(arg(k)) ?? 0;
    // null when the Brain left it out or it is no whole number: never 0
    int? whole(String k) => switch (args[k]) {
          final num n => n == n.roundToDouble() ? n.toInt() : null,
          final other => int.tryParse('$other'.trim()),
        };
    try {
      switch (name) {
        case 'web_search':
          return await webSearch(arg('query'));
        case 'get_news':
          return await getNews(arg('topic'));
        case 'get_weather':
          return await getWeather(arg('location'));
        case 'set_city':
          return await setCity(arg('city'));
        case 'speed_test':
          return await speedTest();
        case 'open_link':
          if (opensMessage(arg('url'))) {
            return {'error': 'nothing was opened: use whatsapp_message, send_sms or call_number, never a link'};
          }
          return await PhoneActions.openLink(arg('url'));
        case 'call_number' || 'send_sms' || 'whatsapp_message' || lookUpTool:
          final who = name == lookUpTool ? arg('name') : arg('number');
          final message = name == 'send_sms' || name == 'whatsapp_message';
          if (message) {
            final offer = _replyOfferFor(who, userText);
            if (offer != null) return offer;
            if (!_guard.mayMessage(turn, userText)) return MessageGuard.nobodyAsked;
          }
          final found = await _find(name, who, turn, userText, lastReply, message: message ? arg('message') : '', saying: saying);
          final person = found.person;
          if (person == null) return found.told!;
          final to = (number: person.number, name: person.name);
          var words = '';
          if (message) {
            final answer = _guard.check(
                to: to, person: person.contact, others: person.others, sure: person.sure, called: person.called, tool: name,
                message: arg('message'), confirmed: flag('confirmed'), empty: flag('no_message'),
                turn: turn, said: userText, karenSaid: lastReply, saying: saying);
            switch (answer) {
              case HoldMessage(:final result):
                return result;
              case OpenChat(message: final typed):
                words = typed;
            }
          } else if (person.contact case final contact? when !person.sure) {
            return _guard.askWho([contact],
                others: person.others, called: person.called, tool: name, turn: turn, said: userText, karenSaid: lastReply);
          }
          if (name == lookUpTool) {
            return {
              'contacts': [
                {'name': person.name, 'numbers': [for (final n in person.contact?.numbers ?? <SavedNumber>[]) n.number]}
              ]
            };
          }
          final result = name == 'call_number'
              ? await PhoneActions.dial(person.dial)
              : name == 'send_sms'
                  ? await PhoneActions.sms(person.dial, words)
                  : await PhoneActions.whatsapp(person.number, words);
          if (person.contact != null && result['error'] == null) {
            Store.instance.hasContacted(RecentPerson(person.name, DateTime.now(), number: person.number));
          }
          return {...result, if (person.name.isNotEmpty) 'contact': person.name};
        case whoIsTool:
          return await _whoIs(arg('called'), arg('person'), flag('forget'), turn, userText, lastReply);
        case 'set_alarm':
          final hour = whole('hour'), minute = args.containsKey('minute') ? whole('minute') : 0;
          if (hour == null || minute == null || hour < 0 || hour > 23 || minute < 0 || minute > 59 ||
              ClockWords.madeUp(userText, _justSaid(lastReply)) ||
              (hour == 0 && minute == 0 && !ClockWords.mayMeanMidnight('${_guard.allSaid(turn, userText)}\n$lastReply'))) {
            return {'ask_user': 'Nothing was set: the time is missing or not clear. Ask the user what time the alarm should ring, and stop there.'};
          }
          return await PhoneActions.alarm(hour, minute, arg('label'));
        case 'set_timer':
          final seconds = whole('seconds');
          if (seconds == null || seconds <= 0 || ClockWords.madeUp(userText, _justSaid(lastReply))) {
            return {'ask_user': 'Nothing was set: the length is missing or not clear. Ask the user how long the timer should run, and stop there.'};
          }
          if (seconds > 86400) return {'error': 'nothing was set: a timer runs for 24 hours at most; offer an alarm or a reminder'};
          return await PhoneActions.timer(seconds, arg('label'));
        case OldMemories.tool:
          final found = Store.instance.oldMemories(arg('about'));
          return found.isEmpty ? {'note': 'nothing older is remembered about that'} : {'remembered': found};
        case 'navigate_to':
          return await PhoneActions.navigate(arg('place'));
        case 'look_with_camera':
          return await PhoneVision.look(cfg, client, arg('question'), arg('source'));
        default:
          if (name == ChatTools.name) return await ChatTools.run(args);
          if (name == BrainTools.name) return await BrainTools.run(args, cfg, userText);
          if (name == ScreenTools.icon) return await ScreenTools.run(args);
          if (name == PhoneAssistantTools.name) return await PhoneAssistantTools.run(args);
          if (name == 'answer_offer') {
            final hold = _holdReply(number('id'), arg('decision'), arg('draft'), flag('confirmed'), userText, lastReply);
            if (hold != null) return hold;
          }
          if (PlannerTools.names.contains(name)) {
            final result = await PlannerTools.run(name, args);
            if (result['offer_instead'] != null) _guard.agreed(turn, '${result['number']}', '${result['message']}');
            return result;
          }
          if (MessageTools.names.contains(name)) return await MessageTools.run(name, args);
          if (PhoneSkills.names.contains(name)) {
            final result = await PhoneSkills.run(name, args);
            if (name == 'run_protocol' && result['steps'] is List) _guard.protocol(turn, (result['steps'] as List).join('\n'));
            return result;
          }
          return await pc.call(name, args, userText, turn, lastReply);
      }
    } catch (e) {
      Diag.error('$name: ${errorDetail(e)}');
      return {
        'error': switch (e) {
          AnviError() => e.message,
          TimeoutException() || http.ClientException() || IOException() =>
            "couldn't reach the internet; tell the user to check the connection and try again",
          _ => "that didn't work on this phone; try another way, or tell the user it didn't work",
        }
      };
    }
  }

  /// "Reply to Arjun" while a reply Offer for him is waiting: that one is answered, without opening WhatsApp.
  static Map<String, dynamic>? _replyOfferFor(String who, String userText) {
    if (who.trim().isEmpty || !RegExp(r'\b(reply|respond|answer)\b', caseSensitive: false).hasMatch(userText)) return null;
    final name = who.trim().toLowerCase();
    final offer = Store.instance.planner.waiting().where((o) =>
        o.kind == 'reply' && !o.isGroup && (o.who.toLowerCase() == name || o.who.toLowerCase().split(' ').first == name)).firstOrNull;
    return offer == null
        ? null
        : {
            'reply_offer_waiting': offer.id,
            'instruction': 'Nothing was opened: a reply Offer from ${offer.who} is waiting. If the user said what to write, '
                'call answer_offer with this id, decision yes and their words as draft; else read it out with offers_waiting.',
          };
  }

  /// A reply goes out straight from the notification, so its words must have been read to the user in Karen's last
  /// reply, and what the user said now must be a yes: the Brain can't look one up, or change one, and agree for them.
  static Map<String, dynamic>? _holdReply(
      int id, String decision, String draft, bool confirmed, String userText, String lastReply) {
    final offer = Store.instance.planner.waiting().where((o) => o.id == id && o.kind == 'reply').firstOrNull;
    if (offer == null || decision != 'yes') return null;
    final changed = draft.isNotEmpty && draft != offer.draft;
    if (changed && isQuestionToUser(draft) && !isUsersOwn(draft, userText)) return askWhatToSay(offer.who);
    final sends = !changed || (confirmed && draft == offer.readBack);
    final words = changed ? draft : offer.draft;
    if (!sends || (wasReadOut(words, lastReply) && isYes(userText))) return null;
    return {
      'needs_confirmation': true,
      'will_do': "Read this to the user word for word, then ask if you should send it to ${offer.who}: '$words'",
      messageWords: [offer.message, words],
    };
  }

  /// "Amma is Lakshmi", "Nandan is someone else now", "forget who Nandan is", "who is Amma?".
  Future<Map<String, dynamic>> _whoIs(String called, String who, bool forget, int turn, String userText, String lastReply) async {
    final nick = heardAs(called, '${_guard.allSaid(turn, userText)}\n$lastReply');
    if (nick == null) return {'error': 'nothing changed: the user did not say "$called". Use their own word for the person.'};
    final store = Store.instance;
    if (forget || someoneElse(who) == '') {
      final was = store.forgetPerson(nick);
      final next = saysOther(userText);
      if (next) _guard.askedForName(called: '', tool: whoIsTool, turn: turn, said: userText, karenSaid: lastReply, nick: nick);
      return {
        if (was != null) 'forgot': 'that $nick is $was' else 'note': 'nothing was remembered about $nick',
        if (next) 'ask_user': 'who $nick is now',
      };
    }
    if (who.isEmpty) {
      final known = knownAs(nick, store.knownPeople)?.person;
      return known == null ? {'error': 'the user never told you who $nick is; they can say who it is'} : {nick: known.name};
    }
    final (:person, :told) = await _find(whoIsTool, who, turn, userText, lastReply, message: '', saying: '', nick: nick);
    if (person == null) return told!;
    final contact = person.contact;
    if (contact == null) return {'error': 'nothing was remembered: that number is not in the contacts'};
    if (!person.sure) {
      return _guard.askWho([contact],
          others: person.others, called: person.called, tool: whoIsTool, turn: turn, said: userText, karenSaid: lastReply, nick: nick);
    }
    store.knows(nick, contact);
    return {'remembered': '$nick is ${contact.name}'};
  }

  /// Who the user means by [who], for [tool]; or what to tell the Brain when that isn't clear. The [message] for them is
  /// kept while Karen asks.
  Future<({_Person? person, Map<String, dynamic>? told})> _find(String tool, String who, int turn, String userText, String lastReply,
      {required String message, required String saying, String nick = ''}) async {
    ({_Person? person, Map<String, dynamic>? told}) tell(Map<String, dynamic> result) {
      _guard.notYet(turn, userText);
      return (person: null, told: _guard.askedAnew(turn) ?? result);
    }

    ({_Person? person, Map<String, dynamic>? told}) ask(List<SavedContact> people, List<SavedContact> others, String called) => (
          person: null,
          told: _guard.askWho(people, others: others, called: called, tool: tool, turn: turn, said: userText, karenSaid: lastReply,
              message: message, saying: saying, nick: nick)
        );

    final all = _guard.allSaid(turn, userText);
    final settled = _guard.settled(who, tool: tool, turn: turn, said: userText, karenSaid: lastReply);
    if (who.trim().isEmpty && settled == null) {
      return tell({'ask_user': 'Nothing was opened. Ask the user who they mean, and stop there.'});
    }

    final known = Store.instance.knownPeople;
    SavedContact contact;
    var sure = true, called = who.trim(), others = const <SavedContact>[];
    SavedNumber? number; // the only one that can be meant
    if (RegExp(tool == 'call_number' ? r'^[\d\s()+-]{3,}$' : r'^[\d\s()+-]{6,}$').hasMatch(who)) {
      final digits = who.replaceAll(RegExp(r'\D'), '');
      final given = all.replaceAll(RegExp(r'[\s()+-]'), '').contains(digits);
      number = SavedNumber(who);
      final everyone = digits.length < 6 || (given && tool != lookUpTool) || settled != null ? null : await contacts(ask: false);
      final owner = digits.length < 6 || (given && tool != lookUpTool) ? null : settled ?? everyone?.where((c) => c.has(who)).firstOrNull;
      if (owner == null) {
        return (person: _Person('', number, null, sure: given, called: ''), told: null);
      }
      // the Brain chose this person, by a number the user didn't say
      contact = owner;
      sure = given || settled != null || saidWholeName(owner.name, all) || knownFrom(who, all, known, everyone ?? const []) != null;
      called = partSaid(owner.name, all);
    } else if (settled != null) {
      contact = settled;
    } else {
      final everyone = await contacts();
      if (everyone == null) {
        Diag.personSearch = 'contacts permission is off';
        return tell({
          'error': 'You may not see the contacts: the permission is off, so you could not look for $called. Tell the user that, '
              'never that nobody was found. They can allow Contacts in your Settings.',
        });
      }
      final notThem = _guard.notThem(turn); // the user has just said no to them
      final reachable = [for (final c in everyone) if (c.numbers.isNotEmpty && !notThem.any(c.isSameAs)) c];
      var knew = knownFrom(called, all, known, reachable), another = false;
      final name = someoneElse(called) ?? '';
      if ((name.isEmpty ? knew : knownAs(name, known)) case final not? when name.isNotEmpty || saidAnother(not.person.called, userText)) {
        // "the other Nandan": not the one she knows, who still is Nandan
        reachable.removeWhere((c) => not.person.among([c]) != null);
        called = not.person.called;
        another = true;
        knew = null;
      }
      final lately = await _recent(), recent = contactsOf(lately, reachable);
      Found found;
      if (_guard.offered(called, turn) case final one?) {
        // one of those she read out, but the user's answer didn't clearly say so
        found = Close(one);
        called = '';
      } else if (knew?.person.among(reachable) case final person? when !knew!.bySound || findPerson(called, reachable) is! Exactly) {
        found = Exactly(person);
        called = knew.person.called;
      } else {
        found = findPerson(called, reachable, recent: recent);
        if (found case Exactly(:final person) when !saidWholeName(person.name, all)) {
          // the full name is the Brain's, not the user's
          final part = partSaid(called, all);
          found = part.isEmpty ? Close(person) : findPerson(part, reachable, recent: recent);
          called = part;
        }
      }
      if (found is Nobody && knew != null) {
        // the person she knows by this name is saved with another one now
        final renamed = reachable.where((c) => knew!.person.numbers.any(c.has)).firstOrNull;
        if (renamed != null) found = Close(renamed);
      }
      // a chat with someone who isn't in the contacts
      final unsaved = switch (found) {
        Exactly() => null,
        _ => switch (findPerson(called, [
            for (final p in lately)
              if (p.isChat && !everyone.any((c) => c.isCalled(p.name))) SavedContact(p.name, const []),
          ])) {
            Exactly(:final person) when saidWholeName(person.name, all) => person.name,
            Exactly(:final person) || Close(:final person) when found is Nobody => person.name,
            _ => null,
          },
      };
      if (unsaved != null) found = Nobody();
      Diag.personSearch = '${reachable.length} contacts with a number${recent.isEmpty ? '' : ' (${recent.length} recent)'}, ${switch (found) {
        Exactly() => 'full name found',
        Close() => 'one is close, so I ask',
        Several(:final people) => '${people.length} fit, so I ask',
        Nobody() => unsaved == null ? 'nobody is close' : 'only a chat is, without a contact',
      }}';
      if (another && found is! Nobody) called = '';
      switch (found) {
        case Exactly(:final person):
          contact = person;
        case Close(:final person, others: final less):
          contact = person;
          others = less;
          sure = false;
        case Several(:final people, others: final less):
          return ask(people, less, called);
        case Nobody():
          final without = findPerson(called, [for (final c in everyone) if (c.numbers.isEmpty) c]);
          _guard.askedForName(called: called, tool: tool, turn: turn, said: userText, karenSaid: lastReply, message: message, saying: saying, nick: nick);
          return tell({
            'error': switch (without) {
              _ when unsaved != null => "the user has a WhatsApp chat with $unsaved, but $unsaved isn't saved in the contacts, so you have no number",
              Exactly(:final person) || Close(:final person) => '${person.name} is in the contacts, but without a phone number',
              _ when notThem.isNotEmpty => "nobody else in the contacts has a name like '$called'",
              _ => "nobody in the contacts has a name like '$called'",
            },
            'instruction': 'Nothing was opened. Say so, and ask for another name.',
          });
      }
    }

    if (tool == lookUpTool || tool == whoIsTool) return (person: _Person(contact.name, number, contact, sure: sure, called: called, others: others), told: null);

    var choice = number != null ? [number] : tool == 'call_number' ? contact.forCall : contact.forMessage;
    if (choice.isEmpty) {
      if (tool == 'send_sms') {
        choice = contact.forCall;
      } else if (sure) {
        return tell({
          'error': '${contact.name} has only a landline number, which is not on WhatsApp. Nothing was opened. Say so, and offer to call.',
        });
      }
    }
    if (choice.length > 1 && sure) {
      final meant = [for (final n in choice) if (RegExp('\\b${RegExp.escape(n.label)}\\b', caseSensitive: false).hasMatch(userText)) n];
      final before = saysOther(userText) ? null : pickedNumber(contact, known);
      if (meant.length != 1 && !choice.contains(before)) return ask([for (final n in choice) contact.withOnly(n)], const [], contact.name);
      choice = meant.length == 1 ? meant : [before!];
    }
    return (
      person: _Person(contact.name, choice.length == 1 ? choice.single : null, contact, sure: sure, called: called, others: others),
      told: null
    );
  }

  // --- speed test (Cloudflare) ----------------------------------------------------
  Future<Map<String, dynamic>> speedTest() async {
    const base = 'https://speed.cloudflare.com';
    const headers = {'Referer': '$base/'};
    final pings = <double>[];
    for (var i = 0; i < 6; i++) {
      final sw = Stopwatch()..start();
      final r = await client.get(Uri.parse('$base/__down?bytes=0'), headers: headers).timeout(const Duration(seconds: 8));
      if (r.statusCode != 200) return _noSpeedTest(r.statusCode);
      if (i > 0) pings.add(sw.elapsedMicroseconds / 1000);
    }
    pings.sort();

    // Cloudflare refuses single downloads of 100 MB or more: fetch 25 MB pieces for ~8 s
    var received = 0;
    final down = Stopwatch()..start();
    while (down.elapsedMilliseconds < 8000) {
      final req = http.Request('GET', Uri.parse('$base/__down?bytes=25000000'))..headers.addAll(headers);
      final res = await client.send(req).timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return _noSpeedTest(res.statusCode);
      await for (final chunk in res.stream) {
        received += chunk.length;
        if (down.elapsedMilliseconds > 8000) break;
      }
    }
    final downloadMbps = received * 8 / (down.elapsedMicroseconds / 1e6) / 1e6;

    final blob = List<int>.generate(500000, (i) => (i * 131) & 0xff);
    var sent = 0;
    final up = Stopwatch()..start();
    while (up.elapsedMilliseconds < 6000) {
      final r = await client.post(Uri.parse('$base/__up'), headers: headers, body: blob).timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) break;
      sent += blob.length;
    }
    final uploadMbps = sent * 8 / (up.elapsedMicroseconds / 1e6) / 1e6;
    return {
      'download_mbps': double.parse(downloadMbps.toStringAsFixed(1)),
      'upload_mbps': double.parse(uploadMbps.toStringAsFixed(1)),
      'ping_ms': pings[pings.length ~/ 2].round(),
      'measured_from': 'this phone',
    };
  }

  /// Karen's last reply and what the user had said before it: a time may be in there.
  static String _justSaid(String lastReply) {
    final turns = Store.instance.chats.open.turns;
    return '$lastReply\n${turns.length < 2 ? '' : turns[turns.length - 2].you}';
  }

  static Map<String, dynamic> _noSpeedTest(int status) {
    Diag.error('speed test: answered $status');
    return {'error': "the speed test service isn't working right now; the user can try again in a few minutes"};
  }

  // --- web search -----------------------------------------------------------
  static const _stop = {
    'the', 'a', 'an', 'of', 'in', 'on', 'for', 'to', 'is', 'are', 'was', 'what', 'who', 'whats', 'how', 'much',
    'many', 'today', 'now', 'current', 'latest', 'me', 'tell', 'and', 'price', 'rate'
  };

  Future<Map<String, dynamic>> webSearch(String query) async {
    List<Map<String, String>> results = [];
    if (cfg.tavilyKey.isNotEmpty) {
      results = await _tavily(query);
    }
    if (results.isEmpty) {
      try {
        final bing = await _bing(query);
        if (_relevance(query, bing) >= 0.6) results = bing;
      } catch (_) {}
    }
    if (results.isEmpty) {
      final news = (await getNews(query))['articles'] as List;
      results = [
        for (final a in news) {'title': '${a['headline']}', 'url': '', 'snippet': '${a['source']}, ${a['published']}'}
      ];
    }
    if (results.isEmpty) return {'query': query, 'error': 'search is unavailable right now'};

    final toRead = results.take(3).where((r) => r['url']!.isNotEmpty && !r.containsKey('page_extract')).toList();
    await Future.wait(toRead.map((r) async {
      final extract = await _pageExtract(r['url']!, query);
      if (extract.isNotEmpty) r['page_extract'] = extract;
    }));
    return {'query': query, 'results': results.take(5).toList()};
  }

  Future<List<Map<String, String>>> _tavily(String query) async {
    try {
      final r = await client
          .post(Uri.parse('https://api.tavily.com/search'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({'api_key': cfg.tavilyKey, 'query': query, 'max_results': 5}))
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return [];
      final data = jsonDecode(utf8.decode(r.bodyBytes));
      return [
        for (final x in data['results'] ?? [])
          {
            'title': '${x['title']}',
            'url': '${x['url']}',
            'snippet': _cut('${x['content']}', 900),
            'page_extract': _cut('${x['content']}', 900),
          }
      ];
    } catch (_) {
      return [];
    }
  }

  Future<List<Map<String, String>>> _bing(String query) async {
    final r = await client
        .get(Uri.https('www.bing.com', '/search', {'q': query, 'cc': 'IN'}), headers: _headers)
        .timeout(const Duration(seconds: 10));
    final page = utf8.decode(r.bodyBytes, allowMalformed: true);
    final results = <Map<String, String>>[];
    for (final block in RegExp(r'<li class="b_algo".*?</li>', dotAll: true).allMatches(page)) {
      final b = block.group(0)!;
      final link = RegExp(r'<h2[^>]*>\s*<a[^>]+href="([^"]+)"[^>]*>(.*?)</a>', dotAll: true).firstMatch(b);
      if (link == null) continue;
      final snippet = RegExp(r'<p[^>]*>(.*?)</p>', dotAll: true).firstMatch(b);
      results.add({
        'title': _text(link.group(2)!),
        'url': _unwrapBing(_unescape(link.group(1)!)),
        'snippet': snippet == null ? '' : _cut(_text(snippet.group(1)!), 220),
      });
    }
    return results;
  }

  static String _unwrapBing(String href) {
    if (!href.contains('bing.com/ck/a')) return href;
    var u = Uri.parse(href).queryParameters['u'] ?? '';
    if (!u.startsWith('a1')) return href;
    u = u.substring(2);
    try {
      return utf8.decode(base64Url.decode(base64Url.normalize(u)));
    } catch (_) {
      return href;
    }
  }

  double _relevance(String query, List<Map<String, String>> results) {
    final terms = RegExp(r'[a-z0-9]+')
        .allMatches(query.toLowerCase())
        .map((m) => m.group(0)!)
        .where((w) => w.length > 1 && !_stop.contains(w))
        .toSet();
    if (results.isEmpty) return 0;
    if (terms.isEmpty) return 1;
    var best = 0.0;
    for (final r in results.take(4)) {
      final hay = '${r['title']} ${r['snippet']} ${r['url']}'.toLowerCase();
      final share = terms.where(hay.contains).length / terms.length;
      if (share > best) best = share;
    }
    return best;
  }

  Future<String> _pageExtract(String url, String query) async {
    try {
      final r = await client.get(Uri.parse(url), headers: _headers).timeout(const Duration(seconds: 6));
      if (r.statusCode != 200 || !(r.headers['content-type'] ?? '').contains('html')) return '';
      var raw = utf8.decode(r.bodyBytes, allowMalformed: true);
      if (raw.length > 1500000) raw = raw.substring(0, 1500000);
      raw = raw.replaceAll(
          RegExp(r'<(script|style|noscript|svg|head|nav|footer|form|iframe)[^>]*>.*?</\1>',
              caseSensitive: false, dotAll: true),
          ' ');
      raw = raw.replaceAll(RegExp(r'</t[dh]>', caseSensitive: false), ' | ');
      raw = raw.replaceAll(
          RegExp(r'<br\s*/?>|</(p|div|li|tr|h[1-6]|table|section|article)>', caseSensitive: false), '\n');
      final text = _unescape(raw.replaceAll(RegExp(r'<[^>]+>'), ' '));
      final terms = RegExp(r'[a-z0-9]+').allMatches(query.toLowerCase()).map((m) => m.group(0)!).where((w) => w.length > 2);
      final scored = <(int, int, String)>[];
      final lines = text.split('\n');
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].replaceAll(RegExp(r'\s+'), ' ').trim();
        if (line.length < 12) continue;
        final low = line.toLowerCase();
        var score = terms.where(low.contains).length * 2 + (RegExp(r'\d').hasMatch(line) ? 2 : 0);
        if (RegExp(r'[₹$€£%]|rs\.?\s*\d').hasMatch(low)) score += 1;
        if (line.length > 400) score -= 2;
        if (score >= 3) scored.add((score, i, _cut(line, 300)));
      }
      scored.sort((a, b) => a.$1 != b.$1 ? b.$1 - a.$1 : a.$2 - b.$2);
      final picked = <(int, String)>[];
      var used = 0;
      for (final s in scored) {
        if (used + s.$3.length > 900) continue;
        picked.add((s.$2, s.$3));
        used += s.$3.length;
      }
      picked.sort((a, b) => a.$1 - b.$1);
      return picked.map((p) => p.$2).join('\n');
    } catch (_) {
      return '';
    }
  }

  // --- news -----------------------------------------------------------------
  Future<Map<String, dynamic>> getNews(String topic) async {
    final uri = topic.isEmpty
        ? Uri.https('news.google.com', '/rss', {'hl': 'en-IN', 'gl': 'IN', 'ceid': 'IN:en'})
        : Uri.https('news.google.com', '/rss/search', {'q': topic, 'hl': 'en-IN', 'gl': 'IN', 'ceid': 'IN:en'});
    final r = await client.get(uri, headers: _headers).timeout(const Duration(seconds: 12));
    final xml = utf8.decode(r.bodyBytes, allowMalformed: true);
    final articles = <Map<String, String>>[];
    for (final m in RegExp(r'<item>(.*?)</item>', dotAll: true).allMatches(xml)) {
      final item = m.group(1)!;
      String tag(String t) =>
          _unescape(RegExp('<$t[^>]*>(.*?)</$t>', dotAll: true).firstMatch(item)?.group(1) ?? '').trim();
      var title = tag('title');
      final source = tag('source');
      if (source.isNotEmpty && title.endsWith(' - $source')) {
        title = title.substring(0, title.length - source.length - 3);
      }
      articles.add({'headline': title, 'source': source, 'published': _cut(tag('pubDate'), 22)});
      if (articles.length >= 8) break;
    }
    return {'topic': topic.isEmpty ? 'top stories India' : topic, 'articles': articles};
  }

  // --- weather --------------------------------------------------------------
  Future<void>? _guessing; // a guess that hasn't come back yet
  DateTime? _guessFailed;

  /// Guesses the city again when it is a day old and the user never said one. Nobody has to wait for it: the last
  /// known one stays until a new one is there. After a failure it rests for an hour.
  Future<void> refreshCity() {
    bool within(Duration time, DateTime? since) => since != null && now().difference(since).abs() < time;
    final city = Store.instance.city;
    if (city != null && (city.said || within(const Duration(days: 1), city.at))) return Future.value();
    if (within(const Duration(hours: 1), _guessFailed)) return Future.value();
    return _guessing ??= _guessCity().whenComplete(() => _guessing = null);
  }

  Future<void> _guessCity() async {
    final store = Store.instance;
    try {
      final r = await client.get(Uri.parse('https://ipwho.is/')).timeout(const Duration(seconds: 8));
      final d = jsonDecode(r.body);
      if (d['success'] != true) throw const FormatException('no city');
      final guess = City('${d['city'] as String}, ${d['country']}',
          lat: (d['latitude'] as num).toDouble(), lon: (d['longitude'] as num).toDouble(), at: now());
      _guessFailed = null;
      if (store.city?.said ?? false) return; // the user said it meanwhile
      store.city = guess;
      await store.save();
    } catch (_) {
      _guessFailed = now();
    }
  }

  Future<Map<String, dynamic>?> _geocode(String place) async {
    final r = await client
        .get(Uri.https('geocoding-api.open-meteo.com', '/v1/search', {'name': place, 'count': '1', 'language': 'en'}))
        .timeout(const Duration(seconds: 10));
    final results = jsonDecode(r.body)['results'] as List? ?? [];
    if (results.isEmpty) return null;
    final g = results.first;
    return {
      'name': [g['name'], g['admin1'], g['country']].where((x) => x != null).join(', '),
      'lat': g['latitude'],
      'lon': g['longitude'],
    };
  }

  static const _sky = {
    0: 'clear sky', 1: 'mainly clear', 2: 'partly cloudy', 3: 'overcast', 45: 'fog', 48: 'freezing fog',
    51: 'light drizzle', 53: 'drizzle', 55: 'heavy drizzle', 61: 'light rain', 63: 'rain', 65: 'heavy rain',
    71: 'light snow', 73: 'snow', 75: 'heavy snow', 80: 'light showers', 81: 'showers', 82: 'violent showers',
    95: 'thunderstorm', 96: 'thunderstorm with hail', 99: 'severe thunderstorm with hail',
  };

  /// The user said where they are: no guess replaces it. It is looked up when the weather needs it, not now.
  Future<Map<String, dynamic>> setCity(String said) async {
    final name = said.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (name.isEmpty || name.length > 60) return {'error': 'which city? ask the user'};
    Store.instance.city = City(name, said: true, at: now());
    await Store.instance.save();
    return {'city_remembered': name};
  }

  /// Where the user is, for the weather. Only this waits for a guess, and only while no city is known at all.
  Future<Map<String, dynamic>?> _here() async {
    final store = Store.instance;
    if (store.city == null) await refreshCity();
    final city = store.city;
    if (city == null) return null;
    if (city.lat != null && city.lon != null) return {'name': city.name, 'lat': city.lat, 'lon': city.lon};
    final found = await _geocode(city.name);
    if (found != null && identical(store.city, city)) {
      store.city = City('${found['name']}',
          lat: (found['lat'] as num).toDouble(), lon: (found['lon'] as num).toDouble(), said: city.said, at: city.at);
      await store.save();
    }
    return found;
  }

  Future<Map<String, dynamic>> getWeather(String location) async {
    final loc = location.isEmpty ? await _here() : await _geocode(location);
    if (loc == null) return {'error': location.isEmpty ? 'location unknown; ask for a city, then call set_city' : "can't find $location"};
    final r = await client.get(Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': '${loc['lat']}',
      'longitude': '${loc['lon']}',
      'current': 'temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m',
      'hourly': 'temperature_2m,precipitation_probability,weather_code',
      'daily': 'weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunset',
      'timezone': 'auto',
      'forecast_days': '3',
    })).timeout(const Duration(seconds: 10));
    final d = jsonDecode(r.body);
    final cur = d['current'];
    final hourly = d['hourly'];
    final times = (hourly['time'] as List).cast<String>();
    final nowHour = (cur['time'] as String).substring(0, 13);
    final start = times.indexWhere((t) => t.compareTo(nowHour) >= 0).clamp(0, times.length);
    final daily = d['daily'];
    return {
      'location': loc['name'],
      'local_time': cur['time'],
      'current': {
        'temp_c': cur['temperature_2m'],
        'feels_like_c': cur['apparent_temperature'],
        'humidity': cur['relative_humidity_2m'],
        'wind_kmh': cur['wind_speed_10m'],
        'sky': _sky[cur['weather_code']] ?? 'unknown',
      },
      'next_24h_every_3h': [
        for (var i = start; i < times.length && i < start + 24; i += 3)
          {
            'time': times[i].substring(11, 16),
            'temp_c': hourly['temperature_2m'][i],
            'rain_chance': hourly['precipitation_probability'][i],
            'sky': _sky[hourly['weather_code'][i]] ?? 'unknown',
          }
      ],
      'daily': [
        for (var i = 0; i < (daily['time'] as List).length; i++)
          {
            'date': daily['time'][i],
            'sky': _sky[daily['weather_code'][i]] ?? 'unknown',
            'high_c': daily['temperature_2m_max'][i],
            'low_c': daily['temperature_2m_min'][i],
            'rain_chance': daily['precipitation_probability_max'][i],
          }
      ],
    };
  }

  static String _cut(String s, int n) => s.length > n ? s.substring(0, n) : s;
  static String _text(String html) => _unescape(html.replaceAll(RegExp(r'<[^>]+>'), ' ')).replaceAll(RegExp(r'\s+'), ' ').trim();
  static String _unescape(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&#x27;', "'")
      .replaceAll('&nbsp;', ' ')
      .replaceAllMapped(RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m.group(1)!)));
}

// ---------------------------------------------------------------------------
// PC bridge: asks Karen on the PC to perform an action
// ---------------------------------------------------------------------------
class PcBridge {
  final AnviConfig cfg;
  late final http.Client _client;
  String? _working;

  PcBridge(this.cfg) {
    final lanHost = Uri.tryParse(cfg.lanUrl)?.host;
    // the PC's local HTTPS certificate is self-made; trust it only for the paired PC's address
    final io = HttpClient()
      ..connectionTimeout = const Duration(seconds: 4)
      ..badCertificateCallback = (cert, host, port) => lanHost != null && host == lanHost;
    _client = IOClient(io);
  }

  /// PC tools Karen can use right now (empty when the PC can't be reached).
  List<Map<String, dynamic>> toolDefs = [];
  DateTime _fetchedAt = DateTime.fromMillisecondsSinceEpoch(0);

  Iterable<String> get _candidates => [?_working, cfg.publicUrl, cfg.lanUrl].where((u) => u.isNotEmpty).toSet();

  Future<void> refreshToolDefs({bool force = false}) async {
    if (!cfg.hasPc) return;
    final age = DateTime.now().difference(_fetchedAt);
    if (!force && age < (toolDefs.isEmpty ? const Duration(seconds: 20) : const Duration(minutes: 3))) return;
    _fetchedAt = DateTime.now();
    for (final base in _candidates) {
      try {
        final r = await _client
            .get(Uri.parse('$base/api/tool-defs'), headers: {'Cookie': 'anvi_pair=${cfg.pairToken}'})
            .timeout(const Duration(seconds: 3));
        if (r.statusCode != 200) continue;
        toolDefs = List<Map<String, dynamic>>.from(jsonDecode(utf8.decode(r.bodyBytes))['tools']);
        _working = base;
        return;
      } catch (_) {
        continue;
      }
    }
    toolDefs = [];
  }

  Future<Map<String, dynamic>> call(String name, Map<String, dynamic> args, String userText, int turn,
      String lastReply) async {
    if (!cfg.hasPc) return {'error': "PC control isn't set up. Scan the setup code from Karen on the PC."};
    for (final base in _candidates) {
      try {
        final r = await _client
            .post(Uri.parse('$base/api/tool'),
                headers: {'Content-Type': 'application/json', 'Cookie': 'anvi_pair=${cfg.pairToken}'},
                body: jsonEncode({
                  'name': name,
                  'args': args,
                  'user_text': userText,
                  'turn': turn,
                  'last_reply': lastReply,
                }))
            .timeout(const Duration(seconds: 120)); // commands and file work can take a while
        if (r.statusCode == 401) return {'error': 'the PC no longer recognises this phone; scan the setup code again'};
        final data = jsonDecode(utf8.decode(r.bodyBytes));
        _working = base;
        return Map<String, dynamic>.from(data['result'] ?? data);
      } catch (_) {
        continue;
      }
    }
    return {
      'error': "Can't reach the PC. Make sure Karen is running on it and the phone is on the same network "
          '(or Tailscale).'
    };
  }

  /// Text of a document (PDF, Word, PowerPoint), read by Karen on the PC.
  Future<Map<String, dynamic>> extract(String path, String name) async {
    if (!cfg.hasPc) return {'error': 'reading documents needs Karen on your laptop (scan the setup code)'};
    for (final base in _candidates) {
      try {
        final req = http.MultipartRequest('POST', Uri.parse('$base/api/extract'))
          ..headers['Cookie'] = 'anvi_pair=${cfg.pairToken}'
          ..files.add(await http.MultipartFile.fromPath('file', path, filename: name));
        final r = await http.Response.fromStream(await _client.send(req).timeout(const Duration(seconds: 90)));
        _working = base;
        return Map<String, dynamic>.from(jsonDecode(utf8.decode(r.bodyBytes)));
      } catch (_) {
        continue;
      }
    }
    return {'error': "Can't reach your laptop to read that document. Open Karen on it (same network)."};
  }
}

/// What the user's words say about a time, so that an alarm is never set for one the Brain made up.
abstract final class ClockWords {
  static final _alarm = RegExp(r'^(?:alarms?|timers?|countdown|అలారం?|అలారమ్|టైమర్|अलार्म|टाइमर|टायमर)$');
  static const _noTime = {
    'set', 'start', 'put', 'create', 'make', 'add', 'give', 'keep', 'a', 'an', 'the', 'new', 'please', 'karen', 'hey', 'ok',
    'okay', 'can', 'could', 'will', 'you', 'i', 'want', 'need', 'to', 'me', 'my', 'for', 'on', 'phone', 'now', 'yes',
    'pettu', 'pettava', 'petti', 'cheyyi', 'chey', 'oka', 'naku', 'laga', 'lagao', 'lagana', 'do', 'karo', 'ek', 'mera', 'mere', 'liye',
    'పెట్టు', 'పెట్టవా', 'పెట్టండి', 'సెట్', 'చెయ్', 'చేయి', 'చెయ్యి', 'ఒక', 'నాకు', 'కరెన్', 'కేరెన్',
    'लगा', 'लगाओ', 'लगाना', 'दो', 'सेट', 'करो', 'कर', 'एक', 'मेरा', 'मेरे', 'लिए', 'करेन', 'केरन', //
  };

  /// The user only said "set an alarm", and there was no time [before] it either: whatever the Brain fills in is a guess.
  static bool madeUp(String said, String before) {
    final words = RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true).allMatches(said.toLowerCase()).map((m) => m.group(0)!).toList();
    return words.any(_alarm.hasMatch) &&
        words.every((w) => _alarm.hasMatch(w) || _noTime.contains(w)) &&
        !RegExp(r'\p{N}', unicode: true).hasMatch(before);
  }

  /// [said] has a number or a word for midnight in it.
  static bool mayMeanMidnight(String said) => RegExp(
          r'\p{N}|mid ?night|twelve|zero|ardha ?ratri|pannendu|aadhi raat|adhi raat|bara+h|అర్[ధథ]\s?రాత్రి|పన్నెండు|आधी रात|बारह|अर्धरात्रि',
          unicode: true, caseSensitive: false)
      .hasMatch(said);
}

// ---------------------------------------------------------------------------
// Phone actions: dialer, SMS, WhatsApp, alarms, timers, maps, links
// ---------------------------------------------------------------------------
class PhoneActions {
  static String _digits(String n) => n.replaceAll(RegExp(r'[^\d+]'), '');

  /// Opens a link in the app it belongs to; tests swap in a fake.
  static Future<bool> Function(Uri uri) open = (uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

  static Future<Map<String, dynamic>> _open(Uri uri, String what) async {
    final ok = await open(uri);
    return ok ? {'opened': what} : {'error': 'no app on this phone can open $what'};
  }

  static Future<Map<String, dynamic>> openLink(String url) {
    final looksLikeUrl = RegExp(r'^[\w+.-]+://|^[\w-]+(\.[\w-]+)+(/\S*)?$').hasMatch(url.trim());
    final uri = looksLikeUrl
        ? Uri.parse(url.contains('://') ? url.trim() : 'https://${url.trim()}')
        : Uri.https('www.google.com', '/search', {'q': url});
    return _open(uri, uri.toString());
  }

  static Future<Map<String, dynamic>> dial(String number) async {
    final r = await _open(Uri(scheme: 'tel', path: _digits(number)), 'the dialer');
    return r.containsKey('error') ? r : {...r, 'note': 'the number is ready; the user taps call'};
  }

  static String _typed(String message) =>
      message.isEmpty ? 'the chat is open with nothing typed in' : 'message is typed in; the user taps send';

  static Future<Map<String, dynamic>> sms(String number, String message) async {
    final r = await _open(
        Uri(scheme: 'sms', path: _digits(number), queryParameters: message.isEmpty ? null : {'body': message}), 'messages');
    return r.containsKey('error') ? r : {...r, 'note': _typed(message)};
  }

  static Future<Map<String, dynamic>> whatsapp(String number, String message) async {
    final digits = _digits(number).replaceAll('+', '');
    final r = await _open(Uri.https('wa.me', '/$digits', message.isEmpty ? null : {'text': message}), 'WhatsApp');
    return r.containsKey('error') ? r : {...r, 'note': _typed(message)};
  }

  static Future<Map<String, dynamic>> alarm(int hour, int minute, String label) async {
    await AndroidIntent(action: 'android.intent.action.SET_ALARM', arguments: {
      'android.intent.extra.alarm.HOUR': hour,
      'android.intent.extra.alarm.MINUTES': minute,
      if (label.isNotEmpty) 'android.intent.extra.alarm.MESSAGE': label,
      'android.intent.extra.alarm.SKIP_UI': true,
    }).launch();
    return {'alarm_set': '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}', 'label': label};
  }

  static Future<Map<String, dynamic>> timer(int seconds, String label) async {
    await AndroidIntent(action: 'android.intent.action.SET_TIMER', arguments: {
      'android.intent.extra.alarm.LENGTH': seconds,
      if (label.isNotEmpty) 'android.intent.extra.alarm.MESSAGE': label,
      'android.intent.extra.alarm.SKIP_UI': true,
    }).launch();
    return {'timer_started_seconds': seconds, 'label': label};
  }

  static Future<Map<String, dynamic>> navigate(String place) =>
      _open(Uri.https('www.google.com', '/maps/dir/', {'api': '1', 'destination': place}), 'Google Maps');
}
