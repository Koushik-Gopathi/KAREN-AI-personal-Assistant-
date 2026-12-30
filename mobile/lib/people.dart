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
  SavedContact(this.name, Iterable<SavedNumber> numbers) : numbers = _once(numbers);

  static List<SavedNumber> _once(Iterable<SavedNumber> numbers) {
    final all = <String, SavedNumber>{};
    for (final n in numbers) {
      if (n.international.isEmpty) continue;
      if (n.main || !all.containsKey(n.international)) all[n.international] = n;
    }
    return all.values.toList();
  }

  bool has(String number) => numbers.any((n) => n.international == internationalNumber(number));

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
  Close(this.person);
}

/// Several people, the best first: Karen asks which.
class Several extends Found {
  final List<SavedContact> people;
  Several(this.people);
}

class Nobody extends Found {}

/// Who is meant by [called] among [contacts].
Found findPerson(String called, List<SavedContact> contacts) {
  final said = _nameOnly(_words(called));
  if (said.isEmpty) return Nobody();
  final people = [for (final c in contacts) (c, _words(c.name))]..removeWhere((p) => p.$2.isEmpty);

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
    (name) => _each(said, name, (s, n) => s.isSameAs(n)),
    (name) => _each(said, name, (s, n) => s.letters.length > 1 && n.letters.startsWith(s.letters)),
    (name) => _each(said, name, (s, n) => s.soundsLike(n)),
    (name) => all.sound.length > 2 && _Word.joined(name).sound.startsWith(all.sound), // "Sai Kumar", saved "Saikumar K"
    (name) => _each(said, name, (s, n) => s.isNear(n)),
    (name) => all.letters.length > 3 && _Word.joined(name).letters.contains(all.letters),
    (name) => _each(_nameOnly(name), said, (n, s) => n.soundsLike(s)), // saved with less than was said
    (name) => said.first.letters.length > 2 && said.first.soundsLike(name.first), // the right first name at least
  ];
  for (final fits in ways) {
    final found = where(fits);
    if (found.length == 1) return Close(found.single);
    if (found.isNotEmpty) {
      bool first(SavedContact c) => said.first.isNear(_words(c.name).first);
      return Several([...found.where(first), ...found.where((c) => !first(c))]);
    }
  }
  final stem = said.last.withoutEnding;
  return stem == null ? Nobody() : findPerson([...said.take(said.length - 1), stem].map((w) => w.raw).join(' '), contacts);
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
