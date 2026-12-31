/// Names of all synced collections.
///
/// Every piece of family data is stored as a [SyncRecord] in one of these
/// collections. The server rejects records for unknown collections, so a new
/// module needs an entry here.
abstract final class Collections {
  static const tasks = 'tasks';
  static const shoppingLists = 'shopping_lists';
  static const shoppingItems = 'shopping_items';

  /// The family's aisle corrections (one record, [shoppingAislesId]):
  /// article key → category key; outlives the items.
  static const shoppingAisles = 'shopping_aisles';
  static const shoppingAislesId = 'family';

  /// What the family buys, one record per article (id: `shoppingKey`):
  /// for suggestions and staples that come back by themselves.
  static const shoppingHistory = 'shopping_history';
  static const events = 'events';

  /// Individual, version-bound replies to task and lift assignments.
  static const assignmentResponses = 'assignment_responses';

  /// External calendars (ICS URLs) the server imports; edited by members.
  static const calendarSubscriptions = 'calendar_subscriptions';

  /// Events imported from [calendarSubscriptions]; written by the server only.
  static const externalEvents = 'external_events';

  /// Import status per subscription (same id); written by the server only.
  static const calendarSyncStatus = 'calendar_sync_status';

  /// When members are busy by the calendars of their phones (#691): only
  /// times (`BusyTimes`), one record per member and device. Everyone writes
  /// their own; adults and children receive them, guests and service
  /// accounts do not.
  static const busyTimes = 'busy_times';

  static const chatMessages = 'chat_messages';
  static const chatReads = 'chat_reads';
  static const documents = 'documents';

  /// Unsorted texts, links and uploads the family files later.
  static const inbox = 'inbox';

  /// Documents of a connected Paperless-ngx; written by the server
  /// only (see the Paperless-ngx connection in the server administration).
  static const externalDocuments = 'external_documents';

  /// Photos of the family's PhotoVault (memories of the day, the wall
  /// display's album); written by the server only, files fetched on demand.
  static const externalPhotos = 'external_photos';

  /// Birthdays from PhotoVault's family tree that the family has nowhere
  /// else yet; written by the server only.
  static const externalBirthdays = 'external_birthdays';
  static const children = 'children';
  static const childEntries = 'child_entries';

  /// Daily log per child (feeding, sleep, diapers, fever …); guardians only.
  static const childLogs = 'child_logs';

  /// Important contacts (pediatrician, daycare, babysitter …).
  static const contacts = 'contacts';

  /// Pregnancies with appointments, checklists and contractions.
  static const pregnancies = 'pregnancies';

  /// Family recipes and the weekly meal plan.
  static const recipes = 'recipes';
  static const mealPlan = 'meal_plan';

  /// School timetables (record id = child id).
  static const timetables = 'timetables';

  /// Household budget: entries and one settings record (audience, limits).
  static const budgetEntries = 'budget_entries';
  static const budgetSettings = 'budget_settings';

  /// What is paid again and again; follows the budget's audience.
  static const subscriptions = 'subscriptions';

  /// Places with a radius (home, school …); edited by members.
  static const places = 'places';

  /// Last position and sharing status per member (id = member id);
  /// written by the server from the devices' reports.
  static const memberLocations = 'member_locations';

  /// Arrival/departure notices per recipient; written by the server.
  static const locationAlerts = 'location_alerts';

  /// Who "Wo ist wer?" leaves out (one record, adults only).
  static const locationSettings = 'location_settings';

  /// "Nicht angekommen" (#628): who is expected at which place by when
  /// (`ArrivalWatch`); written and received by adults only.
  static const arrivalWatches = 'arrival_watches';

  /// "Bin unterwegs": who is heading for which place (one per member,
  /// removed by the server on arrival). Not for guests, like locations.
  static const trips = 'trips';

  /// Chores (Ämter) with rotation and points.
  static const chores = 'chores';

  /// Family holidays: chores, routines and bin reminders rest (adults only).
  static const vacations = 'vacations';

  /// One member is away for a period; an optional member stands in.
  static const absences = 'absences';

  /// What children save their pocket money for (children set their own).
  static const savingsGoals = 'savings_goals';

  /// Emergency facts of an adult (one per member, id = member id): written
  /// by that member, received only by adults (see [adultReadable]).
  static const memberEmergency = 'member_emergency';

  /// Kids' routines (morning, evening …) and their daily progress.
  static const routines = 'routines';
  static const routineRuns = 'routine_runs';

  /// Rewards that points can be exchanged for.
  static const rewards = 'rewards';

  /// Points earned (chores, routines, bonus) or spent (rewards).
  static const pointEntries = 'point_entries';

  /// Pocket money settings per child (id = member id) and the money
  /// account's bookings; weekly payments are booked by the server.
  static const allowances = 'allowances';
  static const moneyEntries = 'money_entries';

  /// Comments on calendar events.
  static const eventComments = 'event_comments';

  /// Votes in chat polls (id = message id + member).
  static const pollVotes = 'poll_votes';

  /// Reusable lists (packing lists …).
  static const listTemplates = 'list_templates';

  /// Supplies at home (fridge, freezer, pantry).
  static const pantryItems = 'pantry_items';

  /// Medication plans and taken doses; health data, chosen members only.
  static const medications = 'medications';
  static const medicationIntakes = 'medication_intakes';

  /// Wish lists (per member) and who gets what – the latter never visible
  /// to the wish's owner.
  static const wishes = 'wishes';
  static const wishClaims = 'wish_claims';

  /// The family's pinboard notes (visibility per note).
  static const notes = 'notes';

  /// How the emergency button behaves (one record, adults only).
  static const sosSettings = 'sos_settings';

  /// Emergencies raised with the button; written by the server.
  static const sosAlerts = 'sos_alerts';

  /// Who puts the bins out and which calendar has the pickup days (one
  /// record, set by adults).
  static const wasteSettings = 'waste_settings';

  /// Recurring deadlines: the car's inspection, the boiler service, the
  /// pet's vaccination (set by adults).
  static const deadlines = 'deadlines';

  /// What the family lent to others or borrowed from them.
  static const loans = 'loans';

  /// Versions that lost against a change made without seeing them (see
  /// [conflictTracked]); written by the server, deleted by the apps once
  /// someone decided.
  static const conflicts = 'conflicts';

  /// Where a lost version is kept as a conflict: things people write and
  /// would miss. Not ticks, reads and votes, which change too often.
  static const conflictTracked = {
    events,
    tasks,
    notes,
    contacts,
    recipes,
    mealPlan,
    children,
    childEntries,
    pregnancies,
    timetables,
    budgetEntries,
    subscriptions,
    documents,
    inbox,
    medications,
    chores,
    vacations,
    absences,
    routines,
    rewards,
    listTemplates,
    pantryItems,
    wishes,
    deadlines,
    loans,
    wasteSettings,
    sosSettings,
    shoppingLists,
  };

  static const all = {
    assignmentResponses,
    conflicts,
    loans,
    externalPhotos,
    externalBirthdays,
    shoppingHistory,
    savingsGoals,
    memberEmergency,
    locationSettings,
    trips,
    deadlines,
    wasteSettings,
    wishes,
    wishClaims,
    notes,
    shoppingAisles,
    sosSettings,
    sosAlerts,
    chores,
    vacations,
    absences,
    routines,
    routineRuns,
    rewards,
    pointEntries,
    allowances,
    moneyEntries,
    eventComments,
    pollVotes,
    listTemplates,
    pantryItems,
    medications,
    medicationIntakes,
    chatMessages,
    chatReads,
    documents,
    inbox,
    children,
    childEntries,
    childLogs,
    contacts,
    pregnancies,
    recipes,
    mealPlan,
    timetables,
    budgetEntries,
    budgetSettings,
    subscriptions,
    tasks,
    shoppingLists,
    shoppingItems,
    events,
    calendarSubscriptions,
    externalEvents,
    calendarSyncStatus,
    busyTimes,
    externalDocuments,
    places,
    memberLocations,
    locationAlerts,
    arrivalWatches,
  };

  /// What guests (grandparents, babysitters …) receive at all.
  static const guestReadable = {
    assignmentResponses,
    // Grandparents read wish lists and say what they get.
    wishes,
    wishClaims,
    // Babysitters need the notes meant for them; others are restricted
    // per note.
    notes,
    shoppingAisles,
    shoppingHistory,
    tasks,
    shoppingLists,
    shoppingItems,
    events,
    eventComments,
    chatMessages,
    chatReads,
    pollVotes,
    recipes,
    mealPlan,
    contacts,
    chores,
    routines,
    routineRuns,
    listTemplates,
    pantryItems,
  };

  /// What guests may change: chatting, ticking off and commenting.
  static const guestWritable = {
    assignmentResponses,
    wishClaims,
    tasks,
    shoppingItems,
    // Ticking an item off counts it as bought.
    shoppingHistory,
    eventComments,
    chatMessages,
    chatReads,
    pollVotes,
    routineRuns,
  };

  /// Managed by adults only; children earn points through [pointEntries]
  /// (as requests an adult confirms).
  static const adultOnly = {
    memberEmergency,
    // Plans, doses, allergies and who sees them: older children may log and
    // tick off what they are named for, but do not change these.
    children,
    pregnancies,
    medications,
    locationSettings,
    chores,
    vacations,
    absences,
    rewards,
    allowances,
    moneyEntries,
    routines,
    sosSettings,
    wasteSettings,
    deadlines,
    subscriptions,
    // Who the household book is for and its limits: a child setting them
    // would decide who sees the parents' entries (#476).
    budgetSettings,
    arrivalWatches,
  };

  /// What only adults receive: health data of adults and subscriptions –
  /// children, guests and service accounts (the wall display, Home
  /// Assistant) never get it – and whose arrival the adults expect where
  /// ([arrivalWatches], #628).
  static const adultReadable = {memberEmergency, subscriptions, arrivalWatches};

  /// What a service account (Home Assistant, a wall display) has no use for
  /// and so never gets: scanned letters, insurance cards and contracts are
  /// often health data before anyone files them (#507). Their files follow.
  /// Nor when members are busy at work (#691).
  static const serviceHidden = {
    documents,
    externalDocuments,
    inbox,
    busyTimes,
  };

  /// Health data, whoever it is about. A child's record holds allergies,
  /// illnesses and the pediatrician ([EmergencyInfo]).
  ///
  /// The server decides who receives it, not only `visibleTo`: service
  /// accounts never (a token in Home Assistant, a wall display), children
  /// only when they are named, also when nobody was chosen. See
  /// `RecordVisibility.of`.
  static const health = {
    children,
    childEntries,
    childLogs,
    pregnancies,
    medications,
    medicationIntakes,
  };

  /// Whether a record with [data] holds health data: [health], and documents
  /// filed under health, also those from Paperless-ngx.
  static bool isHealth(String collection, Map<String, Object?> data) =>
      health.contains(collection) ||
      ((collection == documents || collection == externalDocuments) &&
          data['category'] == 'health');

  /// What a device makes by itself from something it has: nobody entered it,
  /// so nothing is lost with it. Signing out does not ask about it.
  static const derived = {busyTimes};

  /// Collections clients may read but never write.
  static const serverOwned = {
    externalEvents,
    externalDocuments,
    externalPhotos,
    externalBirthdays,
    calendarSyncStatus,
    memberLocations,
    locationAlerts,
    sosAlerts,
  };
}
