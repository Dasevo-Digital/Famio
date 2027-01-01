import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

/// The one rule for the server and for Famio without one (#727).
void main() {
  Allowance weekly(DateTime since, {String member = 'kid'}) => Allowance(
    memberId: member,
    weeklyCents: 250,
    payday: DateTime.saturday,
    since: since,
  );

  PocketMoneyDue due(
    DateTime today, {
    required List<Allowance> allowances,
    List<Vacation> vacations = const [],
    Set<String> known = const {},
  }) => PocketMoneyDue.on(
    today,
    allowances: allowances,
    vacations: vacations,
    members: const {'kid', 'other'},
    known: known.contains,
    at: (d) => DateTime(d.year, d.month, d.day, 8),
  );

  List<String> days(PocketMoneyDue d) => [
    for (final b in d.bookings) dayKey(b.at),
  ];

  test('from the first day on, today included, what is not known', () {
    final d = due(
      DateTime(2026, 12, 19),
      allowances: [weekly(DateTime(2026, 12, 5))],
      known: {'allow-kid-2026-12-12'},
    );
    expect(days(d), ['2026-12-05', '2026-12-19']);
    expect(d.bookings.first.id, 'allow-kid-2026-12-05');
    expect(d.bookings.first.cents, 250);
    expect(d.paused, isEmpty);
  });

  test('eight weeks back at most, also over the change of the clock', () {
    // Saturday: that day and the eight before it, 56 days back included.
    expect(
      days(due(DateTime(2026, 11, 28), allowances: [weekly(DateTime(2026))])),
      hasLength(9),
    );
    expect(
      days(
        due(DateTime(2026, 11, 27), allowances: [weekly(DateTime(2026))]),
      ).first,
      '2026-10-03',
    );
  });

  test('a pause only in a holiday that says so, and not for what is paid', () {
    Vacation holiday({required bool allowance}) => Vacation(
      id: 'v',
      from: DateTime(2026, 12, 5),
      to: DateTime(2026, 12, 12),
      allowance: allowance,
    );
    final paused = due(
      DateTime(2026, 12, 19),
      allowances: [weekly(DateTime(2026, 12, 5))],
      vacations: [holiday(allowance: true)],
      known: {'allow-kid-2026-12-05'},
    );
    expect(days(paused), ['2026-12-19']);
    expect(paused.paused, ['allow-kid-2026-12-12']);
    expect(
      days(
        due(
          DateTime(2026, 12, 19),
          allowances: [weekly(DateTime(2026, 12, 5))],
          vacations: [holiday(allowance: false)],
        ),
      ),
      hasLength(3),
    );
  });

  test('only for members there are', () {
    expect(
      days(
        due(
          DateTime(2026, 12, 19),
          allowances: [weekly(DateTime(2026, 12, 5), member: 'gone')],
        ),
      ),
      isEmpty,
    );
  });

  test('not before the first day that counts at all', () {
    List<String> from(DateTime notBefore) => [
      for (final b in PocketMoneyDue.on(
        DateTime(2026, 12, 19),
        allowances: [weekly(DateTime(2026))],
        vacations: const [],
        members: const {'kid'},
        known: (_) => false,
        at: (d) => d,
        notBefore: notBefore,
      ).bookings)
        dayKey(b.at),
    ];
    expect(from(DateTime(2026, 12, 12)), ['2026-12-12', '2026-12-19']);
    expect(from(DateTime(2026, 12, 13)), ['2026-12-19']);
    // No further back than without it.
    expect(from(DateTime(2026)).first, '2026-10-24');
  });
}
