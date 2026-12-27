/// Units an amount on a shopping list comes in. Longer ones first where one
/// begins like another.
const _units =
    'kg|mg|g|ml|cl|dl|l|'
    // German
    'kilogramm|kilos?|gramm|liter|milliliter|el|tl|msp|prisen?|'
    'packungen|packung|päckchen|packerl|pack|pck|pkg|pakete?|'
    'flaschen?|kisten?|kästen|kasten|dosen?|becher|beutel|tüten?|netze?|'
    'gläser|glas|rollen?|tafeln?|kartons?|stangen?|bund|köpfe|kopf|tuben?|'
    'säcke|sack|stücke?|stk|scheiben?|zehen?|tassen?|riegel|ringe?|laibe?|'
    'schalen?|eimer|kannen?|körbe|korb|'
    // English
    'packs?|packets?|packages?|bottles?|boxes|box|crates?|bags?|jars?|cans?|'
    'tins?|bunches|bunch|loaves|loaf|rolls?|bars?|tubes?|cartons?|tubs?|'
    'grams?|kilograms?|lit(?:re|er)s?|ounces?|oz|pounds?|lbs?|pints?|gallons?|'
    'cups?|tbsps?|tablespoons?|tsps?|teaspoons?|slices?|pieces?|heads?|dozen|'
    // Spanish
    'paquetes?|botellas?|cajas?|bolsas?|botes?|latas?|tarros?|briks?|'
    'litros?|gramos?|kilogramos?|docenas?|manojos?|barras?|rollos?|tazas?|'
    'cucharadas?|cucharaditas?|unidades|unidad|rebanadas?|mallas?|garrafas?';

const _fraction = '[½¼¾⅓⅔]';
const _figure =
    '(?:\\d+\\s+\\d+/\\d+|\\d+/\\d+|\\d+(?:[.,]\\d+)?\\s*$_fraction?|$_fraction)';

/// "500 g Mehl", "1,5 l Wasser", "2 Flaschen Öl", "2 cans of tomatoes".
final _withUnit = RegExp(
  '^($_figure(?:\\s*[-–]\\s*$_figure)?)\\s*($_units)\\.?'
  r'(?:\s+(?:of|de)(?=\s))?\s+(\S.*)$',
  caseSensitive: false,
  unicode: true,
);

/// "3 Äpfel", "2-3 Zwiebeln", "½ Kürbis"; not "3,5 % Milch", "3-fach …".
final _counted = RegExp(
  '^(\\d+(?:\\s*[-–]\\s*\\d+)?|\\d+\\s+\\d+/\\d+|\\d+/\\d+|\\d*\\s*$_fraction)'
  r'\s+(\p{L}.*)$',
  unicode: true,
);

/// "3x Äpfel", "3 x Äpfel", "3 × 500 g Nudeln".
final _times = RegExp(r'^(\d+)\s*[xX×](?:\s+|(?=\d))(\S.*)$');

/// What was typed or shared for a shopping list, taken apart: the amount
/// with its unit, and the article ("500 g", "Mehl"). Only the number was
/// taken off the front before, and the article was called "g Mehl" (#697).
/// Text without an amount in front is the article as it is.
({String quantity, String name}) shoppingEntry(String text) {
  final line = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (_times.firstMatch(line) case final m?) {
    final each = shoppingEntry(m[2]!);
    return (
      quantity: each.quantity.isEmpty ? m[1]! : '${m[1]} × ${each.quantity}',
      name: each.name,
    );
  }
  if (_withUnit.firstMatch(line) case final m?) {
    return (quantity: '${m[1]!.trim()} ${m[2]}', name: m[3]!);
  }
  if (_counted.firstMatch(line) case final m?) {
    return (quantity: m[1]!.trim(), name: m[2]!);
  }
  return (quantity: '', name: line);
}
