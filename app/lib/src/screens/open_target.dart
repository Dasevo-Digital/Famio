import 'dart:async';

import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/family_data.dart';
import '../data/family_extras.dart';
import '../design/palette.dart';
import '../security/app_lock.dart';
import 'calendar_screen.dart';
import 'chat_screens.dart';
import 'chores_screens.dart';
import 'deadlines_screen.dart';
import 'deferred_sections.dart';
import 'home_shell.dart';
import 'loans_screen.dart';
import 'pantry_screens.dart';
import 'push_settings_screen.dart';
import 'settings_screen.dart';
import 'shopping_screens.dart';
import 'shown_notices_sheet.dart';
import 'tasks_screen.dart';
import 'waste_screen.dart';
import '../l10n.dart';
import '../widgets/app_update_banner.dart';
import '../widgets/unsaved_input.dart';

/// Opens what a tapped notification is about (#385): its section, there
/// the task or appointment, the chat, the child or the page. What no
/// longer exists or is not for this member opens only its section, or
/// nothing where the section is not theirs (a guest, a section switched
/// off). With the app lock on, it waits until the person has unlocked.
/// Pages with unsaved input in that section close only once the person
/// agrees (#658); an emergency closes none and never waits for that.
/// [go] switches to a section and leaves its pages, [navigatorOf] gives its
/// page stack.
Future<void> openNoticeTarget(
  BuildContext context,
  NoticeTarget target, {
  required void Function(FamioSection section) go,
  required NavigatorState? Function(FamioSection section) navigatorOf,
}) async {
  final state = AppScope.read(context);
  final engine = state.engine;
  if (engine == null) return;
  bool active() => context.mounted && identical(state.engine, engine);
  bool visible(FamioSection section) =>
      active() &&
      state.me != null &&
      sectionsOf(engine, state.hiddenModules).contains(section);
  await _unlocked(state.lock);
  if (!active()) return;

  CalendarEvent? event() =>
      engine.event(target.id) ??
      engine.externalEvents.where((e) => e.id == target.id).firstOrNull;
  bool chat() =>
      target.id == ChatIds.family ||
      engine.members.any(
        (m) => ChatIds.direct(engine.memberId, m.id) == target.id,
      );

  final section = switch (target.kind) {
    NoticeTarget.taskKind => FamioSection.tasks,
    NoticeTarget.eventKind => FamioSection.calendar,
    NoticeTarget.chatKind => FamioSection.chat,
    NoticeTarget.childKind || NoticeTarget.pregnancyKind => FamioSection.kids,
    NoticeTarget.routineKind => FamioSection.chores,
    NoticeTarget.listKind => FamioSection.shopping,
    _ => null,
  };
  if (section != null && !visible(section)) return;
  await _waitForFirstSync(
    state,
    engine,
    () => switch (target.kind) {
      NoticeTarget.taskKind =>
        engine.record(Collections.tasks, target.id) != null,
      NoticeTarget.eventKind => event() != null,
      NoticeTarget.chatKind => chat(),
      NoticeTarget.childKind ||
      NoticeTarget.timetableKind => engine.child(target.id) != null,
      NoticeTarget.routineKind =>
        engine.record(Collections.routines, target.id) != null,
      NoticeTarget.listKind => engine.shoppingList(target.id) != null,
      NoticeTarget.pregnancyKind => engine.pregnancy(target.id) != null,
      NoticeTarget.sosKind =>
        engine.record(Collections.sosAlerts, target.id) != null,
      _ => true,
    },
  );
  if (!active()) return;
  await _unlocked(state.lock);
  if (!context.mounted || !identical(state.engine, engine)) return;

  /// The section [s] on screen at its start page (or at a page that
  /// [stays]); null when it is not this member's, or when what is entered
  /// there is to be kept: then nothing moves.
  Future<NavigatorState?> at(
    FamioSection s, {
    bool Function(Route<Object?> route)? stays,
  }) async {
    if (!visible(s)) return null;
    bool stop(Route<Object?> r) => r.isFirst || (stays?.call(r) ?? false);
    if (navigatorOf(s) case final open?) {
      final may = await mayCloseInput(
        context,
        open,
        place: s.title(context),
        stays: stays,
      );
      if (!may || !visible(s)) return null;
      open.popUntil(stop);
    }
    go(s);
    await WidgetsBinding.instance.endOfFrame;
    if (!visible(s)) return null;
    final navigator = navigatorOf(s);
    navigator?.popUntil(stop);
    return navigator != null && navigator.mounted ? navigator : null;
  }

  Future<void> push(NavigatorState navigator, Widget page) =>
      navigator.push(MaterialPageRoute<void>(builder: (_) => page));

  switch (target.kind) {
    case NoticeTarget.taskKind:
      final page = (await at(FamioSection.tasks))?.context;
      if (page != null && page.mounted) {
        final task = engine.tasks.where((t) => t.id == target.id).firstOrNull;
        if (task != null) await showTaskEditor(page, task: task);
      }
    case NoticeTarget.eventKind:
      final page = (await at(FamioSection.calendar))?.context;
      if (page == null || !page.mounted) return;
      final appointment = event();
      if (appointment != null) {
        final occurrence = _occurrence(appointment, target.at);
        CalendarScreen.requestedDay.value = occurrence.start;
        await showCalendarOccurrence(page, engine, occurrence);
      }
    case NoticeTarget.dayKind:
      if (await at(FamioSection.calendar) != null) {
        CalendarScreen.requestedDay.value = target.at;
      }
    case NoticeTarget.chatKind:
      // Open already: it stays, with what is being written in it.
      Route<Object?>? open;
      if (navigatorOf(FamioSection.chat) case final navigator?) {
        open = ChatScreen.openIn(navigator, target.id);
      }
      final navigator = await at(
        FamioSection.chat,
        stays: (r) => identical(r, open),
      );
      if (navigator != null && open == null && chat()) {
        await push(
          navigator,
          ChatScreen(chatId: target.id, title: chatTitle(engine, target.id)),
        );
      }
    case NoticeTarget.timetableKind when visible(FamioSection.timetable):
      if (engine.child(target.id) == null) break;
      requestedTimetable.value = target.id;
      if (await at(FamioSection.timetable) == null) {
        requestedTimetable.value = null;
      }
    case NoticeTarget.childKind || NoticeTarget.timetableKind:
      // Without the timetable area: the same on the child's page.
      final navigator = await at(FamioSection.kids);
      if (navigator != null && engine.child(target.id) != null) {
        await push(
          navigator,
          childPage(
            target.id,
            timetable: target.kind == NoticeTarget.timetableKind,
          ),
        );
      }
    case NoticeTarget.routineKind:
      final navigator = await at(FamioSection.chores);
      final routine = engine.routines
          .where((r) => r.id == target.id)
          .firstOrNull;
      if (navigator != null && routine != null) {
        await push(
          navigator,
          RoutineRunScreen(
            routineId: target.id,
            // Without a server this device reminds of the others' too.
            memberId: engine.local
                ? routine.memberId ?? engine.memberId
                : engine.memberId,
          ),
        );
      }
    case NoticeTarget.listKind:
      final navigator = await at(FamioSection.shopping);
      if (navigator != null && engine.shoppingList(target.id) != null) {
        await push(navigator, ShoppingListScreen(listId: target.id));
      }
    case NoticeTarget.pregnancyKind:
      final navigator = await at(FamioSection.kids);
      if (navigator != null && engine.pregnancy(target.id) != null) {
        await push(navigator, pregnancyPage(target.id));
      }
    case NoticeTarget.sosKind:
      // Above everything, as when opened from the banner.
      if (engine.record(Collections.sosAlerts, target.id) != null) {
        await Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute<void>(builder: (_) => sosAlertPage(target.id)),
        );
      }
    case NoticeTarget.sectionKind:
      final section = FamioSection.values
          .where((s) => s.name == target.id)
          .firstOrNull;
      if (section != null) await at(section);
    case NoticeTarget.pageKind:
      if (target.id == NoticeTarget.shown) {
        // The bundle of several notifications (#667): one of them.
        final one = await chooseShownNotice(context);
        if (one == null || one == target || !context.mounted || !active()) {
          return;
        }
        return openNoticeTarget(context, one, go: go, navigatorOf: navigatorOf);
      }
      if (target.id == NoticeTarget.update) {
        // "Famio … ist da": straight to the search and the install (#622),
        // over the settings, where "Nach Updates suchen" stays.
        final navigator = await at(FamioSection.settings);
        final over = navigator?.context ?? context;
        if (over.mounted) await checkForAppUpdate(over);
        return;
      }
      final (section, page) = switch (target.id) {
        NoticeTarget.deadlines => (
          FamioSection.home,
          const DeadlinesScreen() as Widget,
        ),
        NoticeTarget.loans => (FamioSection.home, const LoansScreen()),
        NoticeTarget.waste => (FamioSection.home, const WasteScreen()),
        NoticeTarget.subscriptions => (
          FamioSection.budget,
          subscriptionsPage(),
        ),
        NoticeTarget.pantry => (FamioSection.shopping, const PantryScreen()),
        NoticeTarget.absences => (FamioSection.chores, absencesPage()),
        NoticeTarget.notifications => (
          FamioSection.settings,
          const PushSettingsScreen(),
        ),
        NoticeTarget.devices => (
          FamioSection.settings,
          const MyDevicesScreen(),
        ),
        _ => (null, null),
      };
      if (section == null || page == null) return;
      final navigator = await at(section);
      if (navigator != null) await push(navigator, page);
  }
}

/// A fresh session can already display the shell while its first pull runs.
/// Stop waiting when it completes, goes offline, the session changes or the
/// time limit expires. Local targets can open as soon as they arrive.
Future<void> _waitForFirstSync(
  AppState state,
  SyncEngine engine,
  bool Function() available,
) async {
  bool done() {
    final status = engine.status;
    // Without a server (#635) nothing more is coming.
    return !identical(state.engine, engine) ||
        engine.local ||
        status.lastSync != null ||
        status.state == SyncState.offline ||
        status.state == SyncState.unauthorized ||
        available();
  }

  if (done()) return;
  final ready = Completer<void>();
  void finish() {
    if (!ready.isCompleted) ready.complete();
  }

  void check() {
    if (done()) finish();
  }

  final changes = engine.changes.listen((_) => check(), onDone: finish);
  final statuses = engine.statusChanges.listen((_) => check());
  state.addListener(check);
  final timeout = Timer(const Duration(seconds: 8), finish);
  try {
    await ready.future;
  } finally {
    timeout.cancel();
    state.removeListener(check);
    unawaited(changes.cancel());
    unawaited(statuses.cancel());
  }
}

/// The date [at] of [event], else its next one (or its first, when it is
/// over).
Occurrence _occurrence(CalendarEvent event, DateTime? at) {
  if (at != null) {
    final found = event
        .occurrencesBetween(
          at.subtract(const Duration(minutes: 1)),
          at.add(const Duration(minutes: 1)),
        )
        .where((o) => o.start.isAtSameMomentAs(at))
        .firstOrNull;
    if (found != null) return found;
  }
  final now = DateTime.now();
  return event
          .occurrencesBetween(now, now.add(const Duration(days: 400)))
          .firstOrNull ??
      Occurrence(event, event.start, event.end);
}

/// Returns once the app lock (if on) no longer covers the app.
Future<void> _unlocked(AppLock lock) {
  if (!lock.locked && !lock.covered) return Future.value();
  final done = Completer<void>();
  void check() {
    if (!lock.locked && !lock.covered && !done.isCompleted) {
      lock.removeListener(check);
      done.complete();
    }
  }

  lock.addListener(check);
  return done.future;
}
