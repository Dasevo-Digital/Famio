import 'package:famio_client/famio_client.dart';

import 'concerns.dart';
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

  /// The booking of contract [id] with the price that holds now.
  BudgetEntry? contractBudgetEntry(String id) {
    final r = record(Collections.budgetEntries, 'contract-$id');
    return r == null ? null : BudgetEntry.fromRecord(r);
  }

  /// Whether another price for [d] can hold from this month on only: months
  /// before are booked with the old one.
  bool contractHasBookedMonths(Deadline d, [DateTime? now]) {
    final booked = contractBudgetEntry(d.id);
    final at = now ?? DateTime.now();
    final month = DateTime(at.year, at.month);
    return booked != null &&
        d.isContract &&
        d.inBudget &&
        (d.monthlyCents ?? 0) > 0 &&
        booked.cents != d.monthlyCents &&
        booked.date.isBefore(month) &&
        (booked.until == null || !booked.until!.isBefore(month));
  }

  /// Saves [d] and keeps a contract's monthly amount in the household
  /// budget (entry `contract-<id>`): from the month it was first added,
  /// until the end of the term once cancelled; removed when switched off.
  /// With [priceFromNow] another price holds from this month on and the
  /// months before keep theirs (#654), in an entry of their own
  /// (`contract-<id>-<last month>`).
  void saveDeadlineWithBudget(
    Deadline d, {
    bool priceFromNow = true,
    DateTime? now,
  }) {
    now ??= DateTime.now();
    saveDeadline(d);
    final id = 'contract-${d.id}';
    final existing = contractBudgetEntry(d.id);
    final cents = d.monthlyCents ?? 0;
    if (!d.isContract || !d.inBudget) {
      for (final r in records(Collections.budgetEntries).toList()) {
        if (r.id == id || r.id.startsWith('$id-')) deleteBudgetEntry(r.id);
      }
      return;
    }
    if (cents <= 0) {
      endMonthlyBudgetEntry(id, now);
      return;
    }
    final month = DateTime(now.year, now.month);
    var from = existing?.date ?? month;
    // Ended before and running again: not paid in between.
    final again = !d.done && (existing?.until?.isBefore(month) ?? false);
    if (again || (priceFromNow && contractHasBookedMonths(d, now))) {
      final last = DateTime(now.year, now.month, 0);
      final past = '$id-${last.year}${last.month.toString().padLeft(2, '0')}';
      put(
        Collections.budgetEntries,
        past,
        record(Collections.budgetEntries, id)!.data,
      );
      endMonthlyBudgetEntry(past, now);
      from = month;
    }
    saveBudgetEntry(
      BudgetEntry(
        id: id,
        date: from,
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
  /// nobody's and they are an adult (see [Concerns.concernsMe]).
  bool deadlineIsMine(Deadline d) =>
      d.assigneeId == null ? iAmAdult : concernsMe([d.assigneeId]);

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
