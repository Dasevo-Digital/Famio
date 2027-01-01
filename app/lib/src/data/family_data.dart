import 'package:clock/clock.dart';
import 'package:famio_client/famio_client.dart';

import 'birthdays.dart';
import 'edit_merge.dart';
import 'family_extras.dart';
import 'holidays.dart';
import '../l10n.dart';

/// What may be shown where others can read along (a wall display, a home
/// screen, a notification): a confidential appointment only says it is one.
extension PublicEvent on CalendarEvent {
  String get publicTitle => confidential ? tr.eventBusy : title;
}

/// Typed access to the generic records, one section per module.
///
/// What is read is parsed once per change of its collections (see
/// [SyncEngine.memo]): the lists handed out are copies of what is kept,
/// the objects in them are shared and must not be changed (#602).
extension FamilyData on SyncEngine {
  // --- family inbox ---------------------------------------------------------

  List<InboxItem> get inboxItems => parsed(
    Collections.inbox,
    'inbox newest first',
    InboxItem.fromRecord,
    sort: (a, b) =>
        (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)),
  ).toList();

  void saveInboxItem(InboxItem item) =>
      put(Collections.inbox, item.id, item.toData());

  void deleteInboxItem(String id) => delete(Collections.inbox, id);

  // --- tasks ----------------------------------------------------------------

  List<Task> get tasks =>
      parsed(Collections.tasks, 'tasks', Task.fromRecord).toList();

  /// [opened]: the task as the editor opened it; what changed on another
  /// device meanwhile stays (see [mergeEdit]).
  ///
  /// Keeps who created the task (see [Task.createdByKey]); the server sets
  /// it anyway, the app knows it before the next sync.
  void saveTask(Task task, {Task? opened}) =>
      put(Collections.tasks, task.id, taskData(task, opened: opened));

  /// What [saveTask] stores; also what the editor shows who will see (see
  /// `EntryVisibility`, as for the other entries below).
  Map<String, Object?> taskData(Task task, {Task? opened}) {
    final stored = record(Collections.tasks, task.id);
    final creator = stored == null ? memberId : stored.data[Task.createdByKey];
    return edited(Collections.tasks, task.id, {
      ...task.toData(),
      Task.createdByKey: ?creator,
      // Who is in the audience only as a substitute, also when the server
      // has taken them out again meanwhile.
      RecordVisibility.substitutesKey:
          ?stored?.data[RecordVisibility.substitutesKey],
    }, opened: opened?.toData());
  }

  void deleteTask(String id) => delete(Collections.tasks, id);

  // --- shopping -------------------------------------------------------------

  List<ShoppingList> get shoppingLists => parsed(
    Collections.shoppingLists,
    'shopping lists',
    ShoppingList.fromRecord,
    sort: (a, b) {
      final bySort = a.sort.compareTo(b.sort);
      return bySort != 0
          ? bySort
          : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    },
  ).toList();

  ShoppingList? shoppingList(String id) {
    final r = record(Collections.shoppingLists, id);
    return r == null ? null : ShoppingList.fromRecord(r);
  }

  List<ShoppingItem> shoppingItems(String listId) => [
    ...?memo('shopping items by list', const [Collections.shoppingItems], () {
      final byList = <String, List<ShoppingItem>>{};
      for (final r in records(Collections.shoppingItems)) {
        final item = ShoppingItem.fromRecord(r);
        (byList[item.listId] ??= []).add(item);
      }
      for (final items in byList.values) {
        items.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
      }
      return byList;
    })[listId],
  ];

  /// Which aisle the family put each article in, newest choice first
  /// ([shoppingKey] → category key). Shared, not to be changed.
  Map<String, String> get learnedShoppingCategories => memo(
    'learned shopping categories',
    const [Collections.shoppingItems, Collections.shoppingAisles],
    () {
      final rows = records(Collections.shoppingItems).toList()
        ..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
      final corrected =
          record(
            Collections.shoppingAisles,
            Collections.shoppingAislesId,
          )?.data ??
          const {};
      return Map<String, String>.unmodifiable({
        for (final r in rows)
          if (ShoppingItem.fromRecord(r) case final i
              when i.category.isNotEmpty &&
                  shoppingCategory(i.category) != null)
            shoppingKey(i.name): i.category,
        // Chosen by hand: wins, also after the items are gone.
        for (final e in corrected.entries)
          if (e.value is String && shoppingCategory(e.value as String) != null)
            e.key: e.value as String,
      });
    },
  );

  /// Remembers that [name] belongs in [category] for the whole family.
  void rememberShoppingCategory(String name, String category) {
    final key = shoppingKey(name);
    if (key.isEmpty) return;
    final current =
        record(
          Collections.shoppingAisles,
          Collections.shoppingAislesId,
        )?.data ??
        const {};
    if (current[key] == category) return;
    put(Collections.shoppingAisles, Collections.shoppingAislesId, {
      ...current,
      key: category,
    });
  }

  /// [item]'s aisle: as stored, else guessed (e.g. from Bring! or older
  /// versions).
  String shoppingCategoryOf(ShoppingItem item, [Map<String, String>? learned]) {
    if (shoppingCategory(item.category) != null) return item.category;
    final family = learnedShoppingCategories;
    if (learned != null && !identical(learned, family)) {
      return guessShoppingCategory(item.name, learned: learned);
    }
    // Guessed once per name while what the family taught stays the same:
    // a list groups all its open items by aisle on every change.
    final guesses = memo('shopping category guesses', const [
      Collections.shoppingItems,
      Collections.shoppingAisles,
    ], () => <String, String>{});
    return guesses[item.name] ??= guessShoppingCategory(
      item.name,
      learned: family,
    );
  }

  /// The pinboard: pinned first, then the newest.
  List<FamilyNote> get notes => parsed(
    Collections.notes,
    'notes pinned first',
    FamilyNote.fromRecord,
    sort: (a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return (b.updatedAt ?? DateTime(0)).compareTo(a.updatedAt ?? DateTime(0));
    },
  ).toList();

  void saveNote(FamilyNote note, {FamilyNote? opened}) =>
      put(Collections.notes, note.id, noteData(note, opened: opened));

  /// What [saveNote] stores.
  Map<String, Object?> noteData(FamilyNote note, {FamilyNote? opened}) =>
      edited(
        Collections.notes,
        note.id,
        note.toData(),
        opened: opened?.toData(),
      );

  void deleteNote(String id) => delete(Collections.notes, id);

  void saveShoppingList(ShoppingList list) =>
      put(Collections.shoppingLists, list.id, list.toData());

  void saveShoppingItem(ShoppingItem item) =>
      put(Collections.shoppingItems, item.id, item.toData());

  void deleteShoppingItem(String id) => delete(Collections.shoppingItems, id);

  /// Deletes the list together with its items; false (and nothing deleted)
  /// for members who may not delete lists. Guests may delete items but not
  /// the list: deleting the items first would leave the family an empty list
  /// (#537).
  bool deleteShoppingList(String id) {
    if (!mayWrite(Collections.shoppingLists)) return false;
    final items = shoppingItems(id);
    delete(Collections.shoppingLists, id);
    for (final item in items) {
      deleteShoppingItem(item.id);
    }
    return true;
  }

  // --- calendar -------------------------------------------------------------

  List<CalendarEvent> get events => _events.toList();

  /// Shared: converted into the family's zone once per change, not for
  /// each day the calendar draws.
  List<CalendarEvent> get _events => parsed(
    Collections.events,
    'events in $calendarKey',
    (r) => CalendarEvent.fromRecord(r).inTimeZone(familyTimeZone),
  );

  /// What a wall display may say about [e]: a confidential appointment or
  /// one only some members see (a private calendar, a restricted entry)
  /// only says it is one.
  String wallTitle(CalendarEvent e) {
    if (e.confidential) return tr.eventBusy;
    final record =
        this.record(Collections.events, e.id) ??
        this.record(Collections.externalEvents, e.id);
    return record?.visibleTo == null ? e.title : tr.eventBusy;
  }

  CalendarEvent? event(String id) {
    final r = record(Collections.events, id);
    return r == null
        ? null
        : CalendarEvent.fromRecord(r).inTimeZone(familyTimeZone);
  }

  /// Keeps who entered the appointment (see [CalendarEvent.createdByKey]);
  /// the server sets it anyway, the app knows it before the next sync.
  ///
  /// [opened]: the appointment as the editor opened it (see [mergeEdit]).
  ///
  /// [seriesId]: the series a single date is taken out of. One from a
  /// calendar only some see is not for the whole family either (#710).
  void saveEvent(
    CalendarEvent event, {
    CalendarEvent? opened,
    String? seriesId,
  }) => put(Collections.events, event.id, {
    ...eventData(event, opened: opened),
    if (seriesId != null)
      SyncRecord.visibilityKey: ?record(
        Collections.events,
        seriesId,
      )?.visibleTo,
  });

  /// What [saveEvent] stores.
  Map<String, Object?> eventData(CalendarEvent event, {CalendarEvent? opened}) {
    final stored = record(Collections.events, event.id);
    final creator = stored == null
        ? memberId
        : stored.data[CalendarEvent.createdByKey];
    return edited(Collections.events, event.id, {
      ...event.toData(),
      CalendarEvent.createdByKey: ?creator,
    }, opened: opened?.toData());
  }

  void deleteEvent(String id) => delete(Collections.events, id);

  /// Read-only events imported from subscribed calendars. Leftovers of a
  /// subscription deleted on this device are hidden until the server cleans
  /// them up.
  List<CalendarEvent> get externalEvents => _externalEvents.toList();

  List<CalendarEvent> get _externalEvents => memo(
    'external events in $calendarKey',
    const [Collections.externalEvents, Collections.calendarSubscriptions],
    () {
      final subscriptions = {for (final s in calendarSubscriptions) s.id};
      return List<CalendarEvent>.unmodifiable([
        for (final r in records(Collections.externalEvents))
          if (subscriptions.contains(r.data['sourceId']) ||
              isCalDavSource(r.data['sourceId'] as String?))
            CalendarEvent.fromRecord(r).inTimeZone(familyTimeZone),
      ]);
    },
  );

  List<CalendarSubscription> get calendarSubscriptions => parsed(
    Collections.calendarSubscriptions,
    'calendar subscriptions',
    CalendarSubscription.fromRecord,
    sort: (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
  ).toList();

  /// Read-only events of a two-way synced calendar (iCloud …) that Famio
  /// cannot edit without losing details.
  static bool isCalDavSource(String? sourceId) =>
      sourceId?.startsWith('caldav:') ?? false;

  CalendarSubscription? calendarSubscription(String? id) {
    final r = id == null ? null : record(Collections.calendarSubscriptions, id);
    return r == null ? null : CalendarSubscription.fromRecord(r);
  }

  SubscriptionStatus? subscriptionStatus(String id) {
    final r = record(Collections.calendarSyncStatus, id);
    return r == null ? null : SubscriptionStatus.fromRecord(r);
  }

  void saveCalendarSubscription(CalendarSubscription s) =>
      put(Collections.calendarSubscriptions, s.id, s.toData());

  /// The bins no longer look for pickups in it: Famio finds them by their
  /// titles again (#655).
  void deleteCalendarSubscription(String id) {
    delete(Collections.calendarSubscriptions, id);
    final waste = record(Collections.wasteSettings, WasteSettings.recordId);
    if (waste != null && waste.data['sourceId'] == id) {
      put(Collections.wasteSettings, waste.id, {
        ...waste.data,
        'sourceId': null,
      });
    }
  }

  /// "🚗 Papa bringt · Mama holt ab", or null without lifts.
  String? liftsLabel(CalendarEvent e) {
    final bring = member(e.bringerId)?.name;
    final pick = member(e.pickerId)?.name;
    if (bring == null && pick == null) return null;
    if (bring != null && bring == pick) {
      return tr.familyNameDropsOffPicks(bring);
    }
    return '🚗 ${[if (bring != null) tr.familyNameDropsOff(bring), if (pick != null) tr.familyNamePicksUp(pick)].join(' · ')}';
  }

  /// All occurrences (own and imported) overlapping `[from, to)`; all-day
  /// ones first per start.
  List<Occurrence> occurrences(DateTime from, DateTime to) =>
      [
        // Own and imported events are already in the family's zone.
        for (final e in _events) ...e.occurrencesBetween(from, to),
        for (final e in _externalEvents) ...e.occurrencesBetween(from, to),
        for (final e in [
          ...birthdayEvents(this),
          ...holidayEvents(calendar.local(from), calendar.local(to)),
        ])
          ...e.inTimeZone(familyTimeZone).occurrencesBetween(from, to),
      ]..sort((a, b) {
        final byStart = a.start.compareTo(b.start);
        if (byStart != 0) return byStart;
        if (a.event.allDay != b.event.allDay) return a.event.allDay ? -1 : 1;
        return a.event.title.compareTo(b.event.title);
      });

  /// Calendar-date ranges use family midnights; instant ranges above retain
  /// their exact meaning (e.g. a departure in the next thirty minutes).
  List<Occurrence> occurrencesForDays(DateTime from, DateTime to) =>
      occurrences(calendar.day(from), calendar.day(to));

  List<Occurrence> occurrencesOn(DateTime day) =>
      occurrences(calendar.day(day), calendar.addDays(day, 1));

  /// Events marked for a countdown with their next occurrence within a
  /// year, soonest first; one that is running (the holiday week) counts
  /// as 0 days.
  List<({Occurrence occurrence, int days})> countdowns(DateTime now) {
    final today = calendar.today(now);
    final result = <({Occurrence occurrence, int days})>[];
    for (final e in _events) {
      if (!e.countdown) continue;
      final next = e
          .occurrencesBetween(now, calendar.addDays(today, 366))
          .firstOrNull;
      if (next == null) continue;
      final day = DateTime.utc(
        next.start.year,
        next.start.month,
        next.start.day,
      );
      final days = day
          .difference(DateTime.utc(today.year, today.month, today.day))
          .inDays;
      result.add((occurrence: next, days: days < 0 ? 0 : days));
    }
    return result..sort((a, b) {
      final byDays = a.days.compareTo(b.days);
      return byDays != 0
          ? byDays
          : a.occurrence.start.compareTo(b.occurrence.start);
    });
  }

  // --- chat ---------------------------------------------------------------

  /// The messages of [chatId], oldest first.
  List<ChatMessage> chatMessages(String chatId) => [...?_chats[chatId]];

  /// The newest message of [chatId].
  ChatMessage? lastChatMessage(String chatId) => _chats[chatId]?.lastOrNull;

  /// Every chat's messages, oldest first, read once per change: over the
  /// years a family has thousands of them, and the chat list, the menu and
  /// the start page read them on every change of anything they show.
  Map<String, List<ChatMessage>> get _chats =>
      memo('chats', const [Collections.chatMessages], () {
        final byChat = <String, List<ChatMessage>>{};
        for (final message in parsed(
          Collections.chatMessages,
          'chat messages',
          ChatMessage.fromRecord,
        )) {
          (byChat[message.chatId] ??= []).add(message);
        }
        for (final messages in byChat.values) {
          messages.sort((a, b) => a.sentAt.compareTo(b.sentAt));
        }
        return byChat;
      });

  /// The newest message of all chats.
  ChatMessage? get latestChatMessage =>
      memo('latest chat message', const [Collections.chatMessages], () {
        ChatMessage? latest;
        for (final messages in _chats.values) {
          final last = messages.last;
          if (latest == null || last.sentAt.isAfter(latest.sentAt)) {
            latest = last;
          }
        }
        return latest;
      });

  /// Audience of a chat: null (everyone) for the family chat.
  List<String>? chatAudience(String chatId) {
    if (!ChatIds.isDirect(chatId)) return null;
    final other = members.where(
      (m) => m.id != memberId && ChatIds.direct(memberId, m.id) == chatId,
    );
    return [memberId, ...other.map((m) => m.id)];
  }

  void sendChatMessage(String chatId, {String text = '', FileRef? attachment}) {
    final message = ChatMessage(
      id: newId(),
      chatId: chatId,
      authorId: memberId,
      sentAt: DateTime.now(),
      text: text,
      attachment: attachment,
      visibleTo: chatAudience(chatId),
    );
    put(Collections.chatMessages, message.id, message.toData());
    markChatRead(chatId, at: message.sentAt);
  }

  void deleteChatMessage(String id) => delete(Collections.chatMessages, id);

  DateTime lastRead(String chatId, [String? member]) {
    final r = record(
      Collections.chatReads,
      ChatRead.idFor(chatId, member ?? memberId),
    );
    return r == null
        ? DateTime.fromMillisecondsSinceEpoch(0)
        : ChatRead.fromRecord(r).lastRead;
  }

  void markChatRead(String chatId, {DateTime? at}) {
    final time = at ?? DateTime.now();
    if (!time.isAfter(lastRead(chatId))) return;
    final read = ChatRead(chatId: chatId, memberId: memberId, lastRead: time);
    try {
      put(
        Collections.chatReads,
        ChatRead.idFor(chatId, memberId),
        read.toData(visibleTo: chatAudience(chatId)),
        quiet: true,
      );
    } on DeviceStorageException {
      // No room for the mark: the chat counts as unread a little longer.
    }
  }

  int unreadCount(String chatId) => _unread({chatId});

  int get totalUnread => _unread({
    ChatIds.family,
    for (final m in members)
      if (m.id != memberId) ChatIds.direct(memberId, m.id),
  });

  int _unread(Set<String> chats) {
    var unread = 0;
    for (final chat in chats) {
      final since = lastRead(chat);
      // Oldest first: counted from the newest back to what was read.
      for (final m in (_chats[chat] ?? const <ChatMessage>[]).reversed) {
        if (!m.sentAt.isAfter(since)) break;
        if (m.authorId != memberId) unread++;
      }
    }
    return unread;
  }

  // --- documents ------------------------------------------------------------

  /// The family's documents, with those of a connected Paperless-ngx
  /// (read-only, see [FamilyDocument.fromArchive]).
  List<FamilyDocument> get documents => memo(
    'documents by title',
    const [Collections.documents, Collections.externalDocuments],
    () => List<FamilyDocument>.unmodifiable(
      [
        for (final c in [Collections.documents, Collections.externalDocuments])
          ...records(c).map(FamilyDocument.fromRecord),
      ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase())),
    ),
  ).toList();

  void saveDocument(FamilyDocument d, {FamilyDocument? opened}) =>
      put(Collections.documents, d.id, documentData(d, opened: opened));

  /// What [saveDocument] stores.
  Map<String, Object?> documentData(
    FamilyDocument d, {
    FamilyDocument? opened,
  }) =>
      edited(Collections.documents, d.id, d.toData(), opened: opened?.toData());

  void deleteDocument(String id) => delete(Collections.documents, id);

  // --- kids -----------------------------------------------------------------

  List<Child> get children => parsed(
    Collections.children,
    'children oldest first',
    Child.fromRecord,
    sort: (a, b) => a.birthDate.compareTo(b.birthDate),
  ).toList();

  Child? child(String id) {
    final r = record(Collections.children, id);
    return r == null ? null : Child.fromRecord(r);
  }

  /// Development, check-ups, vaccinations and photos are health data: only
  /// the child's guardians see them (enforced by the server). Without
  /// guardians the whole family does.
  static List<String>? _childAudience(Child? c) =>
      c == null || c.guardianIds.isEmpty ? null : c.guardianIds;

  void saveChild(Child c) {
    put(Collections.children, c.id, childData(c));
    _entriesFollow(c.id, _childAudience(c));
  }

  /// What [saveChild] stores of the child itself; its entries go along.
  Map<String, Object?> childData(Child c) => {
    ...c.toData(),
    SyncRecord.visibilityKey: _childAudience(c),
  };

  /// Entries, logs and the timetable (#671) are visible like the child.
  void _entriesFollow(String childId, List<String>? audience) {
    for (final e in childEntries(childId)) {
      _makeVisible(Collections.childEntries, e.id, audience);
    }
    for (final l in childLogs(childId)) {
      _makeVisible(Collections.childLogs, l.id, audience);
    }
    _makeVisible(Collections.timetables, childId, audience);
  }

  /// Only who sees it changes, and only where that differs (#424): the
  /// content stays as stored, with what a newer app keeps in it, and what
  /// stays unwritten still belongs to who entered it.
  void _makeVisible(String collection, String id, List<String>? audience) {
    final r = record(collection, id);
    if (r == null || _sameAudience(r.visibleTo, audience)) return;
    // The server adds who writes it: once there, writing it again would
    // change nothing.
    if (audience != null &&
        !audience.contains(memberId) &&
        _sameAudience(r.visibleTo, [...audience, memberId])) {
      return;
    }
    put(collection, id, {...r.data, SyncRecord.visibilityKey: audience});
  }

  /// Applies the guardian-only visibility to records written before it
  /// existed. Only guardians do this: anyone else saving would be added to
  /// the audience as author.
  void applyChildVisibility() {
    for (final c in children) {
      final audience = _childAudience(c);
      if (audience == null || !audience.contains(memberId)) continue;
      _makeVisible(Collections.children, c.id, audience);
      _entriesFollow(c.id, audience);
    }
  }

  static bool _sameAudience(List<String>? a, List<String>? b) =>
      (a == null && b == null) ||
      (a != null &&
          b != null &&
          a.toSet().containsAll(b) &&
          b.toSet().containsAll(a));

  /// Deletes the child together with all its entries and its timetable.
  void deleteChild(String id) {
    for (final e in childEntries(id)) {
      delete(Collections.childEntries, e.id);
    }
    for (final l in childLogs(id)) {
      delete(Collections.childLogs, l.id);
    }
    if (timetable(id) != null) delete(Collections.timetables, id);
    delete(Collections.children, id);
  }

  List<ChildEntry> childEntries(String childId) => [
    ...?memo('child entries by child', const [Collections.childEntries], () {
      final byChild = <String, List<ChildEntry>>{};
      for (final e in parsed(
        Collections.childEntries,
        'child entries',
        ChildEntry.fromRecord,
      )) {
        (byChild[e.childId] ??= []).add(e);
      }
      for (final entries in byChild.values) {
        entries.sort((a, b) => a.date.compareTo(b.date));
      }
      return byChild;
    })[childId],
  ];

  void saveChildEntry(ChildEntry e) =>
      _putChildEntry(e, _childAudience(child(e.childId)));

  void _putChildEntry(ChildEntry e, List<String>? audience) => put(
    Collections.childEntries,
    e.id,
    {...e.toData(), SyncRecord.visibilityKey: audience},
  );

  void deleteChildEntry(String id) => delete(Collections.childEntries, id);

  /// The child's daily log, newest first.
  List<ChildLog> childLogs(String childId) => [
    ...?memo('child logs by child', const [Collections.childLogs], () {
      final byChild = <String, List<ChildLog>>{};
      for (final l in parsed(
        Collections.childLogs,
        'child logs',
        ChildLog.fromRecord,
      )) {
        (byChild[l.childId] ??= []).add(l);
      }
      for (final logs in byChild.values) {
        logs.sort((a, b) => b.start.compareTo(a.start));
      }
      return byChild;
    })[childId],
  ];

  void saveChildLog(ChildLog l) =>
      _putChildLog(l, _childAudience(child(l.childId)));

  void _putChildLog(ChildLog l, List<String>? audience) => put(
    Collections.childLogs,
    l.id,
    {...l.toData(), SyncRecord.visibilityKey: audience},
  );

  void deleteChildLog(String id) => delete(Collections.childLogs, id);

  // --- pregnancies ----------------------------------------------------------

  List<Pregnancy> get pregnancies => parsed(
    Collections.pregnancies,
    'pregnancies by due date',
    Pregnancy.fromRecord,
    sort: (a, b) => a.dueDate.compareTo(b.dueDate),
  ).toList();

  /// Pregnancies not yet ended by a birth.
  List<Pregnancy> get activePregnancies =>
      pregnancies.where((p) => !p.born).toList();

  Pregnancy? pregnancy(String id) {
    final r = record(Collections.pregnancies, id);
    return r == null ? null : Pregnancy.fromRecord(r);
  }

  /// Health data like the children's: only the chosen members see it.
  void savePregnancy(Pregnancy p) =>
      put(Collections.pregnancies, p.id, pregnancyData(p));

  /// What [savePregnancy] stores.
  Map<String, Object?> pregnancyData(Pregnancy p) => {
    ...p.toData(),
    SyncRecord.visibilityKey: p.guardianIds.isEmpty
        ? [memberId]
        : p.guardianIds,
  };

  void deletePregnancy(String id) => delete(Collections.pregnancies, id);

  // --- meals ----------------------------------------------------------------

  List<Recipe> get recipes => parsed(
    Collections.recipes,
    'recipes favourites first',
    Recipe.fromRecord,
    sort: (a, b) => a.favorite != b.favorite
        ? (a.favorite ? -1 : 1)
        : a.title.toLowerCase().compareTo(b.title.toLowerCase()),
  ).toList();

  Recipe? recipe(String? id) {
    final r = id == null ? null : record(Collections.recipes, id);
    return r == null ? null : Recipe.fromRecord(r);
  }

  void saveRecipe(Recipe r) => put(Collections.recipes, r.id, r.toData());

  /// Meals planned with it keep its name, as meals without a recipe
  /// (#482).
  void deleteRecipe(String id) {
    final title = recipe(id)?.title ?? '';
    for (final r in records(Collections.mealPlan).toList()) {
      if (r.data['recipeId'] != id) continue;
      put(Collections.mealPlan, r.id, {
        ...r.data,
        'recipeId': null,
        'title': title,
      });
    }
    delete(Collections.recipes, id);
  }

  /// What a planned meal is called: its recipe or its own title. The recipe
  /// may be gone, deleted by an older app or while another device planned
  /// with it.
  String mealTitle(PlannedMeal m) =>
      recipe(m.recipeId)?.title ??
      (m.title.isEmpty && m.recipeId != null ? tr.mealsRecipeMissing : m.title);

  /// Planned meals between [from] and [to] (exclusive), by day and slot.
  List<PlannedMeal> plannedMeals(DateTime from, DateTime to) =>
      parsed(
          Collections.mealPlan,
          'meal plan',
          PlannedMeal.fromRecord,
        ).where((m) => !m.date.isBefore(from) && m.date.isBefore(to)).toList()
        ..sort((a, b) {
          final byDay = a.date.compareTo(b.date);
          return byDay != 0 ? byDay : a.slot.index.compareTo(b.slot.index);
        });

  void saveMeal(PlannedMeal m) => put(Collections.mealPlan, m.id, m.toData());

  void deleteMeal(String id) => delete(Collections.mealPlan, id);

  /// Puts [items] on the list [listId]: open items of the same name get the
  /// amount added (same unit, or g/kg and ml/l) or appended, so nothing of
  /// what was there is lost (#402).
  int addToShoppingList(String listId, List<Ingredient> items) {
    var added = 0;
    final open = {
      for (final i in shoppingItems(listId))
        if (!i.checked) i.name.trim().toLowerCase(): i,
    };
    for (final item in items) {
      if (item.name.trim().isEmpty) continue;
      final key = item.name.trim().toLowerCase();
      final existing = open[key];
      if (existing == null) {
        final created = ShoppingItem(
          id: newId(),
          listId: listId,
          name: item.name.trim(),
          quantity: item.exactQuantity(),
        );
        saveShoppingItem(created);
        open[key] = created;
        added++;
        continue;
      }
      final quantity =
          addQuantities(existing.quantity, item) ??
          [
            existing.quantity,
            item.exactQuantity(),
          ].where((q) => q.isNotEmpty).join(' + ');
      final updated = existing.copyWith(quantity: quantity);
      saveShoppingItem(updated);
      open[key] = updated;
    }
    return added;
  }

  // --- timetables ------------------------------------------------------------

  Timetable? timetable(String childId) {
    final r = record(Collections.timetables, childId);
    return r == null ? null : Timetable.fromRecord(r);
  }

  /// The children the timetable area is for: from six on, or with a
  /// timetable already (entered on the child's page before school starts).
  /// Families with small children only do not get the area (#669).
  List<Child> get timetableChildren {
    final now = clock.now();
    return [
      for (final c in children)
        if (c.ageInMonths(now) >= 72 || timetable(c.id) != null) c,
    ];
  }

  /// Visible like the child.
  void saveTimetable(Timetable t) => put(Collections.timetables, t.childId, {
    ...t.toData(),
    SyncRecord.visibilityKey: _childAudience(child(t.childId)),
  });

  // --- budget ----------------------------------------------------------------

  BudgetSettings get budgetSettings => BudgetSettings.fromRecord(
    record(Collections.budgetSettings, BudgetSettings.recordId),
  );

  List<String>? get _budgetAudience {
    final ids = budgetSettings.memberIds;
    return ids.isEmpty ? null : ids;
  }

  /// Changing who sees the budget moves all entries along.
  /// Only the settings: the server moves every entry and subscription
  /// along and keeps who wrote each (#552). Rewritten here, they would be
  /// this member's, and their writers could lose them.
  void saveBudgetSettings(BudgetSettings s) {
    final audience = s.memberIds.isEmpty ? null : s.memberIds;
    put(Collections.budgetSettings, BudgetSettings.recordId, {
      ...s.toData(),
      SyncRecord.visibilityKey: audience,
    });
  }

  List<Subscription> get subscriptions => parsed(
    Collections.subscriptions,
    'subscriptions',
    Subscription.fromRecord,
  ).toList();

  void saveSubscription(Subscription a) => put(
    Collections.subscriptions,
    a.id,
    {...a.toData(), SyncRecord.visibilityKey: _budgetAudience},
  );

  void deleteSubscription(String id) => delete(Collections.subscriptions, id);

  List<BudgetEntry> get budgetEntries => parsed(
    Collections.budgetEntries,
    'budget entries newest first',
    BudgetEntry.fromRecord,
    sort: (a, b) => b.date.compareTo(a.date),
  ).toList();

  void saveBudgetEntry(BudgetEntry e) => put(Collections.budgetEntries, e.id, {
    ...e.toData(),
    SyncRecord.visibilityKey: _budgetAudience,
  });

  void deleteBudgetEntry(String id) => delete(Collections.budgetEntries, id);

  /// Stops the monthly entry [id] before [month] (its first day): the months
  /// before keep it, other fields stay as they are. An entry that only
  /// starts in [month] or later goes. False if there is none.
  bool endMonthlyBudgetEntry(String id, DateTime month) {
    final record = this.record(Collections.budgetEntries, id);
    if (record == null) return false;
    final entry = BudgetEntry.fromRecord(record);
    final first = DateTime(month.year, month.month);
    if (!entry.monthly || !entry.date.isBefore(first)) {
      deleteBudgetEntry(id);
      return true;
    }
    if (entry.until case final until? when until.isBefore(first)) return true;
    final last = DateTime(month.year, month.month, 0);
    put(Collections.budgetEntries, id, {
      ...record.data,
      'until': BudgetEntry(
        id: id,
        date: entry.date,
        cents: 0,
        category: '',
        monthly: true,
        until: last,
      ).toData()['until'],
    });
    return true;
  }

  // --- contacts -------------------------------------------------------------

  List<FamilyContact> get contacts => parsed(
    Collections.contacts,
    'contacts by role',
    FamilyContact.fromRecord,
    sort: (a, b) {
      final byRole = a.role.index.compareTo(b.role.index);
      return byRole != 0
          ? byRole
          : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    },
  ).toList();

  FamilyContact? contact(String? id) {
    final r = id == null ? null : record(Collections.contacts, id);
    return r == null ? null : FamilyContact.fromRecord(r);
  }

  void saveContact(FamilyContact c) =>
      put(Collections.contacts, c.id, c.toData());

  void deleteContact(String id) => delete(Collections.contacts, id);

  // --- members --------------------------------------------------------------

  FamilyMember? member(String? id) =>
      id == null ? null : allMembers.where((m) => m.id == id).firstOrNull;

  // --- location -----------------------------------------------------------

  List<Place> get places => parsed(
    Collections.places,
    'places by name',
    Place.fromRecord,
    sort: (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
  ).toList();

  Place? place(String? id) {
    final r = id == null ? null : record(Collections.places, id);
    return r == null ? null : Place.fromRecord(r);
  }

  void savePlace(Place place) =>
      put(Collections.places, place.id, place.toData());

  /// Deletes the place and, for an adult, who was expected there (#628;
  /// the server removes those of others later, see ArrivalWatcher).
  void deletePlace(String id) {
    for (final w in arrivalWatchesAt(id)) {
      // The rest the server removes with the place.
      if (mayWatchArrivalOf(w.memberId)) {
        delete(Collections.arrivalWatches, w.id);
      }
    }
    delete(Collections.places, id);
  }

  /// "Nicht angekommen" (#628): who is expected at the place [placeId] by
  /// when, by the member's name. Only adults receive these.
  List<ArrivalWatch> arrivalWatchesAt(String placeId) => [
    for (final w in parsed(
      Collections.arrivalWatches,
      'arrival watches',
      ArrivalWatch.fromRecord,
      sort: (a, b) => a.byMinute.compareTo(b.byMinute),
    ))
      if (w.placeId == placeId) w,
  ];

  /// How far Famio knows the family's school holidays, as the server
  /// judges "Nur an Schultagen" (#628): the state's KMK dates and the
  /// subscribed school holiday calendars.
  SchoolHolidaysKnown get schoolHolidaysKnown {
    final feeds = {
      for (final s in calendarSubscriptions)
        if (schoolHolidayState(s.url) != null) s.id,
    };
    final ends = <DateTime>[];
    for (final r in records(Collections.externalEvents)) {
      if (!feeds.contains(r.data['sourceId'])) continue;
      try {
        ends.add(CalendarEvent.fromRecord(r).end);
      } on Object {
        continue;
      }
    }
    return SchoolHolidaysKnown.of(familyHolidayRegion, ends);
  }

  /// Days without school in the subscribed school holiday calendars, as
  /// dates (UTC midnight): first day and the day after the last.
  List<(DateTime, DateTime)> get subscribedSchoolHolidays => memo(
    'subscribed school holidays',
    const [Collections.externalEvents, Collections.calendarSubscriptions],
    () {
      final feeds = {
        for (final s in calendarSubscriptions)
          if (schoolHolidayState(s.url) != null) s.id,
      };
      DateTime date(DateTime t) => DateTime.utc(t.year, t.month, t.day);
      final days = <(DateTime, DateTime)>[];
      if (feeds.isEmpty) return days;
      for (final r in records(Collections.externalEvents)) {
        if (!feeds.contains(r.data['sourceId'])) continue;
        final e = CalendarEvent.fromRecord(r);
        if (e.allDay) days.add((date(e.start), date(e.end)));
      }
      return days;
    },
  );

  void saveArrivalWatch(ArrivalWatch w) =>
      put(Collections.arrivalWatches, w.id, w.toData());

  void deleteArrivalWatch(String id) => delete(Collections.arrivalWatches, id);

  /// "Bin unterwegs" of [memberId], while it lasts.
  Trip? tripOf(String memberId) {
    final r = record(Collections.trips, memberId);
    final trip = r == null ? null : Trip.fromRecord(r);
    return trip != null && trip.activeAt(DateTime.now()) ? trip : null;
  }

  void startTrip(Trip trip) =>
      put(Collections.trips, trip.memberId, trip.toData());

  void endTrip() => delete(Collections.trips, memberId);

  /// Last position and sharing status per member id.
  Map<String, MemberLocation> get memberLocations => {
    for (final r in records(Collections.memberLocations))
      r.id: MemberLocation.fromRecord(r),
  };

  LocationSettings get locationSettings => LocationSettings.fromRecord(
    record(Collections.locationSettings, LocationSettings.recordId),
  );

  /// Shows or hides [memberId] in "Wo ist wer?" for the whole family.
  void setHiddenInLocation(String memberId, bool hidden) => put(
    Collections.locationSettings,
    LocationSettings.recordId,
    locationSettings.withHidden(memberId, hidden).toData(),
  );

  List<LocationAlert> get locationAlerts => parsed(
    Collections.locationAlerts,
    'location alerts newest first',
    LocationAlert.fromRecord,
    sort: (a, b) => b.at.compareTo(a.at),
  ).toList();
}

/// "heute", "morgen", "noch 12 Tage"; "läuft" once a several-day event
/// has begun.
String countdownLabel(Occurrence o, int days, DateTime now) {
  if (o.start.isBefore(DateTime(now.year, now.month, now.day))) {
    return tr.pregnancyRunning;
  }
  return switch (days) {
    0 => tr.commonTodayLower,
    1 => tr.commonTomorrowLower,
    _ => tr.commonDaysLeft(days),
  };
}
