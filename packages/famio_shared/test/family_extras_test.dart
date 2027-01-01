import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

void main() {
  group('chores', () {
    final monday = DateTime(2026, 9, 28);

    test('daily rotation takes turns on due days only', () {
      final chore = Chore(
        id: 'c',
        title: 'Tisch decken',
        memberIds: const ['a', 'b', 'c'],
        rotate: true,
        weekdays: const {1, 3, 5}, // Mo, Mi, Fr
        start: monday,
      );
      final turns = [
        for (var d = 0; d < 14; d++)
          if (chore.dueOn(monday.add(Duration(days: d))))
            chore.assigneeOn(monday.add(Duration(days: d))),
      ];
      expect(turns, ['a', 'b', 'c', 'a', 'b', 'c']);
      expect(chore.dueOn(monday.add(const Duration(days: 1))), isFalse);
      expect(chore.dueOn(monday.subtract(const Duration(days: 2))), isFalse);
    });

    test('weekly chores rotate per week and complete once per week', () {
      final chore = Chore(
        id: 'c',
        title: 'Bad putzen',
        memberIds: const ['a', 'b'],
        rotate: true,
        repeat: ChoreRepeat.weekly,
        start: monday.add(const Duration(days: 3)),
      );
      final thursday = monday.add(const Duration(days: 3));
      final sunday = monday.add(const Duration(days: 6));
      final nextWeek = monday.add(const Duration(days: 8));
      expect(chore.assigneeOn(thursday), 'a');
      expect(chore.assigneeOn(sunday), 'a');
      expect(chore.assigneeOn(nextWeek), 'b');
      expect(chore.completionId(thursday), chore.completionId(sunday));
      expect(chore.completionId(thursday), isNot(chore.completionId(nextWeek)));
      expect(chore.completionId(thursday).length, lessThanOrEqualTo(64));
    });

    test('without rotation, any listed member may do it', () {
      final chore = Chore(
        id: 'c',
        title: 'Müll',
        memberIds: const ['a', 'b'],
        start: monday,
      );
      expect(chore.assigneeOn(monday), isNull);
      expect(chore.doersOn(monday), ['a', 'b']);
      expect(chore.doersOn(monday, members: {'b', 'x'}), ['b']);
      final everyone = Chore(id: 'd', title: 'Blumen', start: monday);
      expect(everyone.doersOn(monday), isEmpty);
      // Nobody of them is left: anyone may.
      expect(chore.doersOn(monday, members: {'x'}), isEmpty);
    });

    group('somebody of the rotation left the family (#726)', () {
      List<String?> turns(List<String> ids, Set<String>? members, int days) {
        final chore = Chore(
          id: 'c',
          title: 'Spülmaschine',
          memberIds: ids,
          rotate: true,
          start: monday,
        );
        return [
          for (var d = 0; d < days; d++)
            chore.assigneeOn(
              DateTime(monday.year, monday.month, monday.day + d),
              members: members,
            ),
        ];
      }

      test('their turns go to the others in turn, all else stays', () {
        final all = turns(['a', 'b', 'c'], null, 12);
        expect(turns(['a', 'b', 'c'], {'a', 'b', 'c'}, 12), all);
        final without = turns(['a', 'b', 'c'], {'a', 'c'}, 12);
        for (final (i, who) in all.indexed) {
          if (who != 'b') expect(without[i], who, reason: 'day $i');
        }
        expect(without, [
          'a', 'a', 'c', 'a', 'c', 'c', //
          'a', 'a', 'c', 'a', 'c', 'c',
        ]);
      });

      test('two next to each other: shared out evenly', () {
        final without = turns(['a', 'x', 'y', 'b'], {'a', 'b'}, 8);
        expect(without, ['a', 'a', 'b', 'b', 'a', 'a', 'b', 'b']);
      });

      test('one left does it every time, nobody left: anyone', () {
        expect(turns(['a', 'b'], {'b'}, 4), ['b', 'b', 'b', 'b']);
        expect(turns(['a', 'b'], {'z'}, 2), [null, null]);
      });
    });

    test('round-trips through records', () {
      final chore = Chore(
        id: 'c',
        title: 'Hund',
        emoji: '🐶',
        points: 3,
        memberIds: const ['a'],
        repeat: ChoreRepeat.once,
        date: monday,
        start: monday,
      );
      final back = Chore.fromRecord(
        SyncRecord(
          collection: Collections.chores,
          id: 'c',
          data: chore.toData(),
          updatedAt: 0,
        ),
      );
      expect(back.toData(), chore.toData());
      expect(back.dueOn(monday), isTrue);
      expect(back.dueOn(monday.add(const Duration(days: 1))), isFalse);
    });
  });

  test('allowance paydays start at since and repeat weekly', () {
    final a = Allowance(
      memberId: 'k',
      weeklyCents: 300,
      payday: DateTime.saturday,
      since: DateTime(2026, 9, 1), // Tuesday
    );
    final days = a
        .paydays(DateTime(2026, 8, 1), DateTime(2026, 9, 20))
        .toList();
    expect(days, [
      DateTime(2026, 9, 5),
      DateTime(2026, 9, 12),
      DateTime(2026, 9, 19),
    ]);
    expect(a.bookingId(days.first), 'allow-k-2026-09-05');
  });

  group('medication', () {
    final m = Medication(
      id: 'm',
      name: 'Saft',
      times: const ['20:00', '08:00'],
      start: DateTime(2026, 9, 1),
      end: DateTime(2026, 9, 30),
      stock: 20,
      stockAt: DateTime(2026, 9, 1),
      perDose: 1,
    );

    test('doses per day within the plan', () {
      expect(m.dosesOn(DateTime(2026, 9, 10)), [
        DateTime(2026, 9, 10, 8),
        DateTime(2026, 9, 10, 20),
      ]);
      expect(m.dosesOn(DateTime(2026, 10, 1)), isEmpty);
      expect(m.dosesOn(DateTime(2026, 8, 31)), isEmpty);
    });

    test('stock lasts by the plan', () {
      expect(m.left(4), 16);
      bool open(DateTime dose) => true;
      // Two a day from the morning of the 10th: eight days, and one too few
      // for the week's warning on the 18th.
      final supply = m.supply(
        taken: 4,
        now: DateTime(2026, 9, 10, 7),
        open: open,
      )!;
      expect(supply.days, 8);
      expect(supply.missingOn, DateTime(2026, 9, 18));
      expect(supply.lowFrom, DateTime(2026, 9, 10));
      expect(supply.low, isTrue);
      expect(supply.daysAfter(DateTime(2026, 9, 10)), 7);
      expect(supply.daysAfter(DateTime(2026, 9, 17)), 0);
      expect(supply.daysAfter(DateTime(2026, 9, 18)), -1);
      // The same day once the doses of the 10th are ticked off.
      final evening = m.supply(
        taken: 6,
        now: DateTime(2026, 9, 10, 21),
        open: (dose) => dose.day != 10,
      )!;
      expect(evening.days, 7);
      expect(evening.lowFrom, supply.lowFrom);
      final asNeeded = Medication(
        id: 'n',
        name: 'Nasenspray',
        start: _epoch,
        asNeeded: true,
        stock: 1,
      );
      final now = DateTime(2026, 9, 10);
      final spray = asNeeded.supply(taken: 0, now: now, open: open)!;
      expect(spray.days, isNull);
      expect(spray.lowFrom, isNull);
      expect(spray.low, isFalse);
      expect(asNeeded.supply(taken: 1, now: now, open: open)!.low, isTrue);
      expect(asNeeded.dosesOn(DateTime(2026, 9, 10)), isEmpty);
    });

    group('supply (#725)', () {
      bool open(DateTime dose) => true;
      Medication plan({
        DateTime? end,
        double stock = 10,
        double perDose = 1,
        Set<int> weekdays = const {},
        DateTime? stockAt,
      }) => Medication(
        id: 'x',
        name: 'X',
        times: const ['08:00'],
        weekdays: weekdays,
        start: DateTime(2027, 1, 1),
        end: end,
        stock: stock,
        stockAt: stockAt,
        perDose: perDose,
        refillDays: 5,
      );

      test('enough until the last day needs no more', () {
        final s = plan(
          end: DateTime(2027, 1, 10),
        ).supply(taken: 0, now: DateTime(2027, 1, 1, 7), open: open)!;
        expect(s.untilEnd, isTrue);
        expect(s.missingOn, isNull);
        expect(s.low, isFalse);
        // One too few: the last dose is missing.
        final short = plan(
          end: DateTime(2027, 1, 11),
        ).supply(taken: 0, now: DateTime(2027, 1, 1, 7), open: open)!;
        expect(short.missingOn, DateTime(2027, 1, 11));
        expect(short.lowFrom, DateTime(2027, 1, 5));
        expect(short.low, isFalse);
      });

      test('a plan that is over needs none', () {
        final s = plan(
          end: DateTime(2027, 1, 10),
        ).supply(taken: 10, now: DateTime(2027, 1, 11, 7), open: open)!;
        expect(s.left, 0);
        expect(s.low, isFalse);
        expect(s.missingOn, isNull);
      });

      test('only on some weekdays', () {
        // Mondays: 4, 11 and 18 January, missing on the 25th.
        final s = plan(
          stock: 3,
          weekdays: const {1},
        ).supply(taken: 0, now: DateTime(2027, 1, 1, 7), open: open)!;
        expect(s.missingOn, DateTime(2027, 1, 25));
        expect(s.lowFrom, DateTime(2027, 1, 19));
      });

      test('halves and tenths add up', () {
        final s = plan(
          stock: 0.3,
          perDose: 0.1,
        ).supply(taken: 0, now: DateTime(2027, 1, 1, 7), open: open)!;
        expect(s.missingOn, DateTime(2027, 1, 4));
      });

      test('a dose from before the count is not waited for', () {
        final s = plan(
          stockAt: DateTime(2027, 1, 1, 12),
        ).supply(taken: 0, now: DateTime(2027, 1, 1, 13), open: open)!;
        expect(s.missingOn, DateTime(2027, 1, 12));
      });
    });

    test('keeps the audience of the carers', () {
      final data = Medication(
        id: 'm',
        name: 'X',
        start: DateTime(2026),
        careIds: const ['a'],
      ).toData();
      expect(data[SyncRecord.visibilityKey], ['a']);
    });
  });

  test('pantry: best-before and low stock', () {
    final item = PantryItem(
      id: 'p',
      name: 'Milch',
      amount: 1,
      minAmount: 2,
      bestBefore: DateTime(2026, 10, 2),
    );
    expect(item.low, isTrue);
    expect(item.daysLeft(DateTime(2026, 9, 30, 23)), 2);
    expect(item.amountLabel, '1');
    expect(item.copyWith(amount: 1.5, unit: 'l').amountLabel, '1,5 l');
  });

  test('pantry: counting one less leaves no float rests', () {
    const item = PantryItem(id: 'p', name: 'Mehl', amount: 2.2, unit: 'kg');
    // What "one less" stores: 2.2 - 1 is 1.2000000000000002 in doubles.
    final less = item.copyWith(amount: item.amount - 1);
    expect(less.amountLabel, '1,2 kg');
    expect(less.amount, 1.2);
    expect(less.toData()['amount'], 1.2);
    // Stored with a rest before: shown without it.
    expect(
      const PantryItem(
        id: 'p',
        name: 'Mehl',
        amount: 1.2000000000000002,
        unit: 'kg',
      ).amountLabel,
      '1,2 kg',
    );
    expect(item.copyWith(minAmount: 0.1 + 0.2).minAmount, 0.3);
  });

  test('polls survive the record round trip', () {
    final message = ChatMessage(
      id: 'x',
      chatId: ChatIds.family,
      authorId: 'a',
      sentAt: _epoch,
      poll: const Poll(
        question: 'Pizza oder Nudeln?',
        options: [
          PollOption(id: 'o0', text: 'Pizza'),
          PollOption(id: 'o1', text: 'Nudeln'),
        ],
      ),
    );
    final back = ChatMessage.fromRecord(
      SyncRecord(
        collection: Collections.chatMessages,
        id: 'x',
        data: message.toData(),
        updatedAt: 0,
      ),
    );
    expect(back.poll!.question, 'Pizza oder Nudeln?');
    expect(back.poll!.options.map((o) => o.text), ['Pizza', 'Nudeln']);
    expect(back.poll!.close().closed, isTrue);
    expect(PollVote.idFor('x' * 36, 'y' * 36).length, lessThanOrEqualTo(64));
  });
}

final _epoch = DateTime.utc(2026);
