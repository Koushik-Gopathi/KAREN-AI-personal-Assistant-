// Brain tools for Offers and Deadlines (specs 1 and 2). The Brain understands what the user says;
// the Planner decides what happens; this file carries out the Planner's effects on the phone.
import 'package:flutter/services.dart';

import 'background.dart';
import 'message_tools.dart';
import 'messages.dart' show messageWords;
import 'phone_skills.dart';
import 'planner.dart';
import 'store.dart';
import 'triage.dart' as triage;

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
  /// The Brain that checks saved messages (specs 3 and 4); set at app start, and by tests to a fake.
  /// Without one, messages are not checked.
  static triage.TriageBrain? triageBrain;

  /// When a group reply can't be sent from its notification: put [text] on the clipboard and open
  /// WhatsApp. Tests swap in a fake.
  static Future<void> Function(String text) copyAndOpenWhatsApp = (text) async {
    await Clipboard.setData(ClipboardData(text: text));
    await PhoneSkills.openApp('whatsapp');
  };

  static final tools = [
    _tool('offers_waiting',
        "Things Karen noticed she can do for the user (Offers). Use for 'anything for me?'. Say the count, then read "
        'ONE Offer and wait for the answer; pass it to answer_offer, and read the next one that returns.'),
    _tool('answer_offer', "The user's answer to the Offer just read out. For a reply Offer, a yes ('send') makes you send it yourself.", {
      'id': {'type': 'integer'},
      'decision': {'type': 'string', 'enum': ['yes', 'later', 'never']},
      'only_days_before': {'type': 'integer', 'description': "for 'only N days before'"},
      'draft': _str('for a reply Offer: the reply as the user changed it'),
      'confirmed': {'type': 'boolean', 'description': 'true only after the user agreed to the read-back'},
    }, ['id', 'decision']),
    _tool('add_deadline', 'Save a Deadline the user mentions (exam, assignment, submission, fee...). If it returns '
        'ask_now, ask that straight away.', {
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
    _tool('deadline_info', "Look up any Deadline, including past or finished ones ('when was the DBMS exam?').",
        {'what': _str("which Deadline, in the user's words")}, ['what']),
    _tool('never_offers', "Kinds of Offer the user said never to make; give a kind to start offering it again.", {
      'undo': {'type': 'string', 'enum': ['reminders', 'study plan', 'date change']},
    }),
  ];

  static final names = {for (final t in tools) t['function']['name'] as String};

  static String status(String name) => switch (name) {
        'offers_waiting' => 'checking what I can do for you',
        'answer_offer' => 'on it',
        'add_deadline' => 'saving the deadline',
        'deadline_done' => 'marking it done',
        'whats_due' => "checking what's due",
        'change_deadline' => 'updating the deadline',
        'deadline_info' => 'looking it up',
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
        final check = await checkMessages(now);
        final w = planner.waiting();
        result = {
          'count': w.length,
          'offers': [for (final o in w) _offerForBrain(o, now)],
          ..._quoting(w),
          if (w.isEmpty) 'say': 'Nothing waiting right now.',
          if (check?.say != null) 'messages_note': check!.say,
          if (check?.previewNote != null) 'preview_note': check!.previewNote,
        };
      case 'answer_offer':
        final id = number('id');
        if (id == null || !planner.offers.any((o) => o.id == id && o.status == 'waiting')) {
          result = {'error': 'no waiting Offer with that id; call offers_waiting'};
          break;
        }
        final offer = planner.offers.firstWhere((o) => o.id == id);
        final a = planner.answer(id, arg('decision'),
            onlyDaysBefore: number('only_days_before'),
            draft: arg('draft').isEmpty ? null : arg('draft'),
            confirmed: flag('confirmed'),
            now: now);
        result = await _carryOut(a, about: offer);
        final next = planner.waiting().where((o) => o.id != id).firstOrNull;
        if (!a.needsConfirmation) result['next'] = next == null ? "That's everything for now." : _offerForBrain(next, now);
        result.addAll(_quoting([offer, if (!a.needsConfirmation && next != null) next]));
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
          if (fresh.isNotEmpty) ...{'ask_now': _offerForBrain(fresh.first, now), 'then': 'pass the answer to answer_offer'},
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
      case 'deadline_info':
        final d = planner.lookUp(arg('what'));
        result = d == null
            ? {'error': "no Deadline like \"${arg('what')}\""}
            : {'title': d.title, 'kind': d.kind, 'due': Planner.spokenTime(d.due), 'done': d.done,
               'days_from_now': Planner.daysUntil(now, d.due), 'learned_from': d.sources};
      case 'never_offers':
        if (arg('undo').isNotEmpty) planner.undoNever(arg('undo'));
        result = {
          'never_offered': planner.neverKinds,
          if (arg('undo').isNotEmpty) 'done': "I'll offer ${arg('undo')} again.",
        };
      default:
        result = {'error': 'unknown tool $name'};
    }
    await saveAndShowCount();
    return result;
  }

  static Future<triage.TriageResult?>? _checking;

  /// Checks the messages kept from Chosen chats since last time (on "anything for me?", the Briefing and
  /// app start): Deadlines and date changes go into the Planner, and reply drafts become reply Offers.
  /// One check at a time; null when there is no triage Brain or the messages can't be read.
  static Future<triage.TriageResult?> checkMessages(DateTime now) {
    final brain = triageBrain;
    if (brain == null) return Future.value();
    return _checking ??= _check(brain, now).whenComplete(() => _checking = null);
  }

  static Future<triage.TriageResult?> _check(triage.TriageBrain brain, DateTime now) async {
    final store = Store.instance;
    final triage.TriageResult result;
    try {
      result = await triage.checkMessages(
          source: MessageTools.source, brain: brain, planner: store.planner, state: store.triage, now: now);
    } catch (_) {
      return null; // no listener (not Android, or Notification access off): nothing to check
    }
    for (final r in result.replies) {
      // With no reply key the notification is already gone: sending will offer to open the chat instead.
      store.planner.addReplyOffer(
          who: r.message.sender, message: r.message.text, draft: r.draft, replyKey: r.message.replyKey ?? '',
          postedAt: r.message.postedAt, chat: r.message.chat, isGroup: r.message.isGroup);
    }
    await saveAndShowCount();
    return result;
  }

  /// Saves the Planner and updates the silent count in the listening notification.
  static Future<void> saveAndShowCount() async {
    await Store.instance.save();
    await BackgroundListening.showWaiting(Store.instance.planner.waiting().length);
  }

  /// Replies through the notification's reply action; false when there is no reply key or it failed.
  static Future<bool> _sendReply(String replyKey, String text) async {
    if (replyKey.isEmpty) return false;
    try {
      return (await MessageTools.source.sendReply(replyKey, text)).sent;
    } catch (_) {
      return false; // the listener isn't there (Notification access off)
    }
  }

  /// Marks a result that repeats the words of messages: a reply Offer quotes the message it answers.
  static Map<String, dynamic> _quoting(Iterable<Offer> offers) {
    final words = [for (final o in offers.where((o) => o.kind == 'reply')) ...[o.message, o.draft]];
    return {if (words.isNotEmpty) messageWords: words};
  }

  static Map<String, dynamic> _offerForBrain(Offer o, DateTime now) =>
      {'id': o.id, 'say': Store.instance.planner.say(o, now)};

  /// Does the Planner's effects (calendar changes, the reply for the Offer it is [about]) and reports the
  /// outcome in the Brain's usual shape.
  static Future<Map<String, dynamic>> _carryOut(Answer a, {Offer? about}) async {
    if (a.needsConfirmation) return {'needs_confirmation': true, 'will_do': a.say};
    var failed = 0;
    Map<String, dynamic>? notSent;
    for (final e in a.effects) {
      switch (e) {
        case AddCalendarEvent(:final deadlineId, :final title, :final at):
          final key = await PhoneSkills.addAlertEvent(title, at);
          if (key == null) {
            failed++;
          } else {
            Store.instance.planner.recordEvent(deadlineId, at, key);
          }
        case DeleteCalendarEvent(:final eventKey):
          if (!await PhoneSkills.deleteEventByKey(eventKey)) failed++;
        case SendReply(:final replyKey, :final text):
          if (!await _sendReply(replyKey, text)) {
            const why = "The reply couldn't be sent from the notification (it was cleared).";
            final who = about?.who ?? '';
            if (about?.isGroup ?? false) {
              // Not a chat with the sender: the user was asked in the group, so the reply belongs there.
              await copyAndOpenWhatsApp(text);
              notSent = {
                'not_sent': why,
                'did_instead': 'I copied the reply and opened WhatsApp: tell the user to open ${about!.source} and paste it.',
                'message': text,
              };
            } else {
              notSent = {
                'not_sent': why,
                'offer_instead': "Offer to open $who's WhatsApp chat with the text filled in; on a yes call "
                    'whatsapp_message with this number and message.',
                'number': who,
                'message': text,
              };
            }
          }
      }
    }
    if (notSent != null) return notSent;
    return {
      'done': a.say,
      if (failed > 0) 'warning': "$failed calendar change${failed > 1 ? 's' : ''} failed; is calendar permission on?",
    };
  }
}
