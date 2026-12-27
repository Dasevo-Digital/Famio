import 'package:famio_shared/famio_shared.dart';
import 'package:test/test.dart';

/// Every line: what is typed, the amount, the article. Add a line here
/// before changing how amounts are read (#697).
const _cases = [
  // Just a number, as before.
  ('3 Äpfel', '3', 'Äpfel'),
  ('3x Äpfel', '3', 'Äpfel'),
  ('3 x Äpfel', '3', 'Äpfel'),
  ('12 Eier', '12', 'Eier'),
  ('2-3 Zwiebeln', '2-3', 'Zwiebeln'),
  ('1/2 Kürbis', '1/2', 'Kürbis'),
  ('½ Wassermelone', '½', 'Wassermelone'),
  ('1 ½ Brote', '1 ½', 'Brote'),
  // Weights and volumes.
  ('500 g Mehl', '500 g', 'Mehl'),
  ('500g Mehl', '500 g', 'Mehl'),
  ('2 l Milch', '2 l', 'Milch'),
  ('1,5 l Wasser', '1,5 l', 'Wasser'),
  ('1.5 L Wasser', '1.5 L', 'Wasser'),
  ('1 kg Kartoffeln', '1 kg', 'Kartoffeln'),
  ('250 ml Sahne', '250 ml', 'Sahne'),
  ('2 Liter Apfelsaft', '2 Liter', 'Apfelsaft'),
  ('1 Kilo Tomaten', '1 Kilo', 'Tomaten'),
  ('200 Gramm Käse', '200 Gramm', 'Käse'),
  // Packs.
  ('2 Packungen Nudeln', '2 Packungen', 'Nudeln'),
  ('1 Pck. Backpulver', '1 Pck', 'Backpulver'),
  ('2 Flaschen Öl', '2 Flaschen', 'Öl'),
  ('1 Kiste Wasser', '1 Kiste', 'Wasser'),
  ('3 Dosen Tomaten', '3 Dosen', 'Tomaten'),
  ('6 Becher Joghurt', '6 Becher', 'Joghurt'),
  ('1 Netz Orangen', '1 Netz', 'Orangen'),
  ('2 Gläser Gurken', '2 Gläser', 'Gurken'),
  ('10 Rollen Klopapier', '10 Rollen', 'Klopapier'),
  ('1 Bund Petersilie', '1 Bund', 'Petersilie'),
  ('2 EL Öl', '2 EL', 'Öl'),
  ('3 Tafeln Schokolade', '3 Tafeln', 'Schokolade'),
  ('3 x 500 g Nudeln', '3 × 500 g', 'Nudeln'),
  ('3x500g Nudeln', '3 × 500 g', 'Nudeln'),
  // English and Spanish.
  ('2 cans of tomatoes', '2 cans', 'tomatoes'),
  ('1 bottle olive oil', '1 bottle', 'olive oil'),
  ('2 lbs apples', '2 lbs', 'apples'),
  ('1 loaf of bread', '1 loaf', 'bread'),
  ('2 botellas de leche', '2 botellas', 'leche'),
  ('1 docena de huevos', '1 docena', 'huevos'),
  ('500 g de harina', '500 g', 'harina'),
  ('2 latas de atún', '2 latas', 'atún'),
  // The unit alone is the article.
  ('3 Kisten', '3', 'Kisten'),
  ('2 Tüten', '2', 'Tüten'),
  // Only words that are a unit as a whole.
  ('2 Glasreiniger', '2', 'Glasreiniger'),
  ('4 Gurken', '4', 'Gurken'),
  ('1 Lauch', '1', 'Lauch'),
  ('2 Dosenöffner', '2', 'Dosenöffner'),
  // Not an amount.
  ('Milch', '', 'Milch'),
  ('Glas Gurken', '', 'Glas Gurken'),
  ('3,5 % Milch', '', '3,5 % Milch'),
  ('3-fach Steckdose', '', '3-fach Steckdose'),
  ('7up', '', '7up'),
  ('Milch 3,5 %', '', 'Milch 3,5 %'),
  ('  Brot  ', '', 'Brot'),
  ('5', '', '5'),
  ('', '', ''),
];

void main() {
  for (final (text, quantity, name) in _cases) {
    test('"$text"', () {
      final entry = shoppingEntry(text);
      expect((entry.quantity, entry.name), (quantity, name));
    });
  }

  test('an article is remembered without its amount', () {
    for (final text in ['500 g Mehl', '2 Packungen Mehl', '3x Mehl', 'Mehl']) {
      expect(shoppingKey(text), 'mehl', reason: text);
    }
    // Keys the family's corrections are stored under stay what they were.
    expect(shoppingKey('Milch 3,5 %'), 'milch 3,5 %');
    expect(shoppingKey('3-fach Steckdose'), '-fach steckdose');
  });

  test('what was remembered under the wrong name is read right', () {
    BoughtItem read(String name, String quantity) => BoughtItem.fromRecord(
      SyncRecord(
        collection: Collections.shoppingHistory,
        id: name.toLowerCase(),
        data: {'name': name, 'quantity': quantity},
        updatedAt: 1,
      ),
    );
    final flour = read('g Mehl', '500');
    expect(
      (flour.name, flour.quantity, flour.key),
      ('Mehl', '500 g', 'g mehl'),
    );
    expect(read('Packungen Nudeln', '2').name, 'Nudeln');
    expect(read('Glas Gurken', '').name, 'Glas Gurken');
    expect(read('Äpfel', '3').quantity, '3');
  });

  test('bought after midnight counts for that day (#428)', () {
    final bought = DateTime(2026, 12, 20, 0, 30);
    final item = BoughtItem(
      key: 'milch',
      name: 'Milch',
      lastBought: bought,
      everyDays: 7,
    );
    final read = BoughtItem.fromRecord(
      SyncRecord(
        collection: Collections.shoppingHistory,
        id: 'milch',
        data: item.toData(),
        updatedAt: 1,
      ),
    );
    expect(read.lastBought, bought);
    expect(read.nextDue, DateTime(2026, 12, 27));
  });
}
