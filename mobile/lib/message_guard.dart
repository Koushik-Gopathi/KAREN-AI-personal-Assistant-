/// Whether a WhatsApp or SMS message may be typed in, and with whose words (issue #42).
///
/// The Brain may want to message someone nobody mentioned, with its own question to the user, or with the "hello"
/// that woke it. So this is checked in code. The user must have asked for a message. When they named the person
/// and gave the words, the chat opens at once; otherwise the message is read out, with who it is for, and needs a
/// yes in the next turn. With nothing to say, or only Karen's words to the user, she asks first.
library;

import 'greetings.dart';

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

/// Who a message is for: the number, and the name it was found by.
typedef Person = ({String number, String name});

class _Waiting {
  final Person to;
  final String message;
  final int turn;
  final bool agreed; // a reply Offer the user already said yes to; only opening the chat is still open
  _Waiting(this.to, this.message, this.turn, {this.agreed = false});
}

class MessageGuard {
  /// The time; tests set their own.
  static DateTime Function() now = DateTime.now;

  _Waiting? _waiting; // the one message that was given to Karen to read out
  (int, Map<String, dynamic>)? _held; // what the Brain was told this turn
  (int, String)? _alsoSaid; // the steps of a saved protocol run this turn: the user's words too
  (int, String)? _before; // what the user said for a message that wasn't opened yet
  int? _asked; // the turn in which the Brain was told to ask what to say
  DateTime? _at; // when any of these was last set

  /// How long her question, or a message she read out, is still what the user is answering. Later, "hi" or "yes"
  /// is about something else.
  static const patience = Duration(minutes: 3);

  void _forgetOld() {
    if (_at case final at? when now().difference(at) <= patience) return;
    _waiting = null;
    _before = null;
    _asked = null;
  }

  /// Whether what the user says in [turn] may be the answer to Karen's question about a message.
  bool expecting(int turn) {
    _forgetOld();
    return _asked == turn - 1 || _before?.$1 == turn - 1 || _waiting?.turn == turn - 1;
  }

  /// The user's saved protocol, run in this [turn], has these steps.
  void protocol(int turn, String steps) => _alsoSaid = (turn, steps);

  /// The user agreed to [message], but it couldn't be sent: the chat may open with it after a yes to that.
  void agreed(int turn, String name, String message) {
    _forgetOld();
    _at = now();
    _waiting = _Waiting((number: '', name: name), message, turn, agreed: true);
  }

  /// The contact isn't settled yet; what the user [said] still counts next turn.
  void notYet(int turn, String said) {
    if (!expecting(turn) && !_asksForMessage(turn, said)) return;
    _at = now();
    _before = (turn, _said(turn, said));
  }

  /// The user asked to message someone now, or a protocol they saved does.
  bool _asksForMessage(int turn, String said) => _alsoSaid?.$1 == turn || _messaging.hasMatch(said);

  String _said(int turn, String said) => [
        if (_before case (final t, final words) when t == turn - 1) words,
        if (_alsoSaid case (final t, final words) when t == turn) words,
        said,
      ].join('\n');

  /// [message] is what the Brain wants typed in, [confirmed] its claim that the user agreed, and [empty] that the
  /// user wants the chat without a message. [who] is the person as the Brain called them. [said] is what the user said
  /// now; [karenSaid] her last reply and [saying] what she said so far this turn.
  GuardAnswer check({
    required Person to,
    required String who,
    required String message,
    required bool confirmed,
    required bool empty,
    required int turn,
    required String said,
    required String karenSaid,
    String saying = '',
  }) {
    if (!expecting(turn) && !_asksForMessage(turn, said)) {
      return HoldMessage({
        'error': 'The user did not ask to message anyone. Nothing was opened. Answer what they said instead, and '
            "don't bring up a message.",
      });
    }
    final waiting = _waiting;
    // only the very next thing the user says can be the yes, and not in a new Chat
    if (waiting != null && (waiting.turn < turn - 1 || (waiting.turn < turn && karenSaid.isEmpty))) _waiting = null;
    final all = _said(turn, said);
    message = message.trim();

    if (empty && message.isEmpty && _wantsOnlyTheChat.hasMatch(said)) return OpenChat('');

    final next = _waiting;
    if (next != null && next.turn < turn && _same(next.to, to) && (_plain(next.message) == _plain(message) || (message.isEmpty && confirmed))) {
      if (isYes(said)) {
        if (next.agreed || wasReadOut(next.message, karenSaid)) {
          _waiting = null;
          return OpenChat(next.message);
        }
        return _readOut(to, next.message, turn, all); // she never really read it to them
      }
      if (message.isEmpty) return _ask(to, turn, all);
    }

    final answering = _asked == turn - 1;
    final own = message.isNotEmpty && isUsersOwn(message, all) && (answering || !_isRequest(message, said));
    // "hi" may be the answer to "what should I say?", or just a hello to Karen
    if (own && _isNamed(to, who, all) && !isBareGreeting(said, '')) {
      _waiting = null;
      return OpenChat(message);
    }
    if (_held case (final t, final told) when t == turn) return HoldMessage(told); // no second try in one turn
    if (!own && (message.isEmpty || _isRequest(message, said) || isQuestionToUser(message) || _isHerReply(message, karenSaid) ||
        _isHerReply(message, saying))) {
      return _ask(to, turn, all);
    }
    return _readOut(to, message, turn, all);
  }

  HoldMessage _ask(Person to, int turn, String said) {
    _waiting = null;
    _asked = turn;
    return _hold(turn, said, askWhatToSay(to.name));
  }

  HoldMessage _readOut(Person to, String message, int turn, String said) {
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
    _at = now();
    _before = (turn, said);
    _held = (turn, result);
    return HoldMessage(result);
  }

  /// Whether the user said who it is for, by name or number. "Him" or "my friend" is the Brain's guess.
  static bool _isNamed(Person to, String who, String said) {
    final theirs = _words(said).toSet(), called = _words(who), name = _words(to.name);
    final digits = said.replaceAll(RegExp(r'[\s()+-]'), '');
    if (RegExp(r'\d{7,}').firstMatch(who.replaceAll(RegExp(r'[\s()+-]'), ''))?.group(0) case final number?) return digits.contains(number);
    return (called.isNotEmpty && called.every(theirs.contains)) || (name.isNotEmpty && theirs.contains(name.first));
  }

  static bool _same(Person a, Person b) =>
      (a.number.isNotEmpty && a.number == b.number) || (a.name.isNotEmpty && a.name.toLowerCase() == b.name.toLowerCase());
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

/// Whether a link opens a WhatsApp or SMS chat, which must go through the check above.
bool opensMessage(String url) =>
    RegExp(r'^\s*(?:whatsapp:|sms(?:to)?:|mms(?:to)?:|(?:https?://)?(?:www\.)?(?:wa\.me|(?:api|web)\.whatsapp\.com)\b)', caseSensitive: false)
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
