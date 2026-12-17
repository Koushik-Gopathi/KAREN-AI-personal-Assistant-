// Offers (spec 1, #24), Deadlines (spec 2, #25) and reply Offers (spec 3, #32): the Planner is pure, so every test runs on a fake clock.
import 'package:anvi/planner.dart';
import 'package:flutter_test/flutter_test.dart';

final tue = DateTime(2026, 12, 15, 10, 30); // Tuesday 15 Dec 2026, 10:30 AM

void main() {
  test('an exam Deadline gets an Offer of Reminders 7, 3 and 1 days before and that morning', () {
    final planner = Planner();
    planner.addDeadline(
        title: 'DBMS exam', kind: 'exam', subject: 'DBMS', due: DateTime(2026, 12, 30, 9, 30), source: 'you', now: tue);

    final offers = planner.waiting();
    expect(offers, hasLength(1));
    expect(offers.single.kind, 'reminders');
    expect(offers.single.times, [
      DateTime(2026, 12, 23, 9),
      DateTime(2026, 12, 27, 9),
      DateTime(2026, 12, 29, 9),
      DateTime(2026, 12, 30, 7, 30),
    ]);
  });

  test('a submission gets Reminders 3 and 1 days before and 3 hours before, leaving out times already past', () {
    final planner = Planner();
    // Due Thursday 17 Dec at 11:59 PM: "3 days before" (Mon 14 Dec) has already passed.
    planner.addDeadline(
        title: 'OS lab record', kind: 'submission', subject: 'OS', due: DateTime(2026, 12, 17, 23, 59), source: 'you', now: tue);

    expect(planner.waiting().single.times, [DateTime(2026, 12, 16, 9), DateTime(2026, 12, 17, 20, 59)]);
  });

  test('saying yes to Reminders adds one calendar event per Reminder and clears the Offer', () {
    final planner = Planner();
    final record = planner.addDeadline(
        title: 'OS lab record', kind: 'submission', subject: 'OS', due: DateTime(2026, 12, 17, 23, 59), source: 'you', now: tue);

    final result = planner.answer(planner.waiting().single.id, 'yes', now: tue);

    expect(result.needsConfirmation, isFalse);
    expect(result.effects, [
      AddCalendarEvent(record.id, 'OS lab record', DateTime(2026, 12, 16, 9)),
      AddCalendarEvent(record.id, 'OS lab record', DateTime(2026, 12, 17, 20, 59)),
    ]);
    expect(planner.waiting(), isEmpty);
  });

  test('a changed answer is read back first and only happens once confirmed', () {
    final planner = Planner();
    final exam = planner.addDeadline(
        title: 'DBMS exam', kind: 'exam', subject: 'DBMS', due: DateTime(2026, 12, 20, 9, 30), source: 'you', now: tue);
    final offer = planner.waiting().first;

    final readBack = planner.answer(offer.id, 'yes', onlyDaysBefore: 1, now: tue);
    expect(readBack.needsConfirmation, isTrue);
    expect(readBack.say, contains('Sat 19 Dec, 9:00 AM'));
    expect(readBack.effects, isEmpty);
    expect(planner.waiting().first.id, offer.id); // nothing happened yet

    final done = planner.answer(offer.id, 'yes', onlyDaysBefore: 1, confirmed: true, now: tue);
    expect(done.effects, [AddCalendarEvent(exam.id, 'DBMS exam', DateTime(2026, 12, 19, 9))]);
  });

  test('"later" keeps an Offer waiting; "never" stops that kind of Offer until undone', () {
    final planner = Planner();
    planner.addDeadline(title: 'Hostel fee', kind: 'fee', due: DateTime(2026, 12, 22, 23, 59), source: 'you', now: tue);
    final first = planner.waiting().single;

    expect(planner.answer(first.id, 'later', now: tue).effects, isEmpty);
    expect(planner.waiting().single.id, first.id);

    planner.answer(first.id, 'never', now: tue);
    expect(planner.waiting(), isEmpty);
    planner.addDeadline(title: 'Exam fee', kind: 'fee', due: DateTime(2026, 12, 28, 23, 59), source: 'you', now: tue);
    expect(planner.waiting(), isEmpty, reason: 'no more Reminder Offers after "never"');
    expect(planner.neverKinds, ['reminders']);

    planner.undoNever('reminders');
    planner.addDeadline(title: 'Bus pass', kind: 'fee', due: DateTime(2026, 12, 29, 23, 59), source: 'you', now: tue);
    expect(planner.waiting(), hasLength(1));
  });

  test('an exam 7 days or less away also gets a Study plan Offer; yes adds evening study sessions', () {
    final planner = Planner();
    final exam = planner.addDeadline(
        title: 'DBMS exam', kind: 'exam', subject: 'DBMS', due: DateTime(2026, 12, 20, 9, 30), source: 'you', now: tue);

    expect(planner.waiting().map((o) => o.kind), ['reminders', 'study plan']);
    final plan = planner.waiting().last;
    expect(planner.answer(plan.id, 'yes', now: tue).effects, [
      for (final day in [16, 17, 18, 19]) AddCalendarEvent(exam.id, 'Study DBMS', DateTime(2026, 12, day, 19)),
    ]);
  });

  test('an exam more than 7 days away gets its Study plan Offer only once it is 7 days away', () {
    final planner = Planner();
    planner.addDeadline(title: 'ML exam', kind: 'exam', subject: 'ML', due: DateTime(2026, 12, 30, 9, 30), source: 'you', now: tue);
    expect(planner.waiting().map((o) => o.kind), ['reminders']);

    planner.tick(DateTime(2026, 12, 22, 8));
    expect(planner.waiting().map((o) => o.kind), ['reminders'], reason: '8 days away');
    planner.tick(DateTime(2026, 12, 23, 8));
    planner.tick(DateTime(2026, 12, 23, 9));
    expect(planner.waiting().map((o) => o.kind), ['reminders', 'study plan'], reason: 'exactly one, even after two ticks');
  });

  test('the same Deadline told twice is kept once, with both sources', () {
    final planner = Planner();
    planner.addDeadline(
        title: 'CD assignment 3', kind: 'assignment', subject: 'Compiler Design', due: DateTime(2026, 12, 19, 17), source: 'AUMS', now: tue);
    final again = planner.addDeadline(
        title: 'Compiler Design assignment', kind: 'assignment', subject: 'Compiler Design', due: DateTime(2026, 12, 19, 17),
        source: 'WhatsApp · CSE-B class', now: tue);

    expect(planner.deadlines, hasLength(1));
    expect(again.sources, ['AUMS', 'WhatsApp · CSE-B class']);
    expect(planner.waiting(), hasLength(1), reason: 'no second Reminders Offer');
  });

  test('a moved date is offered, never applied silently; accepting moves it and replaces its upcoming Reminders', () {
    final planner = Planner();
    final cd = planner.addDeadline(
        title: 'CD assignment 3', kind: 'assignment', subject: 'Compiler Design', due: DateTime(2026, 12, 19, 17), source: 'AUMS', now: tue);
    planner.answer(planner.waiting().single.id, 'yes', now: tue);
    planner.recordEvent(cd.id, DateTime(2026, 12, 16, 9), 'ev1');
    planner.recordEvent(cd.id, DateTime(2026, 12, 18, 9), 'ev2');
    planner.recordEvent(cd.id, DateTime(2026, 12, 19, 14), 'ev3');

    planner.proposeDateChange(cd.id, DateTime(2026, 12, 21, 17), source: 'WhatsApp · CSE-B class');
    expect(cd.due, DateTime(2026, 12, 19, 17), reason: 'not moved until the user says yes');
    final change = planner.waiting().single;
    expect(change.kind, 'date change');

    final moved = planner.answer(change.id, 'yes', now: tue);
    expect(cd.due, DateTime(2026, 12, 21, 17));
    expect(moved.effects, [
      const DeleteCalendarEvent('ev1'),
      const DeleteCalendarEvent('ev2'),
      const DeleteCalendarEvent('ev3'),
      AddCalendarEvent(cd.id, 'CD assignment 3', DateTime(2026, 12, 18, 9)),
      AddCalendarEvent(cd.id, 'CD assignment 3', DateTime(2026, 12, 20, 9)),
      AddCalendarEvent(cd.id, 'CD assignment 3', DateTime(2026, 12, 21, 14)),
    ]);
  });

  test('marking a Deadline done cancels its upcoming Reminders and retires its Offers', () {
    final planner = Planner();
    final os = planner.addDeadline(
        title: 'OS lab record', kind: 'submission', subject: 'OS', due: DateTime(2026, 12, 17, 23, 59), source: 'you', now: tue);
    planner.answer(planner.waiting().single.id, 'yes', now: tue);
    planner.recordEvent(os.id, DateTime(2026, 12, 16, 9), 'ev1');
    planner.recordEvent(os.id, DateTime(2026, 12, 17, 20, 59), 'ev2');
    planner.proposeDateChange(os.id, DateTime(2026, 12, 18, 23, 59), source: 'WhatsApp · CSE-B class');

    final wed = DateTime(2026, 12, 16, 10); // the first Reminder has already rung
    final result = planner.markDone('OS lab record', now: wed);

    expect(result.effects, [const DeleteCalendarEvent('ev2')]);
    expect(os.done, isTrue);
    expect(planner.waiting(), isEmpty, reason: 'the date-change Offer is no longer needed');
    expect(planner.markDone('physics lab', now: wed).say, contains("couldn't find"));
  });

  test('"what\'s due" lists the next 3 days, exams first then soonest, and counts the rest', () {
    final planner = Planner();
    planner.addDeadline(title: 'OS lab record', kind: 'submission', subject: 'OS', due: DateTime(2026, 12, 17, 23, 59), source: 'you', now: tue);
    planner.addDeadline(title: 'DBMS exam', kind: 'exam', subject: 'DBMS', due: DateTime(2026, 12, 18, 9, 30), source: 'you', now: tue);
    planner.addDeadline(title: 'Hostel fee', kind: 'fee', due: DateTime(2026, 12, 16, 23, 59), source: 'you', now: tue);
    planner.addDeadline(title: 'ML exam', kind: 'exam', subject: 'ML', due: DateTime(2026, 12, 30, 9, 30), source: 'you', now: tue);

    final due = planner.whatsDue(tue);
    expect(due.soon.map((d) => d.title), ['DBMS exam', 'Hostel fee', 'OS lab record']);
    expect(due.later, 1);
  });

  test('past Deadlines stop being mentioned one day after their date', () {
    final planner = Planner();
    planner.addDeadline(title: 'Hostel fee', kind: 'fee', due: DateTime(2026, 12, 16, 23, 59), source: 'you', now: tue);

    expect(planner.whatsDue(DateTime(2026, 12, 17, 9)).soon, hasLength(1), reason: 'one day after: still mentioned');
    expect(planner.whatsDue(DateTime(2026, 12, 18, 9)).soon, isEmpty);
    expect(planner.deadlines, hasLength(1), reason: 'kept for questions about old Deadlines');
  });

  test('the user can fix a Deadline\'s date: read back first, then moved with its upcoming Reminders', () {
    final planner = Planner();
    final exam = planner.addDeadline(
        title: 'DBMS exam', kind: 'exam', subject: 'DBMS', due: DateTime(2026, 12, 30, 9, 30), source: 'you', now: tue);
    planner.answer(planner.waiting().single.id, 'yes', now: tue);
    planner.recordEvent(exam.id, DateTime(2026, 12, 23, 9), 'ev1');

    final readBack = planner.fixDeadline('DBMS exam', DateTime(2026, 12, 30, 14), now: tue);
    expect(readBack.needsConfirmation, isTrue);
    expect(readBack.say, contains('Wed 30 Dec, 2:00 PM'));
    expect(exam.due, DateTime(2026, 12, 30, 9, 30));

    final fixed = planner.fixDeadline('DBMS exam', DateTime(2026, 12, 30, 14), confirmed: true, now: tue);
    expect(exam.due, DateTime(2026, 12, 30, 14));
    expect(fixed.effects.first, const DeleteCalendarEvent('ev1'));
    expect(fixed.effects.whereType<AddCalendarEvent>(), hasLength(4));
  });

  test('the user can delete a Deadline, which removes its upcoming events and Offers', () {
    final planner = Planner();
    final fee = planner.addDeadline(title: 'Hostel fee', kind: 'fee', due: DateTime(2026, 12, 22, 23, 59), source: 'you', now: tue);
    planner.answer(planner.waiting().single.id, 'yes', now: tue);
    planner.recordEvent(fee.id, DateTime(2026, 12, 19, 9), 'ev9');

    expect(planner.deleteDeadline('hostel fee', now: tue).needsConfirmation, isTrue);
    expect(planner.deadlines, hasLength(1));

    final deleted = planner.deleteDeadline('hostel fee', confirmed: true, now: tue);
    expect(deleted.effects, [const DeleteCalendarEvent('ev9')]);
    expect(planner.deadlines, isEmpty);
    expect(planner.waiting(), isEmpty);
  });

  test('moving a Deadline keeps the Reminder times the user chose, shifted, and leaves study sessions before it alone', () {
    final planner = Planner();
    final exam = planner.addDeadline(
        title: 'DBMS exam', kind: 'exam', subject: 'DBMS', due: DateTime(2026, 12, 20, 9, 30), source: 'you', now: tue);
    final reminders = planner.waiting().first, plan = planner.waiting().last;
    planner.answer(reminders.id, 'yes', onlyDaysBefore: 1, confirmed: true, now: tue); // only Sat 19 Dec, 9 AM
    planner.recordEvent(exam.id, DateTime(2026, 12, 19, 9), 'cal|r1');
    planner.answer(plan.id, 'yes', now: tue); // study sessions Wed 16 to Sat 19 Dec, 7 PM
    for (final day in [16, 17, 18, 19]) {
      planner.recordEvent(exam.id, DateTime(2026, 12, day, 19), 'cal|s$day');
    }

    planner.proposeDateChange(exam.id, DateTime(2026, 12, 18, 9, 30), source: 'WhatsApp · CSE-B class');
    final moved = planner.answer(planner.waiting().single.id, 'yes', now: tue);

    expect(moved.effects, [
      const DeleteCalendarEvent('cal|r1'),
      const DeleteCalendarEvent('cal|s18'),
      const DeleteCalendarEvent('cal|s19'),
      AddCalendarEvent(exam.id, 'DBMS exam', DateTime(2026, 12, 17, 9)), // still "one day before"
    ], reason: 'sessions on or after the new exam day go; the 16th and 17th stay');
  });

  test('a waiting Reminders Offer follows its Deadline when the date is fixed', () {
    final planner = Planner();
    planner.addDeadline(title: 'Hostel fee', kind: 'fee', due: DateTime(2026, 12, 22, 23, 59), source: 'you', now: tue);
    planner.fixDeadline('hostel fee', DateTime(2026, 12, 28, 23, 59), confirmed: true, now: tue);

    expect(planner.waiting().single.times,
        [DateTime(2026, 12, 25, 9), DateTime(2026, 12, 27, 9), DateTime(2026, 12, 28, 20, 59)]);
  });

  test('"never" also retires other waiting Offers of that kind, and one undo brings it back', () {
    final planner = Planner();
    planner.addDeadline(title: 'Hostel fee', kind: 'fee', due: DateTime(2026, 12, 22, 23, 59), source: 'you', now: tue);
    planner.addDeadline(title: 'Bus pass', kind: 'fee', due: DateTime(2026, 12, 28, 23, 59), source: 'you', now: tue);

    planner.answer(planner.waiting().first.id, 'never', now: tue);
    expect(planner.waiting(), isEmpty);
    expect(planner.neverKinds, ['reminders']);

    planner.undoNever('reminders');
    expect(planner.neverKinds, isEmpty);
  });

  test('a different date for a known Deadline from another source is offered as a date change', () {
    final planner = Planner();
    final cd = planner.addDeadline(
        title: 'CD assignment 3', kind: 'assignment', subject: 'Compiler Design', due: DateTime(2026, 12, 19, 17), source: 'AUMS', now: tue);
    planner.answer(planner.waiting().single.id, 'later', now: tue);

    planner.addDeadline(
        title: 'CD assignment 3', kind: 'assignment', subject: 'Compiler Design', due: DateTime(2026, 12, 20, 17),
        source: 'WhatsApp · CSE-B class', now: tue);

    expect(cd.due, DateTime(2026, 12, 19, 17));
    expect(planner.waiting().map((o) => o.kind), ['reminders', 'date change']);
  });

  test('answered Offers are forgotten one day after they were answered', () {
    final planner = Planner();
    planner.addDeadline(title: 'Hostel fee', kind: 'fee', due: DateTime(2026, 12, 28, 23, 59), source: 'you', now: tue);
    planner.answer(planner.waiting().single.id, 'yes', now: tue);

    planner.tick(DateTime(2026, 12, 16, 10));
    expect(planner.offers, hasLength(1));
    planner.tick(DateTime(2026, 12, 16, 11));
    expect(planner.offers, isEmpty);
  });

  test('past and finished Deadlines can still be looked up', () {
    final planner = Planner();
    planner.addDeadline(title: 'DBMS exam', kind: 'exam', subject: 'DBMS', due: DateTime(2026, 12, 14, 9, 30), source: 'you', now: tue);
    planner.addDeadline(title: 'OS lab record', kind: 'submission', subject: 'OS', due: DateTime(2026, 12, 17, 23, 59), source: 'you', now: tue);
    planner.markDone('OS lab record', now: tue);

    expect(planner.lookUp('when was the DBMS exam')?.title, 'DBMS exam');
    expect(planner.lookUp('OS lab record')?.done, isTrue);
  });

  test('an exam tomorrow still gets a Study plan Offer with one session tonight... or none if no evening is left', () {
    final planner = Planner();
    planner.addDeadline(title: 'ML exam', kind: 'exam', subject: 'ML', due: DateTime(2026, 12, 17, 9, 30), source: 'you', now: tue);
    expect(planner.waiting().map((o) => o.kind), ['reminders', 'study plan'], reason: 'Wed 16 Dec, 7 PM is still ahead');

    final late = Planner();
    late.addDeadline(title: 'ML exam', kind: 'exam', subject: 'ML', due: DateTime(2026, 12, 16, 9, 30), source: 'you', now: tue);
    expect(late.waiting().map((o) => o.kind), ['reminders'], reason: 'exam tomorrow morning: no evening between');
  });

  test('Offers about a Deadline that has passed are retired when time moves on', () {
    final planner = Planner();
    planner.addDeadline(title: 'Hostel fee', kind: 'fee', due: DateTime(2026, 12, 16, 23, 59), source: 'you', now: tue);
    expect(planner.waiting(), hasLength(1));

    planner.tick(DateTime(2026, 12, 17, 9));
    expect(planner.waiting(), isEmpty);
  });

  test('each waiting Offer has a sentence Karen can say, and the count of waiting Offers', () {
    final planner = Planner();
    planner.addDeadline(title: 'OS lab record', kind: 'submission', subject: 'OS', due: DateTime(2026, 12, 17, 23, 59), source: 'you', now: tue);

    expect(planner.say(planner.waiting().single, tue),
        'OS lab record is due Thu 17 Dec, 11:59 PM. Shall I remind you Wed 16 Dec, 9:00 AM and Thu 17 Dec, 8:59 PM?');
  });

  test('everything survives being saved and loaded', () {
    final planner = Planner();
    final os = planner.addDeadline(
        title: 'OS lab record', kind: 'submission', subject: 'OS', due: DateTime(2026, 12, 17, 23, 59), source: 'you', now: tue);
    planner.answer(planner.waiting().single.id, 'yes', now: tue);
    planner.recordEvent(os.id, DateTime(2026, 12, 16, 9), 'ev1');
    planner.addDeadline(title: 'DBMS exam', kind: 'exam', subject: 'DBMS', due: DateTime(2026, 12, 20, 9, 30), source: 'AUMS', now: tue);
    planner.answer(planner.waiting().last.id, 'never', now: tue); // never offer study plans

    final loaded = Planner.fromJson(planner.toJson());

    expect(loaded.toJson(), planner.toJson());
    expect(loaded.waiting().map((o) => o.kind), ['reminders']);
    expect(loaded.markDone('OS lab record', now: tue).effects, [const DeleteCalendarEvent('ev1')]);
    loaded.addDeadline(title: 'Hostel fee', kind: 'fee', due: DateTime(2026, 12, 22, 23, 59), source: 'you', now: tue);
    expect(loaded.deadlines.map((d) => d.id).toSet(), hasLength(3), reason: 'new ids never clash with loaded ones');
  });

  // Reply Offers (spec 3, #28 and #32): a question from a Chosen chat, with a draft Karen reads out.

  Offer askRahul(Planner planner) => planner.addReplyOffer(
      who: 'Rahul', message: 'Are you coming to the lab today?', draft: "Yes, I'll be there by 2.", replyKey: 'wa|rahul|42',
      postedAt: tue)!;

  test('a reply Offer reads out who asked, what they asked and the draft', () {
    final planner = Planner();
    final offer = askRahul(planner);

    expect(planner.waiting().single.id, offer.id);
    expect(planner.say(offer, tue),
        "Rahul asked: 'Are you coming to the lab today?'. I'd say: 'Yes, I'll be there by 2.'. Send it?");
  });

  test('saying yes to a reply Offer sends the draft as the reply and clears the Offer', () {
    final planner = Planner();
    final offer = askRahul(planner);

    final sent = planner.answer(offer.id, 'yes', now: tue);

    expect(sent.needsConfirmation, isFalse);
    expect(sent.effects, [const SendReply('wa|rahul|42', "Yes, I'll be there by 2.")]);
    expect(planner.waiting(), isEmpty);
  });

  test('a changed draft is read back first and only sent once confirmed', () {
    final planner = Planner();
    final offer = askRahul(planner);

    final readBack = planner.answer(offer.id, 'yes', draft: "I'll be late, around 10", now: tue);
    expect(readBack.needsConfirmation, isTrue);
    expect(readBack.say, contains("I'll be late, around 10"));
    expect(readBack.effects, isEmpty);
    expect(planner.waiting().single.id, offer.id); // nothing sent yet

    final sent = planner.answer(offer.id, 'yes', draft: "I'll be late, around 10", confirmed: true, now: tue);
    expect(sent.effects, [const SendReply('wa|rahul|42', "I'll be late, around 10")]);
    expect(planner.waiting(), isEmpty);
  });

  test('a confirmed draft that differs from the one read back is read back again, not sent', () {
    final planner = Planner();
    final offer = askRahul(planner);

    planner.answer(offer.id, 'yes', draft: "I'll be late, around 10", now: tue);
    final again = planner.answer(offer.id, 'yes', draft: "Can't come today", confirmed: true, now: tue);

    expect(again.needsConfirmation, isTrue);
    expect(again.say, contains("Can't come today"));
    expect(again.effects, isEmpty);
    expect(planner.answer(offer.id, 'yes', draft: "Can't come today", confirmed: true, now: tue).effects,
        [const SendReply('wa|rahul|42', "Can't come today")]);
  });

  test('a changed draft confirmed without any read-back is read back first', () {
    final planner = Planner();
    final offer = askRahul(planner);

    final asked = planner.answer(offer.id, 'yes', draft: "I'll be late", confirmed: true, now: tue);

    expect(asked.needsConfirmation, isTrue);
    expect(asked.effects, isEmpty);
  });

  test('a reply Offer, with the message it holds, is gone 7 days after the message was posted', () {
    final planner = Planner();
    askRahul(planner);

    planner.tick(DateTime(2026, 12, 22, 10));
    expect(planner.waiting(), hasLength(1), reason: 'still under 7 days');

    planner.tick(DateTime(2026, 12, 22, 10, 31));
    expect(planner.offers, isEmpty);
    expect('${planner.toJson()}', isNot(contains('Are you coming to the lab today?')));
  });

  test('forgetting messages removes every reply Offer, answered or not, and nothing else', () {
    final planner = Planner();
    planner.addDeadline(title: 'DBMS exam', kind: 'exam', due: DateTime(2026, 12, 20, 9), source: 'you', now: tue);
    final answered = askRahul(planner);
    planner.answer(answered.id, 'yes', now: tue);
    askRahulAgain(planner);

    planner.forgetReplies();

    expect(planner.offers.where((o) => o.kind == 'reply'), isEmpty);
    expect(planner.waiting().map((o) => o.kind), ['reminders', 'study plan']);
  });

  test('a reply Offer remembers when the message was posted and whether it came from a group', () {
    final planner = Planner();
    planner.addReplyOffer(
        who: 'Priya', message: '@Koushik bring the charger?', draft: 'Sure.', replyKey: 'k', postedAt: tue, isGroup: true);

    final loaded = Planner.fromJson(planner.toJson());

    expect(loaded.offers.single.postedAt, tue);
    expect(loaded.offers.single.isGroup, isTrue);
  });

  test('"later" keeps a reply Offer waiting as time passes; "never" stops reply Offers until undone', () {
    final planner = Planner();
    final offer = askRahul(planner);

    expect(planner.answer(offer.id, 'later', now: tue).effects, isEmpty);
    planner.tick(DateTime(2026, 12, 16, 9));
    expect(planner.waiting().single.id, offer.id, reason: 'a reply has no Deadline to pass');

    expect(planner.answer(offer.id, 'never', now: tue).effects, isEmpty);
    expect(planner.waiting(), isEmpty);
    expect(planner.neverKinds, ['reply']);
    expect(askRahulAgain(planner), isNull);

    planner.undoNever('reply');
    expect(askRahulAgain(planner), isNotNull);
  });

  test('a reply Offer survives being saved and loaded, and can still be sent', () {
    final planner = Planner();
    final offer = askRahul(planner);

    final loaded = Planner.fromJson(planner.toJson());

    expect(loaded.toJson(), planner.toJson());
    expect(loaded.say(loaded.waiting().single, tue), planner.say(offer, tue));
    expect(loaded.answer(offer.id, 'yes', now: tue).effects, [const SendReply('wa|rahul|42', "Yes, I'll be there by 2.")]);
  });

  test('a Planner saved before reply Offers existed still loads', () {
    final loaded = Planner.fromJson({
      'next_id': 3,
      'never': [],
      'deadlines': [
        {'id': 'd1', 'title': 'Hostel fee', 'kind': 'fee', 'subject': '', 'due': '2026-12-22T23:59:00.000',
         'sources': ['you'], 'done': false},
      ],
      'offers': [
        {'id': 2, 'kind': 'reminders', 'deadline': 'd1', 'times': ['2026-12-19T09:00:00.000'], 'new_due': null,
         'source': '', 'status': 'waiting', 'closed_at': null},
      ],
      'calendar': [],
    });

    expect(loaded.say(loaded.waiting().single, tue), 'Hostel fee is due Tue 22 Dec, 11:59 PM. Shall I remind you Sat 19 Dec, 9:00 AM?');
  });
}

Offer? askRahulAgain(Planner planner) =>
    planner.addReplyOffer(who: 'Rahul', message: 'Coming?', draft: 'Yes.', replyKey: 'wa|rahul|43', postedAt: tue);
