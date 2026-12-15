// Brain tools for Offers and Deadlines (specs 1 and 2). The Brain understands what the user says;
// the Planner decides what happens; this file carries out the Planner's effects on the phone.
import 'background.dart';
import 'phone_skills.dart';
import 'planner.dart';
import 'store.dart';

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

class PlannerTools {
  static final tools = [
    _tool('offers_waiting',
        "Things Karen noticed she can do for the user (Offers). Use for 'anything for me?'. Say the count, then read "
        'ONE Offer and wait for the answer.'),
    _tool('answer_offer', "The user's answer to the Offer just read out.", {
      'id': {'type': 'integer'},
      'decision': {'type': 'string', 'enum': ['yes', 'later', 'never']},
      'only_days_before': {'type': 'integer', 'description': "for 'only N days before'"},
      'confirmed': {'type': 'boolean', 'description': 'true only after the user agreed to the read-back'},
    }, ['id', 'decision']),
    _tool('add_deadline', 'Save a Deadline the user told you (exam, assignment, submission, fee...).', {
      'title': _str("short, e.g. 'DBMS exam', 'OS lab record'"),
      'kind': {'type': 'string', 'enum': ['exam', 'assignment', 'submission', 'fee', 'other']},
      'subject': _str('course, e.g. DBMS; empty if none'),
      'due': _str('local ISO date-time like 2026-12-20T09:30, or just 2026-12-20 if no time was given'),
    }, ['title', 'kind', 'due']),
    _tool('deadline_done', "The user finished a Deadline ('I submitted the OS record').",
        {'what': _str('which Deadline, in the user\'s words')}, ['what']),
    _tool('whats_due', "Deadlines coming up. Use for 'what's due?'.",
        {'days': {'type': 'integer', 'description': 'default 3'}}),
    _tool('change_deadline', 'Correct a Deadline\'s date or time, or delete it.', {
      'what': _str("which Deadline, in the user's words"),
      'new_due': _str('new local ISO date-time; omit to delete'),
      'delete': {'type': 'boolean'},
      'confirmed': {'type': 'boolean', 'description': 'true only after the user agreed to the read-back'},
    }, ['what']),
    _tool('undo_never', 'Start making a kind of Offer again after the user said never.', {
      'kind': {'type': 'string', 'enum': ['reminders', 'study plan', 'date change']},
    }, ['kind']),
  ];

  static final names = {for (final t in tools) t['function']['name'] as String};

  static String status(String name) => switch (name) {
        'offers_waiting' => 'checking what I can do for you',
        'answer_offer' => 'on it',
        'add_deadline' => 'saving the deadline',
        'deadline_done' => 'marking it done',
        'whats_due' => "checking what's due",
        'change_deadline' => 'updating the deadline',
        _ => name.replaceAll('_', ' '),
      };

  /// A Brain date like "2026-12-20" (end of that day) or "2026-12-20T09:30".
  static DateTime? parseDue(String text) {
    final t = DateTime.tryParse(text.trim());
    if (t == null) return null;
    return text.trim().length <= 10 ? DateTime(t.year, t.month, t.day, 23, 59) : t;
  }

  static Future<Map<String, dynamic>> run(String name, Map<String, dynamic> args, {DateTime? at}) async {
    final store = Store.instance;
    final planner = store.planner;
    final now = at ?? DateTime.now();
    String arg(String k) => '${args[k] ?? ''}'.trim();
    int? number(String k) => args[k] is num ? (args[k] as num).round() : int.tryParse(arg(k));
    bool flag(String k) => args[k] == true || arg(k) == 'true';
    planner.tick(now);

    Map<String, dynamic> result;
    switch (name) {
      case 'offers_waiting':
        final w = planner.waiting();
        result = {
          'count': w.length,
          'offers': [for (final o in w) {'id': o.id, 'say': planner.say(o, now)}],
          if (w.isEmpty) 'say': 'Nothing waiting right now.',
        };
      case 'answer_offer':
        final id = number('id');
        if (id == null || !planner.offers.any((o) => o.id == id && o.status == 'waiting')) {
          result = {'error': 'no waiting Offer with that id; call offers_waiting'};
          break;
        }
        final a = planner.answer(id, arg('decision'),
            onlyDaysBefore: number('only_days_before'), confirmed: flag('confirmed'), now: now);
        result = await _carryOut(a);
        final next = planner.waiting().where((o) => o.id != id).firstOrNull;
        if (!a.needsConfirmation) result['next'] = next == null ? "That's everything." : {'id': next.id, 'say': planner.say(next, now)};
      case 'add_deadline':
        final due = parseDue(arg('due'));
        if (due == null) {
          result = {'error': 'due must be a date like 2026-12-20 or 2026-12-20T09:30'};
          break;
        }
        final before = planner.deadlines.length;
        final d = planner.addDeadline(
            title: arg('title'), kind: arg('kind'), subject: arg('subject'), due: due, source: 'you', now: now);
        final fresh = planner.waiting().where((o) => o.deadlineId == d.id).toList();
        result = {
          'saved': '${d.title}, ${Planner.spokenTime(d.due)}',
          if (planner.deadlines.length == before) 'note': 'already had this one; noted the user told you too',
          // The user is talking to Karen right now, so ask about these straight away.
          if (fresh.isNotEmpty) 'ask_now': {'id': fresh.first.id, 'say': planner.say(fresh.first, now)},
        };
      case 'deadline_done':
        result = await _carryOut(planner.markDone(arg('what'), now: now));
      case 'whats_due':
        final due = planner.whatsDue(now, days: number('days') ?? 3);
        result = {
          'soon': [
            for (final d in due.soon)
              {'title': d.title, 'kind': d.kind, 'due': Planner.spokenTime(d.due), 'days_left': Planner.daysUntil(now, d.due)}
          ],
          'later': due.later,
          'how_to_answer': 'Exams first, then soonest. Mention how many more are later, if any.',
        };
      case 'change_deadline':
        final newDue = parseDue(arg('new_due'));
        result = await _carryOut(flag('delete') || newDue == null
            ? planner.deleteDeadline(arg('what'), confirmed: flag('confirmed'), now: now)
            : planner.fixDeadline(arg('what'), newDue, confirmed: flag('confirmed'), now: now));
      case 'undo_never':
        planner.undoNever(arg('kind'));
        result = {'done': "I'll offer ${arg('kind')} again."};
      default:
        result = {'error': 'unknown tool $name'};
    }
    await store.save();
    await BackgroundListening.showWaiting(planner.waiting().length);
    return result;
  }

  /// Does the Planner's calendar effects and reports the outcome in the Brain's usual shape.
  static Future<Map<String, dynamic>> _carryOut(Answer a) async {
    if (a.needsConfirmation) return {'needs_confirmation': true, 'will_do': a.say};
    var failed = 0;
    for (final e in a.effects) {
      switch (e) {
        case AddCalendarEvent(:final deadlineId, :final title, :final at):
          final key = await PhoneSkills.addAlertEvent(title, at);
          if (key == null) {
            failed++;
          } else {
            Store.instance.planner.recordEvent(deadlineId, at, key);
          }
        case DeleteCalendarEvent(:final eventId):
          if (!await PhoneSkills.deleteEventByKey(eventId)) failed++;
      }
    }
    return {
      'done': a.say,
      if (failed > 0) 'warning': "$failed calendar change${failed > 1 ? 's' : ''} failed; is calendar permission on?",
    };
  }
}
