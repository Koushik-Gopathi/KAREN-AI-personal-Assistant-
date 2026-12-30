/// Finds the person the user means among the phone's contacts (spec 4): by first name, part of the name, a similar
/// sound ("Nandhan" for "Nandan Sai"), and across English, Telugu and Hindi script. Plain logic, on the phone only:
/// nothing here knows about Android or the Brain.
library;

import 'dart:math';

/// One number of a contact, as it was saved.
class SavedNumber {
  final String number;
  final String label; // mobile, home, work...
  final bool main; // the one the user set as default
  const SavedNumber(this.number, {this.label = 'mobile', this.main = false});

  /// Digits with the country code, India when there is none: the same for one number saved in different ways.
  String get international => internationalNumber(number);

  /// How Karen tells two numbers of one person apart.
  String get spoken {
    final digits = international;
    return '$label ending ${digits.substring(max(0, digits.length - 4))}';
  }

  bool get _savedAsMobile => label.toLowerCase().contains('mobile');

  bool get _looksMobile {
    final digits = international;
    // 080 (Bengaluru) and 0863 (Guntur) begin like a mobile; there only the label tells
    if (!_savedAsMobile && number.trim().startsWith('0') && !number.trim().startsWith('00')) return false;
    return digits.length == 12 && digits.startsWith('91') ? RegExp(r'^91[6-9]').hasMatch(digits) : digits.length >= 11;
  }
}

String internationalNumber(String number) {
  final plus = number.trim().startsWith('+');
  var digits = number.replaceAll(RegExp(r'\D'), '');
  if (!plus && digits.startsWith('00')) return digits.substring(2);
  if (digits.startsWith('910') && digits.length == 13) return '91${digits.substring(3)}'; // +91 098...
  if (plus) return digits;
  if (digits.startsWith('0') && digits.length == 11) digits = digits.substring(1);
  return digits.length == 10 ? '91$digits' : digits;
}

class SavedContact {
  final String name;
  final List<SavedNumber> numbers; // each number once
  final String savedName; // [name] without the number that tells it apart
  SavedContact(this.name, Iterable<SavedNumber> numbers, {String? savedName})
      : numbers = _once(numbers),
        savedName = savedName ?? name;

  static List<SavedNumber> _once(Iterable<SavedNumber> numbers) {
    final all = <String, SavedNumber>{};
    for (final n in numbers) {
      if (n.international.isEmpty) continue;
      if (n.main || !all.containsKey(n.international)) all[n.international] = n;
    }
    return all.values.toList();
  }

  bool has(String number) => numbers.any((n) => n.international == internationalNumber(number));

  bool isCalled(String name) => _sameWords(this.name, name);

  /// Whether [other] is this person, perhaps read from the phone again, or with only one of the numbers.
  bool isSameAs(SavedContact other) => numbers.isEmpty || other.numbers.isEmpty
      ? _sameWords(name, other.name)
      : numbers.any((n) => other.has(n.number)) && (_startsLike(name, other.name) || _startsLike(other.name, name));

  /// This person with only [number], which then is in the name.
  SavedContact withOnly(SavedNumber number) => SavedContact('$name (${number.spoken})', [number], savedName: name);
  bool get _hasOnly => name != savedName;

  static bool _startsLike(String a, String b) => _Word.joined(_words(a)).letters.startsWith(_Word.joined(_words(b)).letters);

  /// The numbers that may be meant for a call: the default one, or else all of them.
  List<SavedNumber> get forCall => _default(numbers);

  /// The numbers for a message: mobiles, first of all those saved as one. Empty when there are only landlines.
  List<SavedNumber> get forMessage {
    final mobiles = [for (final n in numbers) if (n._looksMobile) n];
    final saved = [for (final n in mobiles) if (n._savedAsMobile) n];
    return _default(saved.isEmpty ? mobiles : saved);
  }

  static List<SavedNumber> _default(List<SavedNumber> numbers) {
    final main = numbers.where((n) => n.main).firstOrNull;
    return main == null ? numbers : [main];
  }
}

/// Someone the user has a WhatsApp chat with, by the chat's name, or whom Karen called or messaged for them.
class RecentPerson {
  final String name;
  final String number; // with the country code; '' for a chat, whose number only the contacts know
  final DateTime at;
  const RecentPerson(this.name, this.at, {this.number = ''});

  bool get isChat => number.isEmpty;

  Map<String, dynamic> toJson() => {'name': name, 'number': number, 'at': at.millisecondsSinceEpoch};
  RecentPerson.fromJson(Map m)
      : name = m['name'],
        number = m['number'],
        at = DateTime.fromMillisecondsSinceEpoch(m['at']);
}

/// The [contacts] who are among the [recent] people, the latest first.
List<SavedContact> contactsOf(List<RecentPerson> recent, List<SavedContact> contacts) {
  final byName = <String, List<SavedContact>>{}, byNumber = <String, List<SavedContact>>{};
  for (final c in contacts) {
    byName.putIfAbsent(_Word.joined(_words(c.name)).letters, () => []).add(c);
    for (final n in c.numbers) {
      byNumber.putIfAbsent(n.international, () => []).add(c);
    }
  }
  return {
    for (final r in [...recent]..sort((a, b) => b.at.compareTo(a.at)))
      ...?(r.isChat ? byName[_Word.joined(_words(r.name)).letters] : byNumber[r.number]),
  }.toList();
}

/// What the user calls someone in the contacts: they said yes to it, or told her ("Amma is Lakshmi").
class KnownPerson {
  final String called;
  final String name; // as it is saved in the contacts
  final List<String> numbers; // with the country code
  final bool picked; // the user picked this one of their numbers

  KnownPerson(this.called, SavedContact person)
      : name = person.savedName,
        numbers = [for (final n in person.numbers) n.international],
        picked = person._hasOnly;

  Map<String, dynamic> toJson() => {'called': called, 'name': name, 'numbers': numbers, if (picked) 'picked': true};
  KnownPerson.fromJson(Map m)
      : called = m['called'],
        name = m['name'],
        numbers = [for (final n in m['numbers'] as List) n as String],
        picked = m['picked'] == true;

  /// This person among [contacts]; null when they are gone, or have another name now.
  SavedContact? among(Iterable<SavedContact> contacts) {
    final same = [for (final c in contacts) if (_sameWords(c.savedName, name) && numbers.any(c.has)) c];
    return same.length < 2 ? same.firstOrNull : SavedContact(same.first.name, [for (final c in same) ...c.numbers]);
  }

  /// Whether this says no more than the contacts do.
  bool get isPlain => !picked && isFor(name);

  /// Whether [called] is the same name, letter for letter or in another script. "Rahul sir" isn't "Rahul".
  bool isFor(String called) => _key(this.called).isSameAs(_key(called));
  bool _soundsLike(String called) => _key(this.called).sound == _key(called).sound;

  static _Word _key(String called) {
    final words = _words(called), name = [for (final w in words) if (!_around.contains(w.letters)) w];
    return _Word.joined(name.isEmpty ? words : name);
  }
}

/// Whom the user means by a name she knows; [bySound] when it was heard with another spelling.
typedef Known = ({KnownPerson person, bool bySound});

/// The one of [known] that is [called] this. With several of the same sound, none.
Known? knownAs(String called, List<KnownPerson> known) {
  if (_words(called).isEmpty) return null;
  final same = known.where((k) => k.isFor(called)).lastOrNull;
  if (same != null) return (person: same, bySound: false);
  final alike = known.where((k) => k._soundsLike(called)).toList();
  return alike.isEmpty || alike.any((k) => !_sameWords(k.name, alike.last.name)) ? null : (person: alike.last, bySound: true);
}

/// Whom the user means when they [said] a name she knows. [who] is what the Brain made of it: that name, or the person's
/// name or number in the [contacts].
Known? knownFrom(String who, String said, List<KnownPerson> known, List<SavedContact> contacts) {
  final heard = heardAs(who, said);
  final found = (heard == null ? null : knownAs(heard, known)) ??
      known
          .where((k) => saidWholeName(k.called, said) && ((k.among(contacts)?.has(who) ?? false) || _sameWords(k.name, who)))
          .map((k) => (person: k, bySound: false))
          .lastOrNull;
  if (found == null) return null;
  // they said "Nandan Kumar", who is someone else
  final person = found.person;
  final fuller = contacts.any((c) => !_sameWords(c.name, person.name) && !person.isFor(c.name) && fitsName(person.called, c.name) &&
      saidWholeName(c.name, said));
  return fuller ? null : found;
}

/// The name [who] in the words in which the user [said] it, perhaps spelled differently; null when they didn't say all of it.
String? heardAs(String who, String said) {
  if (saidWholeName(who, said)) return who;
  final part = partSaid(who, said);
  return part.isNotEmpty && _words(part).length == _nameOnly(_words(who)).length ? part : null;
}

/// "The other Nandan", "someone else": the name in it, '' when there is none. Null when it is nobody else.
String? someoneElse(String who) {
  final words = _words(who);
  if (!words.any((w) => _other.hasMatch(w.raw))) return null;
  return [for (final w in words) if (!_other.hasMatch(w.raw) && !_aroundAnswer.contains(w.raw) && w.raw != 'now') w.raw].join(' ');
}

/// Whether the user [said] "the other Nandan", or "not Nandan", where [name] is Nandan.
bool saidAnother(String name, String said) {
  final words = _words(said), first = _words(name).firstOrNull;
  return first != null &&
      [for (var i = 1; i < words.length; i++) if (words[i].isSameAs(first) || (words[i].withoutEnding?.isSameAs(first) ?? false)) words[i - 1].raw]
          .any((before) => _other.hasMatch(before) || _not.contains(before));
}

/// Whether the user [said] that it is someone or something else than before: "his other number".
bool saysOther(String said) => _words(said).any((w) => _other.hasMatch(w.raw));

/// The number the user picked for [person] before, if they have it still.
SavedNumber? pickedNumber(SavedContact person, List<KnownPerson> known) {
  final pick = known.where((k) => k.picked && k.among([person]) != null).lastOrNull;
  return pick == null ? null : person.numbers.where((n) => pick.numbers.contains(n.international)).firstOrNull;
}

/// What the finder found.
sealed class Found {}

/// The full saved name.
class Exactly extends Found {
  final SavedContact person;
  Exactly(this.person);
}

/// One person, by a part of the name or its sound: Karen asks if that is the right one.
class Close extends Found {
  final SavedContact person;
  final List<SavedContact> others; // who fits less well: "no, the other one" gives the first of them
  Close(this.person, [this.others = const []]);
}

/// Several people who fit as well as each other, the best first: Karen asks which.
class Several extends Found {
  final List<SavedContact> people;
  final List<SavedContact> others;
  Several(this.people, [this.others = const []]);
}

class Nobody extends Found {}

/// Who is meant by [called] among [contacts]. Those of them who are [recent], the latest first, come before the others,
/// unless someone else fits the name better.
Found findPerson(String called, List<SavedContact> contacts, {List<SavedContact> recent = const []}) {
  final said = _nameOnly(_words(called));
  if (said.isEmpty) return Nobody();
  final met = {...recent};
  final people = [for (final c in {...met, ...contacts}) (c, _words(c.name))]..removeWhere((p) => p.$2.isEmpty);

  List<SavedContact> where(bool Function(List<_Word> name) fits) => _onePerNumber([for (final (c, name) in people) if (fits(name)) c]);
  for (final full in [_words(called), said]) {
    final whole = _Word.joined(full);
    for (final fits in [(_Word n) => n.letters == whole.letters, whole.isSameAs]) {
      final exact = where((name) => fits(_Word.joined(name)));
      if (exact.length == 1) return Exactly(exact.single);
      if (exact.isNotEmpty) return Several(exact);
    }
  }

  final all = _Word.joined(said);
  final ways = <bool Function(List<_Word> name)>[
    // how a heard name is spelled says little: a recent Nandan is meant by "Nandhan" too
    if (met.isNotEmpty)
      (name) => _each(said, name, (s, n) => s.sound == n.sound) && people.any((p) => identical(p.$2, name) && met.contains(p.$1)),
    (name) => _each(said, name, (s, n) => s.isSameAs(n)),
    (name) => _each(said, name, (s, n) => s.letters.length > 1 && n.letters.startsWith(s.letters)),
    (name) => _each(said, name, (s, n) => s.soundsLike(n)),
    (name) => all.sound.length > 2 && _Word.joined(name).sound.startsWith(all.sound), // "Sai Kumar", saved "Saikumar K"
    (name) => _each(said, name, (s, n) => s.isNear(n)),
    (name) => all.letters.length > 3 && _Word.joined(name).letters.contains(all.letters),
    (name) => _each(_nameOnly(name), said, (n, s) => n.soundsLike(s)), // saved with less than was said
    (name) => said.first.letters.length > 2 && said.first.soundsLike(name.first), // the right first name at least
  ];
  for (final (i, fits) in ways.indexed) {
    final found = where(fits);
    if (found.isEmpty) continue;
    bool first(SavedContact c) => said.first.isNear(_words(c.name).first);
    List<SavedContact> firstNames(Iterable<SavedContact> these) => [...these.where(first), ...these.where((c) => !first(c))];
    final known = firstNames(found.where((c) => met.any(c.isSameAs)));
    final best = known.isEmpty ? firstNames(found) : known;
    final others = _onePerNumber([
      ...best, ...firstNames(found.where((c) => !best.contains(c))), for (final less in ways.skip(i + 1)) ...where(less), //
    ]).skip(best.length).toList();
    return best.length == 1 ? Close(best.single, others) : Several(best, others);
  }
  final stem = said.last.withoutEnding;
  return stem == null ? Nobody() : findPerson([...said.take(said.length - 1), stem].map((w) => w.raw).join(' '), contacts, recent: recent);
}

/// Whether the user [said] the whole of [name], letter for letter, or in the other script. With [anywhere] its words
/// may be apart: "Nandan", and then "Kumar".
bool saidWholeName(String name, String said, {bool anywhere = false}) {
  final words = _words(name);
  if (words.isEmpty) return false;
  final whole = _Word.joined(words);
  if (anywhere) {
    final theirs = _words(said);
    return words.every((n) => theirs.any((s) => s.isSameAs(n) || (s.withoutEnding?.isSameAs(n) ?? false)));
  }
  for (final line in said.split('\n')) {
    final theirs = _words(line);
    for (var i = 0; i < theirs.length; i++) {
      for (var j = i + 1; j <= theirs.length && j - i <= words.length + 3; j++) {
        final piece = _Word.joined(theirs.sublist(i, j));
        if (piece.isSameAs(whole) || (piece.withoutEnding?.isSameAs(whole) ?? false)) return true;
      }
    }
  }
  return false;
}

/// The part of [called] that the user [said], in their own words: the Brain may have filled in the rest, or corrected
/// what was heard.
String partSaid(String called, String said) {
  final theirs = [for (final s in _words(said)) ...[s, ?s.withoutEnding]];
  return [
    for (final w in _nameOnly(_words(called)))
      ?(theirs.where((s) => s.isSameAs(w)).firstOrNull ?? theirs.where((s) => s.sound == w.sound).firstOrNull)?.raw,
  ].map((w) => w[0].toUpperCase() + w.substring(1)).join(' ');
}

/// Whether most of [name] was in what Karen [said], in any script, so the user heard who she means.
bool nameWasRead(String name, String said) {
  final theirs = _words(said);
  final words = _words(name);
  return words.isNotEmpty &&
      words.where((n) => theirs.any((s) => s.isNear(n) || (s.withoutEnding?.isNear(n) ?? false))).length / words.length > 0.6;
}

/// Whether [called] is this [name] or a part of it, by its sound: nothing in it belongs to someone else.
bool fitsName(String called, String name) {
  final said = _nameOnly(_words(called));
  return said.isNotEmpty && _each(said, _words(name), (s, n) => s.isNear(n) || (s.withoutEnding?.isNear(n) ?? false));
}

/// What the user's answer to "Which one?" or "Is that the right one?" says about the person.
sealed class WhoAnswer {
  final String more; // what else they said, like the words to send: "tell him I'm late"
  const WhoAnswer(this.more);
}

/// One of those she read out.
class ThisOne extends WhoAnswer {
  final SavedContact person;
  const ThisOne(this.person, super.more);
}

/// None of those: "no, the other one".
class AnotherOne extends WhoAnswer {
  const AnotherOne(super.more);
}

/// "No, Nandan Kumar". It may also be about something else: only the contacts can tell.
class SomeoneCalled extends WhoAnswer {
  final String name;
  const SomeoneCalled(this.name, super.more);
}

/// Reads the user's answer to a question about [choices], which Karen asked in [karenSaid] with the [message] for them;
/// null when it doesn't say who.
WhoAnswer? whoIsMeant(String said, List<SavedContact> choices, String karenSaid, {String message = ''}) {
  if (_justASecond.hasMatch(said)) return null;
  var words = [for (final part in said.split(RegExp(r'[,.;!?।]|\bbut\b', caseSensitive: false))) ..._withoutRejected(_words(part))];
  // "send it to the second one"
  if (words.isNotEmpty && _asking.contains(words.first.raw)) {
    final to = words.indexWhere((w) => w.raw == 'to');
    final about = {'it', 'this', 'that', 'the', 'message', 'words', for (final w in _words(message)) w.raw};
    if (to > 1 && words.sublist(1, to).any((w) => !about.contains(w.raw))) return null; // "send hello to Ravi" is a new request
    words = words.sublist(to < 0 ? 1 : to + 1);
  }
  // "the second one, tell him I'm late"
  final then = words.indexWhere((w) => _asking.contains(w.raw), 1);
  final more = then < 0 ? '' : said.substring(max(0, said.toLowerCase().lastIndexOf(words[then].raw)));
  if (then > 0) words = words.sublist(0, then);

  bool isOne(int i) => words[i].raw == 'one' && (words.length == 1 || (i > 0 && const {'number', 'option'}.contains(words[i - 1].raw)));
  final places = <int>{}, name = <_Word>[];
  var other = false;
  for (final (i, w) in words.indexed) {
    if (isOne(i)) {
      places.add(0);
    } else if (_places.indexWhere((p) => p.hasMatch(w.raw)) case final place when place >= 0) {
      places.add(place);
    } else if (_other.hasMatch(w.raw)) {
      other = true;
    } else if (!_aroundAnswer.contains(w.raw)) {
      name.add(w);
    }
  }
  if (name.isEmpty) {
    if (choices.length > 1 && places.length == 1) {
      final read = _asRead(choices, karenSaid);
      final place = places.single == _last ? choices.length - 1 : places.single;
      return read == null || place >= read.length ? null : ThisOne(read[place], more);
    }
    // with one person asked about, "the second one" is the next; "दूसरा" is also "the other one"
    return other || (choices.length == 1 && places.length == 1 && places.single == 1) ? AnotherOne(more) : null;
  }
  final whole = _Word.joined(name);
  final exact = [for (final c in choices) if (whole.isSameAs(_Word.joined(_words(c.name)))) c];
  final fits = exact.length == 1 ? exact : [for (final c in choices) if (_each(name, _words(c.name), _isMeantBy)) c];
  if (choices.length > 1 && fits.length == 1) return ThisOne(fits.single, more);
  if (other && fits.length == choices.length) return AnotherOne(more); // "the other Nandan"
  return name.length > 4 ? null : SomeoneCalled([for (final w in name) w.raw[0].toUpperCase() + w.raw.substring(1)].join(' '), more);
}

bool _isMeantBy(_Word said, _Word name) => said.soundsLike(name) || (said.withoutEnding?.soundsLike(name) ?? false);

/// [words] without a person they turn down: "not Sai", or "సాయి కాదు".
List<_Word> _withoutRejected(List<_Word> words) {
  final after = words.lastIndexWhere((w) => _notHim.contains(w.raw));
  words = words.sublist(after + 1);
  final not = words.indexWhere((w) => _not.contains(w.raw));
  return not < 0 ? words : words.sublist(0, not);
}

/// [choices] in the order in which she read them out in [karenSaid]; null when one is missing there.
List<SavedContact>? _asRead(List<SavedContact> choices, String karenSaid) {
  final read = _words(karenSaid);
  bool same(_Word name, _Word said) => name.isNear(said) || (said.withoutEnding?.isNear(name) ?? false);
  final at = <SavedContact, int>{};
  final names = {for (final c in choices) c: _words(c.name)};
  final longestFirst = [...choices]..sort((a, b) => names[b]!.length - names[a]!.length);
  for (var i = 0; i < read.length; i++) {
    for (final c in longestFirst) {
      final name = names[c]!;
      if (at.containsKey(c) || i + name.length > read.length) continue;
      if (![for (final (j, n) in name.indexed) same(n, read[i + j])].contains(false)) {
        at[c] = i;
        i += name.length - 1;
        break;
      }
    }
  }
  for (final c in choices) {
    // "Nandan Sai, Kumar or Rao?": by the word that only this one has
    final own = names[c]!.where((n) => !choices.any((o) => o != c && names[o]!.any((w) => same(n, w))));
    if (!at.containsKey(c)) at[c] = read.indexWhere((s) => own.any((n) => same(n, s)));
    if (at[c]! < 0) return null;
  }
  return at.values.toSet().length < choices.length ? null : (choices.toList()..sort((a, b) => at[a]! - at[b]!));
}

final _justASecond = RegExp(r'\b(?:one|a|just|few) (?:sec|second|minute|moment)s?\b', caseSensitive: false);

/// The words for the first, the second, the third and the last, whatever Telugu and Hindi join to them.
final _places = [
  RegExp(r'^(?:1|1st|first|modat\w*|మొద\S*|pehl\w*|पहल\S*)$'),
  RegExp(r'^(?:2|2nd|second|two|rendo\w*|rendava|రెండ\S*|dusr\w*|doosr\w*|दूसर\S*)$'),
  RegExp(r'^(?:3|3rd|third|three|mudo\w*|moodo\w*|mudava|మూడ\S*|tisr\w*|teesr\w*|तीसर\S*)$'),
  RegExp(r'^(?:last|chivari\w*|చివర\S*|aakhri|akhri|आखिर\S*|आख़िर\S*)$'),
];
const _last = 3;
final _other = RegExp(r'^(?:other|others|another|else|next|different|none|neither|someone|somebody|inko\w*|vere\w*|ఇంకొ\S*|ఇంకో\S*|వేరే\S*|మరొ\S*|aur|agla|agle|और|अगल\S*)$');
const _not = {'not', 'isn', 'wasn', 'never'};
const _notHim = {'కాదు', 'kaadu', 'kadu', 'नहीं', 'नही', 'nahi', 'nahin'}; // these follow the name
const _asking = {
  'send', 'tell', 'message', 'text', 'whatsapp', 'call', 'write', 'ask', 'cheppu', 'pampu', 'bolo', 'bhejo', 'చెప్పు', 'పంపు',
  'बोलो', 'भेजो', 'लिखो',
};

/// What may stand around a place or a name in an answer.
const _aroundAnswer = {
  'the', 'a', 'one', 'ones', 'it', 'is', 's', 'that', 'this', 'to', 'for', 'of', 'them', 'these', 'him', 'her', 'he', 'she', 'i', 'mean',
  'meant', 'said', 'say', 'want', 'wanted', 'think', 'please', 'karen', 'person', 'guy', 'number', 'option', 'contact', 'my', 'name', 'named',
  'called', 'ending', 'with', 'in', 'instead', 'no', 'nope', 'yes', 'yeah', 'yep', 'ok', 'okay', 'sure', 'sorry', 'oh', 'uh', 'um', 'hmm',
  'actually', 'well', 'avunu', 'haan', 'ji', 'ki', 'ko', 'vadu', 'vadiki', 'aayana', 'aame', 'hai', 'wala', 'wale', 'wali', 'koi', 'అవును', 'కి', 'వాడు',
  'వాడికి', 'వాళ్ళు', 'వాళ్ళకి', 'ఆయన', 'ఆయనకి', 'ఆమె', 'ఆమెకి', 'అతను', 'అతనికి', 'ఒకరు', 'వద్దు', 'हाँ', 'हां', 'जी', 'है', 'को', 'वाला', 'वाले',
  'वाली', 'कोई', 'मत',
};

/// One contact for each person: the same number saved twice is one.
List<SavedContact> _onePerNumber(List<SavedContact> found) {
  final people = <SavedContact>[];
  for (final c in found) {
    final i = people.indexWhere((p) {
      final shared = p.numbers.where((n) => c.has(n.number)).length;
      return shared > 0 &&
          (_sameWords(p.name, c.name) || shared == p.numbers.length || shared == c.numbers.length);
    });
    if (i < 0) {
      people.add(c);
    } else if (_sameWords(people[i].name, c.name)) {
      people[i] = SavedContact(people[i].name, [...people[i].numbers, ...c.numbers]);
    }
  }
  return people;
}

bool _sameWords(String a, String b) => _Word.joined(_words(a)).letters == _Word.joined(_words(b)).letters;

/// Every one of [these] fits another one of [those].
bool _each(List<_Word> these, List<_Word> those, bool Function(_Word a, _Word b) fits) {
  final left = [...those];
  for (final w in these) {
    final i = left.indexWhere((o) => fits(w, o));
    if (i < 0) return false;
    left.removeAt(i);
  }
  return true;
}

/// [words] without titles and words around the name ("my friend Rahul anna's number"), unless nothing is left.
List<_Word> _nameOnly(List<_Word> words) {
  final plain = [for (final w in words) if (!_around.contains(w.letters)) w];
  final name = [for (final w in plain) if (!_titles.contains(w.letters)) w];
  return name.isNotEmpty ? name : plain.isNotEmpty ? plain : words;
}

const _around = {
  'my', 'the', 'a', 'to', 'friend', 'friends', 'number', 'numbers', 'phone', 'mobile', 'contact', 'chat', 'whatsapp', 'called', 'named',
};
const _titles = {
  'anna', 'annayya', 'akka', 'garu', 'sir', 'madam', 'mam', 'maam', 'bhai', 'bhaiya', 'bhayya', 'didi', 'ji', 'jee', 'bro', 'brother',
  'sis', 'sister', 'uncle', 'aunty', 'auntie', 'mama', 'mavayya', 'pinni', 'babai', 'tammudu', 'thammudu', 'chelli', 'chellelu', 'miss',
  'mr', 'mrs', 'ms', 'dr', 'doctor', 'prof', 'professor', 'saab', 'sahab',
};

/// Endings that Telugu and Hindi join to a name: "to Nandan" is "నందన్కి".
const _endings = ['ki', 'ku', 'ni', 'nu', 'tho', 'to', 'ko', 'ka', 'ke', 'ne', 'se'];

List<_Word> _words(String s) => [
      for (final m in RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true)
          .allMatches(s.toLowerCase().replaceAll('’', "'").replaceAll(RegExp(r"'s?(?![a-z])"), ' ')))
        _Word(m.group(0)!),
    ]..removeWhere((w) => w.letters.isEmpty);

class _Word {
  final String raw;
  final String letters; // in Latin letters
  final bool _script; // written in another script
  _Word(this.raw)
      : letters = _latin(raw),
        _script = _indian.hasMatch(raw);
  _Word._(this.raw, this.letters, this._script);
  _Word.joined(List<_Word> words)
      : this._(words.map((w) => w.raw).join(' '), words.map((w) => w.letters).join(), words.any((w) => w._script));

  late final String sound = _sound(letters);

  /// Letter for letter the same. Two scripts have no letters in common, so there the sound decides.
  bool isSameAs(_Word other) => letters == other.letters || (_script != other._script && sound == other.sound);

  bool soundsLike(_Word other) => sound == other.sound || (sound.length > 2 && other.sound.startsWith(sound));

  /// A sound or two off, in a longer word: "Chandan" for "Nandan". Short names must sound the same.
  bool isNear(_Word other) {
    if (soundsLike(other)) return true;
    final shorter = min(sound.length, other.sound.length);
    final most = shorter < 5 ? 0 : shorter < 8 ? 1 : 2;
    return (sound.length - other.sound.length).abs() <= most && _distance(sound, other.sound) <= most;
  }

  /// This word without "to", "of" and the like at its end.
  _Word? get withoutEnding {
    for (final e in _endings) {
      if (letters.length > e.length + 2 && letters.endsWith(e)) {
        final stem = letters.substring(0, letters.length - e.length);
        return _Word._(stem, stem, _script);
      }
    }
    return null;
  }
}

/// What a name sounds like, with the ways to spell it made the same: Nandhan and Nandan, Lakshmi and Laxmi, Sita and Seetha.
String _sound(String letters) {
  var s = letters;
  for (final (from, to) in _spellings) {
    s = s.replaceAll(from, to);
  }
  return s.replaceAllMapped(RegExp(r'(.)\1+'), (m) => m.group(1)!);
}

final _spellings = [
  (RegExp('ksh|x'), 'ks'), (RegExp('ph'), 'f'), (RegExp('ck'), 'k'), (RegExp('c+h+'), '§'), (RegExp('[cq]'), 'k'), (RegExp('§'), 'c'), //
  (RegExp('z'), 'j'), (RegExp('w'), 'v'), (RegExp('(?<=[bcdgjkpstr])h'), ''), (RegExp(r'h$'), ''),
  (RegExp('a[yi]i?(?![aeou])|ey|ei'), 'e'), (RegExp('a[uw]|o[uw]'), 'o'), (RegExp('ee|ea|(?<=[^aeiou])y'), 'i'), (RegExp('oo'), 'u'),
  (RegExp('aa+'), 'a'), (RegExp('e'), 'i'), (RegExp('o'), 'u'),
];

int _distance(String a, String b) {
  var row = [for (var j = 0; j <= b.length; j++) j];
  for (var i = 1; i <= a.length; i++) {
    final next = [i];
    for (var j = 1; j <= b.length; j++) {
      next.add([row[j] + 1, next[j - 1] + 1, row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)].reduce(min));
    }
    row = next;
  }
  return row[b.length];
}

final _indian = RegExp('[\u0900-\u0d7f]');

/// Telugu, Hindi and the other Indian scripts in Latin letters. Unicode gives them all the same layout: 128 places
/// each, with the same letter in the same place.
String _latin(String word) {
  if (!_indian.hasMatch(word)) return word;
  final out = StringBuffer();
  final runes = word.runes.toList();
  for (var i = 0; i < runes.length; i++) {
    final c = runes[i];
    if (c < 0x900 || c > 0xd7f) {
      out.writeCharCode(c);
      continue;
    }
    final hindi = c < 0x980;
    int at(int j) => j < runes.length && runes[j] >= 0x900 && runes[j] <= 0xd7f ? (runes[j] - 0x900) % 128 : -1;
    final place = at(i);
    if (hindi && place >= 0x58 && place <= 0x5f) {
      out.write(const ['k', 'kh', 'g', 'j', 'd', 'dh', 'f', 'y'][place - 0x58]);
    } else if (place >= 0x15 && place <= 0x39) {
      out.write(_consonants[place - 0x15]);
    } else {
      out.write(switch (place) {
        0x01 || 0x02 => i + 1 < runes.length ? (const {0x2a, 0x2b, 0x2c, 0x2d, 0x2e}.contains(at(i + 1)) ? 'm' : 'n') : (hindi ? 'n' : 'm'),
        >= 0x05 && <= 0x14 => _vowels[place - 0x05],
        >= 0x3e && <= 0x4c => _vowels[place - 0x3e + 1],
        >= 0x66 && <= 0x6f => '${place - 0x66}',
        _ => '',
      });
      continue;
    }
    // a consonant carries an "a" unless another vowel or the sign for none follows; Hindi doesn't say it at the end
    var next = i + 1;
    if (at(next) == 0x3c) next++;
    final sign = at(next);
    final silent = hindi && next >= runes.length && i > 0 && at(i - 1) != 0x4d;
    if (!(sign >= 0x3e && sign <= 0x4d) && !silent) out.write('a');
  }
  return '$out';
}

const _consonants = [
  'k', 'kh', 'g', 'gh', 'n', 'ch', 'ch', 'j', 'jh', 'n', 't', 'th', 'd', 'dh', 'n', 't', 'th', 'd', 'dh', 'n', 'n', 'p', 'f', 'b', 'bh', //
  'm', 'y', 'r', 'r', 'l', 'l', 'l', 'v', 'sh', 'sh', 's', 'h',
];

/// From the place of the letter "a"; the vowel signs follow the same order, beginning at the long a.
const _vowels = ['a', 'a', 'i', 'i', 'u', 'u', 'ru', 'l', 'e', 'e', 'e', 'ai', 'o', 'o', 'o', 'au'];
