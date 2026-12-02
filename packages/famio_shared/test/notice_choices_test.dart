import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

/// Notifications by kind (#344).
void main() {
  test('all on to begin with; notices without a kind always come', () {
    const all = NoticeChoices();
    for (final c in NoticeCategory.values) {
      expect(all.allows(c), isTrue);
    }
    final none = NoticeChoices(off: {...NoticeCategory.values});
    expect(none.allows(NoticeCategory.chat), isFalse);
    expect(none.allows(null), isTrue);
  });

  test('switched off and on, in a fixed order', () {
    final c = const NoticeChoices()
        .withCategory(NoticeCategory.places, on: false)
        .withCategory(NoticeCategory.chat, on: false)
        .withCategory(NoticeCategory.places, on: true);
    expect(c.toJson(), {
      'off': ['chat'],
    });
    expect(
      NoticeChoices.fromJson({
        'off': ['family', 'chat'],
      }).toJson(),
      {
        'off': ['chat', 'family'],
      },
    );
  });

  test('unknown kinds and other values are left out', () {
    expect(
      NoticeChoices.fromJson({
        'off': ['chat', 'sos', 7, null, 'weather'],
      }).off,
      {NoticeCategory.chat},
    );
    expect(NoticeChoices.fromJson({'off': 'chat'}).off, isEmpty);
    expect(NoticeChoices.fromJson({}).off, isEmpty);
  });

  test('"Sicherheit" is a kind of its own: places switched off before '
      'leave it on', () {
    final stored = NoticeChoices.fromJson({
      'off': ['places'],
    });
    expect(stored.allows(NoticeCategory.places), isFalse);
    expect(stored.allows(NoticeCategory.safety), isTrue);
    expect(stored.withCategory(NoticeCategory.safety, on: false).toJson(), {
      'off': ['places', 'safety'],
    });
  });

  test('check-ins are "Sicherheit", arrivals "Orte und Standort"; '
      '"Bitte abholen" has no kind: it always comes', () {
    LocationAlert alert({String? checkIn}) => LocationAlert(
      id: 'a',
      memberId: 'k',
      placeId: 'p',
      placeName: 'Schule',
      arrived: true,
      at: DateTime(2026, 12, 1),
      checkIn: checkIn,
    );
    expect(alert().noticeCategory, NoticeCategory.places);
    expect(alert(checkIn: 'Alles ok').noticeCategory, NoticeCategory.safety);
    for (final pickUp in [
      'Bitte abholen',
      ' bitte abholen ',
      'Please pick me up',
      'Recógeme, por favor',
    ]) {
      expect(alert(checkIn: pickUp).asksForPickUp, isTrue, reason: pickUp);
      expect(alert(checkIn: pickUp).noticeCategory, isNull, reason: pickUp);
    }
    // Only the check-in itself, not a text that mentions it.
    expect(
      alert(checkIn: 'Bitte abholen, bin am Bahnhof').noticeCategory,
      NoticeCategory.safety,
    );
    expect(alert(checkIn: 'Bin angekommen').asksForPickUp, isFalse);
  });
}
