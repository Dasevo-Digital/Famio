// Renders app screens with demo data to PNG files, for design reviews and
// store screenshots:
//
//   FAMIO_SHOTS=/some/dir flutter test tool/render_screens_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:famio/src/widgets/section_tips.dart';
import 'package:famio/src/widgets/who_sees.dart';
import 'package:famio/src/app.dart';
import 'package:famio/src/environment.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/family_extras.dart';
import 'package:famio/src/push/own_push.dart';
import 'package:famio/src/screens/deferred_sections.dart';
import 'package:famio/src/screens/documents_screen.dart';
import 'package:famio/src/screens/event_editor.dart';
import 'package:famio/src/screens/kiosk_screen.dart';
import 'package:famio/src/screens/local_mode_screens.dart';
import 'package:famio/src/widgets/famio_tour.dart';
import 'package:famio/src/design/app_icons.dart';
import 'package:famio/src/design/components.dart';
import 'package:famio/src/design/theme.dart' show debugFontFallback;
import 'package:famio/src/l10n.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> assets) async {
    final loader = FontLoader(family);
    for (final a in assets) {
      loader.addFont(rootBundle.load(a));
    }
    await loader.load();
  }

  await load('Nunito', [
    for (final w in [400, 600, 700, 800]) 'assets/fonts/Nunito-$w.ttf',
  ]);
  await load('Fredoka', [
    'assets/fonts/Fredoka-500.ttf',
    'assets/fonts/Fredoka-600.ttf',
  ]);
  // The app's own icon font (see AppIcons).
  await load('Lucide', ['assets/fonts/Lucide.ttf']);
  // Framework dialogs use these icons even though most screens use Lucide.
  await load('MaterialIcons', ['fonts/MaterialIcons-Regular.otf']);
  // Store screenshots should show emoji (weather, packing lists) like the
  // phone does. The test engine has no system fonts, so load the Mac's.
  const emoji = '/System/Library/Fonts/Apple Color Emoji.ttc';
  if (Platform.environment.containsKey('FAMIO_STORE') &&
      File(emoji).existsSync()) {
    final loader = FontLoader('Apple Color Emoji')
      ..addFont(File(emoji).readAsBytes().then(ByteData.sublistView));
    await loader.load();
    debugFontFallback = const ['Apple Color Emoji'];
  }
}

String _weatherCache() {
  final now = DateTime.now();
  String hour(int h) => DateTime(
    now.year,
    now.month,
    now.day,
    now.hour + h,
  ).toIso8601String().substring(0, 16);
  return jsonEncode({
    'key': '53.57,10.0',
    'fetched': now.toIso8601String(),
    'data': {
      'current': {
        'time': hour(0),
        'temperature_2m': 9.4,
        'apparent_temperature': 6.8,
        'precipitation': 0.2,
        'weather_code': 61,
        'wind_speed_10m': 18.0,
        'uv_index': 1.0,
      },
      'hourly': {
        'time': [for (var h = 0; h < 24; h++) hour(h)],
        'temperature_2m': [for (var h = 0; h < 24; h++) 9.4 - h * 0.3],
        'apparent_temperature': [for (var h = 0; h < 24; h++) 6.8 - h * 0.3],
        'precipitation_probability': [
          for (var h = 0; h < 24; h++) h < 4 ? 70 : 20,
        ],
        'weather_code': [for (var h = 0; h < 24; h++) h < 4 ? 61 : 3],
        'uv_index': [for (var h = 0; h < 24; h++) 1.0],
      },
    },
  });
}

const _members = [
  FamilyMember(
    id: 'mama',
    username: 'mama',
    displayName: 'Sarah',
    isAdmin: true,
    color: 0xFFDB4A7E,
  ),
  FamilyMember(
    id: 'papa',
    username: 'papa',
    displayName: 'Tom',
    color: 0xFF3587D6,
  ),
  FamilyMember(
    id: 'lena',
    username: 'lena',
    displayName: 'Lena',
    color: 0xFF2A9D6E,
    role: MemberRole.child,
  ),
  FamilyMember(
    id: 'ben',
    username: 'ben',
    displayName: 'Ben',
    color: 0xFFE8703A,
    role: MemberRole.child,
  ),
];

/// Chores, routines, rewards, medication and the pantry.
void _seedExtras(SyncEngine e) {
  final now = DateTime.now();
  final today = DateUtils.dateOnly(now);
  final start = today.subtract(const Duration(days: 30));
  final chores = [
    Chore(
      id: 'ch1',
      title: 'Tisch decken',
      emoji: '🍽️',
      points: 2,
      memberIds: const ['lena', 'ben'],
      rotate: true,
      start: start,
    ),
    Chore(
      id: 'ch2',
      title: 'Müll rausbringen',
      emoji: '🗑️',
      points: 3,
      memberIds: const ['lena'],
      start: start,
    ),
    Chore(
      id: 'ch3',
      title: 'Hund füttern',
      emoji: '🐶',
      points: 1,
      memberIds: const ['ben'],
      start: start,
    ),
    Chore(
      id: 'ch4',
      title: 'Zimmer aufräumen',
      emoji: '🧸',
      points: 5,
      memberIds: const ['lena', 'ben'],
      repeat: ChoreRepeat.weekly,
      start: start,
    ),
    Chore(
      id: 'ch5',
      title: 'Blumen gießen',
      emoji: '🪴',
      points: 1,
      start: start,
    ),
  ];
  for (final c in chores) {
    e.saveChore(c);
  }
  e.completeChore(chores[2], today, 'ben');
  e.savePointEntry(
    PointEntry(
      id: 'req',
      memberId: 'lena',
      points: 3,
      title: 'Müll rausbringen',
      kind: PointKind.chore,
      at: now,
      status: PointStatus.pending,
      refId: 'ch2',
    ),
  );
  e.savePointEntry(
    PointEntry(
      id: 'b1',
      memberId: 'lena',
      points: 34,
      title: 'Letzte Woche',
      kind: PointKind.bonus,
      at: now.subtract(const Duration(days: 7)),
    ),
  );
  e.savePointEntry(
    PointEntry(
      id: 'b2',
      memberId: 'ben',
      points: 21,
      title: 'Letzte Woche',
      kind: PointKind.bonus,
      at: now.subtract(const Duration(days: 7)),
    ),
  );
  e.saveRoutine(
    Routine(
      id: 'r1',
      title: 'Morgenroutine',
      emoji: '☀️',
      memberId: 'ben',
      time: '07:00',
      points: 2,
      steps: [
        for (final (emoji, t) in [
          ('🛏️', 'Aufstehen'),
          ('👕', 'Anziehen'),
          ('🥣', 'Frühstücken'),
          ('🪥', 'Zähne putzen'),
          ('🎒', 'Ranzen packen'),
        ])
          RoutineStep(id: t, title: t, emoji: emoji),
      ],
    ),
  );
  final routine = e.routines.single;
  e.toggleRoutineStep(routine, today, 'ben', 'Aufstehen');
  e.toggleRoutineStep(routine, today, 'ben', 'Anziehen');
  for (final (emoji, t, cost) in [
    ('📱', '30 Minuten Tablet', 10),
    ('🍦', 'Eis essen', 15),
    ('🎬', 'Kinobesuch', 50),
  ]) {
    e.saveReward(Reward(id: t, title: t, emoji: emoji, cost: cost));
  }
  e.saveAllowance(
    Allowance(
      memberId: 'lena',
      weeklyCents: 300,
      since: start,
      centsPerPoint: 10,
    ),
  );
  e.saveMoneyEntry(
    MoneyEntry(
      id: 'mo1',
      memberId: 'lena',
      cents: 300,
      at: now.subtract(const Duration(days: 2)),
      kind: MoneyKind.allowance,
      note: 'Taschengeld',
    ),
  );
  e.saveMoneyEntry(
    MoneyEntry(
      id: 'mo2',
      memberId: 'lena',
      cents: -450,
      at: now.subtract(const Duration(days: 1)),
      kind: MoneyKind.spent,
      note: 'Comic',
    ),
  );
  e.saveMoneyEntry(
    MoneyEntry(
      id: 'mo3',
      memberId: 'lena',
      cents: 1200,
      at: now.subtract(const Duration(days: 20)),
      kind: MoneyKind.gift,
      note: 'Von Oma',
    ),
  );
  e.saveMedication(
    Medication(
      id: 'med1',
      name: 'Ibuprofen-Saft',
      personName: 'Ben',
      dose: '5 ml laut Kinderarzt',
      times: const ['08:00', '20:00'],
      start: today.subtract(const Duration(days: 2)),
      end: today.add(const Duration(days: 3)),
      stock: 12,
      stockAt: now.subtract(const Duration(days: 2)),
      careIds: const ['mama', 'papa'],
    ),
  );
  e.saveMedication(
    Medication(
      id: 'med2',
      name: 'L-Thyroxin',
      personName: 'Sarah',
      dose: '1 Tablette',
      times: const ['07:00'],
      start: start,
      stock: 9,
      stockAt: now.subtract(const Duration(days: 1)),
      careIds: const ['mama'],
    ),
  );
  e.recordIntake(
    e.medication('med1')!,
    scheduled: DateTime(today.year, today.month, today.day, 8),
  );
  for (final (i, item) in [
    PantryItem(
      id: 'p',
      name: 'Vollmilch (1 l)',
      brand: 'Hofmolkerei',
      amount: 1,
      minAmount: 2,
      place: PantryPlace.fridge,
      bestBefore: today.add(const Duration(days: 1)),
    ),
    PantryItem(
      id: 'p',
      name: 'Joghurt',
      amount: 4,
      place: PantryPlace.fridge,
      bestBefore: today.add(const Duration(days: 6)),
    ),
    PantryItem(
      id: 'p',
      name: 'Spaghetti',
      amount: 3,
      unit: 'Packungen',
      minAmount: 1,
    ),
    PantryItem(id: 'p', name: 'Tomaten, passiert', amount: 0, minAmount: 1),
    PantryItem(id: 'p', name: 'Erbsen', amount: 2, place: PantryPlace.freezer),
  ].indexed) {
    e.savePantryItem(
      PantryItem(
        id: 'p$i',
        name: item.name,
        brand: item.brand,
        amount: item.amount,
        unit: item.unit,
        minAmount: item.minAmount,
        place: item.place,
        bestBefore: item.bestBefore,
      ),
    );
  }
  e.sendPoll(
    ChatIds.family,
    const Poll(
      question: 'Ausflug am Sonntag?',
      options: [
        PollOption(id: 'o0', text: 'Zoo 🦒'),
        PollOption(id: 'o1', text: 'Schwimmbad 🏊'),
        PollOption(id: 'o2', text: 'Wald & Picknick'),
      ],
    ),
  );
  final poll = e.chatMessages(ChatIds.family).last;
  for (final (who, option) in [('papa', 'o0'), ('lena', 'o1'), ('ben', 'o0')]) {
    e.put(
      Collections.pollVotes,
      PollVote.idFor(poll.id, who),
      PollVote(messageId: poll.id, memberId: who, optionIds: [option]).toData(),
    );
  }
  final event = e.events.first;
  e.put(
    Collections.eventComments,
    'ec1',
    EventComment(
      id: 'ec1',
      eventId: event.id,
      authorId: 'papa',
      at: now.subtract(const Duration(hours: 2)),
      text: 'Ich bringe Kuchen mit 🎂',
    ).toData(),
  );
}

final _membersJson = jsonEncode([for (final m in _members) m.toJson()]);

void _seed(SyncEngine e) {
  final now = DateTime.now();
  final today = DateUtils.dateOnly(now);
  for (final (i, t) in [
    ('Müll rausbringen', 'lena', 0),
    ('Elternbrief unterschreiben', 'mama', 1),
    ('Fahrradreifen flicken', 'papa', 3),
    ('Geburtstagsgeschenk für Oma', null, null),
  ].indexed) {
    e.saveTask(
      Task(
        id: 't$i',
        title: t.$1,
        assigneeIds: [?t.$2],
        due: t.$3 == null ? null : today.add(Duration(days: t.$3!)),
        createdAt: now,
      ),
    );
  }
  e.saveShoppingList(const ShoppingList(id: 'l1', name: 'Wocheneinkauf'));
  e.saveShoppingList(const ShoppingList(id: 'l2', name: 'Drogerie', sort: 1));
  for (final (i, name) in [
    'Milch',
    'Äpfel',
    'Brot',
    'Nudeln',
    'Tomaten',
  ].indexed) {
    e.saveShoppingItem(
      ShoppingItem(
        id: 's$i',
        listId: 'l1',
        name: name,
        quantity: i == 1 ? '6' : '',
        checked: i == 4,
      ),
    );
  }
  e.saveShoppingItem(
    const ShoppingItem(id: 'd1', listId: 'l2', name: 'Zahnpasta'),
  );
  e
    ..saveEvent(
      CalendarEvent(
        id: 'e1',
        title: 'Fußballtraining',
        start: today.add(const Duration(hours: 17, minutes: 30)),
        end: today.add(const Duration(hours: 19)),
        memberIds: const ['lena'],
        location: 'Sportplatz',
        recurrence: const Recurrence(RecurrenceFrequency.weekly),
      ),
    )
    ..saveEvent(
      CalendarEvent(
        id: 'e2',
        title: 'Elternabend',
        start: today.add(const Duration(days: 2, hours: 19)),
        end: today.add(const Duration(days: 2, hours: 21)),
        memberIds: const ['mama', 'papa'],
      ),
    )
    ..saveEvent(
      CalendarEvent(
        id: 'e3',
        title: 'Oma Geburtstag',
        start: today.add(const Duration(days: 5)),
        end: today.add(const Duration(days: 6)),
        allDay: true,
      ),
    );
  final birth = DateTime(today.year - 1, today.month - 2, 12);
  e.saveChild(
    Child(
      id: 'k1',
      name: 'Mia',
      birthDate: birth,
      color: 0xFFE8703A,
      sex: ChildSex.female,
    ),
  );
  e
    ..savePlace(
      const Place(
        id: 'home',
        name: 'Zuhause',
        latitude: 53.5731,
        longitude: 9.9968,
      ),
    )
    ..saveContact(
      FamilyContact(
        id: 'opa',
        name: 'Opa Klaus',
        role: ContactRole.family,
        phone: '040 555',
        birthday: Birthday(
          today.add(const Duration(days: 3)).month,
          today.add(const Duration(days: 3)).day,
          1956,
        ),
      ),
    )
    ..savePregnancy(
      Pregnancy(
        id: 'preg',
        name: 'Krümel',
        dueDate: today.add(const Duration(days: 109)),
        motherId: 'mama',
        guardianIds: const ['mama', 'papa'],
        done: const {'midwife', 'us1', 'us2', 'bag.docs'},
      ),
    );
  e
    ..saveRecipe(
      Recipe(
        id: 'r1',
        title: 'Omas Pfannkuchen',
        servings: 4,
        minutes: 30,
        favorite: true,
        tags: const ['Kinderliebling'],
        ingredients: [
          for (final l in [
            '250 g Mehl',
            '500 ml Milch',
            '3 Eier',
            '1 Prise Salz',
            '2 EL Butter',
          ])
            Ingredient.parse(l),
        ],
        steps:
            'Mehl, Milch, Eier und Salz glatt rühren.\n10 Minuten quellen lassen.\nIn Butter goldbraun ausbacken.',
        source: 'Oma Inge',
      ),
    )
    ..saveRecipe(
      Recipe(
        id: 'r2',
        title: 'Gemüse-Lasagne',
        servings: 4,
        minutes: 75,
        tags: const ['vegetarisch'],
        ingredients: [
          for (final l in [
            '12 Lasagneplatten',
            '2 Zucchini',
            '1 Dose Tomaten',
            '200 g Mozzarella',
          ])
            Ingredient.parse(l),
        ],
      ),
    )
    ..saveRecipe(
      Recipe(
        id: 'r3',
        title: 'Linsen-Bolognese',
        servings: 4,
        minutes: 35,
        ingredients: [
          for (final l in ['200 g rote Linsen', '500 g Spaghetti', '1 Karotte'])
            Ingredient.parse(l),
        ],
      ),
    );
  final monday = today.subtract(Duration(days: today.weekday - 1));
  for (final (i, (d, slot, recipe, title)) in [
    (0, MealSlot.dinner, 'r3', ''),
    (1, MealSlot.dinner, null, 'Reste vom Sonntag'),
    (2, MealSlot.lunch, 'r1', ''),
    (3, MealSlot.dinner, 'r2', ''),
    (4, MealSlot.dinner, null, 'Pizza bestellen 🍕'),
    (today.weekday - 1, MealSlot.breakfast, null, 'Müsli mit Obst'),
  ].indexed) {
    e.saveMeal(
      PlannedMeal(
        id: 'meal$i',
        date: monday.add(Duration(days: d)),
        slot: slot,
        recipeId: recipe,
        title: title,
      ),
    );
  }
  for (final (i, (cents, cat, note, income, monthly)) in [
    (412000, 'Gehalt', 'Gehalt Sarah', true, true),
    (25500, 'Kindergeld', '', true, true),
    (118000, 'Wohnen', 'Miete', false, true),
    (8412, 'Lebensmittel', 'Wocheneinkauf', false, false),
    (6230, 'Lebensmittel', 'Markt', false, false),
    (4500, 'Kinder', 'Schwimmkurs', false, false),
    (3999, 'Freizeit', 'Zoo', false, false),
    (15900, 'Mobilität', 'Tanken', false, false),
  ].indexed) {
    e.saveBudgetEntry(
      BudgetEntry(
        id: 'bud$i',
        date: DateTime(today.year, today.month, 1 + i),
        cents: cents,
        category: cat,
        note: note,
        income: income,
        monthly: monthly,
        memberId: i.isEven ? 'mama' : 'papa',
      ),
    );
  }
  for (final (i, (name, cents, every, unit, cat, who)) in [
    ('Filmabend', 1399, 1, SubscriptionUnit.months, 'Streaming', 'mama'),
    ('Musik Familie', 1699, 1, SubscriptionUnit.months, 'Musik', 'papa'),
    ('Fotospeicher', 2999, 1, SubscriptionUnit.years, 'Cloud', null),
    ('Tageszeitung', 8700, 3, SubscriptionUnit.months, 'Zeitung', 'papa'),
    ('Turnverein', 6000, 6, SubscriptionUnit.months, 'Sport', null),
  ].indexed) {
    e.saveSubscription(
      Subscription(
        id: 'abo$i',
        name: name,
        cents: cents,
        start: DateTime(today.year - 1, today.month, today.day + 3 + 4 * i),
        every: every,
        unit: unit,
        category: cat,
        memberId: who,
        payment: i.isEven ? 'Lastschrift' : 'PayPal',
      ),
    );
  }
  e.saveBudgetSettings(
    const BudgetSettings(
      memberIds: ['mama', 'papa'],
      limits: {'Lebensmittel': 60000, 'Freizeit': 3000, 'Mobilität': 25000},
    ),
  );
  var tt = const Timetable(childId: 'k2', school: 'Grundschule am Park');
  for (final (d, subjects) in [
    (1, ['Deutsch', 'Deutsch', 'Mathe', 'Sachkunde', 'Sport']),
    (2, ['Mathe', 'Englisch', 'Deutsch', 'Kunst']),
    (3, ['Deutsch', 'Mathe', 'Musik', 'Religion', 'Sport', 'Sport']),
    (4, ['Sachkunde', 'Deutsch', 'Mathe', 'Englisch']),
    (5, ['Mathe', 'Deutsch', 'Kunst', 'Kunst']),
  ]) {
    for (final (p, sub) in subjects.indexed) {
      tt = tt.withLesson(d, p, sub, sub == 'Sport' ? 'Halle' : '');
    }
  }
  e.saveTimetable(tt);
  // A baby with a daily log, emergency data and contacts.
  final emilBirth = today.subtract(const Duration(days: 75));
  e
    ..saveContact(
      const FamilyContact(
        id: 'doc',
        name: 'Kinderarztpraxis Dr. Sommer',
        role: ContactRole.pediatrician,
        phone: '040 1234567',
        note: 'Mo–Fr 8–12, Mo/Di/Do 15–18 Uhr',
        childIds: ['k1', 'k3'],
      ),
    )
    ..saveContact(
      const FamilyContact(
        id: 'kita',
        name: 'Kita Sonnenschein',
        role: ContactRole.daycare,
        phone: '040 7654321',
        email: 'info@kita-sonnenschein.example',
        childIds: ['k1'],
      ),
    )
    ..saveContact(
      const FamilyContact(
        id: 'oma',
        name: 'Oma Inge',
        role: ContactRole.family,
        phone: '0171 2345678',
      ),
    )
    ..saveContact(
      const FamilyContact(
        id: 'sitter',
        name: 'Jana (Babysitterin)',
        role: ContactRole.babysitter,
        phone: '0151 9876543',
      ),
    )
    ..saveChild(
      Child(
        id: 'k3',
        name: 'Emil',
        birthDate: emilBirth,
        color: 0xFF3587D6,
        sex: ChildSex.male,
        emergency: const EmergencyInfo(
          allergies: 'keine bekannt',
          conditions: 'Hüftdysplasie (Spreizhose)',
          bloodType: 'A+',
          insurance: 'TK',
          insuranceNumber: 'A123456789',
          doctorContactId: 'doc',
        ),
      ),
    );
  for (final (i, (w, h, head, d)) in [
    (3.4, 51.0, 35.0, 0),
    (3.9, 53.0, 36.5, 10),
    (5.1, 58.0, 39.0, 35),
    (6.0, 61.0, 40.5, 70),
  ].indexed) {
    e.saveChildEntry(
      ChildEntry(
        id: 'em$i',
        childId: 'k3',
        kind: i == 0 ? ChildEntryKind.checkup : ChildEntryKind.measurement,
        refId: i == 0 ? 'U1' : null,
        weightKg: w,
        heightCm: h,
        headCm: head,
        date: emilBirth.add(Duration(days: d)),
      ),
    );
  }
  var n = 0;
  void log(
    LogKind kind,
    Duration ago, {
    Duration? length,
    int? ml,
    BreastSide? side,
    DiaperKind? diaper,
    DrinkKind? drink,
    double? temp,
    String medication = '',
    String dose = '',
    bool running = false,
    String by = 'mama',
  }) {
    final start = now.subtract(ago);
    e.saveChildLog(
      ChildLog(
        id: 'lg${n++}',
        childId: 'k3',
        kind: kind,
        start: start,
        end: running || length == null ? null : start.add(length),
        amountMl: ml,
        side: side,
        diaper: diaper,
        drink: drink,
        temperatureC: temp,
        medication: medication,
        dose: dose,
        minIntervalHours: medication.isEmpty ? null : 6,
        milk: kind == LogKind.bottle ? MilkKind.breastMilk : null,
        by: by,
      ),
    );
  }

  log(LogKind.sleep, const Duration(minutes: 38), running: true);
  log(
    LogKind.breast,
    const Duration(hours: 1, minutes: 5),
    length: const Duration(minutes: 14),
    side: BreastSide.right,
  );
  log(
    LogKind.diaper,
    const Duration(hours: 1, minutes: 20),
    diaper: DiaperKind.wet,
    by: 'papa',
  );
  log(LogKind.temperature, const Duration(hours: 2), temp: 38.2, by: 'papa');
  log(
    LogKind.medication,
    const Duration(hours: 2),
    medication: 'Fiebersaft',
    dose: 'laut Arzt',
    by: 'papa',
  );
  log(
    LogKind.bottle,
    const Duration(hours: 3, minutes: 40),
    ml: 120,
    by: 'papa',
  );
  log(LogKind.diaper, const Duration(hours: 4), diaper: DiaperKind.both);
  log(
    LogKind.breast,
    const Duration(hours: 6, minutes: 30),
    length: const Duration(minutes: 18),
    side: BreastSide.left,
  );
  // On the first of a month the drinks below are all in the month before;
  // one at midnight keeps the month's drinks card on every day.
  log(
    LogKind.drink,
    now.difference(DateTime(now.year, now.month, now.day)),
    ml: 60,
    drink: DrinkKind.water,
  );
  for (var d = 1; d < 7; d++) {
    log(
      LogKind.sleep,
      Duration(hours: 24 * d + 3),
      length: Duration(minutes: 540 + d * 17),
    );
    log(
      LogKind.drink,
      Duration(hours: 24 * d + 2),
      ml: 80 + d * 10,
      drink: DrinkKind.water,
    );
    if (d.isEven) {
      log(
        LogKind.drink,
        Duration(hours: 24 * d + 7),
        ml: 100,
        drink: DrinkKind.tea,
      );
    }
    for (var f = 0; f < 5 + d % 3; f++) {
      log(
        LogKind.bottle,
        Duration(hours: 24 * d + f * 3),
        ml: 90 + (f * 30) % 60,
      );
    }
    for (var w = 0; w < 5 + d % 2; w++) {
      log(
        LogKind.diaper,
        Duration(hours: 24 * d + w * 4),
        diaper: w.isEven ? DiaperKind.wet : DiaperKind.both,
      );
    }
  }
  e.saveChild(
    Child(
      id: 'k2',
      name: 'Lena',
      birthDate: DateTime(today.year - 7, 3, 4),
      color: 0xFF2A9D6E,
    ),
  );
  for (final (i, (kind, ref, months, title)) in [
    (ChildEntryKind.milestone, 'smile', 1.5, ''),
    (ChildEntryKind.milestone, 'sit', 6.5, ''),
    (ChildEntryKind.memory, null, 7.0, 'Erster Zahn unten links 🦷'),
    (ChildEntryKind.milestone, 'crawl', 9.0, ''),
    (ChildEntryKind.memory, null, 11.0, 'Erstes Wort: „Mama“'),
    (ChildEntryKind.milestone, 'walk', 13.0, ''),
    (ChildEntryKind.checkup, 'U1', 0.0, ''),
    (ChildEntryKind.checkup, 'U2', 0.1, ''),
    (ChildEntryKind.checkup, 'U3', 1.0, ''),
    (ChildEntryKind.checkup, 'U4', 3.0, ''),
    (ChildEntryKind.checkup, 'U5', 6.0, ''),
    (ChildEntryKind.checkup, 'U6', 11.0, ''),
  ].indexed) {
    e.saveChildEntry(
      ChildEntry(
        id: 'ce$i',
        childId: 'k1',
        kind: kind,
        refId: ref,
        title: title,
        date: birth.add(Duration(days: (months * 30.4).round())),
      ),
    );
  }
  for (final (i, (h, w, m)) in [
    (52.0, 3.6, 0.2),
    (61.0, 6.1, 3.0),
    (68.0, 7.9, 6.0),
    (74.0, 9.2, 11.0),
  ].indexed) {
    e.saveChildEntry(
      ChildEntry(
        id: 'm$i',
        childId: 'k1',
        kind: ChildEntryKind.measurement,
        heightCm: h,
        weightKg: w,
        date: birth.add(Duration(days: (m * 30.4).round())),
      ),
    );
  }
  e
    ..saveDocument(
      FamilyDocument(
        id: 'doc1',
        title: 'Reisepass Sarah',
        category: DocumentCategory.identity,
        file: const FileRef(
          id: 'f1',
          name: 'pass.pdf',
          mime: 'application/pdf',
          size: 820000,
        ),
        memberIds: const ['mama'],
        expiresAt: today.add(const Duration(days: 40)),
        visibleTo: const ['mama', 'papa'],
      ),
    )
    ..saveDocument(
      const FamilyDocument(
        id: 'doc2',
        title: 'Impfpass Mia',
        category: DocumentCategory.health,
        file: FileRef(
          id: 'f2',
          name: 'impfpass.pdf',
          mime: 'application/pdf',
          size: 410000,
        ),
        memberIds: [],
      ),
    )
    ..saveDocument(
      const FamilyDocument(
        id: 'doc3',
        title: 'Hausratversicherung',
        category: DocumentCategory.insurance,
        file: FileRef(
          id: 'f3',
          name: 'police.pdf',
          mime: 'application/pdf',
          size: 1200000,
        ),
      ),
    )
    ..saveDocument(
      const FamilyDocument(
        id: 'doc4',
        title: 'Zeugnis 1. Klasse',
        category: DocumentCategory.school,
        file: FileRef(
          id: 'f4',
          name: 'zeugnis.pdf',
          mime: 'application/pdf',
          size: 300000,
        ),
        memberIds: ['lena'],
      ),
    );
  void chat(
    String id,
    String chat,
    String author,
    String text,
    int minutesAgo, {
    List<String>? to,
  }) {
    e.put(
      Collections.chatMessages,
      id,
      ChatMessage(
        id: id,
        chatId: chat,
        authorId: author,
        text: text,
        sentAt: now.subtract(Duration(minutes: minutesAgo)),
        visibleTo: to,
      ).toData(),
    );
  }

  chat(
    'c1',
    ChatIds.family,
    'papa',
    'Wer holt heute Lena vom Training ab?',
    95,
  );
  chat('c2', ChatIds.family, 'mama', 'Ich mache das 🙋‍♀️', 90);
  chat('c3', ChatIds.family, 'lena', 'Danke Mama!! Kann Emma mitkommen?', 42);
  chat('c4', ChatIds.family, 'papa', 'Klar, ich kaufe noch Pizza 🍕', 12);
  e.markChatRead(ChatIds.family, at: now.subtract(const Duration(minutes: 50)));
}

/// With FAMIO_A11Y set, each screen is also checked against Flutter's
/// accessibility guidelines; findings go to build/screens/a11y.txt.
final _a11y = Platform.environment.containsKey('FAMIO_A11Y');

Future<void> _audit(WidgetTester tester, String name) async {
  final handle = tester.ensureSemantics();
  final findings = <String>[];
  final failures = <String>[];
  for (final (label, guideline) in [
    ('Tippfläche', androidTapTargetGuideline),
    ('Beschriftung', labeledTapTargetGuideline),
    ('Kontrast', textContrastGuideline),
  ]) {
    final result = await guideline.evaluate(tester);
    if (!result.passed) {
      findings.add('[$label] ${result.reason}');
      // Pixel contrast can sample icons or scrolled content instead of text.
      // Exact text contrasts also have focused tests in test/.
      if (label != 'Kontrast') failures.add('[$label] ${result.reason}');
    }
  }
  handle.dispose();
  final dir = Platform.environment['FAMIO_SHOTS'] ?? 'build/screens';
  File('$dir/a11y.txt').writeAsStringSync(
    '== $name\n${findings.isEmpty ? 'ok\n' : findings.join('\n')}\n',
    mode: FileMode.append,
  );
  expect(failures, isEmpty, reason: '$name: ${failures.join('\n')}');
}

Future<void> _shot(WidgetTester tester, GlobalKey key, String name) async {
  await tester.pumpAndSettle();
  if (_a11y) {
    Directory(
      Platform.environment['FAMIO_SHOTS'] ?? 'build/screens',
    ).createSync(recursive: true);
    await _audit(tester, name);
  }
  final dir = Platform.environment['FAMIO_SHOTS'] ?? 'build/screens';
  Directory(dir).createSync(recursive: true);
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(
      pixelRatio: tester.view.devicePixelRatio,
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// Answers the admin endpoints with demo data.
http.Client _adminApi() {
  final now = DateTime.now();
  DeviceSession session(String device, Duration ago, {bool current = false}) =>
      DeviceSession(
        id: device.hashCode.toRadixString(16),
        device: device,
        createdAt: now.subtract(const Duration(days: 40)),
        lastSeen: now.subtract(ago),
        current: current,
      );
  final users = [
    for (final m in _members)
      AdminUser(
        member: m,
        createdAt: now.subtract(const Duration(days: 60)),
        homeAssistant: m.id == 'papa',
        twoFactor: m.id == 'mama',
        singleSignOn: m.id == 'tom',
        sessions: switch (m.id) {
          'mama' => [
            session('macos (Mamas-MacBook)', Duration.zero, current: true),
            session('android (Pixel 8)', const Duration(minutes: 12)),
          ],
          'papa' => [
            session('android (Galaxy S24)', const Duration(hours: 3)),
            session('windows (Arbeits-PC)', const Duration(days: 2)),
          ],
          _ => [session('android (Tablet)', const Duration(days: 1))],
        },
      ),
  ];
  final overview = ServerOverview(
    version: '0.5.0',
    startedAt: now.subtract(const Duration(days: 3, hours: 4)),
    settings: const ServerSettings(publicUrl: 'https://famio.example.org/'),
    defaults: const ServerSettings(timeZone: 'Europe/Berlin', maxUploadMb: 100),
    effective: const ServerSettings(
      publicUrl: 'https://famio.example.org/',
      timeZone: 'Europe/Berlin',
      maxUploadMb: 100,
    ),
    trustProxy: true,
    databaseBytes: 3 * 1024 * 1024 + 400000,
    fileCount: 86,
    fileBytes: 412 * 1024 * 1024,
    recordCounts: {
      'tasks': 42,
      'events': 118,
      'shopping_items': 64,
      'chat_messages': 530,
      'documents': 23,
      'child_entries': 57,
    },
    memberCount: users.length,
    sessionCount: 5,
    connectedClients: 3,
  );
  return MockClient((request) async {
    final body = switch (request.url.path) {
      '/api/admin/users' => {
        'users': [for (final u in users) u.toJson()],
      },
      '/api/admin/overview' => overview.toJson(),
      '/api/me/care' => _careSheet().toJson(),
      '/api/me/push' => {
        'targets': [
          {
            'id': 't1',
            'name': 'iPhone Oma',
            'url': 'https://ntfy.example.org/famio-oma',
            'details': false,
            'hasToken': false,
          },
        ],
      },
      '/api/me/two-factor' => {
        'twoFactor': false,
        'recoveryCodesLeft': 0,
        'required': false,
        'sessionVerified': false,
        'singleSignOn': true,
        'singleSignOnName': 'mama@example.org',
        'singleSignOnLabel': 'Authentik',
      },
      '/api/me/two-factor/totp' => {
        'secret': 'JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP',
        'uri':
            'otpauth://totp/Famio:mama?secret=JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP'
            '&issuer=Famio',
      },
      '/api/admin/sso' => {
        'configured': true,
        'issuer': 'https://auth.example.org/application/o/famio/',
        'clientId': 'famio',
        'secretSet': true,
        'label': 'Authentik',
        'matchUsername': false,
        'redirectUri': 'https://famio.example.org/api/auth/sso/callback',
      },
      _ => null,
    };
    return body == null
        ? http.Response('{"error":"offline"}', 503)
        : http.Response(
            jsonEncode(body),
            200,
            headers: {'content-type': 'application/json'},
          );
  });
}

/// Oma Ute with a care access until the day after tomorrow (#316).
final _carer = FamilyMember(
  id: 'ute',
  username: 'ute',
  displayName: 'Ute',
  relation: 'Oma',
  color: 0xFF8E6CC9,
  role: MemberRole.guest,
  careUntil: DateUtils.dateOnly(
    DateTime.now(),
  ).add(const Duration(days: 2, hours: 18)),
);

/// What Oma Ute sees: two children, a few appointments, numbers and the
/// health facts Sarah ticked.
CareSheet _careSheet() {
  final now = DateTime.now();
  final today = DateUtils.dateOnly(now);
  return CareSheet(
    scope: CareScope(
      from: today.add(const Duration(hours: 7)),
      until: _carer.careUntil!,
      childIds: const ['mia'],
      memberIds: const ['lena'],
      contactIds: const ['kita'],
      emergency: true,
      medicationIds: const ['med-salbu'],
    ),
    children: [
      CareChild(
        id: 'mia',
        name: 'Mia',
        color: 0xFFF2A541,
        birthDate: DateTime(2022, 4, 5),
        emergency: const EmergencyInfo(
          bloodType: 'A+',
          allergies: 'Erdnüsse',
          note: 'Schläft mit dem Kuschelhasen',
        ),
        doctor: const FamilyContact(
          id: 'doc',
          name: 'Dr. Kinderärztin',
          phone: '+49 30 1234567',
        ),
      ),
      const CareChild(id: 'lena', name: 'Lena', color: 0xFF2A9D6E),
    ],
    appointments: [
      CareAppointment(
        eventId: 'e1',
        title: 'Kita abholen',
        start: today.add(const Duration(days: 1, hours: 15)),
        end: today.add(const Duration(days: 1, hours: 15, minutes: 30)),
        location: 'Kita Sonnenschein',
        who: const ['Ute'],
        mine: true,
      ),
      CareAppointment(
        eventId: 'e2',
        title: 'Schwimmkurs',
        start: today.add(const Duration(days: 1, hours: 16, minutes: 30)),
        end: today.add(const Duration(days: 1, hours: 17, minutes: 15)),
        location: 'Hallenbad',
        who: const ['Lena'],
        bringer: 'Ute',
        picker: 'Tom',
      ),
      CareAppointment(
        eventId: 'e3',
        title: 'Laternenfest',
        start: today.add(const Duration(days: 2)),
        end: today.add(const Duration(days: 3)),
        allDay: true,
        who: const ['Lena'],
      ),
    ],
    contacts: const [
      FamilyContact(id: 'kita', name: 'Kita Sonnenschein', phone: '030 987654'),
    ],
    medications: [
      Medication(
        id: 'med-salbu',
        name: 'Salbutamol',
        personName: 'Mia',
        dose: '1 Hub',
        asNeeded: true,
        start: today.subtract(const Duration(days: 30)),
      ),
    ],
    by: 'Sarah',
  );
}

void main() {
  // German screenshots, like test/flutter_test_config.dart (not used for
  // tool/).
  deviceLanguage = () => 'de';
  setUpAll(() async {
    await initializeDateFormatting('de');
    await _loadFonts();
    // Once, in real time: Dart keeps a deferred library's load. Started
    // inside one scenario's fake time and not finished there, it never
    // finished for the next one either ("pumpAndSettle timed out" behind a
    // loading spinner, only when all scenarios ran together).
    await loadAllSections();
  });

  Future<GlobalKey> start(
    WidgetTester tester,
    Size size, {
    bool signedIn = true,
    bool asCarer = false,
    Brightness? brightness,
    List<String> hiddenModules = const [],
    Map<String, Object> preferences = const {},
    List<FamilyMember> more = const [],
    double ratio = 2,
  }) async {
    tester.view.physicalSize = size * ratio;
    tester.view.devicePixelRatio = ratio;
    if (brightness != null) {
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
    }
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    // A test file, kept in tool/ so `flutter test` does not render every time.
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({
      'weather.enabled': true,
      'weather.cache': _weatherCache(),
      'hiddenModules': hiddenModules,
      // Store screenshots without the tour's card; the tour has its own.
      'tour.offered': true,
      // Clean screens; the tips have their own shot.
      'tips.off': true,
      ...preferences,
    });
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
    // ignore: invalid_use_of_visible_for_testing_member
    PackageInfo.setMockInitialValues(
      appName: 'Famio',
      packageName: 'de.status403.famio',
      version: '1.0.1',
      buildNumber: '36',
      buildSignature: '',
    );
    final state = AppState();
    await state.init();
    // FAMIO_HC=1 renders everything with "Hoher Kontrast".
    state.highContrast.value = Platform.environment.containsKey('FAMIO_HC');
    if (signedIn) {
      final store = LocalStore.open(':memory:')
        ..setMeta(
          'members',
          jsonEncode([
            ...jsonDecode(_membersJson) as List,
            for (final m in more) m.toJson(),
          ]),
        );
      final engine = SyncEngine(
        store: store,
        api: FamioApiClient('famio.example.org', httpClient: _adminApi()),
        memberId: asCarer ? _carer.id : 'mama',
      );
      // A carer's sync brings nothing: its page comes from the server.
      if (!asCarer) {
        _seed(engine);
        _seedExtras(engine);
      }
      if (asCarer) state.serverUrl = 'https://famio.example.org/';
      state
        ..me = asCarer ? _carer : _members.first
        ..engine = engine
        ..ownPush = OwnPush(
          await SharedPreferences.getInstance(),
          show: (_, {required details}) async {},
        );
    }
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: FamioApp(state: state),
      ),
    );
    await tester.pumpAndSettle();
    return key;
  }

  Future<void> go(WidgetTester tester, String label) async {
    final text = find.text(label);
    await tester.tap(
      text.evaluate().isNotEmpty ? text.first : find.byTooltip(label).first,
    );
    await tester.pumpAndSettle();
  }

  const desktop = Size(1280, 800);
  const phone = Size(390, 844);

  testWidgets('desktop', (tester) async {
    final key = await start(tester, desktop);
    await _shot(tester, key, 'desktop_1_start');
    await _tour(tester, key, 'desktop');
    await go(tester, 'Kalender');
    await _shot(tester, key, 'desktop_2_kalender');
    await go(tester, 'Kinder');
    await go(tester, 'Mia');
    await _shot(tester, key, 'desktop_3_kind_zeitstrahl');
    await go(tester, 'Meilensteine');
    await _shot(tester, key, 'desktop_4_kind_meilensteine');
    await go(tester, 'Dokumente');
    await _shot(tester, key, 'desktop_5_dokumente');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('phone', (tester) async {
    final key = await start(tester, phone);
    await _shot(tester, key, 'phone_1_start');
    await _tour(tester, key, 'phone');
    await go(tester, 'Aufgaben');
    await _shot(tester, key, 'phone_2_aufgaben');
    await SectionTips.setEnabled(true);
    await go(tester, 'Einkauf');
    await _shot(tester, key, 'phone_2b_tipp');
    await tester.tap(find.text('Keine Tipps mehr'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Chat').first);
    await tester.pumpAndSettle();
    await go(tester, 'Familie');
    await _shot(tester, key, 'phone_3_chat');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('quick entry phone', (tester) async {
    final key = await start(tester, phone);
    await tester.tap(find.bySemanticsLabel('Schnell eintragen'));
    await tester.pumpAndSettle();
    // Tomorrow's weekday: "nächsten …" then means two days to choose from.
    const days = [
      'Montag',
      'Dienstag',
      'Mittwoch',
      'Donnerstag',
      'Freitag',
      'Samstag',
      'Sonntag',
    ];
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    await tester.enterText(
      find.byType(TextField).last,
      'nächsten ${days[tomorrow.weekday - 1]} 16 Uhr Elternabend',
    );
    await _shot(tester, key, 'phone_25_schnell_eintragen');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('who sees phone', (tester) async {
    final key = await start(
      tester,
      phone,
      more: [
        const FamilyMember(
          id: 'inge',
          username: 'inge',
          displayName: 'Inge',
          color: 0xFF7A5AF8,
          role: MemberRole.guest,
          relation: 'Oma',
        ),
        const FamilyMember(
          id: 'ha',
          username: 'ha',
          displayName: 'Home Assistant',
          role: MemberRole.service,
        ),
        _carer,
      ],
    );
    final line = find.byType(WhoSees);
    final page = tester.element(find.byType(Scaffold).first);

    /// Scrolls the page with [field] until the line is in the middle.
    Future<void> see(String field) async {
      FocusManager.instance.primaryFocus?.unfocus();
      final list = find
          .ancestor(
            of: find.widgetWithText(TextField, field),
            matching: find.byType(Scrollable),
          )
          .first;
      final state = tester.state<ScrollableState>(list);
      while (line.evaluate().isEmpty) {
        state.position.jumpTo(state.position.pixels + 200);
        await tester.pump();
      }
      await Scrollable.ensureVisible(tester.element(line), alignment: 0.6);
      await tester.pumpAndSettle();
    }

    showEventEditor(page, title: 'Therapie').ignore();
    await tester.pumpAndSettle();
    await see('Therapie');
    await tester.tap(find.text('Vertraulich'));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_44_wer_sieht_termin');
    await tester.tap(line);
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_45_wer_sieht_grund');
    Navigator.pop(tester.element(find.text('Wer sieht das?')));
    await tester.pumpAndSettle();
    Navigator.of(page)
        .pushReplacement(
          MaterialPageRoute<void>(builder: (_) => const DocumentEditor()),
        )
        .ignore();
    await tester.pumpAndSettle();
    await see('Titel');
    await _shot(tester, key, 'phone_46_wer_sieht_dokument');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('admin', (tester) async {
    final key = await start(tester, desktop);
    await go(tester, 'Einstellungen');
    await _shot(tester, key, 'desktop_6_einstellungen');
    await go(tester, 'Server-Verwaltung');
    await _shot(tester, key, 'desktop_7_verwaltung_benutzer');
    await go(tester, 'Tom');
    await _shot(tester, key, 'desktop_8_verwaltung_mitglied');
    await tester.tap(find.byTooltip('Zurück').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einstellungen').last);
    await tester.pumpAndSettle();
    await _shot(tester, key, 'desktop_9_verwaltung_server');
    await go(tester, 'Status');
    await _shot(tester, key, 'desktop_10_verwaltung_status');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('kids health', (tester) async {
    final key = await start(tester, phone);
    await tester.tap(find.byIcon(AppIcons.dotsThreeCircle));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kinder').last);
    await tester.pumpAndSettle();
    await go(tester, 'Emil');
    await _shot(tester, key, 'phone_5_protokoll');
    await tester.drag(find.byType(ListView).last, const Offset(0, -700));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_6_protokoll_woche');
    await tester.drag(find.byType(ListView).last, const Offset(0, 2000));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -350));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Woche'));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_6b_protokoll_zeitraum_woche');
    await tester.tap(find.text('Monat'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -300));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_6c_protokoll_zeitraum_monat');
    await tester.drag(find.byType(ListView).last, const Offset(0, 2000));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Notfall'));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_7_notfall');
    await tester.drag(find.byType(ListView).last, const Offset(0, -600));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_8_notfall_daten');
    await tester.tap(find.byTooltip('Zurück').first);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, 2000));
    await tester.pumpAndSettle();
    await go(tester, 'Fläschchen');
    await _shot(tester, key, 'phone_9_flaeschchen');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('kids diaper phone', (tester) async {
    final key = await start(tester, phone);
    await tester.tap(find.byIcon(AppIcons.dotsThreeCircle));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kinder').last);
    await tester.pumpAndSettle();
    await go(tester, 'Emil');
    await go(tester, 'Kacka');
    await _shot(tester, key, 'phone_9b_windel_stuhl');
    await go(tester, 'Durchfall');
    final yellow = find.widgetWithText(ChoiceChip, 'gelb');
    await tester.ensureVisible(yellow);
    expect(yellow.hitTestable(), findsOneWidget);
    await tester.tap(yellow.hitTestable());
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(yellow).selected, isTrue);
    // The third answer closes the sheet.
    await go(tester, 'viel');
    final row = find.text('Windel Kacka · Durchfall · gelb · viel');
    await tester.dragUntilVisible(
      row,
      find.byType(ListView).last,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_9c_windel_bearbeiten');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('kids drinks phone', (tester) async {
    final key = await start(tester, phone);
    await tester.tap(find.byIcon(AppIcons.dotsThreeCircle));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kinder').last);
    await tester.pumpAndSettle();
    await go(tester, 'Emil');
    // Below the quick buttons, the latest entries and the report card.
    await tester.dragUntilVisible(
      find.text('Monat'),
      find.byType(ListView).last,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(
      tester.element(find.text('Monat')),
      alignment: 0.3,
    );
    await tester.pumpAndSettle();
    await go(tester, 'Monat');
    await tester.dragUntilVisible(
      find.text('Getränke insgesamt'),
      find.byType(ListView).last,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_9d_getraenke_monat');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('kids report phone', (tester) async {
    final key = await start(tester, phone);
    await tester.tap(find.byIcon(AppIcons.dotsThreeCircle));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kinder').last);
    await tester.pumpAndSettle();
    await go(tester, 'Emil');
    // The log offers it under the latest entries.
    final card = find.text('Bericht für den Arzt');
    await tester.dragUntilVisible(
      card,
      find.byType(ListView).last,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_9d2_arztbericht_karte');
    await go(tester, 'Bericht für den Arzt');
    await _shot(tester, key, 'phone_9e_arztbericht');
    await tester.drag(find.byType(ListView).last, const Offset(0, -700));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_9f_arztbericht_inhalt');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('timetable phone', (tester) async {
    final key = await start(tester, phone);
    // A second child at school, a cancelled lesson and one with a stand-in.
    final engine = AppScope.read(
      tester.element(find.byType(Scaffold).first),
    ).engine!;
    final now = DateTime.now();
    engine.saveChild(
      Child(
        id: 'k9',
        name: 'Jonas',
        birthDate: DateTime(now.year - 10, 4, 2),
        guardianIds: const ['mama', 'papa'],
        color: 0xFF2A9D6E,
      ),
    );
    final own = engine.timetable('k2')!;
    final monday = DateTime(
      now.year,
      now.month,
      now.day - now.weekday + (now.weekday > DateTime.friday ? 8 : 1),
    );
    engine.saveTimetable(
      own
          .withTeacher('Mathe', 'Frau Berg')
          .withBring('Sport', 'Sportzeug')
          .withChange(LessonChange(date: Timetable.dateKey(monday), period: 4))
          .withChange(
            LessonChange(
              date: Timetable.dateKey(monday),
              period: 2,
              subject: 'Musik',
              room: 'Aula',
            ),
          ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(AppIcons.dotsThreeCircle));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_24a_mehr_mit_stundenplan');
    await tester.tap(find.text('Stundenplan').last);
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_24b_stundenplan_alle');
    await go(tester, 'Lena');
    await _shot(tester, key, 'phone_24c_stundenplan_woche');
    await tester.tap(
      find
          .descendant(of: find.byType(Table), matching: find.text('Musik'))
          .first,
    );
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_24d_nur_an_diesem_tag');
    await go(tester, 'Jede Woche');
    await _shot(tester, key, 'phone_24e_jede_woche');
    await go(tester, 'Abbrechen');
    await tester.drag(find.byType(ListView).last, const Offset(0, -600));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_24f_verwalten');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('subscriptions phone', (tester) async {
    final key = await start(tester, phone);
    await tester.tap(find.byIcon(AppIcons.dotsThreeCircle));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finanzen').last);
    await tester.pumpAndSettle();
    await go(tester, 'Abos');
    await _shot(tester, key, 'phone_23a_abos');
    await tester.tap(find.byTooltip('Abo eintragen'));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_23b_abo_bearbeiten');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('arrival phone', (tester) async {
    // The map caches its tiles in the app's cache directory.
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      paths,
      (_) async => Directory.systemTemp.path,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        paths,
        null,
      ),
    );
    final key = await start(tester, phone);
    // Only here: a place on the map would change other screens.
    AppScope.read(tester.element(find.byType(Scaffold).first)).engine!
      ..savePlace(
        const Place(
          id: 'school',
          name: 'Grundschule',
          latitude: 53.5750,
          longitude: 9.9950,
        ),
      )
      ..saveArrivalWatch(
        const ArrivalWatch(
          id: 'arrival',
          placeId: 'school',
          memberId: 'lena',
          weekdays: [1, 2, 3, 4, 5],
          byMinute: 8 * 60,
          schoolDaysOnly: true,
        ),
      );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(AppIcons.dotsThreeCircle));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Standort').last);
    await tester.pumpAndSettle();
    await go(tester, 'Orte');
    await go(tester, 'Grundschule');
    // Only the dialog: the place editor's map has no label of its own
    // (an older finding, not of this dialog).
    final tile = find.widgetWithText(ListTile, 'Lena');
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_26_ankunft_bearbeiten');
    await tester.pump(const Duration(seconds: 2));
  });

  /// Tom and Sarah are busy today by their phones' calendars (#691).
  void busyToday(SyncEngine engine) {
    final now = DateTime.now();
    int at(int hour, [int minute = 0]) => DateTime(
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    ).millisecondsSinceEpoch;
    for (final (who, blocks) in [
      (
        'papa',
        [(start: at(8, 30), end: at(12)), (start: at(13), end: at(16, 45))],
      ),
      ('mama', [(start: at(9), end: at(11))]),
    ]) {
      final times = BusyTimes.of(
        id: BusyTimes.recordId(who, '0123456789'),
        memberId: who,
        from: at(0),
        to: at(24),
        blocks: blocks,
        days: const [],
        updatedAt: now.millisecondsSinceEpoch,
      );
      engine.put(Collections.busyTimes, times.id, times.toData());
    }
  }

  testWidgets('busy times desktop', (tester) async {
    final key = await start(tester, desktop);
    busyToday(
      AppScope.read(tester.element(find.byType(Scaffold).first)).engine!,
    );
    await go(tester, 'Kalender');
    await _shot(tester, key, 'desktop_2b_kalender_belegt');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('phone calendars phone', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const calendars = MethodChannel('famio/device_calendar');
    messenger.setMockMethodCallHandler(
      calendars,
      (call) async => switch (call.method) {
        'granted' || 'request' => true,
        'calendars' => [
          {'id': 'work', 'name': 'Dienstplan', 'account': 'Arbeit'},
          {'id': 'home', 'name': 'Verein', 'account': 'iCloud'},
          {'id': 'famio', 'name': 'Familie', 'account': 'Famio'},
        ],
        _ => const <Object?>[],
      },
    );
    addTearDown(() => messenger.setMockMethodCallHandler(calendars, null));
    final key = await start(tester, phone);
    final state = AppScope.read(tester.element(find.byType(Scaffold).first));
    busyToday(state.engine!);
    await go(tester, 'Kalender');
    final busy = find.text('Tom: Belegt');
    await tester.dragUntilVisible(
      busy,
      find.byType(ListView).last,
      const Offset(0, -100),
    );
    await tester.pumpAndSettle();
    await tester.tap(busy);
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_27_belegt_erklaert');
    Navigator.of(tester.element(find.textContaining('Stand:'))).pop();
    await tester.pumpAndSettle();
    await state.phoneCalendars.attach(state.engine!);
    await tester.tap(find.byTooltip('Mit Google/Apple Kalender verbinden'));
    await tester.pumpAndSettle();
    final choose = find.text('Kalender auswählen');
    await tester.dragUntilVisible(
      choose,
      find.byType(ListView).last,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(choose);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dienstplan'));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_28_handykalender_auswahl');
    await tester.tap(find.text('Übernehmen'));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_28b_handykalender_an');
    state.phoneCalendars.detach();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('kids desktop', (tester) async {
    final key = await start(tester, desktop);
    await go(tester, 'Kinder');
    await go(tester, 'Emil');
    await go(tester, 'Wachstum');
    await _shot(tester, key, 'desktop_11_wachstum');
    await go(tester, 'Vorsorge');
    await _shot(tester, key, 'desktop_12_vorsorge');
    await tester.tap(find.byType(RoundCheck).at(1));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'desktop_13_vorsorge_abhaken');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await go(tester, 'Kontakte');
    await _shot(tester, key, 'desktop_14_kontakte');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('kids appointment', (tester) async {
    final key = await start(tester, phone);
    await tester.tap(find.byIcon(AppIcons.dotsThreeCircle));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kinder').last);
    await tester.pumpAndSettle();
    await go(tester, 'Emil');
    await tester.ensureVisible(find.text('Impfungen'));
    await tester.pumpAndSettle();
    await go(tester, 'Impfungen');
    await tester.tap(find.byType(RoundCheck).first);
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_20_impfung_aktionen');
    await go(tester, 'Termin eintragen …');
    await _shot(tester, key, 'phone_21_impfung_termin');
    await tester.tap(find.textContaining('Am '));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_22_termin_datum');
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('7').last);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await go(tester, 'Termin speichern');
    await _shot(tester, key, 'phone_23_impfung_geplant');
    await tester.ensureVisible(find.text('Zeitstrahl'));
    await tester.pumpAndSettle();
    await go(tester, 'Zeitstrahl');
    await tester.drag(find.byType(ListView).last, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.textContaining('Termin'), findsWidgets);
    await _shot(tester, key, 'phone_24_zeitstrahl_termin');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('family extras', (tester) async {
    final key = await start(tester, desktop);
    await _shot(tester, key, 'desktop_15_start_wetter');
    await go(tester, 'Kinder');
    await _shot(tester, key, 'desktop_16_kinder_schwanger');
    await go(tester, 'Krümel');
    await _shot(tester, key, 'desktop_17_schwangerschaft');
    await go(tester, 'Termine');
    await _shot(tester, key, 'desktop_18_schwangerschaft_termine');
    await go(tester, 'Wehen');
    await _shot(tester, key, 'desktop_19_wehen');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('planning', (tester) async {
    final key = await start(tester, desktop);
    await go(tester, 'Essen');
    await _shot(tester, key, 'desktop_20_essen_woche');
    await go(tester, 'Rezepte');
    await _shot(tester, key, 'desktop_21_rezepte');
    await go(tester, 'Omas Pfannkuchen');
    await _shot(tester, key, 'desktop_22_rezept');
    await go(tester, 'Finanzen');
    await _shot(tester, key, 'desktop_23_finanzen');
    await go(tester, 'Kinder');
    await go(tester, 'Lena');
    await go(tester, 'Stundenplan');
    await _shot(tester, key, 'desktop_24_stundenplan');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('chores and more', (tester) async {
    var key = await start(tester, desktop);
    await go(tester, 'Ämter');
    await _shot(tester, key, 'desktop_25_aemter_heute');
    await go(tester, 'Belohnungen');
    await _shot(tester, key, 'desktop_26_belohnungen');
    await go(tester, 'Konto');
    await go(tester, 'Lena');
    await _shot(tester, key, 'desktop_27_konto');
    await go(tester, 'Medizin');
    await _shot(tester, key, 'desktop_28_medikamente');
    await go(tester, 'Einkauf');
    await _shot(tester, key, 'desktop_29_einkauf');
    await go(tester, 'Vorrat');
    await _shot(tester, key, 'desktop_30_vorrat');
    openKiosk(tester.element(find.byType(Scaffold).first));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'desktop_31_wandanzeige');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('chores phone', (tester) async {
    final key = await start(tester, phone);
    await tester.tap(find.byTooltip('Mehr'));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_10_mehr');
    await tester.tap(find.text('Ämter').last);
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_10_aemter');
    await go(tester, 'Routinen');
    await go(tester, 'Morgenroutine');
    await _shot(tester, key, 'phone_11_routine');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('poll phone', (tester) async {
    final key = await start(tester, phone);
    await tester.tap(find.byTooltip('Chat').last);
    await tester.pumpAndSettle();
    await go(tester, 'Familie');
    await _shot(tester, key, 'phone_12_umfrage');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('phone dark', (tester) async {
    final key = await start(tester, phone, brightness: Brightness.dark);
    await _shot(tester, key, 'phone_4_start_dunkel');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('desktop dark', (tester) async {
    final key = await start(tester, desktop, brightness: Brightness.dark);
    await _shot(tester, key, 'desktop_40_start_dunkel');
    await go(tester, 'Chat');
    await _shot(tester, key, 'desktop_41_chat_dunkel');
    await go(tester, 'Ämter');
    await _shot(tester, key, 'desktop_42_aemter_dunkel');
    await go(tester, 'Kinder');
    await go(tester, 'Mia');
    await _shot(tester, key, 'desktop_43_kind_dunkel');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('wide dark', (tester) async {
    final key = await start(
      tester,
      const Size(1920, 1000),
      brightness: Brightness.dark,
    );
    await _shot(tester, key, 'desktop_44_start_breit_dunkel');
    await tester.tap(find.textContaining('Wetter').first);
    await tester.pumpAndSettle();
    await _shot(tester, key, 'desktop_45_wetter_details');
    await tester.pump(const Duration(seconds: 1));
  });

  // iPad Air 11": status bar and home indicator as on the device.
  Future<GlobalKey> ipad(WidgetTester tester, Size size) {
    tester.view.padding = const FakeViewPadding(top: 48, bottom: 40);
    tester.view.viewPadding = const FakeViewPadding(top: 48, bottom: 40);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    return start(tester, size);
  }

  testWidgets('ipad', (tester) async {
    for (final (name, size) in [
      ('hoch', const Size(820, 1180)),
      ('quer', const Size(1180, 820)),
    ]) {
      final key = await ipad(tester, size);
      await _shot(tester, key, 'ipad_1_start_$name');
      await tester.tap(find.textContaining('Wetter').first);
      await tester.pumpAndSettle();
      await _shot(tester, key, 'ipad_2_wetter_$name');
      await tester.tapAt(const Offset(10, 300));
      await tester.pumpAndSettle();
      await go(tester, 'Aufgaben');
      await _shot(tester, key, 'ipad_3_aufgaben_$name');
      await go(tester, 'Chat');
      await _shot(tester, key, 'ipad_4_chat_$name');
      await go(tester, 'Einstellungen');
      await _shot(tester, key, 'ipad_5_einstellungen_$name');
    }
    debugDefaultTargetPlatformOverride = null;
    await tester.pump(const Duration(seconds: 1));
  });

  // App Store screenshots in the sizes Apple asks for, only with
  // FAMIO_STORE=1: iPhone with Dynamic Island 402 × 874 pt at 3x
  // (1206 × 2622 px), iPad 13" 1032 × 1376 pt at 2x (2064 × 2752 px),
  // Mac 1440 × 900 pt at 2x (2880 × 1800 px).
  final noStore = !Platform.environment.containsKey('FAMIO_STORE');
  Future<GlobalKey> device(
    WidgetTester tester,
    Size size, {
    required double ratio,
    required double top,
    required double bottom,
  }) {
    final padding = FakeViewPadding(top: top * ratio, bottom: bottom * ratio);
    tester.view.padding = padding;
    tester.view.viewPadding = padding;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    return start(tester, size, ratio: ratio);
  }

  Future<void> more(WidgetTester tester, String label) async {
    await tester.tap(find.byIcon(AppIcons.dotsThreeCircle));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  // iPhone with Dynamic Island in both sizes App Store Connect offers:
  // 402 × 874 pt (1206 × 2622 px) and 440 × 956 pt (1320 × 2868 px).
  Future<void> iphone(WidgetTester tester, Size size, String prefix) async {
    Future<GlobalKey> fresh() =>
        device(tester, size, ratio: 3, top: 62, bottom: 34);
    var key = await fresh();
    await _shot(tester, key, '${prefix}_01_start');
    await go(tester, 'Kalender');
    await _shot(tester, key, '${prefix}_02_kalender');
    await go(tester, 'Aufgaben');
    await _shot(tester, key, '${prefix}_03_aufgaben');
    await go(tester, 'Einkauf');
    await _shot(tester, key, '${prefix}_04_einkauf');
    await tester.tap(find.byTooltip('Chat').first);
    await tester.pumpAndSettle();
    await go(tester, 'Familie');
    await _shot(tester, key, '${prefix}_05_chat');
    key = await fresh();
    await more(tester, 'Kinder');
    await go(tester, 'Emil');
    await _shot(tester, key, '${prefix}_06_kinder_protokoll');
    key = await fresh();
    await more(tester, 'Essen');
    await _shot(tester, key, '${prefix}_07_essen');
    key = await fresh();
    await more(tester, 'Finanzen');
    await _shot(tester, key, '${prefix}_08_finanzen');
    debugDefaultTargetPlatformOverride = null;
    await tester.pump(const Duration(seconds: 2));
  }

  testWidgets(
    'store iphone',
    (tester) => iphone(tester, const Size(402, 874), 'iphone'),
    skip: noStore,
  );

  testWidgets(
    'store iphone large',
    (tester) => iphone(tester, const Size(440, 956), 'iphone_large'),
    skip: noStore,
  );

  testWidgets('store ipad', (tester) async {
    Future<GlobalKey> fresh() =>
        device(tester, const Size(1032, 1376), ratio: 2, top: 24, bottom: 20);
    var key = await fresh();
    await _shot(tester, key, 'ipad_01_start');
    await go(tester, 'Kalender');
    await _shot(tester, key, 'ipad_02_kalender');
    await go(tester, 'Aufgaben');
    await _shot(tester, key, 'ipad_03_aufgaben');
    await go(tester, 'Chat');
    await _shot(tester, key, 'ipad_04_chat');
    await go(tester, 'Kinder');
    await go(tester, 'Emil');
    await _shot(tester, key, 'ipad_05_kinder');
    await go(tester, 'Essen');
    await _shot(tester, key, 'ipad_06_essen');
    key = await fresh();
    openKiosk(tester.element(find.byType(Scaffold).first));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'ipad_07_wandanzeige');
    debugDefaultTargetPlatformOverride = null;
    await tester.pump(const Duration(seconds: 2));
  }, skip: noStore);

  // Mac App Store: 1440 × 900 pt at 2x (2880 × 1800 px), the store build
  // on macOS (no hints at other platforms, #633).
  testWidgets('store mac', (tester) async {
    Future<GlobalKey> fresh() {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      // ignore: invalid_use_of_visible_for_testing_member
      AppEnv.debugStoreBuild = true;
      return start(tester, const Size(1440, 900), ratio: 2);
    }

    // ignore: invalid_use_of_visible_for_testing_member
    addTearDown(() => AppEnv.debugStoreBuild = null);
    var key = await fresh();
    await _shot(tester, key, 'mac_01_start');
    await go(tester, 'Kalender');
    await _shot(tester, key, 'mac_02_kalender');
    await go(tester, 'Aufgaben');
    await _shot(tester, key, 'mac_03_aufgaben');
    await go(tester, 'Chat');
    await _shot(tester, key, 'mac_04_chat');
    await go(tester, 'Kinder');
    await go(tester, 'Emil');
    await _shot(tester, key, 'mac_05_kinder');
    await go(tester, 'Essen');
    await _shot(tester, key, 'mac_06_essen');
    key = await fresh();
    openKiosk(tester.element(find.byType(Scaffold).first));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'mac_07_wandanzeige');
    debugDefaultTargetPlatformOverride = null;
    await tester.pump(const Duration(seconds: 2));
  }, skip: noStore);

  testWidgets('kiosk by person', (tester) async {
    final key = await start(tester, const Size(1366, 1024));
    await tester.tap(find.byTooltip('Wandanzeige').first);
    await tester.pumpAndSettle();
    await _shot(tester, key, 'desktop_46_wandanzeige_themen');
    await tester.tap(find.byTooltip('Nach Personen anzeigen'));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'desktop_47_wandanzeige_personen');
    await tester.tap(find.byTooltip('Nach Themen anzeigen'));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('security phone', (tester) async {
    final key = await start(tester, phone);
    await tester.tap(find.byTooltip('Mehr'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einstellungen').last);
    await tester.pumpAndSettle();
    await go(tester, 'Anmeldung & Sicherheit');
    await _shot(tester, key, 'phone_13_sicherheit');
    await go(tester, 'Einrichten');
    await _shot(tester, key, 'phone_14_zwei_faktor_einrichten');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('hidden areas phone', (tester) async {
    final key = await start(
      tester,
      phone,
      hiddenModules: ['budget', 'meals', 'chores'],
    );
    await _shot(tester, key, 'phone_16_bereiche_start');
    await tester.tap(find.byTooltip('Mehr'));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_17_bereiche_mehr');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('push phone', (tester) async {
    final key = await start(tester, phone);
    await tester.tap(find.byTooltip('Mehr'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einstellungen').last);
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text('Push-Benachrichtigungen'),
      find.byType(ListView).first,
      const Offset(0, -200),
    );
    await go(tester, 'Push-Benachrichtigungen');
    await _shot(tester, key, 'phone_15_push');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('admin add member', (tester) async {
    final key = await start(tester, desktop);
    await go(tester, 'Einstellungen');
    await go(tester, 'Server-Verwaltung');
    await go(tester, 'Mitglied hinzufügen');
    // Invite or create directly.
    await go(tester, 'Direkt anlegen');
    await tester.enterText(find.byType(TextField).first, 'Jürgen Müller');
    await tester.pumpAndSettle();
    expect(find.text('juergen.mueller'), findsOneWidget);
    await _shot(tester, key, 'desktop_25_mitglied_vorschlag');
    await tester.enterText(find.byType(TextField).at(1), 'jürgen');
    await tester.pumpAndSettle();
    await _shot(tester, key, 'desktop_26_mitglied_ungueltig');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('sso admin', (tester) async {
    final key = await start(tester, desktop);
    await go(tester, 'Einstellungen');
    await go(tester, 'Server-Verwaltung');
    await tester.tap(find.text('Einstellungen').last);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -500));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'desktop_32_anmeldung');
    // The first "Einrichten" is single sign-on (Paperless-ngx follows).
    await tester.tap(find.widgetWithText(TextButton, 'Einrichten').first);
    await tester.pumpAndSettle();
    await _shot(tester, key, 'desktop_33_sso');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('care setup phone', (tester) async {
    final key = await start(tester, phone);
    await tester.tap(find.byTooltip('Mehr'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einstellungen').last);
    await tester.pumpAndSettle();
    await go(tester, 'Server-Verwaltung');
    await go(tester, 'Mitglied hinzufügen');
    await go(tester, 'Betreuung einrichten');
    await tester.enterText(find.byType(TextField).first, 'Ute');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    for (final chip in [
      find.widgetWithText(ChoiceChip, 'Oma'),
      find.widgetWithText(FilterChip, 'Lena'),
    ]) {
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
    }
    await tester.scrollUntilVisible(
      find.text('Gesundheitsdaten', findRichText: true).evaluate().isEmpty
          ? find.textContaining('Notfallinfos')
          : find.textContaining('Gesundheitsdaten'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_40_betreuung_einrichten');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('care home phone', (tester) async {
    final key = await start(tester, phone, asCarer: true);
    await _shot(tester, key, 'phone_41_betreuung_start');
    final list = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Kita abholen'),
      200,
      scrollable: list,
    );
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_42_betreuung_termine');
    await tester.scrollUntilVisible(
      find.text('Salbutamol · Mia'),
      200,
      scrollable: list,
    );
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_43_betreuung_medikamente');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('login', (tester) async {
    final key = await start(tester, phone, signedIn: false);
    await _shot(tester, key, 'phone_0_login');
  });

  // Famio without a server (#635): what it is, before it starts.
  testWidgets('local start phone', (tester) async {
    final key = await start(tester, phone, signedIn: false);
    await tester.ensureVisible(find.text('Ohne Server starten'));
    await tester.tap(find.text('Ohne Server starten'));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_0b_ohne_server');
  });

  // Its automatic backup (#711): set up, on, and when it does not get on.
  testWidgets('local backup phone', (tester) async {
    final dir = Directory.systemTemp.createTempSync('famio_render_');
    // ignore: invalid_use_of_visible_for_testing_member
    AppState.debugSupportDir = dir.path;
    addTearDown(() {
      // ignore: invalid_use_of_visible_for_testing_member
      AppState.debugSupportDir = null;
      dir.deleteSync(recursive: true);
    });
    final key = await start(tester, phone, signedIn: false);
    final state = AppScope.read(
      tester.element(find.text('Ohne Server starten')),
    );
    await tester.runAsync(() => state.startLocal(displayName: 'Marie'));
    // ignore: invalid_use_of_visible_for_testing_member
    addTearDown(state.debugClose);
    await tester.pumpAndSettle();
    Future<void> backupPage() async {
      Navigator.of(
        tester.element(find.byType(LocalBackupBanner)),
      ).push(MaterialPageRoute<void>(builder: (_) => const LocalDataScreen()));
      await tester.pumpAndSettle();
    }

    await backupPage();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_0e_sicherung_einrichten');
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    final last = DateTime.now().subtract(const Duration(days: 16));
    await prefs.setBool('local.autoBackup.enabled', true);
    await prefs.setString('local.autoBackup.folderName', 'Sicherungen');
    await prefs.setInt('local.autoBackup.last', last.millisecondsSinceEpoch);
    await state.markLocalBackupSaved();
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_0f_sicherung_an');
    await prefs.setString('local.autoBackup.problem', 'folder');
    await prefs.setInt(AppState.localBackupKey, last.millisecondsSinceEpoch);
    await state.setKioskPhotos(true);
    Navigator.of(tester.element(find.byType(LocalDataScreen))).pop();
    await tester.pumpAndSettle();
    await _shot(tester, key, 'phone_0g_sicherung_hinweis');
    await backupPage();
    await _shot(tester, key, 'phone_0h_sicherung_problem');
  });

  // What Famio without a server left on this device, or should have (#641).
  for (final here in const [true, false]) {
    testWidgets('login local data ${here ? 'left' : 'missing'}', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('famio_render_');
      // ignore: invalid_use_of_visible_for_testing_member
      AppState.debugSupportDir = dir.path;
      addTearDown(() {
        // ignore: invalid_use_of_visible_for_testing_member
        AppState.debugSupportDir = null;
        dir.deleteSync(recursive: true);
      });
      const id = 'local-00000000-0000-4000-8000-000000000000';
      if (here) File('${dir.path}/famio_$id.db').createSync();
      final key = await start(
        tester,
        phone,
        signedIn: false,
        preferences: {
          AppState.localProfileKey:
              '{"id":"$id","username":"marie","displayName":"Marie"}',
          // Set up without the data: Famio would start with it.
          if (!here) AppState.localModeKey: true,
        },
      );
      await tester.ensureVisible(find.text('Sicherung wiederherstellen'));
      await tester.pumpAndSettle();
      await _shot(
        tester,
        key,
        here ? 'phone_0c_daten_da' : 'phone_0d_daten_fehlen',
      );
    });
  }
}

/// The tour: its first step and the emergency button, then closed.
Future<void> _tour(WidgetTester tester, GlobalKey key, String device) async {
  startTourFromShell(tester.element(find.byType(Scaffold).first));
  await tester.pumpAndSettle();
  await _shot(tester, key, '${device}_1a_tour');
  while (find.text('Notfallknopf').evaluate().isEmpty &&
      find.text('Weiter').evaluate().isNotEmpty) {
    await tester.tap(find.text('Weiter'));
    await tester.pumpAndSettle();
  }
  await _shot(tester, key, '${device}_1b_tour_notruf');
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
}
