/// Karen's Offers and Deadlines (specs 1 and 2) and reply Offers (spec 3), see GLOSSARY.md.
///
/// Pure: no Flutter, plugins or network. The time is always passed in. Operations change the
/// Planner and return [Effect]s (calendar events to add or delete, replies to send) for the app to carry out.
library;

import 'safe_file.dart' show readEach;

class Deadline {
  final String id;
  String title;
  final String kind; // exam | assignment | submission | fee | other
  final String subject;
  DateTime due;
  final List<String> sources;
  bool done = false;

  Deadline(this.id, this.title, this.kind, this.subject, this.due, this.sources);

  /// "DBMS" for a subject, otherwise the title: what a study session is about.
  String get topic => subject.isEmpty ? title : subject;
}

class Offer {
  final int id;
  final String kind; // reminders | study plan | date change | reply
  final String? deadlineId; // every kind but reply is about a Deadline
  List<DateTime> times; // Reminder times, for a Reminders Offer
  final DateTime? newDue; // for a date change
  final String source; // who said so, for a date change; the chat it was asked in, for a reply
  // For a reply: who asked, what they asked, what Karen would answer, and the app's key to reply with.
  final String who;
  final String message;
  String draft;
  final String replyKey;
  final DateTime? postedAt; // when the message was posted; the Offer goes 7 days later, with the message
  final bool isGroup; // asked in a group, so the reply can't fall back to a chat with the sender
  String? readBack; // a changed draft that was read back, waiting for the user's yes
  String status = 'waiting'; // waiting | done | never | no longer needed
  DateTime? closedAt; // when it stopped waiting; forgotten a day later

  Offer(this.id, this.kind, this.deadlineId,
      {this.times = const [], this.newDue, this.source = '', this.who = '', this.message = '', this.draft = '',
       this.replyKey = '', this.postedAt, this.isGroup = false});
}

/// A calendar event Karen added for a Deadline: a Reminder or a study session.
class CalendarEntry {
  final String deadlineId;
  final DateTime at;
  final String kind; // reminder | study
  String? eventKey; // the app's key for the calendar event, known once it has been created
  CalendarEntry(this.deadlineId, this.at, this.kind, [this.eventKey]);
}

/// Something the app must do outside the Planner after an operation.
sealed class Effect {
  const Effect();
}

/// Add an event that rings at its start to the phone calendar. Report its key back with [Planner.recordEvent].
class AddCalendarEvent extends Effect {
  final String deadlineId;
  final String title;
  final DateTime at;
  const AddCalendarEvent(this.deadlineId, this.title, this.at);

  @override
  bool operator ==(Object other) =>
      other is AddCalendarEvent && other.deadlineId == deadlineId && other.title == title && other.at == at;
  @override
  int get hashCode => Object.hash(deadlineId, title, at);
  @override
  String toString() => 'AddCalendarEvent($title at $at)';
}

/// Delete a calendar event Karen added earlier, by the key [Planner.recordEvent] was given.
class DeleteCalendarEvent extends Effect {
  final String eventKey;
  const DeleteCalendarEvent(this.eventKey);

  @override
  bool operator ==(Object other) => other is DeleteCalendarEvent && other.eventKey == eventKey;
  @override
  int get hashCode => eventKey.hashCode;
  @override
  String toString() => 'DeleteCalendarEvent($eventKey)';
}

/// Send [text] as the reply to a message, through the notification the app knows by [replyKey].
class SendReply extends Effect {
  final String replyKey;
  final String text;
  const SendReply(this.replyKey, this.text);

  @override
  bool operator ==(Object other) => other is SendReply && other.replyKey == replyKey && other.text == text;
  @override
  int get hashCode => Object.hash(replyKey, text);
  @override
  String toString() => 'SendReply($replyKey: $text)';
}

/// The answer to "what's due?": Deadlines coming up soon, and how many more are further away.
class Due {
  final List<Deadline> soon;
  final int later;
  const Due(this.soon, this.later);
}

/// What came of an operation: what Karen says, whether the user must confirm first, and the effects.
class Answer {
  final bool needsConfirmation;
  final String say; // what Karen will do (when confirmation is needed) or what she did
  final List<Effect> effects;
  const Answer(this.say, {this.needsConfirmation = false, this.effects = const []});

  static Answer notFound(String what) => Answer("I couldn't find \"$what\" in your Deadlines.");
}

/// "1 reminder", "3 reminders".
String count(int n, String thing) => '$n $thing${n == 1 ? '' : 's'}';

class Planner {
  final deadlines = <Deadline>[];
  final offers = <Offer>[];
  final neverKinds = <String>[]; // kinds of Offer the user said never to make
  final calendar = <CalendarEntry>[];
  int _nextId = 1;

  static DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);
  static int daysUntil(DateTime now, DateTime t) => (_day(t).difference(_day(now)).inHours / 24).round();

  // --- Deadlines -----------------------------------------------------------------------------

  /// Learns a Deadline. The same one told again is kept once; a different date from a source other
  /// than the user becomes a date-change Offer.
  Deadline addDeadline({
    required String title,
    required String kind,
    String subject = '',
    required DateTime due,
    required String source,
    required DateTime now,
  }) {
    final same = deadlines.where((d) => !d.done && d.kind == kind && daysUntil(d.due, due).abs() <= 1 &&
        (subject.isNotEmpty ? d.subject == subject : _similar(d.title, title))).firstOrNull;
    if (same != null) {
      if (source != 'you' && due != same.due) {
        proposeDateChange(same.id, due, source: source);
      } else if (!same.sources.contains(source)) {
        same.sources.add(source);
      }
      return same;
    }
    final d = Deadline('d${_nextId++}', title, kind, subject, due, [source]);
    deadlines.add(d);
    final times = reminderTimes(d, now);
    if (times.isNotEmpty) _offer(Offer(_nextId++, 'reminders', d.id, times: times));
    _maybeStudyPlan(d, now);
    return d;
  }

  Deadline? deadline(String? id) => deadlines.where((d) => d.id == id).firstOrNull;

  /// The open Deadline the user means by [what] ("the OS lab record", "DBMS").
  Deadline? find(String what) => _match(what, deadlines.where((d) => !d.done));

  /// Any Deadline, including finished and past ones ("when was the DBMS exam?"), latest first.
  Deadline? lookUp(String what) => _match(what, deadlines.toList()..sort((a, b) => b.due.compareTo(a.due)));

  static Deadline? _match(String what, Iterable<Deadline> among) {
    final words = what.toLowerCase();
    return among.where((d) => _similar(what, d.title) ||
        (d.subject.isNotEmpty && RegExp('\\b${RegExp.escape(d.subject.toLowerCase())}\\b').hasMatch(words))).firstOrNull;
  }

  /// Every word of the shorter title appears in the other ("Hostel fee" / "hostel fee due": yes; "Exam fee" / "Hostel fee": no).
  static bool _similar(String a, String b) {
    Set<String> words(String t) => t.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((w) => w.length > 2).toSet();
    final x = words(a), y = words(b);
    if (x.isEmpty || y.isEmpty) return false;
    return x.intersection(y).length >= (x.length < y.length ? x.length : y.length);
  }

  /// The user corrects a Deadline's date or time. Read back first; with [confirmed] it moves.
  Answer fixDeadline(String what, DateTime newDue, {bool confirmed = false, required DateTime now}) {
    final d = find(what);
    if (d == null) return Answer.notFound(what);
    if (!confirmed) return Answer('So: ${d.title} on ${spokenTime(newDue)}. Okay?', needsConfirmation: true);
    final effects = _move(d, newDue, now);
    return Answer('Changed ${d.title} to ${spokenTime(newDue)}.', effects: effects);
  }

  /// The user deletes a Deadline that was wrong. Read back first; with [confirmed] it goes, with its
  /// upcoming calendar events and its Offers.
  Answer deleteDeadline(String what, {bool confirmed = false, required DateTime now}) {
    final d = find(what);
    if (d == null) return Answer.notFound(what);
    if (!confirmed) return Answer('Delete ${d.title} on ${spokenTime(d.due)}?', needsConfirmation: true);
    final effects = _remove(calendar.where((c) => c.deadlineId == d.id && c.at.isAfter(now)).toList());
    deadlines.remove(d);
    offers.removeWhere((o) => o.deadlineId == d.id);
    calendar.removeWhere((c) => c.deadlineId == d.id);
    return Answer('Deleted ${d.title}.', effects: effects);
  }

  /// The user finished a Deadline ("I submitted the OS lab record"): mark it done, cancel its upcoming
  /// calendar events and retire its Offers.
  Answer markDone(String what, {required DateTime now}) {
    final d = find(what);
    if (d == null) return Answer.notFound(what);
    d.done = true;
    _retire(offers.where((o) => o.deadlineId == d.id && o.status == 'waiting'), now);
    final effects = _remove(calendar.where((c) => c.deadlineId == d.id && c.at.isAfter(now)).toList());
    return Answer('Marked ${d.title} done${effects.isEmpty ? '' : ' and cancelled ${count(effects.length, 'reminder')}'}.',
        effects: effects);
  }

  /// Deadlines in the next [days] days (and up to one day past), exams first, then soonest.
  Due whatsDue(DateTime now, {int days = 3}) {
    final open = deadlines.where((d) => !d.done && daysUntil(now, d.due) >= -1).toList();
    final soon = open.where((d) => daysUntil(now, d.due) <= days).toList()
      ..sort((a, b) => a.kind == 'exam' && b.kind != 'exam'
          ? -1
          : b.kind == 'exam' && a.kind != 'exam'
              ? 1
              : a.due.compareTo(b.due));
    return Due(soon, open.length - soon.length);
  }

  /// Moves a Deadline. Upcoming Reminders keep the times the user chose, shifted by the same number of
  /// days; study sessions on or after the new day are dropped; waiting Reminders Offers are re-timed.
  List<Effect> _move(Deadline d, DateTime newDue, DateTime now) {
    final shift = daysUntil(d.due, newDue);
    d.due = newDue;
    final newDay = _day(newDue);
    final reminders = calendar.where((c) => c.deadlineId == d.id && c.kind == 'reminder' && c.at.isAfter(now)).toList();
    final sessions = calendar.where((c) => c.deadlineId == d.id && c.kind == 'study' && !c.at.isBefore(newDay)).toList();
    final shifted = [
      for (final r in reminders) DateTime(r.at.year, r.at.month, r.at.day + shift, r.at.hour, r.at.minute)
    ].where((t) => t.isAfter(now) && t.isBefore(newDue)).toList();
    for (final o in waiting().where((o) => o.deadlineId == d.id && o.kind == 'reminders')) {
      o.times = reminderTimes(d, now);
    }
    return [
      ..._remove([...reminders, ...sessions]..sort((a, b) => calendar.indexOf(a).compareTo(calendar.indexOf(b)))),
      ..._add(d, d.title, shifted, 'reminder'),
    ];
  }

  // --- Offers --------------------------------------------------------------------------------

  /// Offers still waiting for the user's answer, oldest first.
  List<Offer> waiting() => offers.where((o) => o.status == 'waiting').toList();

  void _offer(Offer o) {
    if (!neverKinds.contains(o.kind)) offers.add(o);
  }

  void _close(Offer o, String status, DateTime? now) {
    o.status = status;
    o.closedAt = now;
  }

  void _retire(Iterable<Offer> these, DateTime? now) {
    for (final o in these.toList()) {
      _close(o, 'no longer needed', now);
    }
  }

  void undoNever(String kind) => neverKinds.remove(kind);

  /// A source says a Deadline's date has changed. It's only offered, never applied silently.
  void proposeDateChange(String deadlineId, DateTime newDue, {required String source}) {
    _retire(offers.where((o) => o.deadlineId == deadlineId && o.kind == 'date change' && o.status == 'waiting'), null);
    _offer(Offer(_nextId++, 'date change', deadlineId, newDue: newDue, source: source));
  }

  /// Someone in a Chosen chat asked the user something: offer to send [draft] as the reply. Returns
  /// the Offer, or null if the user said never to offer replies.
  Offer? addReplyOffer({required String who, required String message, required String draft, required String replyKey,
      required DateTime postedAt, String chat = '', bool isGroup = false}) {
    final o = Offer(_nextId++, 'reply', null,
        who: who, message: message, draft: draft, replyKey: replyKey, postedAt: postedAt, source: chat, isGroup: isGroup);
    _offer(o);
    return offers.contains(o) ? o : null;
  }

  /// "Forget my messages": every reply Offer goes too, since each holds a message.
  void forgetReplies() => offers.removeWhere((o) => o.kind == 'reply');

  /// Reply Offers are kept no longer than the messages they hold (7 days after posting).
  static const replyKeptFor = Duration(days: 7);

  /// Default Reminder times by kind, leaving out times already past.
  static List<DateTime> reminderTimes(Deadline d, DateTime now) {
    final day = _day(d.due);
    DateTime before(int days, int hour, [int minute = 0]) => DateTime(day.year, day.month, day.day - days, hour, minute);
    final times = d.kind == 'exam'
        ? [before(7, 9), before(3, 9), before(1, 9), before(0, 7, 30)]
        : [before(3, 9), before(1, 9), d.due.subtract(const Duration(hours: 3))];
    return times.where((t) => t.isAfter(now)).toList();
  }

  /// Study sessions at 7 PM on up to 4 evenings before the exam, starting tomorrow.
  static List<DateTime> studyTimes(Deadline exam, DateTime now) {
    final days = daysUntil(now, exam.due) - 1;
    final first = days > 4 ? days - 4 + 1 : 1;
    return [for (var i = first; i <= days; i++) DateTime(now.year, now.month, now.day + i, 19)];
  }

  void _maybeStudyPlan(Deadline d, DateTime now) {
    if (d.done || d.kind != 'exam' || daysUntil(now, d.due) > 7 || studyTimes(d, now).isEmpty) return;
    if (offers.any((o) => o.deadlineId == d.id && o.kind == 'study plan')) return;
    _offer(Offer(_nextId++, 'study plan', d.id));
  }

  /// Time has passed: offer Study plans for exams now 7 days away, retire Offers about Deadlines that
  /// are done or past, and forget Offers that stopped waiting more than a day ago.
  void tick(DateTime now) {
    for (final d in deadlines) {
      _maybeStudyPlan(d, now);
    }
    _retire(waiting().where((o) {
      if (o.deadlineId == null) return false; // a reply has no Deadline to pass
      final d = deadline(o.deadlineId);
      return d == null || d.done || d.due.isBefore(now);
    }), now);
    for (final o in offers.where((o) => o.status != 'waiting' && o.closedAt == null)) {
      o.closedAt = now;
    }
    offers.removeWhere((o) => o.status != 'waiting' && now.difference(o.closedAt!).inMinutes >= 24 * 60);
    // An Offer saved before postedAt was kept counts as expired.
    offers.removeWhere((o) => o.kind == 'reply' && now.difference(o.postedAt ?? DateTime(2000)) >= replyKeptFor);
  }

  /// The user's answer to an Offer: yes, later or never. A yes with a change ([onlyDaysBefore] for
  /// Reminders, a new [draft] for a reply) is read back first and only carried out when the same answer
  /// comes again with [confirmed].
  Answer answer(int offerId, String decision,
      {int? onlyDaysBefore, String? draft, bool confirmed = false, required DateTime now}) {
    final offer = offers.firstWhere((o) => o.id == offerId);
    if (decision == 'later') return const Answer("Okay, I'll keep it for later.");
    if (decision == 'never') {
      _close(offer, 'never', now);
      _retire(waiting().where((o) => o.kind == offer.kind), now);
      if (!neverKinds.contains(offer.kind)) neverKinds.add(offer.kind);
      return Answer("Okay, I won't offer ${offer.kind} again.");
    }
    if (offer.kind == 'reply') {
      if (draft != null && draft != offer.draft) {
        // Only the exact draft that was read back may be sent; anything else is read back first.
        if (!confirmed || draft != offer.readBack) {
          offer.readBack = draft;
          return Answer("So I'll send ${offer.who}: '$draft'. Send it?", needsConfirmation: true);
        }
        offer.draft = draft;
      }
      _close(offer, 'done', now);
      return Answer("Sent to ${offer.who}: '${offer.draft}'.", effects: [SendReply(offer.replyKey, offer.draft)]);
    }
    final d = deadline(offer.deadlineId)!;
    if (offer.kind == 'study plan') {
      _close(offer, 'done', now);
      final times = studyTimes(d, now);
      return Answer('Added ${count(times.length, 'study session')} at 7 PM to your calendar.',
          effects: _add(d, 'Study ${d.topic}', times, 'study'));
    }
    if (offer.kind == 'date change') {
      _close(offer, 'done', now);
      final old = d.due;
      if (!d.sources.contains(offer.source)) d.sources.add(offer.source);
      final effects = _move(d, offer.newDue!, now);
      return Answer('Moved ${d.title} from ${spokenTime(old)} to ${spokenTime(d.due)} and shifted its reminders.',
          effects: effects);
    }
    var times = offer.times;
    if (onlyDaysBefore != null) {
      times = [DateTime(d.due.year, d.due.month, d.due.day - onlyDaysBefore, 9)].where((t) => t.isAfter(now)).toList();
      if (!confirmed) {
        return Answer(times.isEmpty ? 'That time has already passed.' : 'So: one reminder on ${spokenTime(times.single)}. Okay?',
            needsConfirmation: times.isNotEmpty);
      }
    }
    _close(offer, 'done', now);
    final effects = _add(d, d.title, times, 'reminder');
    return Answer(
        'Done: ${effects.length == 1 ? 'a reminder' : '${effects.length} reminders'} for ${d.title} '
        '${effects.length == 1 ? 'is' : 'are'} in your calendar.',
        effects: effects);
  }

  /// What Karen says to read an Offer out.
  String say(Offer o, DateTime now) {
    if (o.kind == 'reply') return "${o.who} asked: '${o.message}'. I'd say: '${o.draft}'. Send it?";
    final d = deadline(o.deadlineId)!;
    switch (o.kind) {
      case 'reminders':
        final when = o.times.map(spokenTime).toList();
        final list = when.length == 1 ? when.single : '${when.sublist(0, when.length - 1).join(', ')} and ${when.last}';
        return '${d.title} is due ${spokenTime(d.due)}. Shall I remind you $list?';
      case 'study plan':
        final times = studyTimes(d, now);
        return 'Your ${d.subject.isEmpty ? d.title : '${d.subject} exam'} is in ${count(daysUntil(now, d.due), 'day')}. '
            'Want a study plan? I\'d add ${count(times.length, 'study session')} at 7 PM, '
            '${times.length == 1 ? 'on ${_dayName(times.first)}' : 'from ${_dayName(times.first)} to ${_dayName(times.last)}'}.';
      case 'date change':
        return '${o.source} says ${d.title} moved to ${spokenTime(o.newDue!)}. Move it and shift its reminders?';
    }
    return d.title;
  }

  // --- calendar ------------------------------------------------------------------------------

  /// The app created the calendar event for an [AddCalendarEvent]; remember its key so it can be deleted later.
  void recordEvent(String deadlineId, DateTime at, String eventKey) {
    final entry = calendar.where((c) => c.deadlineId == deadlineId && c.at == at && c.eventKey == null).firstOrNull;
    if (entry != null) {
      entry.eventKey = eventKey;
    } else {
      calendar.add(CalendarEntry(deadlineId, at, 'reminder', eventKey));
    }
  }

  List<Effect> _add(Deadline d, String title, List<DateTime> times, String kind) {
    calendar.addAll(times.map((t) => CalendarEntry(d.id, t, kind)));
    return [for (final t in times) AddCalendarEvent(d.id, title, t)];
  }

  List<Effect> _remove(List<CalendarEntry> entries) {
    calendar.removeWhere(entries.contains);
    return [for (final c in entries) if (c.eventKey != null) DeleteCalendarEvent(c.eventKey!)];
  }

  // --- saving --------------------------------------------------------------------------------
  Map<String, dynamic> toJson() => {
        'next_id': _nextId,
        'never': neverKinds,
        'deadlines': [
          for (final d in deadlines)
            {'id': d.id, 'title': d.title, 'kind': d.kind, 'subject': d.subject, 'due': d.due.toIso8601String(),
             'sources': d.sources, 'done': d.done},
        ],
        'offers': [
          for (final o in offers)
            {'id': o.id, 'kind': o.kind, 'deadline': o.deadlineId, 'times': [for (final t in o.times) t.toIso8601String()],
             'new_due': o.newDue?.toIso8601String(), 'source': o.source, 'status': o.status,
             'closed_at': o.closedAt?.toIso8601String(),
             if (o.kind == 'reply') ...{'who': o.who, 'message': o.message, 'draft': o.draft, 'reply_key': o.replyKey,
                 'posted_at': o.postedAt?.toIso8601String(), 'group': o.isGroup, 'read_back': o.readBack}},
        ],
        'calendar': [
          for (final c in calendar)
            {'deadline': c.deadlineId, 'at': c.at.toIso8601String(), 'kind': c.kind, 'event': c.eventKey},
        ],
      };

  /// Entries that can't be read are left out and counted by [onBad].
  static Planner fromJson(Map json, {void Function()? onBad}) {
    DateTime? date(Object? v) => v == null ? null : DateTime.parse('$v');
    final p = Planner();
    if (json['never'] is List) p.neverKinds.addAll([for (final k in json['never']) '$k']);
    p.deadlines.addAll(readEach(json['deadlines'], (m) =>
        Deadline(m['id'], m['title'], m['kind'], m['subject'] ?? '', DateTime.parse(m['due']),
          [for (final s in m['sources'] as List) '$s'])
        ..done = m['done'] == true, onBad));
    p.offers.addAll(readEach(json['offers'], (m) {
      if (m['kind'] != 'reply' && m['deadline'] == null || m['kind'] == 'date change' && m['new_due'] == null) {
        throw const FormatException('says nothing');
      }
      return Offer(m['id'], m['kind'], m['deadline'],
          times: [for (final t in m['times'] as List? ?? []) DateTime.parse(t)], newDue: date(m['new_due']),
          source: m['source'] ?? '', who: m['who'] ?? '', message: m['message'] ?? '', draft: m['draft'] ?? '',
          replyKey: m['reply_key'] ?? '', postedAt: date(m['posted_at']), isGroup: m['group'] == true)
        ..readBack = m['read_back']
        ..status = m['status']
        ..closedAt = date(m['closed_at']);
    }, onBad));
    p.calendar.addAll(readEach(json['calendar'],
        (m) => CalendarEntry(m['deadline'], DateTime.parse(m['at']), m['kind'] ?? 'reminder', m['event']), onBad));
    if (json['next_id'] case final int next) p._nextId = next;
    // a number is never given twice, or an answer could go to the wrong Offer
    for (final used in [for (final o in p.offers) o.id, for (final d in p.deadlines) int.tryParse(d.id.replaceFirst('d', '')) ?? 0]) {
      if (used >= p._nextId) p._nextId = used + 1;
    }
    return p;
  }

  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  static String _dayName(DateTime t) => '${_days[t.weekday - 1]} ${t.day} ${_months[t.month - 1]}';

  /// "Sat 19 Dec, 9:00 AM": how Karen says a time.
  static String spokenTime(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '${_dayName(t)}, $h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }
}
