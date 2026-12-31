import 'dart:convert';

import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

/// Busy times of a phone's calendars (#691): what is told of them, and that
/// nothing else fits in.
void main() {
  final from = DateTime.utc(2026, 12, 31).millisecondsSinceEpoch;
  final to = DateTime.utc(2027, 2, 25).millisecondsSinceEpoch;
  int at(int day, int hour, [int minute = 0]) =>
      DateTime.utc(2027, 1, day, hour, minute).millisecondsSinceEpoch;
  BusyBlock block(int start, int end) => (start: start, end: end);
  BusyDays days(DateTime first, DateTime last) => (first: first, last: last);

  BusyTimes busy({
    List<BusyBlock> blocks = const [],
    List<BusyDays> days = const [],
    int? until,
    String id = 'papa-0123456789abcdef',
  }) => BusyTimes.of(
    id: id,
    memberId: 'papa',
    from: from,
    to: until ?? to,
    blocks: blocks,
    days: days,
    updatedAt: from,
  );

  SyncRecord record(Map<String, Object?> data, {String? id}) => SyncRecord(
    collection: Collections.busyTimes,
    id: id ?? 'papa-0123456789abcdef',
    // As it arrives: through JSON.
    data: (jsonDecode(jsonEncode(data)) as Map).cast(),
    updatedAt: from,
  );

  test('times that overlap or follow each other are one', () {
    final times = busy(
      blocks: [
        block(at(4, 13), at(4, 14)),
        block(at(4, 9), at(4, 10)),
        block(at(4, 10), at(4, 11)),
        block(at(4, 9, 30), at(4, 9, 45)),
        // A minute's gap stays one.
        block(at(4, 11, 1), at(4, 12)),
        // Nothing that takes no time.
        block(at(5, 8), at(5, 8)),
        block(at(5, 9), at(5, 8)),
      ],
    );
    expect(times.blocks, [
      block(at(4, 9), at(4, 11)),
      block(at(4, 11, 1), at(4, 12)),
      block(at(4, 13), at(4, 14)),
    ]);
  });

  test('only what lies in the period counts', () {
    final times = busy(
      blocks: [
        block(from - 7200000, from - 3600000),
        block(from - 3600000, from + 3600000),
        block(to - 3600000, to + 3600000),
        block(to, to + 3600000),
      ],
      days: [
        days(DateTime.utc(2026, 12, 1), DateTime.utc(2026, 12, 5)),
        days(DateTime.utc(2027, 1, 4), DateTime.utc(2027, 1, 5)),
        days(DateTime.utc(2027, 3, 4), DateTime.utc(2027, 3, 5)),
      ],
    );
    expect(times.blocks, [
      block(from, from + 3600000),
      block(to - 3600000, to),
    ]);
    expect(times.days, [
      days(DateTime.utc(2027, 1, 4), DateTime.utc(2027, 1, 5)),
    ]);
  });

  test('all-day entries stay calendar days, next to each other one', () {
    final times = busy(
      days: [
        days(DateTime.utc(2027, 1, 7), DateTime.utc(2027, 1, 7)),
        days(DateTime.utc(2027, 1, 4), DateTime.utc(2027, 1, 5)),
        days(DateTime.utc(2027, 1, 5), DateTime.utc(2027, 1, 6)),
        days(DateTime.utc(2027, 1, 9), DateTime.utc(2027, 1, 9)),
      ],
    );
    expect(times.blocks, isEmpty);
    expect(times.toData()['days'], [
      ['2027-01-04', '2027-01-07'],
      ['2027-01-09', '2027-01-09'],
    ]);
  });

  test('all-day entries over the clock change are the same days', () {
    // 28 March 2027 has 23 hours in Berlin: counted in hours, the days
    // would no longer follow each other.
    final spring = BusyTimes.of(
      id: 'papa-0123456789abcdef',
      memberId: 'papa',
      from: DateTime.utc(2027, 3, 1).millisecondsSinceEpoch,
      to: DateTime.utc(2027, 4, 20).millisecondsSinceEpoch,
      blocks: const [],
      days: [
        days(DateTime.utc(2027, 3, 27), DateTime.utc(2027, 3, 28)),
        days(DateTime.utc(2027, 3, 29), DateTime.utc(2027, 3, 30)),
      ],
      updatedAt: 0,
    );
    expect(spring.toData()['days'], [
      ['2027-03-27', '2027-03-30'],
    ]);
  });

  test('too many times end the period earlier instead of leaving gaps', () {
    const minute = 60000;
    final times = busy(
      blocks: [
        for (var i = 0; i < BusyTimes.maxBlocks + 10; i++)
          block(from + 2 * i * minute, from + (2 * i + 1) * minute),
      ],
      days: [days(DateTime.utc(2027, 1, 20), DateTime.utc(2027, 1, 20))],
    );
    expect(times.blocks, hasLength(BusyTimes.maxBlocks));
    // What follows is unknown, not free.
    expect(times.to, from + 2 * BusyTimes.maxBlocks * minute);
    expect(times.days, isEmpty);
    // Far below what the server takes.
    expect(
      SyncRecord.dataBytes(times.toData()),
      lessThan(SyncRecord.maxDataBytes ~/ 4),
    );
  });

  test('no record covers more than the longest period', () {
    final far = DateTime.utc(2036).millisecondsSinceEpoch;
    final times = busy(until: far, blocks: [block(from, far)]);
    expect(times.to, from + BusyTimes.maxWindow.inMilliseconds);
    expect(times.blocks.single.end, times.to);
  });

  test('reads what it wrote, and it stays the same', () {
    final times = busy(
      blocks: [block(at(4, 9), at(4, 10))],
      days: [days(DateTime.utc(2027, 1, 6), DateTime.utc(2027, 1, 8))],
    );
    final read = BusyTimes.fromRecord(record(times.toData()));
    expect(read.toData(), times.toData());
    expect(read.sameTimes(times), isTrue);
    expect(read.sameTimes(busy()), isFalse);
    expect(recordDataIsValid(record(times.toData())), isTrue);
  });

  test('only known fields are left of what an app sends', () {
    final sent = record({
      ...busy(blocks: [block(at(4, 9), at(4, 10))]).toData(),
      'title': 'Vorstellungsgespräch',
      'calendars': ['Arbeit'],
      'visibleTo': ['papa'],
      'ext:note': 'x',
      'updatedAt': from + 1000000,
    });
    final clean = BusyTimes.clean(sent, now: from);
    expect(clean.data.keys, {
      'memberId',
      'from',
      'to',
      'blocks',
      'days',
      'updatedAt',
    });
    expect(jsonEncode(clean.data), isNot(contains('Vorstellung')));
    // Nobody read their calendar in the future.
    expect(clean.data['updatedAt'], from);
    expect(clean.updatedAt, sent.updatedAt);
    // Nor does a deletion carry a copy.
    final gone = BusyTimes.clean(
      sent.copyWith(deleted: true, data: {'deletionSnapshot': sent.data}),
      now: from,
    );
    expect(gone.data, isEmpty);
  });

  test('anything that is no time is refused', () {
    final good = busy().toData();
    for (final (name, change) in [
      ('no member', {'memberId': null}),
      ('a text for a time', {'from': 'morgen'}),
      ('no end', {'to': null}),
      ('no list', {'blocks': 'Zahnarzt'}),
      (
        'a title in a block',
        {
          'blocks': [
            [from, from + 1, 'Zahnarzt'],
          ],
        },
      ),
      (
        'a text in a block',
        {
          'blocks': [
            [from, 'Zahnarzt'],
          ],
        },
      ),
      (
        'a day no calendar has',
        {
          'days': [
            ['2027-02-30', '2027-03-01'],
          ],
        },
      ),
      (
        'a text for a day',
        {
          'days': [
            ['2027-01-04 Zahnarzt', '2027-01-04'],
          ],
        },
      ),
      ('a negative time', {'updatedAt': -1}),
      ('a fraction', {'updatedAt': 1.5}),
    ]) {
      expect(
        recordDataIsValid(record({...good, ...change})),
        isFalse,
        reason: name,
      );
    }
  });

  test('a record id names its owner and a device code, no words', () {
    final id = BusyTimes.recordId('papa', BusyTimes.newDevice());
    expect(BusyTimes.isOwnId(id, 'papa'), isTrue);
    expect(BusyTimes.isOwnId(id, 'mama'), isFalse);
    expect(BusyTimes.isOwnId('papa-Zahnarzt', 'papa'), isFalse);
    expect(BusyTimes.isOwnId('papa', 'papa'), isFalse);
    // With a real member id it still fits the server's 64 characters.
    final real = BusyTimes.recordId(newId(), BusyTimes.newDevice());
    expect(real.length, lessThanOrEqualTo(64));
  });

  test('times nobody confirms any more are stale after two weeks', () {
    final read = DateTime.fromMillisecondsSinceEpoch(from);
    expect(busy().isStale(read.add(const Duration(days: 13))), isFalse);
    expect(busy().isStale(read.add(const Duration(days: 15))), isTrue);
  });
}
