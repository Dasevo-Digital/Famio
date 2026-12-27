import 'dart:convert';

import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/recipe_import.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter_test/flutter_test.dart';

const _page = '''
<html><head>
<script type="application/ld+json">{"@context":"https://schema.org","@type":"WebSite","name":"x"}</script>
<script type="application/ld+json">
{"@context":"https://schema.org","@graph":[{"@type":"BreadcrumbList"},
 {"@type":["Recipe"],"name":"Omas Pfannkuchen &amp; Apfelmus",
  "recipeYield":"4 Portionen",
  "totalTime":"PT1H15M",
  "recipeIngredient":["250 g Mehl","500 ml Milch","3 Eier","1 Prise Salz"],
  "recipeInstructions":[
    {"@type":"HowToStep","text":"Alles <b>verrühren</b>."},
    {"@type":"HowToSection","itemListElement":[{"@type":"HowToStep","text":"In der Pfanne ausbacken."}]}
  ]}]}
</script></head></html>
''';

void main() {
  test('schema.org recipe is read from JSON-LD', () {
    final imported = recipeFromHtml(
      _page,
      id: 'r1',
      source: 'https://example.org',
    )!;
    final r = imported.recipe;
    expect(imported.image, isNull);
    expect(r.title, 'Omas Pfannkuchen & Apfelmus');
    expect(r.servings, 4);
    expect(r.minutes, 75);
    expect(r.ingredients.map((i) => i.toString()), [
      '250 g Mehl',
      '500 ml Milch',
      '3 Eier',
      '1 Prise Salz',
    ]);
    expect(r.steps, 'Alles verrühren.\nIn der Pfanne ausbacken.');
    expect(recipeFromHtml('<html></html>', id: 'x'), isNull);
  });

  group('what recipe sites write differently (#435)', () {
    Recipe read(Map<String, Object?> fields) => recipeFromHtml(
      '<script type="application/ld+json">'
      '${jsonEncode({'@type': 'Recipe', 'name': 'Suppe', ...fields})}</script>',
      id: 'x',
    )!.recipe;

    test('the number of portions as text, number or list', () {
      for (final (value, servings) in const <(Object?, int)>[
        (2, 2),
        ('2', 2),
        ('Für 6 Personen', 6),
        (['8', '8 Portionen'], 8),
        ([12], 12),
        ('1 Springform (26 cm)', 1),
        ('Springform, 26 cm', 4),
        ('500 g', 4),
        (null, 4),
      ]) {
        expect(
          read({'recipeYield': value}).servings,
          servings,
          reason: '$value',
        );
      }
    });

    test('preparing and cooking add up without a total', () {
      expect(read({'prepTime': 'PT15M', 'cookTime': 'PT1H'}).minutes, 75);
      expect(read({'cookTime': 'PT20M'}).minutes, 20);
      expect(
        read({
          'totalTime': 'PT2H',
          'prepTime': 'PT15M',
          'cookTime': 'PT20M',
        }).minutes,
        120,
      );
      expect(read({}).minutes, isNull);
    });

    test('characters by name or number', () {
      final r = read({
        'name': 'K&auml;se&shy;sp&#228;tzle &ndash; Oma&#x27;s',
        'recipeIngredient': ['&frac12; TL Salz', '&amp;frac14; l Milch'],
        'recipeInstructions': 'Bei 180&nbsp;&deg;C backen &unbekannt; &#0;.',
      });
      expect(r.title, "Käsespätzle – Oma's");
      expect(r.ingredients.map((i) => i.amount), [0.5, 0.25]);
      expect(r.steps, 'Bei 180 °C backen &unbekannt; &#0;.');
    });
  });

  test('the photo of a recipe comes in every form schema.org allows', () {
    Uri? image(String json) => recipeFromHtml(
      '<script type="application/ld+json">'
      '{"@type":"Recipe","name":"x","image":$json}</script>',
      id: 'r1',
      source: 'https://rezepte.test/kuchen/apfel',
    )?.image;
    final photo = Uri.parse('https://bilder.test/a.jpg');
    expect(image('"https://bilder.test/a.jpg"'), photo);
    expect(
      image('["https://bilder.test/a.jpg","https://bilder.test/b.jpg"]'),
      photo,
    );
    expect(
      image('{"@type":"ImageObject","url":"https://bilder.test/a.jpg"}'),
      photo,
    );
    expect(image('[{"contentUrl":"https://bilder.test/a.jpg"}]'), photo);
    expect(
      image('"/fotos/a.jpg"'),
      Uri.parse('https://rezepte.test/fotos/a.jpg'),
    );
    expect(image('[]'), isNull);
    expect(image('""'), isNull);
  });

  test('ingredients join open items on the shopping list', () {
    final engine = SyncEngine(
      store: LocalStore.open(':memory:'),
      api: FamioApiClient('localhost:1'),
      memberId: 'm',
    );
    engine
      ..saveShoppingList(const ShoppingList(id: 'l', name: 'Einkauf'))
      ..saveShoppingItem(
        const ShoppingItem(
          id: 'a',
          listId: 'l',
          name: 'Mehl',
          quantity: '500 g',
        ),
      )
      ..saveShoppingItem(
        const ShoppingItem(
          id: 'b',
          listId: 'l',
          name: 'Milch',
          quantity: '1 Packung',
        ),
      );
    final added = engine.addToShoppingList('l', [
      Ingredient.parse('250 g Mehl'),
      Ingredient.parse('500 ml Milch'),
      Ingredient.parse('3 Eier'),
    ]);
    expect(added, 1);
    final items = {
      for (final i in engine.shoppingItems('l')) i.name: i.quantity,
    };
    expect(items, {
      'Mehl': '750 g',
      'Milch': '1 Packung + 500 ml',
      'Eier': '3',
    });
  });

  test('the same item in several units on the shopping list (#402)', () {
    final engine = SyncEngine(
      store: LocalStore.open(':memory:'),
      api: FamioApiClient('localhost:1'),
      memberId: 'm',
    );
    addTearDown(engine.dispose);
    engine
      ..saveShoppingList(const ShoppingList(id: 'l', name: 'Einkauf'))
      ..saveShoppingItem(
        const ShoppingItem(
          id: 'z',
          listId: 'l',
          name: 'Zwiebeln',
          quantity: '2 große',
        ),
      );
    engine.addToShoppingList('l', [
      Ingredient.parse('500 g Mehl'),
      Ingredient.parse('1 kg Mehl'),
      Ingredient.parse('200 g Mehl'),
      Ingredient.parse('1 Zwiebeln'),
      Ingredient.parse('¼ l Sahne'),
    ]);
    final items = {
      for (final i in engine.shoppingItems('l')) i.name: i.quantity,
    };
    expect(items, {
      'Zwiebeln': '2 große + 1',
      'Mehl': '1,7 kg',
      'Sahne': '0,25 l',
    });
  });

  test('the link in shared text', () {
    expect(
      linkIn('Lasagne - Rezept https://www.chefkoch.de/rezepte/1/L.html'),
      Uri.parse('https://www.chefkoch.de/rezepte/1/L.html'),
    );
    expect(
      linkIn('Schau mal (https://rezepte.test/a?b=1), lecker!'),
      Uri.parse('https://rezepte.test/a?b=1'),
    );
    expect(linkIn('Zuerst\nHTTP://rezepte.test/a'), isNotNull);
    expect(linkIn('Lasagne ohne Link'), isNull);
    expect(linkIn('mailto:mama@example.org'), isNull);
    expect(linkIn('https://'), isNull);
  });

  test('a long run of punctuation in a shared link takes linear time', () {
    // A pattern anchored at the end tried again from every mark: 40,000
    // of them took minutes (#626).
    final clock = Stopwatch()..start();
    expect(
      linkIn('https://rezepte.test/a${'.' * 40000}b!!'),
      Uri.parse('https://rezepte.test/a${'.' * 40000}b'),
    );
    expect(linkIn('https://rezepte.test/a${')' * 40000}'), isNotNull);
    expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('the photo may be a reference inside the @graph', () {
    // As Chefkoch and sites with Yoast describe it.
    const page = '''
<script type="application/ld+json">{"@context":"https://schema.org","@graph":[
 {"@type":"Recipe","name":"Lasagne","image":{"@id":"https://rezepte.test/l#bild"}},
 {"@type":"WebPage","primaryImageOfPage":{"@id":"https://rezepte.test/l#bild"}},
 {"@type":"ImageObject","@id":"https://rezepte.test/l#bild",
  "url":"https://bilder.test/lasagne.jpg","width":960,"height":540}
]}</script>''';
    expect(
      recipeFromHtml(page, id: 'r1')?.image,
      Uri.parse('https://bilder.test/lasagne.jpg'),
    );
  });

  test('a reference that leads nowhere or in circles gives no photo', () {
    Uri? image(String nodes) => recipeFromHtml(
      '<script type="application/ld+json">{"@graph":['
      '{"@type":"Recipe","name":"x","image":{"@id":"#a"}}$nodes]}</script>',
      id: 'r1',
    )?.image;
    expect(image(''), isNull);
    expect(image(',{"@id":"#a","url":{"@id":"#a"}}'), isNull);
    expect(
      image(',{"@id":"#a","url":{"@id":"#b"}},{"@id":"#b","url":{"@id":"#a"}}'),
      isNull,
    );
  });

  test('without a photo in the recipe the page has its own', () {
    Uri? image(String head) => recipeFromHtml(
      '<html><head>$head</head><script type="application/ld+json">'
      '{"@type":"Recipe","name":"x"}</script></html>',
      id: 'r1',
      source: 'https://rezepte.test/kuchen/apfel',
    )?.image;
    final photo = Uri.parse('https://bilder.test/a.jpg?w=960&h=540');
    expect(
      image(
        '<meta property="og:image" '
        'content="https://bilder.test/a.jpg?w=960&amp;h=540">',
      ),
      photo,
    );
    expect(
      image(
        "<meta content='https://bilder.test/a.jpg?w=960&amp;h=540' "
        "property='og:image:secure_url'/>",
      ),
      photo,
    );
    expect(
      image('<meta property="og:image" content="/fotos/a.jpg">'),
      Uri.parse('https://rezepte.test/fotos/a.jpg'),
    );
    expect(image('<meta property="og:title" content="Apfelkuchen">'), isNull);
    // The address of the recipe's own photo goes first.
    expect(
      recipeFromHtml(
        '<meta property="og:image" content="https://bilder.test/logo.png">'
        '<script type="application/ld+json">{"@type":"Recipe","name":"x",'
        '"image":"https://bilder.test/a.jpg"}</script>',
        id: 'r1',
      )?.image,
      Uri.parse('https://bilder.test/a.jpg'),
    );
  });

  test('links of recipe sites are told apart (#567)', () {
    for (final yes in [
      'https://www.chefkoch.de/rezepte/1234/Carbonara.html',
      'https://mobile.chefkoch.de/x',
      'https://www.kitchenstories.com/de/rezepte/x',
      'https://www.bbcgoodfood.com/recipes/x',
      'https://blog.example.com/rezept/apfelkuchen',
      'https://example.es/recetas/tortilla',
      'https://example.com/2026/11/schnelle-rezepte-fuer-den-herbst',
    ]) {
      expect(isRecipeLink(Uri.parse(yes)), isTrue, reason: yes);
    }
    for (final no in [
      'https://example.com/termine/elternabend',
      'https://www.schule.de/rezeptionstheke',
      'https://www.notchefkoch.de/x',
      'https://www.youtube.com/watch?v=x',
    ]) {
      expect(isRecipeLink(Uri.parse(no)), isFalse, reason: no);
    }
  });
}
