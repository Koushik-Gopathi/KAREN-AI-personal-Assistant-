// The voice tools for Offers and Deadlines: every tool the Brain sees is handled, and a Deadline told by
// voice comes back with an Offer to ask about straight away.
import 'package:anvi/planner.dart';
import 'package:anvi/planner_tools.dart';
import 'package:anvi/store.dart';
import 'package:flutter_test/flutter_test.dart';

final tue = DateTime(2026, 12, 15, 10, 30);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => Store.instance.planner = Planner());

  test('every Offer and Deadline tool the Brain can call is handled', () async {
    for (final name in PlannerTools.names) {
      final result = await PlannerTools.run(name, {'what': 'nothing', 'kind': 'reminders'}, at: tue);
      expect('$result', isNot(contains('unknown tool')), reason: name);
    }
  });

  test('a Deadline told by voice is saved and its Reminders Offer is asked straight away', () async {
    final result = await PlannerTools.run(
        'add_deadline', {'title': 'Hostel fee', 'kind': 'fee', 'due': '2026-12-22'}, at: tue);

    expect(result['saved'], 'Hostel fee, Tue 22 Dec, 11:59 PM', reason: 'a date with no time means the end of that day');
    expect(result['ask_now']['say'], contains('Shall I remind you'));
    final waiting = await PlannerTools.run('offers_waiting', {}, at: tue);
    expect(waiting['count'], 1);
  });

  test('a changed answer comes back as needs_confirmation with what Karen will do', () async {
    await PlannerTools.run('add_deadline', {'title': 'Hostel fee', 'kind': 'fee', 'due': '2026-12-22'}, at: tue);
    final id = Store.instance.planner.waiting().single.id;

    final result = await PlannerTools.run('answer_offer', {'id': id, 'decision': 'yes', 'only_days_before': 1}, at: tue);

    expect(result['needs_confirmation'], isTrue);
    expect(result['will_do'], 'So: one reminder on Mon 21 Dec, 9:00 AM. Okay?');
  });

  test('the user can hear which kinds of Offer they turned off, and turn one back on', () async {
    await PlannerTools.run('add_deadline', {'title': 'Hostel fee', 'kind': 'fee', 'due': '2026-12-22'}, at: tue);
    await PlannerTools.run('answer_offer', {'id': Store.instance.planner.waiting().single.id, 'decision': 'never'}, at: tue);

    expect((await PlannerTools.run('never_offers', {}, at: tue))['never_offered'], ['reminders']);
    expect((await PlannerTools.run('never_offers', {'undo': 'reminders'}, at: tue))['never_offered'], isEmpty);
  });

  test("answering 'later' moves on to the next Offer", () async {
    await PlannerTools.run('add_deadline', {'title': 'Hostel fee', 'kind': 'fee', 'due': '2026-12-22'}, at: tue);
    await PlannerTools.run('add_deadline', {'title': 'Bus pass', 'kind': 'fee', 'due': '2026-12-28'}, at: tue);
    final first = Store.instance.planner.waiting().first.id;

    final result = await PlannerTools.run('answer_offer', {'id': first, 'decision': 'later'}, at: tue);

    expect(result['next']['say'], startsWith('Bus pass is due'));
  });
}
