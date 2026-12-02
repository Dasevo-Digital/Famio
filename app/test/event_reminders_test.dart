import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/data/edit_merge.dart';
import 'package:famio/src/data/family_data.dart';
import 'package:famio/src/data/reminder_targets.dart';
import 'package:famio/src/reminders/reminder_service.dart';
import 'package:famio/src/screens/event_editor.dart';
import 'package:famio/src/widgets/event_reminders.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _members = '[{"id":"m1","username":"mama","displayName":"Mama"}]';

/// The app's own fonts: what phones show, not the test font.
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
  await load('Lucide', ['assets/fonts/Lucide.ttf']);
  await load('MaterialIcons', ['fonts/MaterialIcons-Regular.otf']);
}

/// Several reminders per appointment (#345): planned one by one, taken
/// back one by one, chosen in the editor.
void main() {
  setUpAll(() async {
    await initializeDateFormatting('de');
    await _loadFonts();
  });

  group('planning on Android', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
    const native = MethodChannel('famio/reminders');

    /// What Famio's encrypted store keeps: title per id.
    late Map<int, String> stored;
    late List<int> scheduled;
    late List<int> cancelled;

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      SharedPreferences.setMockInitialValues({'reminders.native': true});
      stored = {};
      scheduled = [];
      cancelled = [];
      messenger.setMockMethodCallHandler(plugin, (call) async {
        return switch (call.method) {
          'pendingNotificationRequests' || 'getActiveNotifications' => [],
          _ => true,
        };
      });
      messenger.setMockMethodCallHandler(native, (call) async {
        final args = (call.arguments as Map?) ?? const {};
        switch (call.method) {
          case 'schedule':
            scheduled.add(args['id'] as int);
            stored[args['id'] as int] = args['title'] as String;
            return true;
          case 'cancel':
            cancelled.add(args['id'] as int);
            stored.remove(args['id']);
            return null;
        }
        return null;
      });
    });
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(plugin, null);
      messenger.setMockMethodCallHandler(native, null);
    });

    test('two reminders are two notifications; taking one away cancels '
        'only that one', () async {
      final prefs = await SharedPreferences.getInstance();
      final reminders = (await ReminderService.create(prefs))!;
      final engine = SyncEngine(
        store: LocalStore.open(':memory:')..setMeta('members', _members),
        api: FamioApiClient('localhost:1'),
        memberId: 'm1',
      );
      final start = DateTime.now().add(const Duration(hours: 5));
      final event = CalendarEvent(
        id: 'zahn',
        title: 'Zahnarzt',
        start: start,
        end: start.add(const Duration(hours: 1)),
        reminders: const [120, 60],
      );
      engine.saveEvent(event);
      reminders.attach(engine);
      await Future<void>.delayed(const Duration(milliseconds: 200));

      final occurrence = Occurrence(event, event.start, event.end);
      int id(int minutes) => DueReminder(
        key: eventReminderKey(occurrence, minutes),
        at: start,
        title: '',
      ).notificationId;
      expect(stored, {id(120): 'Zahnarzt', id(60): 'Zahnarzt'});
      expect(id(120), isNot(id(60)));

      // Planned again unchanged: nothing is touched.
      scheduled.clear();
      reminders.refresh();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(scheduled, isEmpty);
      expect(cancelled, isEmpty);

      engine.saveEvent(event.copyWith(reminders: const [60]), opened: event);
      reminders.refresh();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(cancelled, [id(120)]);
      expect(scheduled, isEmpty, reason: 'the hour before stays planned');
      expect(stored.keys, [id(60)]);

      // Tapped, each opens the appointment on its day.
      final due = upcomingReminders(
        events: engine.events,
        tasks: const [],
        memberId: 'm1',
        from: DateTime.now(),
        to: DateTime.now().add(const Duration(days: 1)),
      );
      final target = reminderTarget(due.single, engine)!;
      expect(target.kind, NoticeTarget.eventKind);
      expect(target.id, 'zahn');
      expect(target.at, occurrence.start);
      reminders.detach();
    });
  });

  test('reminders that are no preset read as what they are', () {
    expect(eventReminderLabel(60, allDay: false), '1 Stunde vorher');
    expect(eventReminderLabel(90, allDay: false), '90 Minuten vorher');
    expect(eventReminderLabel(180, allDay: false), '3 Stunden vorher');
    expect(eventReminderLabel(2880, allDay: false), '2 Tage vorher');
    expect(eventReminderLabel(-10, allDay: false), '10 Minuten nach Beginn');
    // All day: before midnight of the day.
    expect(eventReminderLabel(-480, allDay: true), 'Am Tag um 8:00');
    expect(eventReminderLabel(-600, allDay: true), 'Am Tag um 10:00');
    expect(eventReminderLabel(1440 - 1200, allDay: true), 'Am Vortag um 20:00');
    expect(
      eventReminderLabel(2 * 1440 - 1200, allDay: true),
      '2 Tage vorher um 20:00',
    );
  });

  test('reminders merge as one set, with the single field of older '
      'apps', () {
    Map<String, Object?> data(List<int> values) => {
      'title': 'Zahnarzt',
      'reminderMinutes': values.firstOrNull,
      'reminders': values,
    };
    // Here the day before was taken away, meanwhile two days before was
    // added on another device: both stay.
    final merged = mergeEdit(
      opened: data([1440, 60]),
      edited: data([60]),
      current: data([2880, 1440, 60]),
    );
    expect(merged['reminders'], [2880, 60]);
    expect(merged['reminderMinutes'], 2880);
    // An older app changed the single reminder meanwhile: it counts as the
    // list there is now.
    final older = mergeEdit(
      opened: data([1440, 60]),
      edited: data([1440, 60, 15]),
      current: {'title': 'Zahnarzt', 'reminderMinutes': 30},
    );
    expect(older['reminders'], [30, 15]);
    expect(older['reminderMinutes'], 30);
    // Unchanged here: what is there now stays.
    final kept = mergeEdit(
      opened: data([60]),
      edited: {
        ...data([60]),
        'title': 'Zahnarzt Mia',
      },
      current: data([1440, 60]),
    );
    expect(kept['reminders'], [1440, 60]);
    expect(kept['title'], 'Zahnarzt Mia');
  });

  group('editor', () {
    late SyncEngine engine;

    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844) * 2;
      tester.view.devicePixelRatio = 2;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      SharedPreferences.setMockInitialValues({
        'tour.offered': true,
        'tips.off': true,
      });
      FlutterSecureStorage.setMockInitialValues({});
      final state = AppState();
      await state.init();
      engine = SyncEngine(
        store: LocalStore.open(':memory:')..setMeta('members', _members),
        api: FamioApiClient('localhost:1'),
        memberId: 'm1',
      );
      state
        ..me = engine.members.single
        ..engine = engine;
      await tester.pumpWidget(FamioApp(state: state));
      await tester.pumpAndSettle();
      final start = DateTime.now().add(const Duration(days: 3));
      final event = CalendarEvent(
        id: 'zahn',
        title: 'Zahnarzt',
        start: start,
        end: start.add(const Duration(hours: 1)),
        reminders: const [15],
      );
      engine.saveEvent(event);
      showEventEditor(
        tester.element(find.byType(Scaffold).last),
        occurrence: Occurrence(event, event.start, event.end),
      );
      await tester.pumpAndSettle();
    }

    Future<void> scrollTo(WidgetTester tester, Finder finder) async {
      await tester.scrollUntilVisible(
        finder,
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
    }

    Future<void> add(WidgetTester tester, String choice) async {
      await scrollTo(tester, find.text('Erinnerung hinzufügen'));
      await tester.tap(find.text('Erinnerung hinzufügen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(choice).last);
      await tester.pumpAndSettle();
    }

    List<String> shown(WidgetTester tester) => [
      for (final e in find.byType(ListTile).evaluate())
        if ((e.widget as ListTile).trailing case final IconButton b
            when b.tooltip == 'Erinnerung entfernen')
          ((e.widget as ListTile).title! as Text).data!,
    ];

    testWidgets('adds and removes reminders, also with large text on a '
        'phone', (tester) async {
      await open(tester);
      await scrollTo(tester, find.text('Erinnerungen'));
      expect(shown(tester), ['15 Minuten vorher']);

      // A preset: offered only while not chosen.
      await add(tester, '1 Tag vorher');
      expect(shown(tester), ['1 Tag vorher', '15 Minuten vorher']);
      await scrollTo(tester, find.text('Erinnerung hinzufügen'));
      await tester.tap(find.text('Erinnerung hinzufügen'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(SimpleDialog),
          matching: find.text('1 Tag vorher'),
        ),
        findsNothing,
      );
      // A time of one's own: two hours.
      await tester.tap(find.text('Eigene Zeit …'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '2');
      await tester.tap(find.text('Stunden'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hinzufügen'));
      await tester.pumpAndSettle();
      expect(shown(tester), [
        '1 Tag vorher',
        '2 Stunden vorher',
        '15 Minuten vorher',
      ]);

      // Taken out again.
      await scrollTo(tester, find.text('15 Minuten vorher'));
      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, '15 Minuten vorher'),
          matching: find.byTooltip('Erinnerung entfernen'),
        ),
      );
      await tester.pumpAndSettle();
      expect(shown(tester), ['1 Tag vorher', '2 Stunden vorher']);

      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      final saved = engine.event('zahn')!;
      expect(saved.reminders, [1440, 120]);
      expect(
        engine.record(Collections.events, 'zahn')!.data,
        containsPair('reminderMinutes', 1440),
      );
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('at most five; none at all', (tester) async {
      await open(tester);
      for (final choice in [
        'Zum Beginn',
        '5 Minuten vorher',
        '30 Minuten vorher',
        '1 Stunde vorher',
      ]) {
        await add(tester, choice);
      }
      expect(shown(tester), hasLength(5));
      expect(find.text('Erinnerung hinzufügen'), findsNothing);
      expect(find.text('Höchstens 5 Erinnerungen'), findsOneWidget);

      for (var i = 0; i < 5; i++) {
        await scrollTo(tester, find.byTooltip('Erinnerung entfernen').first);
        await tester.tap(find.byTooltip('Erinnerung entfernen').first);
        await tester.pumpAndSettle();
      }
      expect(find.text('Keine Erinnerung'), findsOneWidget);
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      expect(engine.event('zahn')!.reminders, isEmpty);
      expect(
        engine.record(Collections.events, 'zahn')!.data['reminderMinutes'],
        isNull,
      );
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
