/// Whether a WhatsApp or SMS message may be typed in, and with whose words (issue #42).
///
/// The Brain may want to message someone nobody mentioned, with its own question to the user, or with the "hello"
/// that woke it. So this is checked in code. The user must have asked for a message. When they named the person
/// and gave the words, the chat opens at once; otherwise the message is read out, with who it is for, and needs a
/// yes in the next turn. With nothing to say, or only Karen's words to the user, she asks first.
///
/// It also keeps the questions "Is that the right one?" and "Which one?" (spec 4), for calls and numbers too: when
/// Karen isn't sure who is meant, nothing opens before the user's answer, which is read here and not by the Brain, and
/// one answer covers the person and the words.
library;

import 'greetings.dart';
import 'people.dart';

/// What to do with a message the Brain wants typed in.
sealed class GuardAnswer {}

/// Open the chat with exactly [message]; '' opens it with nothing typed in.
class OpenChat extends GuardAnswer {
  final String message;
  OpenChat(this.message);
}

/// Open nothing, and tell the Brain [result].
class HoldMessage extends GuardAnswer {
  final Map<String, dynamic> result;
  HoldMessage(this.result);
}

/// Who a message is for: the number with its country code ('' when it isn't known yet), and the name it was found by.
typedef Person = ({String number, String name});

/// The tool that only tells a number: a yes to its question also counts for the message or call that comes of it.
const lookUpTool = 'find_contact';

/// The tool that notes what the user calls someone; it opens nothing.
const whoIsTool = 'who_is';

/// A message that Karen was told to read out.
class _Waiting {
  final Person to;
  final String message;
  final int turn;
  final bool agreed; // a reply Offer the user already said yes to; only opening the chat is still open
  _Waiting(this.to, this.message, this.turn, {this.agreed = false});
}

/// Who should it be? One of [people]: with only one, "Is that the right one?"; with none, she asked for a name.
class _WhoIsIt {
  final List<SavedContact> people;
  final List<SavedContact> others; // the next matches, for "no, the other one"
  final String called; // what the user called them, '' when they gave no name
  final String tool; // the tool that waits
  final String message; // the words to send, '' for none
  final bool own; // the words are the user's
  final int turn;
  final String request; // what the user asked for
  final String nick; // for [whoIsTool], what the user calls the person: "Amma" in "Amma is Lakshmi"
  _WhoIsIt(this.people, this.others, this.called, this.tool, this.message, this.own, this.turn, this.request, this.nick);
}

/// The person the user said yes to, or picked, with the words that were kept meanwhile.
class _Settled {
  final SavedContact person;
  final String tool;
  final String message; // '' once it was used
  final bool own;
  final String more; // what the user said besides who it is, perhaps other words to send
  final int since; // the turn of the answer
  final int turn; // when it last counted
  _Settled(this.person, this.tool, this.message, this.own, this.more, this.since, this.turn);
  _Settled counts(int turn, {bool used = false}) => _Settled(person, tool, used ? '' : message, own, more, since, turn);
}

/// How the user answered "Is that the right one?".
enum _Answer { no, yes, yesAndMore }

class MessageGuard {
  /// The time; tests set their own.
  static DateTime Function() now = DateTime.now;

  /// Told what the user calls someone, when they have said yes to that person or picked them.
  final void Function(String called, SavedContact person)? learned;
  MessageGuard({this.learned});

  _Waiting? _waiting; // the one message that was given to Karen to read out
  (int, Map<String, dynamic>)? _held; // what the Brain was told this turn
  (int, String)? _alsoSaid; // the steps of a saved protocol run this turn: the user's words too
  (int, String)? _before; // what the user said for a request that isn't finished yet
  bool _forMessage = false; // that request is a message
  _WhoIsIt? _who; // her last question about the person
  _Settled? _settled;
  (int, List<SavedContact>)? _notThem; // the people the user turned down in this turn
  int? _askedAnew; // the turn in which the user's answer led straight to another question
  int? _asked; // the turn in which the Brain was told to ask what to say
  DateTime? _at; // when any of these was last set

  /// How long her question, or a message she read out, is still what the user is answering. Later, "hi" or "yes"
  /// is about something else.
  static const patience = Duration(minutes: 3);

  void _forgetOld() {
    if (_at case final at? when now().difference(at) <= patience) return;
    startOver();
  }

  /// A new Chat: nothing is waiting any more.
  void startOver() {
    _waiting = null;
    _before = null;
    _asked = null;
    _settled = null;
    _who = null;
  }

  /// Whether what the user says in [turn] may be the answer to Karen's question about a message, or about who is meant.
  bool expecting(int turn) {
    _forgetOld();
    return _asked == turn - 1 || _before?.$1 == turn - 1 || _waiting?.turn == turn - 1 || _who?.turn == turn - 1;
  }

  bool _expectingMessage(int turn) => expecting(turn) && (_asked == turn - 1 || _forMessage || (_waiting?.agreed ?? false));

  /// Whether the user asked to message someone, now or just before.
  bool mayMessage(int turn, String said) => _expectingMessage(turn) || _asksForMessage(turn, said);

  /// What the Brain is told when they didn't.
  static Map<String, dynamic> get nobodyAsked => {
        'error': 'The user did not ask to message anyone. Nothing was opened. Answer what they said instead, and '
            "don't bring up a message.",
      };

  /// The user's saved protocol, run in this [turn], has these steps.
  void protocol(int turn, String steps) => _alsoSaid = (turn, steps);

  /// The user agreed to [message], but it couldn't be sent: the chat may open with it after a yes to that.
  void agreed(int turn, String name, String message) {
    _forgetOld();
    _at = now();
    _waiting = _Waiting((number: '', name: name), message, turn, agreed: true);
  }

  /// The contact isn't settled yet; what the user [said] still counts next turn.
  void notYet(int turn, String said) => _keep(turn, allSaid(turn, said), mayMessage(turn, said));

  void _keep(int turn, String all, bool forMessage) {
    _at = now();
    _before = (turn, all);
    _forMessage = forMessage;
  }

  /// Reads the user's answer when Karen has just asked who is meant, and returns what the Brain is told about it; null
  /// when it isn't an answer. [find] looks in the contacts. The Brain doesn't see its own tool calls of the turn before, and the choice isn't left to it.
  Future<String?> answer(int turn, String said, String karenSaid, Future<Found> Function(String name) find) async {
    _forgetOld();
    final asked = _who;
    if (asked == null || asked.turn != turn - 1 || karenSaid.isEmpty) return null;
    final only = asked.people.length == 1 ? asked.people.single : null;
    if (only != null && nameWasRead(only.name, karenSaid)) {
      final yes = _answer(said, only.name, asked);
      if (yes != _Answer.no) return _settle(only, asked, turn, more: yes == _Answer.yesAndMore ? said : '');
    }
    final words = _words(said);
    // "call him" is no answer about a message, but something else to do
    final other = switch (asked.tool) {
      'call_number' => words.any(_toWrite.contains),
      lookUpTool || whoIsTool => words.isNotEmpty && (_toCall.contains(words.first) || _toWrite.contains(words.first)) && !words.contains('it'),
      _ => words.any(_toCall.contains),
    };
    final meant = other ? null : whoIsMeant(said, asked.people, karenSaid, message: asked.message);
    switch (meant) {
      case ThisOne(:final person, :final more):
        return _settle(person, asked, turn, more: more);
      case AnotherOne(:final more):
        final next = asked.others.take(only == null ? shownAtOnce : 1).toList();
        return _askAnew(next, asked.others.skip(next.length).toList(), asked, turn, said, more: more);
      case SomeoneCalled(:final name, :final more):
        final found = await find(name);
        if (found case Exactly(:final person) when !asked.people.any(person.isSameAs)) {
          return _settle(person, asked, turn, more: more, instead: true);
        }
        bool turnedDown(SavedContact c) => only != null && only.isSameAs(c) && !fitsName(name, c.name);
        final (best, less) = switch (found) {
          Exactly(:final person) => ([person], const <SavedContact>[]),
          Close(:final person, :final others) => ([person], others),
          Several(:final people, :final others) => (people, others),
          Nobody() => (const <SavedContact>[], const <SavedContact>[]),
        };
        // someone who fit what they said first comes before the rest of the contacts
        final known = [for (final c in [...asked.people, ...asked.others]) if (!turnedDown(c) && fitsName(name, c.name)) c];
        final fits = known.isNotEmpty ? known : [for (final c in best) if (!turnedDown(c) && fitsName(name, c.name)) c];
        if (fits.isEmpty) break; // it was about something else
        final others = [for (final c in known.isEmpty ? less : asked.others) if (!turnedDown(c) && !fits.contains(c)) c];
        return _askAnew(fits, others, asked, turn, said, more: more, called: known.isEmpty ? name : null);
      case null:
    }
    if (words.any(_not.contains)) {
      _notThem = (turn, asked.people);
      if (meant == null) _who = null; // a plain no ends it; with a name in it, the words are kept for that one
    }
    return null;
  }

  String _settle(SavedContact person, _WhoIsIt asked, int turn, {required String more, bool instead = false}) {
    // after "no, Ramesh Babu" the name they said first may have been heard wrongly
    final heard = instead && findPerson(asked.called, [person]) is Nobody ? null : heardAs(asked.called, asked.request);
    if (heard != null) learned?.call(heard, person);
    if (person.name != person.savedName) learned?.call(person.savedName, person);
    _settled = _Settled(person, asked.tool, asked.message, asked.own, more, turn, turn);
    _who = null;
    if (asked.nick.isNotEmpty) {
      learned?.call(asked.nick, person);
      return 'The user has said who they mean, and it is remembered now: "${asked.nick}" is "${person.name}". Say so in a few words, '
          'and go on with anything else they asked for ("${asked.request}").';
    }
    final message = asked.tool != lookUpTool && asked.tool != 'call_number';
    return 'The user has said who they mean: "${person.name}". Go on now with what they asked for ("${asked.request}"): call '
        '${asked.tool} for "${person.name}"${!message ? '' : asked.message.isEmpty ? ', with their words if they gave them' : ' with confirmed '
            'true and no message; its words were kept'}${_otherWords(more, asked.message) ? ', unless they said other words now' : ''}. Don\'t ask again who it is for.';
  }

  /// The user turned down who she asked about: she asks about [people] next, or for a name when there is nobody left.
  String _askAnew(List<SavedContact> people, List<SavedContact> others, _WhoIsIt asked, int turn, String said,
      {required String more, String? called}) {
    _notThem = (turn, [for (final c in asked.people) if (!people.contains(c)) c]);
    _askedAnew = turn;
    // their new words are among what they said, and the Brain gives them after the yes
    final result = _ask(people, others, called ?? asked.called, asked.tool, turn, said, _otherWords(more, asked.message) ? '' : asked.message, asked.own,
        foundInstead: called != null, nobodyElse: true, nick: asked.nick);
    return 'The user means someone else. Nothing was opened, and no tool is needed now. ${result['will_do']}';
  }

  /// Whether [more], what they said besides who it is, holds other words to send than [kept]: "send it now" doesn't.
  static bool _otherWords(String more, String kept) {
    final known = {..._pointing, ..._yes, ..._agreeing, ..._telling, ..._words(kept), 'now', 'quickly'};
    return _words(more).any((w) => !known.contains(w));
  }

  /// The people the user turned down just now.
  List<SavedContact> notThem(int turn) => _notThem?.$1 == turn ? _notThem!.$2 : const [];

  /// What the Brain is told whatever it calls, when the user's answer has already led to the next question.
  Map<String, dynamic>? askedAnew(int turn) => _askedAnew == turn ? _held?.$2 : null;

  /// The one of those she let the user choose from in her last reply that is called [name], as the Brain gave it.
  SavedContact? offered(String name, int turn) =>
      _who?.turn == turn - 1 ? _who!.people.where((c) => c.name.toLowerCase() == name.toLowerCase()).firstOrNull : null;

  /// The person the user said yes to or picked, just now or before in the same request, if [tool] may go on with them
  /// and [who], the Brain's name or number for them, doesn't stand for someone else.
  SavedContact? settled(String who, {required String tool, required int turn, required String said, required String karenSaid}) {
    final asked = _settled;
    if (asked == null) return null;
    if (asked.tool != tool && asked.tool != lookUpTool && tool != lookUpTool) return null; // a yes to a call is no yes to a message
    final goesOn = asked.turn == turn || (asked.turn == turn - 1 && expecting(turn) && karenSaid.isNotEmpty);
    if (!goesOn) return null;
    final theirs = asked.person.has(who) || fitsName(who, asked.person.name) ||
        // the answer was read here: a name the user never said is the Brain's mistake
        (asked.since == turn && (findPerson(who, [asked.person]) is! Nobody || partSaid(who, allSaid(turn, said)).isEmpty));
    if (!theirs) return null;
    _settled = asked.counts(turn);
    return asked.person;
  }

  /// At most this many people are read out at a time.
  static const shownAtOnce = 3;

  /// Karen isn't sure who is meant, so she asks, and nothing opens: "Is that the right one?" about one person, or which
  /// of several. [called] is what the user called them, '' when they gave no name, and [others] fit less well.
  Map<String, dynamic> askWho(List<SavedContact> people,
      {List<SavedContact> others = const [], required String called, required String tool, required int turn, required String said,
      required String karenSaid, String message = '', String saying = '', String nick = ''}) {
    if (_held case (final t, final told) when t == turn) return told;
    final (keep, own) = _worthKeeping(message.trim(), turn, said, karenSaid, saying);
    return _ask(people, others, called, tool, turn, said, keep, own, nick: nick);
  }

  /// Nobody is called [called]. She asks for another name, and the [message] is kept for it.
  void askedForName(
      {required String called, required String tool, required int turn, required String said, required String karenSaid,
      String message = '', String saying = '', String nick = ''}) {
    if (_held?.$1 == turn) return;
    _forgetOld();
    _at = now(); // or the question counts as an old one
    final (keep, own) = _worthKeeping(message.trim(), turn, said, karenSaid, saying);
    _who = _WhoIsIt(const [], const [], called, tool, keep, own, turn, allSaid(turn, said).replaceAll('\n', '; '), nick);
  }

  /// The words to keep while she asks who they are for, and whether they are the user's own: those the Brain gave, if they
  /// are a message at all, or those that were kept already.
  (String, bool) _worthKeeping(String message, int turn, String said, String karenSaid, String saying) {
    final own = _isOwn(message, turn, said), none = !own && _isNoMessage(message, said, karenSaid, saying);
    if (_who case final before? when before.turn == turn - 1 && !own && (none || _plain(message) == _plain(before.message))) {
      return (before.message, before.own);
    }
    return none ? ('', false) : (message, own);
  }

  bool _isOwn(String message, int turn, String said) =>
      message.isNotEmpty && isUsersOwn(message, allSaid(turn, said)) && (_asked == turn - 1 || !_isRequest(message, said));

  static bool _isNoMessage(String message, String said, String karenSaid, String saying) =>
      message.isEmpty || _isRequest(message, said) || isQuestionToUser(message) || _isHerReply(message, karenSaid) || _isHerReply(message, saying);

  Map<String, dynamic> _ask(List<SavedContact> people, List<SavedContact> others, String called, String tool, int turn, String said,
      String message, bool own, {bool foundInstead = true, bool nobodyElse = false, String nick = ''}) {
    final forMessage = mayMessage(turn, said), all = allSaid(turn, said);
    final shown = _toldApart(people.take(shownAtOnce).toList(), tool);
    _who = _WhoIsIt(shown, [...people.skip(shownAtOnce), ...others], called, tool, message, own, turn, all.replaceAll('\n', '; '), nick);
    _waiting = null;
    _asked = null;
    final names = [for (final c in shown) c.name];
    final forWhom = message.isNotEmpty ? 'shall I send "$message" to' : tool == 'call_number' ? 'shall I call' : 'do you mean';
    final question = switch (names) {
      [] => '${nobodyElse ? 'There is nobody else' : 'There is nobody'}${called.isEmpty ? '' : ' with a name like $called'}. What is the name?',
      [final one] => [
          !foundInstead || called.isEmpty || saidWholeName(one, called)
              ? 'Do you mean $one?'
              : "I didn't find $called, but I found $one. Is that the right one?",
          if (message.isNotEmpty) 'Shall I send "$message"?' else if (tool == 'call_number') 'Shall I call?',
        ].join(' '),
      _ => 'I found ${names.take(names.length - 1).join(', ')} and ${names.last}. Which one $forWhom?',
    };
    final hold = _hold(turn, all, {
      if (names.length == 1) 'needs_confirmation': true,
      if (names.length > 1) 'choose': names,
      if (people.length > shownAtOnce) 'and_more_like_these': people.length - shownAtOnce,
      'opened': 'nothing yet',
      'will_do': 'Ask the user only this, in their language${names.isEmpty ? '' : ', with the full name${names.length > 1 ? 's in this order' : ''}'}'
          '${message.isEmpty || names.isEmpty ? '' : ' and the message word for word'}, and stop: $question',
      if (names.isNotEmpty)
        'after_a_yes': nick.isNotEmpty ? 'it is remembered' : 'call this tool again for ${names.length == 1 ? names.single : 'the one they mean'} with confirmed true'
            '${message.isEmpty ? '' : ' and no message'}',
    });
    _forMessage = forMessage;
    return hold.result;
  }

  /// Two people with the same name are told apart by a number.
  static List<SavedContact> _toldApart(List<SavedContact> people, String tool) => [
        for (final p in people)
          if (people.where((o) => o.name.toLowerCase() == p.name.toLowerCase()).length > 1 && p.numbers.isNotEmpty)
            p.withOnly((tool == 'call_number' || p.forMessage.isEmpty ? p.forCall : p.forMessage).first)
          else
            p,
      ];

  /// A short yes to "Is that the right one?", or a yes with the words to send. "Open YouTube" is about something else.
  static _Answer _answer(String said, String name, _WhoIsIt asked) {
    final words = _words(said);
    if (words.isEmpty) return _Answer.no;
    final known = {..._yes, ..._forSure, ..._pointing, ..._words(name), ..._words(asked.message)};
    final agrees = words.any(_yes.contains) || words.any(_forSure.contains) || _thatIsThem.hasMatch(said) ||
        saidWholeName(name, said) || (asked.tool == 'call_number' && words.contains('call'));
    if (agrees && words.every(known.contains) && !words.any(_not.contains)) return _Answer.yes;
    final after = words.skipWhile((w) => _agreeing.contains(w)).toList();
    return after.length < words.length && after.isNotEmpty && _telling.contains(after.first) ? _Answer.yesAndMore : _Answer.no;
  }

  /// The user asked to message someone now, or a protocol they saved does.
  bool _asksForMessage(int turn, String said) => _alsoSaid?.$1 == turn || _messaging.hasMatch(said);

  /// Everything the user said for this request, one turn to a line.
  String allSaid(int turn, String said) => [
        if (_before case (final t, final words) when t == turn - 1) words,
        if (_alsoSaid case (final t, final words) when t == turn) words,
        said,
      ].join('\n');

  /// [message] is what the Brain wants typed in, [confirmed] its claim that the user agreed, and [empty] that the
  /// user wants the chat without a message. [sure] is whether the user named the person or said yes to them, and
  /// [called] what they called them. [said] is what the user said now; [karenSaid] her last reply and [saying] what she
  /// said so far this turn. [person] is who [to] is in the contacts, if they are
  /// there, and [others] who else it may be.
  GuardAnswer check({
    required Person to,
    SavedContact? person,
    required bool sure,
    List<SavedContact> others = const [],
    required String called,
    required String tool,
    required String message,
    required bool confirmed,
    required bool empty,
    required int turn,
    required String said,
    required String karenSaid,
    String saying = '',
  }) {
    if (!mayMessage(turn, said)) return HoldMessage(nobodyAsked);
    final waiting = _waiting;
    // only the very next thing the user says can be the yes, and not in a new Chat
    if (waiting != null && (waiting.turn < turn - 1 || (waiting.turn < turn && karenSaid.isEmpty))) _waiting = null;
    final all = allSaid(turn, said);
    message = message.trim();

    // the answer was for the person and the words together, so it goes on with exactly those
    final settled = _settled;
    if (settled != null && settled.since == turn && settled.message.isNotEmpty && sure && person != null && settled.person.isSameAs(person)) {
      _settled = settled.counts(turn, used: true);
      if (message.isNotEmpty && _otherWords(settled.more, settled.message)) {
        return isUsersOwn(message, settled.more) ? OpenChat(message) : _readOut(to, message, turn, all);
      }
      return settled.own || wasReadOut(settled.message, karenSaid) ? OpenChat(settled.message) : _readOut(to, settled.message, turn, all);
    }

    if (sure && empty && message.isEmpty && _wantsOnlyTheChat.hasMatch(_settled?.turn == turn ? all : said)) return OpenChat('');

    final next = _waiting;
    if (next != null && next.turn < turn && _same(next.to, to) && (_plain(next.message) == _plain(message) || (message.isEmpty && confirmed))) {
      if (isYes(said)) {
        if (next.agreed || wasReadOut(next.message, karenSaid)) {
          _waiting = null;
          return OpenChat(next.message);
        }
        return _readOut(to, next.message, turn, all); // she never really read it to them
      }
      if (message.isEmpty) return _askWhat(to, turn, all);
    }

    final own = _isOwn(message, turn, said);
    // "hi" may be the answer to "what should I say?", or just a hello to Karen
    if (own && sure && !isBareGreeting(said, '')) {
      if (next != null && (next.turn < turn || _same(next.to, to))) _waiting = null;
      return OpenChat(message);
    }
    if (_held case (final t, final told) when t == turn) return HoldMessage(told); // no second try in one turn
    if (!sure && person != null) {
      return HoldMessage(askWho([person], others: others, called: called, tool: tool, turn: turn, said: said, karenSaid: karenSaid,
          message: message, saying: saying));
    }
    if (!own && _isNoMessage(message, said, karenSaid, saying)) return _askWhat(to, turn, all);
    return _readOut(to, message, turn, all);
  }

  HoldMessage _askWhat(Person to, int turn, String said) {
    _waiting = null;
    _asked = turn;
    return _hold(turn, said, askWhatToSay(to.name));
  }

  HoldMessage _readOut(Person to, String message, int turn, String said) {
    _who = null;
    _waiting = _Waiting(to, message, turn);
    return _hold(turn, said, {
      'needs_confirmation': true,
      'opened': 'nothing yet',
      'will_do': 'Tell the user who it is for (${to.name.isEmpty ? to.number : to.name}) and read this word for word, then ask if '
          'you should open the chat with it: "$message"',
      'after_a_yes': 'call this tool again for the same person with confirmed true and no message',
    });
  }

  HoldMessage _hold(int turn, String said, Map<String, dynamic> result) {
    _keep(turn, said, true);
    _held = (turn, result);
    return HoldMessage(result);
  }

  static bool _same(Person a, Person b) => a.number.isNotEmpty && b.number.isNotEmpty
      ? a.number == b.number
      : a.name.isNotEmpty && a.name.toLowerCase() == b.name.toLowerCase();
}

/// What the Brain is told when it doesn't know what the user wants to say.
Map<String, dynamic> askWhatToSay(String who) => {
      'ask_user': 'Nothing was opened or typed. Ask the user what to say${who.isEmpty ? '' : ' to $who'}, and stop there.',
    };

/// Karen asking the user what to write or whether to send, which is never a message to someone else.
bool isQuestionToUser(String text) => _questionToUser.any((q) => q.hasMatch(text));

const _writing = r'(?:say|write|send|tell|reply|respond|type|text|convey|mention)\b';
final _questionToUser = [
  RegExp(r'\bwhat(?: \w+)?(?: exactly)? (?:would|do|did) you (?:like|want|wish)(?: me)? to ' + _writing, caseSensitive: false),
  RegExp(r'\bwhat(?: \w+)?(?: exactly)? (?:should|shall|can|do|must) i ' + _writing, caseSensitive: false),
  RegExp(r'\b(?:shall|should|can) i (?:send|open|type|say) (?:it|this|that)\b', caseSensitive: false),
  RegExp(r'\bdo you want me to ' + _writing, caseSensitive: false),
  RegExp(r'(?:ఏమి|ఏం|ఏమని).{0,20}(?:చెప్ప|రాయ|పంప)'),
  RegExp(r'क्या.{0,20}(?:कह|लिख|भेज|बोल)'),
];

/// Whether a link opens a WhatsApp or SMS chat or the dialer, which must go through the check above.
bool opensMessage(String url) =>
    RegExp(r'^\s*(?:whatsapp:|tel:|sms(?:to)?:|mms(?:to)?:|(?:https?://)?(?:www\.)?(?:wa\.me|(?:api|web)\.whatsapp\.com)\b)', caseSensitive: false)
        .hasMatch(url);

/// Whether [message] is what the user [said], apart from small tidying: every word that carries meaning was said.
/// When in doubt it isn't, and the message is read back.
bool isUsersOwn(String message, String said) {
  final words = _words(message), theirs = _words(said).toSet();
  if (words.isEmpty) return false;
  // "I'm not coming" must not lose its "not"
  if (theirs.any(_not.contains) && !words.any(_not.contains)) return false;
  final telling = words.where((w) => !_filler.contains(w) && !_you.contains(w)).toList();
  if (telling.isEmpty) return words.every(theirs.contains);
  return telling.every((w) => theirs.contains(w) || theirs.any((t) => _misspelt(w, t)));
}

/// Whether [reply] really had the words of [message] in it, so the user heard them.
bool wasReadOut(String message, String reply) => _share(message, reply) >= 0.8;

/// Her reply to the user, passed off as the message.
bool _isHerReply(String message, String reply) =>
    _words(message).length > 2 && _share(message, reply) >= 0.9 && _share(reply, message) >= 0.9;

/// How much of [a] is in [b], by words.
double _share(String a, String b) {
  final words = _words(a), others = _words(b).toSet();
  return words.isEmpty ? 0 : words.where(others.contains).length / words.length;
}

/// The request itself ("reply to my friend"), rather than something to say.
bool _isRequest(String message, String said) => _plain(message) == _plain(said) && _request.hasMatch(message);
final _request = RegExp(r'^\W*(?:(?:hey|ok|okay|karen|please|can you|could you)\W+)*(?:reply|respond|message|text|whatsapp|sms|send)\b',
    caseSensitive: false);

/// Words for asking Karen to message someone.
final _messaging = RegExp(
    r'\b(?:whats ?app|messages?|msg|text|texting|sms|dm|chat|send|tell|say|ask|reply|respond|answer|write|inform|convey|wish|'
    r'let \w+(?: \w+)? know|cheppu|pampu|pampinchu|bolo|bhejo)\b|'
    r'చెప్ప|పంప|మెసేజ్|వాట్సాప్|రాయి|बोल|बता|भेज|कह|लिख|मैसेज|संदेश|व्हाट्सएप|व्हाट्सऐप',
    caseSensitive: false);
final _wantsOnlyTheChat = RegExp(r'\b(?:open|chat)\b|ఓపెన్|తెరువు|ఓపెన్|खोल|ओपन', caseSensitive: false);

/// A short yes, with nothing in it that changes or stops the message.
bool isYes(String said) {
  final words = _words(said);
  return words.length <= 6 && words.any(_yes.contains) && !words.any((w) => _not.contains(w) || _butNo.contains(w));
}

const _yes = {
  'yes', 'yeah', 'yep', 'yup', 'ya', 'ok', 'okay', 'sure', 'send', 'open', 'go', 'correct', 'right', 'fine', 'perfect', 'good',
  'avunu', 'sare', 'pampu', 'haan', 'ha', 'theek', 'అవును', 'సరే', 'ఓకే', 'పంపు', 'పంపించు', 'हाँ', 'हां', 'जी', 'ठीक', 'ओके',
  'भेजो', 'भेज',
};
const _butNo = {
  'wait', 'stop', 'cancel', 'change', 'but', 'instead', 'add', 'remove', 'make', 'what', 'when', 'who', 'how', 'why', 'where',
  'ఆగు', 'మార్చు', 'रुको', 'बदलो',
};
const _not = {'not', 'no', 'never', 'వద్దు', 'కాదు', 'లేదు', 'नहीं', 'मत'};

/// Words that agree to a person and ask for nothing else.
const _agreeing = {
  'yes', 'yeah', 'yep', 'yup', 'ya', 'ok', 'okay', 'sure', 'correct', 'right', 'exactly', 'avunu', 'sare', 'haan', 'ha', 'theek', 'ji',
  'అవును', 'సరే', 'ఓకే', 'हाँ', 'हां', 'जी', 'ठीक', 'ओके',
};
const _forSure = {'exactly', 'absolutely', 'definitely', 'అతనే', 'ఆయనే', 'ఆమే', 'వాడే', 'అదే', 'वही', 'athane', 'ayane', 'aame', 'ade', 'wahi'};
final _thatIsThem = RegExp(r"^\W*(?:that(?:'s| is)|it(?:'s| is)) (?:him|her|the one)\W*$", caseSensitive: false);

/// Words that may stand around a yes.
const _pointing = {
  'he', 'she', 'him', 'her', 'it', 'is', 'that', 'this', 'the', 'one', 'to', 'please', 'do', 'ahead', 'karen', 'person', 'guy', 'number',
  'message', 'chat', 'call', 'them', 'cheyyi', 'karo', 'hai', 'kar', 'పంపండి', 'చెయ్యి', 'చేయి', 'కాల్', 'है', 'कर', 'करो', 'दो', 'कॉल',
};
const _toCall = {'call', 'dial', 'కాల్', 'कॉल'};
const _toWrite = {'message', 'text', 'whatsapp', 'send', 'sms'};
const _telling = {
  'say', 'tell', 'send', 'write', 'message', 'text', 'ask', 'cheppu', 'pampu', 'bolo', 'bhejo', 'చెప్పు', 'పంపు', 'बोलो', 'भेजो', 'लिखो',
};
const _filler = {'am', 'is', 'are', 'be', 'do', 'does', 'the', 'a', 'an', 'to', 'that', 'please'};
const _you = {'you', 'your', 'yours', 'yourself'}; // "tell her she can come" is "you can come" in the message

String _plain(String s) => _words(s).join(' ');

/// Lowercase words, with "I'm" as "i am" and "don't" as "do not".
List<String> _words(String s) {
  var t = s.toLowerCase().replaceAll('’', "'");
  for (final (short, long) in _short) {
    t = t.replaceAll(short, long);
  }
  return [for (final m in RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true).allMatches(t)) m.group(0)!];
}

final _short = [
  (RegExp(r"\bcan't\b|\bcannot\b"), 'can not'),
  (RegExp(r"\bwon't\b"), 'will not'),
  (RegExp(r"n't\b"), ' not'),
  (RegExp(r"'m\b"), ' am'),
  (RegExp(r"'re\b"), ' are'),
  (RegExp(r"'ll\b"), ' will'),
  (RegExp(r"'ve\b"), ' have'),
  (RegExp(r"'s\b"), ' is'),
];

/// One letter different in a longer word, but never in a number.
bool _misspelt(String a, String b) {
  if (a.length < 5 || b.length < 5 || (a.length - b.length).abs() > 1 || RegExp(r'\d').hasMatch('$a$b')) return false;
  if (a.length > b.length) (a, b) = (b, a);
  var i = 0;
  while (i < a.length && a[i] == b[i]) {
    i++;
  }
  return a.length == b.length ? a.substring(i + 1 > a.length ? a.length : i + 1) == b.substring(i + 1 > b.length ? b.length : i + 1)
      : a.substring(i) == b.substring(i + 1);
}
