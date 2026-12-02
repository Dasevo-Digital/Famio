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
}
