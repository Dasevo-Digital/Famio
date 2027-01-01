import 'chores.dart';
import 'vacation.dart';

/// The weekly pocket money that is due and not booked yet: the server books
/// it each hour, Famio without one does so itself (#727).
///
/// Ids are fixed per payday ([Allowance.bookingId]), so nothing is booked
/// twice, and a booking an adult deleted stays deleted as long as its
/// deletion mark is kept.
class PocketMoneyDue {
  const PocketMoneyDue._(this.bookings, this.paused);

  /// [known]: whether a booking with this id exists, also a deleted one.
  /// [today] is the family's day, [at] the time a booking of a payday
  /// carries (the morning of that day in the family's zone). [notBefore]: the
  /// first day that counts at all, whatever was set earlier.
  factory PocketMoneyDue.on(
    DateTime today, {
    required Iterable<Allowance> allowances,
    required Iterable<Vacation> vacations,
    required Set<String> members,
    required bool Function(String id) known,
    required DateTime Function(DateTime payday) at,
    DateTime? notBefore,
  }) {
    final back = DateTime(today.year, today.month, today.day - catchUpDays);
    final from = notBefore != null && notBefore.isAfter(back)
        ? notBefore
        : back;
    // Holidays during which the family pauses pocket money.
    final pauses = [
      for (final v in vacations)
        if (v.allowance) v,
    ];
    final bookings = <MoneyEntry>[];
    final paused = <String>[];
    for (final allowance in allowances) {
      if (allowance.weeklyCents <= 0 || !members.contains(allowance.memberId)) {
        continue;
      }
      for (final payday in allowance.paydays(from, today)) {
        final id = allowance.bookingId(payday);
        if (known(id)) continue;
        if (vacationOn(pauses, payday) != null) {
          paused.add(id);
          continue;
        }
        bookings.add(
          MoneyEntry(
            id: id,
            memberId: allowance.memberId,
            cents: allowance.weeklyCents,
            at: at(payday),
            // No note: the apps name the kind in each one's language.
            kind: MoneyKind.allowance,
          ),
        );
      }
    }
    return PocketMoneyDue._(bookings, paused);
  }

  /// How far back paydays are still booked: a server that was off, a phone
  /// nobody opened.
  static const catchUpDays = 56;

  /// Metadata of the device's database: the day Famio without a server began
  /// to book ("2027-01-03"). A backup takes it along.
  static const fromKey = 'pocketMoneyFrom';

  final List<MoneyEntry> bookings;

  /// Ids of paydays in a holiday that pauses pocket money. They get a
  /// deletion mark: left out for good, deleting the holiday later pays
  /// nothing back (#581). Only what is booked already stays as it is: a
  /// holiday entered afterwards takes no paid pocket money back.
  final List<String> paused;
}
