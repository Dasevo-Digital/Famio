/// A device receiving push notifications through ntfy (or a compatible
/// server), see `/api/me/push`.
class PushTarget {
  const PushTarget({
    required this.id,
    required this.name,
    required this.url,
    this.details = false,
    this.hasToken = false,
    this.lastError,
  });

  factory PushTarget.fromJson(Map<String, Object?> json) => PushTarget(
    id: json['id'] as String,
    name: json['name'] as String? ?? '',
    url: json['url'] as String? ?? '',
    details: json['details'] as bool? ?? false,
    hasToken: json['hasToken'] as bool? ?? false,
    lastError: json['lastError'] as String?,
  );

  final String id;
  final String name;

  /// Topic URL, e.g. `https://ntfy.sh/famio-k3j…` – the secret topic name
  /// is what protects it on public servers.
  final String url;

  /// Include names and texts; otherwise only "Neue Nachricht" etc., so the
  /// push server never learns family details.
  final bool details;
  final bool hasToken;
  final String? lastError;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'details': details,
    'hasToken': hasToken,
    'lastError': lastError,
  };
}

/// When a member wants no sound from Famio's notifications (e.g. at night),
/// see `/api/me/quiet-hours`. Notifications still arrive, just silently.
/// Reminders the member set themselves (appointments, medications) stay
/// loud; arrival notices stay loud if [placesLoud].
class QuietHours {
  const QuietHours({
    this.enabled = false,
    this.start = 21 * 60,
    this.end = 7 * 60,
    this.placesLoud = true,
  });

  factory QuietHours.fromJson(Map<String, Object?> json) => QuietHours(
    enabled: json['enabled'] as bool? ?? false,
    start: _minutes(json['start']) ?? 21 * 60,
    end: _minutes(json['end']) ?? 7 * 60,
    placesLoud: json['placesLoud'] as bool? ?? true,
  );

  final bool enabled;

  /// Minutes after midnight in the family's time zone; [end] may be before
  /// [start] (over midnight).
  final int start;
  final int end;

  /// Arrival and leaving notices of places stay loud.
  final bool placesLoud;

  /// Whether [localTime] (family time) falls into the quiet time.
  bool isQuietAt(DateTime localTime) {
    if (!enabled || start == end) return false;
    final m = localTime.hour * 60 + localTime.minute;
    return start < end ? m >= start && m < end : m >= start || m < end;
  }

  /// "21:00".
  static String format(int minutes) =>
      '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
      '${(minutes % 60).toString().padLeft(2, '0')}';

  static int? _minutes(Object? value) {
    if (value is int) return value.clamp(0, 24 * 60 - 1);
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch('$value');
    if (match == null) return null;
    final h = int.parse(match[1]!);
    final m = int.parse(match[2]!);
    if (h > 23 || m > 59) return null;
    return h * 60 + m;
  }

  QuietHours copyWith({
    bool? enabled,
    int? start,
    int? end,
    bool? placesLoud,
  }) => QuietHours(
    enabled: enabled ?? this.enabled,
    start: start ?? this.start,
    end: end ?? this.end,
    placesLoud: placesLoud ?? this.placesLoud,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'start': format(start),
    'end': format(end),
    'placesLoud': placesLoud,
  };
}

/// The kinds of notifications a member can switch off (#344), see
/// [NoticeChoices]. Emergencies (SOS, a parent's ring or request to check
/// in, a child's "Bitte abholen") and notices about the account's and the
/// family's security (a new sign-in, a family export, a member who joined
/// through Home Assistant, a watched arrival, a mail inbox that stopped)
/// have none: they always arrive. Reminders a member set on their own
/// devices (appointments, tasks, medications) are no notices of the
/// server and follow none of these.
enum NoticeCategory {
  /// Messages in the chats.
  chat,

  /// A task given to the member, a reply to whom takes over a task.
  tasks,

  /// A new appointment for the member, comments, replies to lifts.
  events,

  /// Chores and points: requests and their approval.
  chores,

  /// Arrivals and departures at places, the own way ("Bin unterwegs").
  places,

  /// What the family should hear about when somebody may need them:
  /// check-ins, an expected arrival that did not come, a phone that went
  /// quiet or whose battery runs out. On unless switched off itself:
  /// switching off [places] leaves it on.
  safety,

  /// What is still open on the shopping lists, at a shop.
  shopping,

  /// The family and Famio itself: a new member, a new version, a build
  /// that stops opening.
  family,
}

/// Which kinds of notifications reach a member, on every device and
/// channel (Famio's own push, the Android service, browsers, ntfy); see
/// `/api/me/notice-kinds`. All are on unless switched off.
class NoticeChoices {
  const NoticeChoices({this.off = const {}});

  /// Unknown kinds (of a newer Famio) are left out.
  factory NoticeChoices.fromJson(Map<String, Object?> json) => NoticeChoices(
    off: {
      if (json['off'] case final List<Object?> names)
        for (final name in names)
          ?NoticeCategory.values.where((c) => c.name == name).firstOrNull,
    },
  );

  final Set<NoticeCategory> off;

  /// Whether notices of [category] reach the member; those without one
  /// always do.
  bool allows(NoticeCategory? category) =>
      category == null || !off.contains(category);

  NoticeChoices withCategory(NoticeCategory category, {required bool on}) =>
      NoticeChoices(
        off: on ? ({...off}..remove(category)) : {...off, category},
      );

  Map<String, Object?> toJson() => {
    'off': [
      for (final c in NoticeCategory.values)
        if (off.contains(c)) c.name,
    ],
  };
}
