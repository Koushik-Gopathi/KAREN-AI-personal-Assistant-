/// Karen's Offers and Deadlines (specs 1 and 2, see GLOSSARY.md).
///
/// Pure: no Flutter, plugins or network. The time is always passed in. Operations change the
/// Planner and return [Effect]s (calendar events to add or delete) for the app to carry out.
library;

class Deadline {
  final String id;
  String title;
  final String kind; // exam | assignment | submission | fee | other
  final String subject;
  DateTime due;
  final List<String> sources;
  bool done = false;

  Deadline(this.id, this.title, this.kind, this.subject, this.due, this.sources);
}

class Offer {
  final int id;
  final String kind; // reminders | study plan | date change
  final String deadlineId;
  List<DateTime> times; // Reminder or study-session times
  final DateTime? newDue; // for a date change
  final String source; // who said so, for a date change
  String status = 'waiting'; // waiting | done | never | no longer needed

  Offer(this.id, this.kind, this.deadlineId, {this.times = const [], this.newDue, this.source = ''});
}

/// A calendar event Karen added for a Deadline (a Reminder or a study session).
class CalendarEntry {
  final String deadlineId;
  final DateTime at;
  String? eventId; // known once the app has created it
  CalendarEntry(this.deadlineId, this.at, [this.eventId]);
}

/// Something the app must do outside the Planner after an operation.
sealed class Effect {
  const Effect();
}

/// Add an event with an alert to the phone calendar. Report its id back with [Planner.recordEvent].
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

/// Delete an event Karen added earlier.
class DeleteCalendarEvent extends Effect {
  final String eventId;
  const DeleteCalendarEvent(this.eventId);

  @override
  bool operator ==(Object other) => other is DeleteCalendarEvent && other.eventId == eventId;
  @override
  int get hashCode => eventId.hashCode;
  @override
  String toString() => 'DeleteCalendarEvent($eventId)';
}

/// The answer to "what's due?": Deadlines coming up soon, and how many more are further away.
class Due {
  final List<Deadline> soon;
  final int later;
  const Due(this.soon, this.later);
}

/// What came of answering an Offer.
class Answer {
  final bool needsConfirmation;
  final String say; // what Karen will do (when confirmation is needed) or what she did
  final List<Effect> effects;
  const Answer(this.say, {this.needsConfirmation = false, this.effects = const []});
}

class Planner {
  final deadlines = <Deadline>[];
  final offers = <Offer>[];
  final neverKinds = <String>[]; // kinds of Offer the user said never to make
  final calendar = <CalendarEntry>[];
  int _nextId = 1;

  static DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);
  static int daysUntil(DateTime now, DateTime t) => _day(t).difference(_day(now)).inHours ~/ 24;

  /// The app created the calendar event for an [AddCalendarEvent]; remember its id so it can be deleted later.
  void recordEvent(String deadlineId, DateTime at, String eventId) {
    final entry = calendar.where((c) => c.deadlineId == deadlineId && c.at == at && c.eventId == null).firstOrNull;
    if (entry != null) {
      entry.eventId = eventId;
    } else {
      calendar.add(CalendarEntry(deadlineId, at, eventId));
    }
  }

  List<Effect> _add(Deadline d, String title, List<DateTime> times) {
    calendar.addAll(times.map((t) => CalendarEntry(d.id, t)));
    return [for (final t in times) AddCalendarEvent(d.id, title, t)];
  }

  /// Deletes the Deadline's calendar events that haven't happened yet.
  List<Effect> _removeUpcoming(Deadline d, DateTime now) {
    final upcoming = calendar.where((c) => c.deadlineId == d.id && c.at.isAfter(now)).toList();
    calendar.removeWhere(upcoming.contains);
    return [for (final c in upcoming) if (c.eventId != null) DeleteCalendarEvent(c.eventId!)];
  }

  /// Every word of the shorter title appears in the other ("Hostel fee" / "hostel fee due": yes; "Exam fee" / "Hostel fee": no).
  static bool _similar(String a, String b) {
    Set<String> words(String t) => t.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((w) => w.length > 2).toSet();
    final x = words(a), y = words(b);
    if (x.isEmpty || y.isEmpty) return false;
    return x.intersection(y).length >= (x.length < y.length ? x.length : y.length);
  }

  /// Study sessions at 7 PM on up to 4 days before the exam, starting tomorrow.
  static List<DateTime> studyTimes(Deadline exam, DateTime now) {
    final days = daysUntil(now, exam.due) - 1;
    final first = days > 4 ? days - 4 + 1 : 1;
    return [for (var i = first; i <= days; i++) DateTime(now.year, now.month, now.day + i, 19)];
  }

  void _maybeStudyPlan(Deadline d, DateTime now) {
    if (d.done || d.kind != 'exam' || daysUntil(now, d.due) > 7 || daysUntil(now, d.due) < 2) return;
    if (offers.any((o) => o.deadlineId == d.id && o.kind == 'study plan')) return;
    _offer(Offer(_nextId++, 'study plan', d.id));
  }

  /// Time has passed: offer Study plans for exams that are now 7 days away, and retire Offers about
  /// Deadlines that are done or past.
  void tick(DateTime now) {
    for (final d in deadlines) {
      _maybeStudyPlan(d, now);
    }
    for (final o in waiting()) {
      final d = deadline(o.deadlineId);
      if (d == null || d.done || d.due.isBefore(now)) o.status = 'no longer needed';
    }
  }

  /// A source says a Deadline's date has changed. It's only offered, never applied silently.
  void proposeDateChange(String deadlineId, DateTime newDue, {required String source, required DateTime now}) {
    offers.where((o) => o.deadlineId == deadlineId && o.kind == 'date change' && o.status == 'waiting')
        .forEach((o) => o.status = 'no longer needed');
    _offer(Offer(_nextId++, 'date change', deadlineId, newDue: newDue, source: source));
  }

  void undoNever(String kind) => neverKinds.remove(kind);

  void _offer(Offer o) {
    if (!neverKinds.contains(o.kind)) offers.add(o);
  }

  /// Default Reminder times by kind, leaving out times already past.
  static List<DateTime> reminderTimes(Deadline d, DateTime now) {
    final day = DateTime(d.due.year, d.due.month, d.due.day);
    DateTime before(int days, int hour, [int minute = 0]) => DateTime(day.year, day.month, day.day - days, hour, minute);
    final times = d.kind == 'exam'
        ? [before(7, 9), before(3, 9), before(1, 9), before(0, 7, 30)]
        : [before(3, 9), before(1, 9), d.due.subtract(const Duration(hours: 3))];
    return times.where((t) => t.isAfter(now)).toList();
  }

  Deadline addDeadline({
    required String title,
    required String kind,
    String subject = '',
    required DateTime due,
    required String source,
    required DateTime now,
  }) {
    final same = deadlines.where((d) => !d.done && d.kind == kind && (daysUntil(d.due, due)).abs() <= 1 &&
        (subject.isNotEmpty ? d.subject == subject : _similar(d.title, title))).firstOrNull;
    if (same != null) {
      if (!same.sources.contains(source)) same.sources.add(source);
      return same;
    }
    final d = Deadline('d${_nextId++}', title, kind, subject, due, [source]);
    deadlines.add(d);
    final times = reminderTimes(d, now);
    if (times.isNotEmpty) _offer(Offer(_nextId++, 'reminders', d.id, times: times));
    _maybeStudyPlan(d, now);
    return d;
  }

  /// Offers still waiting for the user's answer, oldest first.
  List<Offer> waiting() => offers.where((o) => o.status == 'waiting').toList();

  Deadline? deadline(String id) => deadlines.where((d) => d.id == id).firstOrNull;

  /// The user's answer to an Offer: yes, later or never. A yes with a change ([onlyDaysBefore]) is read
  /// back first and only carried out when the same answer comes again with [confirmed].
  Answer answer(int offerId, String decision, {int? onlyDaysBefore, bool confirmed = false, required DateTime now}) {
    final offer = offers.firstWhere((o) => o.id == offerId);
    final d = deadline(offer.deadlineId)!;
    if (decision == 'later') return const Answer("Okay, I'll keep it for later.");
    if (decision == 'never') {
      offer.status = 'never';
      neverKinds.add(offer.kind);
      return Answer("Okay, I won't offer ${offer.kind} again.");
    }
    if (offer.kind == 'study plan') {
      offer.status = 'done';
      final times = studyTimes(d, now);
      return Answer('Added ${times.length} study sessions at 7 PM to your calendar.',
          effects: _add(d, 'Study ${d.subject.isEmpty ? d.title : d.subject}', times));
    }
    if (offer.kind == 'date change') {
      offer.status = 'done';
      final old = d.due;
      d.due = offer.newDue!;
      if (!d.sources.contains(offer.source)) d.sources.add(offer.source);
      final effects = [..._removeUpcoming(d, now), ..._add(d, d.title, reminderTimes(d, now))];
      return Answer('Moved ${d.title} from ${spokenTime(old)} to ${spokenTime(d.due)} and shifted its reminders.',
          effects: effects);
    }
    var times = offer.times;
    if (onlyDaysBefore != null) {
      times = [DateTime(d.due.year, d.due.month, d.due.day - onlyDaysBefore, 9)].where((t) => t.isAfter(now)).toList();
      if (!confirmed) {
        return Answer(times.isEmpty
            ? 'That time has already passed.'
            : 'So: one reminder on ${spokenTime(times.single)}. Okay?', needsConfirmation: times.isNotEmpty);
      }
    }
    offer.status = 'done';
    final effects = _add(d, d.title, times);
    return Answer(
        'Done: ${effects.length == 1 ? 'a reminder' : '${effects.length} reminders'} for ${d.title} '
        '${effects.length == 1 ? 'is' : 'are'} in your calendar.',
        effects: effects);
  }

  /// The open Deadline the user means by [what] ("the OS lab record", "DBMS").
  Deadline? find(String what) {
    final words = what.toLowerCase();
    return deadlines.where((d) => !d.done &&
        (_similar(what, d.title) ||
            (d.subject.isNotEmpty && RegExp('\\b${RegExp.escape(d.subject.toLowerCase())}\\b').hasMatch(words)))).firstOrNull;
  }

  /// The user corrects a Deadline's date or time. Read back first; with [confirmed] it moves, and its
  /// upcoming Reminders move with it.
  Answer fixDeadline(String what, DateTime newDue, {bool confirmed = false, required DateTime now}) {
    final d = find(what);
    if (d == null) return Answer("I couldn't find \"$what\" in your Deadlines.");
    if (!confirmed) return Answer('So: ${d.title} on ${spokenTime(newDue)}. Okay?', needsConfirmation: true);
    final hadReminders = calendar.any((c) => c.deadlineId == d.id && c.at.isAfter(now));
    d.due = newDue;
    final effects = [..._removeUpcoming(d, now), if (hadReminders) ..._add(d, d.title, reminderTimes(d, now))];
    return Answer('Changed ${d.title} to ${spokenTime(newDue)}${hadReminders ? ' and moved its reminders' : ''}.',
        effects: effects);
  }

  /// The user deletes a Deadline that was wrong. Read back first; with [confirmed] it goes, with its
  /// upcoming calendar events and its Offers.
  Answer deleteDeadline(String what, {bool confirmed = false, required DateTime now}) {
    final d = find(what);
    if (d == null) return Answer("I couldn't find \"$what\" in your Deadlines.");
    if (!confirmed) return Answer('Delete ${d.title} on ${spokenTime(d.due)}?', needsConfirmation: true);
    final effects = _removeUpcoming(d, now);
    deadlines.remove(d);
    offers.removeWhere((o) => o.deadlineId == d.id);
    calendar.removeWhere((c) => c.deadlineId == d.id);
    return Answer('Deleted ${d.title}.', effects: effects);
  }

  /// The user finished a Deadline ("I submitted the OS lab record"): mark it done, cancel its upcoming
  /// Reminders and retire its Offers.
  Answer markDone(String what, {required DateTime now}) {
    final d = find(what);
    if (d == null) return Answer("I couldn't find \"$what\" in your Deadlines.");
    d.done = true;
    for (final o in offers.where((o) => o.deadlineId == d.id && o.status == 'waiting')) {
      o.status = 'no longer needed';
    }
    final effects = _removeUpcoming(d, now);
    return Answer('Marked ${d.title} done${effects.isEmpty ? '' : ' and cancelled ${effects.length} reminder${effects.length > 1 ? 's' : ''}'}.',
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

  /// What Karen says to read an Offer out.
  String say(Offer o, DateTime now) {
    final d = deadline(o.deadlineId)!;
    switch (o.kind) {
      case 'reminders':
        final when = o.times.map(spokenTime).toList();
        final list = when.length == 1 ? when.single : '${when.sublist(0, when.length - 1).join(', ')} and ${when.last}';
        return '${d.title} is due ${spokenTime(d.due)}. Shall I remind you $list?';
      case 'study plan':
        final times = studyTimes(d, now);
        return 'Your ${d.subject.isEmpty ? d.title : '${d.subject} exam'} is in ${daysUntil(now, d.due)} days. '
            'Want a study plan? I\'d add ${times.length} study sessions at 7 PM, '
            '${times.length == 1 ? 'on ${_dayName(times.first)}' : 'from ${_dayName(times.first)} to ${_dayName(times.last)}'}.';
      case 'date change':
        return '${o.source} says ${d.title} moved to ${spokenTime(o.newDue!)}. Move it and shift its reminders?';
    }
    return d.title;
  }

  static String _dayName(DateTime t) => '${_days[t.weekday - 1]} ${t.day} ${_months[t.month - 1]}';

  // --- saving -------------------------------------------------------------------------------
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
             'new_due': o.newDue?.toIso8601String(), 'source': o.source, 'status': o.status},
        ],
        'calendar': [
          for (final c in calendar) {'deadline': c.deadlineId, 'at': c.at.toIso8601String(), 'event': c.eventId},
        ],
      };

  static Planner fromJson(Map<String, dynamic> json) {
    final p = Planner();
    p._nextId = json['next_id'] as int? ?? 1;
    p.neverKinds.addAll([for (final k in json['never'] as List? ?? []) '$k']);
    for (final m in json['deadlines'] as List? ?? []) {
      p.deadlines.add(Deadline(m['id'], m['title'], m['kind'], m['subject'] ?? '', DateTime.parse(m['due']),
          [for (final s in m['sources'] as List) '$s'])
        ..done = m['done'] == true);
    }
    for (final m in json['offers'] as List? ?? []) {
      p.offers.add(Offer(m['id'], m['kind'], m['deadline'],
          times: [for (final t in m['times'] as List) DateTime.parse(t)],
          newDue: m['new_due'] == null ? null : DateTime.parse(m['new_due']),
          source: m['source'] ?? '')
        ..status = m['status']);
    }
    for (final m in json['calendar'] as List? ?? []) {
      p.calendar.add(CalendarEntry(m['deadline'], DateTime.parse(m['at']), m['event']));
    }
    return p;
  }

  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// "Sat 19 Dec, 9:00 AM": how Karen says a time.
  static String spokenTime(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '${_days[t.weekday - 1]} ${t.day} ${_months[t.month - 1]}, $h:${t.minute.toString().padLeft(2, '0')} '
        '${t.hour < 12 ? 'AM' : 'PM'}';
  }
}
