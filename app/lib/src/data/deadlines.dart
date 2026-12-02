import 'package:famio_client/famio_client.dart';

import 'family_data.dart';
import 'family_extras.dart';
import '../l10n.dart';

/// Recurring deadlines (car, house, pets).
extension DeadlineData on SyncEngine {
  /// Open ones first by due date, then the done one-offs.
  List<Deadline> get deadlines => parsed(
    Collections.deadlines,
    'deadlines open first',
    Deadline.fromRecord,
    sort: (a, b) {
      if (a.done != b.done) return a.done ? 1 : -1;
      return a.actionDay.compareTo(b.actionDay);
    },
  ).toList();

  void saveDeadline(Deadline d) => put(Collections.deadlines, d.id, d.toData());

  void deleteDeadline(String id) => delete(Collections.deadlines, id);

  /// Deletes [id] and stops its monthly amount in the household budget
  /// from this month on; the months before keep it.
  void deleteDeadlineWithBudget(String id, [DateTime? now]) {
    deleteDeadline(id);
    endMonthlyBudgetEntry('contract-$id', now ?? DateTime.now());
  }

  /// Saves [d] and keeps a contract's monthly amount in the household
  /// budget (entry `contract-<id>`): from the month it was first added,
  /// until the end of the term once cancelled; removed when switched off.
  void saveDeadlineWithBudget(Deadline d) {
    saveDeadline(d);
    final id = 'contract-${d.id}';
    final existing = record(Collections.budgetEntries, id);
    final cents = d.monthlyCents ?? 0;
    if (!d.isContract || !d.inBudget || cents <= 0) {
      if (existing != null) deleteBudgetEntry(id);
      return;
    }
    final now = DateTime.now();
    saveBudgetEntry(
      BudgetEntry(
        id: id,
        date: existing == null
            ? DateTime(now.year, now.month)
            : BudgetEntry.fromRecord(existing).date,
        cents: cents,
        // l10n: gespeicherte Kategorie
        category: d.budgetCategory ?? 'Sonstiges',
        note: d.label,
        monthly: true,
        until: d.done ? d.due : null,
      ),
    );
  }

  /// Whether [d] is the signed-in member's to take care of: theirs, or
  /// nobody's and they are an adult.
  bool deadlineIsMine(Deadline d) =>
      d.assigneeId == memberId || (d.assigneeId == null && iAmAdult);

  /// Open deadlines due within their reminder lead (at least a week) or
  /// overdue, for the start page.
  List<Deadline> deadlinesSoon(DateTime now) => [
    for (final d in deadlines)
      if (!d.done && d.daysLeft(now) <= (d.leadDays < 7 ? 7 : d.leadDays)) d,
  ];
}

/// "überfällig", "heute", "morgen", "in 12 Tagen".
String deadlineWhen(Deadline d, DateTime now) {
  final days = d.daysLeft(now);
  return switch (days) {
    < 0 =>
      days == -1
          ? tr.deadlinesOverdueSinceYesterday
          : tr.deadlinesOverdueDaysDays(-days),
    0 => tr.deadlinesDueToday,
    1 => tr.deadlinesDueTomorrow,
    _ => tr.deadlinesDaysDays(days),
  };
}
