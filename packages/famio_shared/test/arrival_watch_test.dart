import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

/// "Nicht angekommen" (#628): who is expected where by when.
void main() {
  SyncRecord record(Map<String, Object?> data) => SyncRecord(
    collection: Collections.arrivalWatches,
    id: 'w1',
    data: data,
    updatedAt: 1,
  );

  Map<String, Object?> valid() => {
    'placeId': 'school',
    'memberId': 'lena',
    'weekdays': [5, 1, 2, 3, 4],
    'by': '08:00',
  };

  test('reads a watch with the defaults', () {
    final w = ArrivalWatch.fromRecord(record(valid()));
    expect(w.weekdays, [1, 2, 3, 4, 5]);
    expect(w.byMinute, 8 * 60);
    expect(w.graceMinutes, ArrivalWatch.defaultGrace);
    expect(w.fromMinute, 6 * 60 + 30, reason: '90 minutes before');
    expect(w.hasOwnStart, isFalse);
    expect(w.schoolDaysOnly, isFalse);
    expect(w.toData(), {
      'placeId': 'school',
      'memberId': 'lena',
      'weekdays': [1, 2, 3, 4, 5],
      'by': '08:00',
      'graceMinutes': 15,
    });
  });

  test('keeps a start of its own, grace and school days', () {
    final w = ArrivalWatch.fromRecord(
      record({
        ...valid(),
        'from': '7:15',
        'graceMinutes': 30,
        'schoolDaysOnly': true,
      }),
    );
    expect(w.fromMinute, 7 * 60 + 15);
    expect(w.hasOwnStart, isTrue);
    expect(ArrivalWatch.fromRecord(record(w.toData())).toData(), w.toData());
    expect(w.toData()['from'], '07:15');
    expect(w.copyWith(fromMinute: () => null).fromMinute, 6 * 60 + 30);
  });

  test('the window opens at midnight at the earliest', () {
    final w = ArrivalWatch.fromRecord(record({...valid(), 'by': '00:30'}));
    expect(w.fromMinute, 0);
  });

  test('a watch that cannot work is invalid', () {
    for (final broken in <Map<String, Object?>>[
      {...valid(), 'placeId': ''},
      {...valid(), 'memberId': null},
      {...valid(), 'weekdays': <int>[]},
      {
        ...valid(),
        'weekdays': [1, 1],
      },
      {
        ...valid(),
        'weekdays': [0],
      },
      {
        ...valid(),
        'weekdays': ['Mo'],
      },
      {...valid(), 'weekdays': 'Mo'},
      {...valid(), 'by': '24:00'},
      {...valid(), 'by': 480},
      {...valid(), 'from': '08:00'},
      {...valid(), 'from': '9:00'},
      {...valid(), 'from': 'früh'},
      {...valid(), 'graceMinutes': 4},
      {...valid(), 'graceMinutes': 121},
      {...valid(), 'graceMinutes': 15.5},
      {...valid(), 'schoolDaysOnly': 'ja'},
      {...valid(), 'by': '00:00'},
    ]) {
      expect(
        () => ArrivalWatch.fromRecord(record(broken)),
        throwsFormatException,
        reason: '$broken',
      );
      expect(recordDataIsValid(record(broken)), isFalse, reason: '$broken');
    }
    expect(recordDataIsValid(record(valid())), isTrue);
  });

  test('fields of a newer Famio do not make it invalid', () {
    expect(
      recordDataIsValid(record({...valid(), 'notifyIds': <String>[]})),
      isTrue,
    );
  });

  test('only adults write and receive them', () {
    expect(Collections.all, contains(Collections.arrivalWatches));
    expect(Collections.adultOnly, contains(Collections.arrivalWatches));
    expect(Collections.adultReadable, contains(Collections.arrivalWatches));
    expect(
      Collections.guestReadable,
      isNot(contains(Collections.arrivalWatches)),
    );
  });

  test('school holidays known as far as the KMK list or a calendar', () {
    final bavaria = SchoolHolidaysKnown.of(GermanState.by, const []);
    expect(bavaria.always, isFalse);
    // The summer holidays 2027 end on 13 Sep 2027.
    expect(bavaria.lastDay, DateTime.utc(2027, 9, 13));
    expect(bavaria.covers(DateTime(2027, 9, 13)), isTrue);
    expect(bavaria.covers(DateTime(2027, 9, 14)), isFalse);
    final subscribed = SchoolHolidaysKnown.of(GermanState.by, [
      DateTime.utc(2028, 9, 12),
    ]);
    expect(subscribed.covers(DateTime(2028, 9, 11)), isTrue);
    expect(subscribed.covers(DateTime(2028, 9, 12)), isFalse);
    // Austria by law, every year.
    final vienna = SchoolHolidaysKnown.of(AustrianState.w, const []);
    expect(vienna.always, isTrue);
    expect(vienna.covers(DateTime(2040, 3, 1)), isTrue);
    // Switzerland and no state: none, unless a calendar is subscribed.
    for (final region in [SwissCanton.zh, null]) {
      final none = SchoolHolidaysKnown.of(region, const []);
      expect(none.lastDay, isNull);
      expect(none.covers(DateTime(2026, 11, 10)), isFalse);
    }
  });
}
