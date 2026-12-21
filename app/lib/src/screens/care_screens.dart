import 'dart:async';
import 'dart:convert';

import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/family_data.dart';
import '../data/family_extras.dart';
import '../data/kids_logic.dart';
import '../design/app_icons.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../l10n.dart';
import '../widgets/sign_out.dart';
import '../widgets/unsaved_input.dart';
import 'contacts_screens.dart' show ContactCard;
import 'settings_screen.dart' show deleteOwnAccount;
import 'invite_screens.dart' show InviteCodeView;
import 'kids_emergency_screens.dart' show EmergencyFact, emergencyNumberCards;

DateFormat get _when => DateFormat.MMMMEEEEd(appLanguage).add_Hm();
DateFormat get _day => DateFormat.MMMMEEEEd(appLanguage);

/// A child to choose for a care access (#316): one of the kids' section,
/// a child with an account, or both when they have the same name.
class _ChildChoice {
  _ChildChoice({required this.name, this.childId, this.memberId, this.color});

  final String name;
  String? childId;
  String? memberId;
  final int? color;

  String get key => childId ?? memberId!;
}

List<_ChildChoice> _childChoices(SyncEngine engine) {
  final choices = <_ChildChoice>[];
  String fold(String name) => name.trim().toLowerCase();
  for (final c in engine.children) {
    choices.add(_ChildChoice(name: c.name, childId: c.id, color: c.color));
  }
  for (final m in engine.allMembers) {
    if (!m.isChild) continue;
    final same = choices
        .where((c) => c.memberId == null && fold(c.name) == fold(m.displayName))
        .firstOrNull;
    if (same != null) {
      same.memberId = m.id;
    } else {
      choices.add(_ChildChoice(name: m.name, memberId: m.id, color: m.color));
    }
  }
  return choices;
}

/// Admins set up a care access for a period (#316): who, until when, which
/// children and what of them is shared. Shows the invitation like the
/// ordinary one.
class CareSetupScreen extends StatefulWidget {
  const CareSetupScreen({super.key});

  @override
  State<CareSetupScreen> createState() => _CareSetupScreenState();
}

class _CareSetupScreenState extends State<CareSetupScreen> with UnsavedInput {
  final _name = TextEditingController();
  String? _relation;
  late DateTime _from = DateUtils.dateOnly(DateTime.now());
  late DateTime _untilDay = _from.add(const Duration(days: 1));
  var _untilTime = const TimeOfDay(hour: 18, minute: 0);
  final _children = <String>{};
  var _events = true;
  var _familyEvents = false;
  var _numbers = true;
  var _emergency = false;
  final _contacts = <String>{};
  final _medications = <String>{};
  var _busy = false;
  String? _error;
  InviteInfo? _created;
  CareScope? _scope;

  DateTime get _until => DateTime(
    _untilDay.year,
    _untilDay.month,
    _untilDay.day,
    _untilTime.hour,
    _untilTime.minute,
  );

  /// The last day a care access from [_from] may end on.
  DateTime get _lastDay {
    final today = DateUtils.dateOnly(DateTime.now());
    final begins = _from.isAfter(today) ? _from : today;
    return begins.add(CareScope.maxLength);
  }

  /// Nothing once the access is set up: the page then only shows it.
  @override
  Object? get input => _created != null
      ? null
      : [
          _name,
          _relation,
          _from,
          _until,
          _children,
          _events,
          _familyEvents,
          _numbers,
          _emergency,
          _contacts,
          _medications,
        ];

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickFrom() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final picked = await showFamioDatePicker(
      context: context,
      initialDate: _from,
      firstDate: today,
      lastDate: today.add(CareScope.maxAhead),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _from = picked;
      if (_untilDay.isBefore(_from)) _untilDay = _from;
      if (_untilDay.isAfter(_lastDay)) _untilDay = _lastDay;
    });
  }

  Future<void> _pickUntil() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final picked = await showFamioDatePicker(
      context: context,
      initialDate: _untilDay,
      firstDate: _from.isAfter(today) ? _from : today,
      lastDate: _lastDay,
    );
    if (picked == null || !mounted) return;
    setState(() => _untilDay = picked);
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _untilTime,
    );
    if (picked == null || !mounted) return;
    setState(() => _untilTime = picked);
  }

  Future<void> _create(List<_ChildChoice> choices) async {
    final engine = AppScope.read(context).engine!;
    final chosen = [
      for (final c in choices)
        if (_children.contains(c.key)) c,
    ];
    final scope = CareScope(
      from: _from,
      until: _until,
      childIds: [for (final c in chosen) ?c.childId],
      memberIds: [for (final c in chosen) ?c.memberId],
      events: _events,
      familyEvents: _events && _familyEvents,
      contactIds: _contacts.toList(),
      emergency: _emergency,
      medicationIds: _medications.toList(),
      numbers: _numbers,
    );
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final invite = await engine.api.createCare(
        scope,
        displayName: _name.text.trim(),
        relation: _relation,
      );
      if (!mounted) return;
      setState(() {
        _created = invite;
        _scope = scope;
      });
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final engine = state.engine!;
    final accent = FamioColors.of(context).strong(FamioSection.settings);
    final created = _created;
    return SectionPage(
      section: FamioSection.settings,
      title: tr.careSetupTitle,
      subtitle: tr.careSetupSubtitle,
      maxBodyWidth: 720,
      body: created == null
          ? _form(context, engine, accent)
          : ListView(
              padding: EdgeInsets.only(bottom: listBottomPadding(context)),
              children: [
                InviteCodeView(
                  link: InviteLink(
                    server: state.serverUrl!,
                    code: created.code!,
                    pin: state.certificatePin,
                  ),
                  code: created.code!,
                  validity: tr.careInviteOpen(
                    _when.format(_scope!.until),
                    _when.format(created.expiresAt),
                  ),
                  copyText: tr.careInviteText(
                    created.displayName.isEmpty
                        ? ''
                        : tr.inviteName(created.displayName),
                    _when.format(_scope!.until),
                    state.serverUrl ?? '',
                    created.code!,
                    _when.format(created.expiresAt),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(tr.commonDone),
                ),
              ],
            ),
    );
  }

  Widget _form(BuildContext context, SyncEngine engine, Color accent) {
    final theme = Theme.of(context);
    final choices = _childChoices(engine);
    final contacts = engine.contacts;
    final medications = [
      for (final m in engine.medications)
        if (m.end == null || !m.end!.isBefore(_from)) m,
    ];
    final relations = tr.adminRelationSuggestions
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty);
    return ListView(
      padding: EdgeInsets.only(bottom: listBottomPadding(context)),
      children: [
        SoftCard(child: Text(tr.careSetupIntro)),
        const SizedBox(height: 12),
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
            labelText: tr.commonName,
            hintText: tr.careNameHint,
          ),
        ),
        const SizedBox(height: 8),
        Text(tr.adminRelation, style: theme.textTheme.bodySmall),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final r in relations)
              ChoiceChip(
                label: Text(r),
                selected: _relation == r,
                onSelected: (on) => setState(() => _relation = on ? r : null),
              ),
          ],
        ),
        ListHeading(tr.carePeriod, color: accent),
        ListTile(
          leading: const Icon(AppIcons.calendarBlank),
          title: Text(tr.careFrom(_day.format(_from))),
          onTap: _pickFrom,
        ),
        ListTile(
          leading: const Icon(AppIcons.calendarX),
          title: Text(tr.careUntil(_day.format(_untilDay))),
          onTap: _pickUntil,
        ),
        ListTile(
          leading: const Icon(AppIcons.clock),
          title: Text(tr.careEndTime),
          trailing: Text(
            _untilTime.format(context),
            style: theme.textTheme.titleMedium,
          ),
          onTap: _pickTime,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            tr.carePeriodHint(CareScope.maxLength.inDays),
            style: theme.textTheme.bodySmall,
          ),
        ),
        ListHeading(tr.careChildren, color: accent),
        if (choices.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(tr.careNoChildren),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final c in choices)
                FilterChip(
                  label: Text(c.name),
                  selected: _children.contains(c.key),
                  onSelected: (on) => setState(
                    () => on ? _children.add(c.key) : _children.remove(c.key),
                  ),
                ),
            ],
          ),
        ListHeading(tr.careShared, color: accent),
        CheckboxListTile(
          value: _events,
          title: Text(tr.careShareEvents),
          subtitle: Text(tr.careShareEventsHint),
          onChanged: (v) => setState(() => _events = v ?? false),
        ),
        CheckboxListTile(
          value: _events && _familyEvents,
          title: Text(tr.careShareFamilyEvents),
          onChanged: _events
              ? (v) => setState(() => _familyEvents = v ?? false)
              : null,
        ),
        CheckboxListTile(
          value: _numbers,
          title: Text(tr.careShareNumbers),
          onChanged: (v) => setState(() => _numbers = v ?? false),
        ),
        CheckboxListTile(
          value: _emergency,
          secondary: Icon(AppIcons.heartPulse, color: accent),
          title: Text(tr.careShareEmergency),
          subtitle: Text(tr.careShareEmergencyHint),
          onChanged: (v) => setState(() => _emergency = v ?? false),
        ),
        if (medications.isNotEmpty) ...[
          ListHeading(tr.careShareMedications, color: accent),
          for (final m in medications)
            CheckboxListTile(
              value: _medications.contains(m.id),
              title: Text(m.name),
              subtitle: m.personName.isEmpty ? null : Text(m.personName),
              onChanged: (v) => setState(
                () => v == true
                    ? _medications.add(m.id)
                    : _medications.remove(m.id),
              ),
            ),
        ],
        if (contacts.isNotEmpty) ...[
          ListHeading(tr.sectionContacts, color: accent),
          for (final c in contacts)
            CheckboxListTile(
              value: _contacts.contains(c.id),
              title: Text(c.name),
              subtitle: c.phone.isEmpty ? null : Text(c.phone),
              onChanged: (v) => setState(
                () => v == true ? _contacts.add(c.id) : _contacts.remove(c.id),
              ),
            ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          icon: const Icon(AppIcons.userPlus),
          label: Text(tr.careCreate),
          onPressed: _busy || _children.isEmpty ? null : () => _create(choices),
        ),
      ],
    );
  }
}

/// The carer's app (#316): everything shared with them on one page, and
/// nothing else of the family. The server puts it together; a copy stays
/// in the device's encrypted database for the time without connection and
/// goes with it when the access ends.
class CareHomeScreen extends StatefulWidget {
  const CareHomeScreen({super.key});

  /// Where the last sheet is kept (the database's own key-value table).
  static const metaKey = SyncEngine.careSheetKey;

  @override
  State<CareHomeScreen> createState() => _CareHomeScreenState();
}

class _CareHomeScreenState extends State<CareHomeScreen>
    with WidgetsBindingObserver {
  late final SyncEngine _engine;
  StreamSubscription<SyncStatus>? _status;
  CareSheet? _sheet;
  DateTime? _at;
  var _offline = false;
  var _loading = false;
  DateTime? _asked;

  /// Wakes the page when the care begins (the rest of the page comes then)
  /// or ends (the page goes, also without connection).
  Timer? _next;

  @override
  void initState() {
    super.initState();
    _engine = AppScope.read(context).engine!;
    try {
      final saved = jsonDecode(
        _engine.store.getMeta(CareHomeScreen.metaKey) ?? 'null',
      );
      if (saved is Map) {
        _sheet = CareSheet.fromJson((saved['sheet'] as Map).cast());
        _at = DateTime.tryParse(saved['at'] as String? ?? '')?.toLocal();
      }
    } on Object {
      // A copy that no longer reads is fetched again.
    }
    _check();
    WidgetsBinding.instance.addObserver(this);
    // A change in the family: what is shared may have changed too.
    _status = _engine.statusChanges.listen((s) {
      if (s.state == SyncState.idle) unawaited(_load(soon: true));
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    _next?.cancel();
    _status?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (mounted) setState(_check);
      unawaited(_load());
    }
  }

  /// When the end passed, the kept page goes – also when the server cannot
  /// say so, being out of reach; it would end the access anyway. Else the
  /// page wakes at the next turn: the beginning or the end.
  void _check() {
    _next?.cancel();
    final now = DateTime.now();
    final scope = _sheet?.scope;
    final until = scope?.until ?? AppScope.read(context).me?.careUntil;
    if (until != null && !until.isAfter(now)) {
      _sheet = null;
      _engine.store.setMeta(CareHomeScreen.metaKey, null);
      return;
    }
    final turn = switch (scope) {
      final s? when s.from.isAfter(now) => s.from,
      _ => until,
    };
    if (turn == null) return;
    // A timer far ahead is no use; the page is looked at again before.
    final wait = turn.difference(now);
    if (wait > const Duration(days: 40)) return;
    _next = Timer(wait + const Duration(seconds: 1), () {
      if (!mounted) return;
      setState(_check);
      unawaited(_load());
    });
  }

  /// Whether the access ended by the device's clock.
  bool get _over {
    final until = _sheet?.scope.until ?? AppScope.read(context).me?.careUntil;
    return until != null && !until.isAfter(DateTime.now());
  }

  /// Fetches the sheet; with [soon] not again within half a minute.
  Future<void> _load({bool soon = false}) async {
    final now = DateTime.now();
    if (soon &&
        _asked != null &&
        now.difference(_asked!) < const Duration(seconds: 30)) {
      return;
    }
    _asked = now;
    if (mounted) setState(() => _loading = true);
    try {
      final sheet = await _engine.api.careSheet();
      if (!mounted) return;
      _engine.store.setMeta(
        CareHomeScreen.metaKey,
        jsonEncode({
          'at': now.toUtc().toIso8601String(),
          'sheet': sheet.toJson(),
        }),
      );
      setState(() {
        _sheet = sheet;
        _at = now;
        _offline = false;
        _check();
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      if (e.isUnauthorized) {
        // Ended: the sync notices and the app keeps nothing of it.
        unawaited(_engine.sync());
        return;
      }
      setState(() => _offline = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = AppScope.of(context).me;
    // Past its end by this device's clock: the page goes (see [_check]).
    final sheet = _over ? null : _sheet;
    final until = sheet?.scope.until ?? me?.careUntil;
    return SectionPage(
      section: FamioSection.kids,
      title: tr.careHomeTitle,
      subtitle: until == null
          ? null
          : tr.careHomeUntil(_when.format(until.toLocal())),
      actions: [
        BubbleButton(
          icon: AppIcons.arrowsClockwise,
          tooltip: tr.commonRefresh,
          onPressed: _loading ? null : () => unawaited(_load()),
        ),
        BubbleButton(
          icon: AppIcons.signOut,
          tooltip: tr.settingsSignOut,
          onPressed: () => signOutAsking(context),
        ),
      ],
      body: sheet == null
          ? Center(
              child: _over
                  // Ended: nothing of it stays to see.
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        tr.careEndedNotice,
                        textAlign: TextAlign.center,
                      ),
                    )
                  : _offline
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(tr.commonLoadingFailed),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: () => unawaited(_load()),
                          child: Text(tr.commonRetry),
                        ),
                      ],
                    )
                  : const CircularProgressIndicator(),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: _CareSheetView(
                sheet: sheet,
                offlineSince: _offline ? _at : null,
              ),
            ),
    );
  }
}

class _CareSheetView extends StatelessWidget {
  const _CareSheetView({required this.sheet, this.offlineSince});

  final CareSheet sheet;
  final DateTime? offlineSince;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = FamioColors.of(context);
    final accent = c.strong(FamioSection.kids);
    final scope = sheet.scope;
    final days = <DateTime, List<CareAppointment>>{};
    for (final a in sheet.appointments) {
      final start = a.allDay ? a.start : a.start.toLocal();
      (days[DateUtils.dateOnly(start)] ??= []).add(a);
    }
    final shared =
        scope.numbers ||
        sheet.children.isNotEmpty ||
        scope.events ||
        sheet.medications.isNotEmpty ||
        sheet.contacts.isNotEmpty;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: 4, bottom: listBottomPadding(context)),
      children: [
        // Before the care begins only the period and the children's names
        // come from the server.
        if (DateTime.now().isBefore(scope.from))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SoftCard(
              child: Text(
                tr.careBeginsLater(_when.format(scope.from.toLocal())),
              ),
            ),
          ),
        if (offlineSince case final at?)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Icon(AppIcons.cloudSlash, size: 18, color: c.inkSoft),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr.careOffline(_when.format(at)),
                    style: TextStyle(color: c.inkSoft),
                  ),
                ),
              ],
            ),
          ),
        if (scope.numbers) ...[
          ListHeading(tr.kidsEmergencyTitle, color: accent),
          ...emergencyNumberCards(context),
        ],
        for (final child in sheet.children) _CareChildCard(child: child),
        if (scope.events) ...[
          ListHeading(tr.careAppointments, color: accent),
          if (days.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                tr.careNoAppointments,
                style: TextStyle(color: c.inkSoft),
              ),
            ),
          for (final MapEntry(key: day, value: list) in days.entries) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
              child: Text(_day.format(day), style: theme.textTheme.titleSmall),
            ),
            for (final a in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _AppointmentCard(appointment: a),
              ),
          ],
        ],
        if (sheet.medications.isNotEmpty) ...[
          ListHeading(tr.careMedications, color: accent),
          for (final m in sheet.medications)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _MedicationCard(medication: m),
            ),
        ],
        if (sheet.contacts.isNotEmpty) ...[
          ListHeading(tr.sectionContacts, color: accent),
          for (final contact in sheet.contacts)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ContactCard(contact: contact),
            ),
        ],
        if (!shared)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(tr.careNothingShared),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
          child: Text(
            [
              if (sheet.by case final by?) '${tr.careSetUpBy(by)}.',
              tr.careEndsByItself,
            ].join(' '),
            style: theme.textTheme.bodySmall,
          ),
        ),
        const SizedBox(height: 16),
        // Ends the access now: the account and its data go (#316).
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            icon: const Icon(AppIcons.userMinus),
            label: Text(tr.settingsDeleteAccount),
            onPressed: () => deleteOwnAccount(context),
          ),
        ),
      ],
    );
  }
}

class _CareChildCard extends StatelessWidget {
  const _CareChildCard({required this.child});

  final CareChild child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final info = child.emergency;
    final born = child.birthDate;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: SoftCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: Color(child.color ?? 0xFFDB4A7E),
                  foregroundColor: Colors.white,
                  child: Text(
                    child.name.isEmpty ? '?' : child.name.characters.first,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(child.name, style: theme.textTheme.titleLarge),
                ),
              ],
            ),
            if (born != null)
              EmergencyFact(
                tr.kidsAge,
                tr.kidsAgeBornBorn(
                  ageLabel(
                    Child(id: child.id, name: child.name, birthDate: born),
                  ),
                  DateFormat.yMd(appLanguage).format(born),
                ),
              ),
            if (info != null) ...[
              EmergencyFact(tr.kidsAllergies, info.allergies, important: true),
              EmergencyFact(
                tr.kidsPreexisting,
                info.conditions,
                important: true,
              ),
              EmergencyFact(tr.kidsLongTermMedication, info.medications),
              EmergencyFact(tr.kidsBloodType, info.bloodType),
              EmergencyFact(tr.kidsInsurance, info.insurance),
              EmergencyFact(tr.kidsInsuranceNo, info.insuranceNumber),
              EmergencyFact(tr.kidsNotes, info.note),
            ],
            if (child.doctor case final doctor?) ...[
              const SizedBox(height: 8),
              ContactCard(contact: doctor, color: theme.colorScheme.error),
            ],
          ],
        ),
      ),
    );
  }
}

class _AppointmentCard extends StatelessWidget {
  const _AppointmentCard({required this.appointment});

  final CareAppointment appointment;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = FamioColors.of(context);
    final a = appointment;
    final time = a.allDay
        ? tr.commonAllDay
        : '${DateFormat.Hm(appLanguage).format(a.start.toLocal())}–'
              '${DateFormat.Hm(appLanguage).format(a.end.toLocal())}';
    final details = [
      if (a.location.isNotEmpty) a.location,
      if (a.who.isNotEmpty) a.who.join(', '),
      if (a.bringer case final b?) tr.careBrings(b),
      if (a.picker case final p?) tr.carePicksUp(p),
    ];
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(time, style: theme.textTheme.labelLarge),
          Text(a.title, style: theme.textTheme.titleMedium),
          if (details.isNotEmpty)
            Text(details.join(' · '), style: TextStyle(color: c.inkSoft)),
          if (a.notes.isNotEmpty) Text(a.notes),
          if (a.mine)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                tr.careYouAreOn,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: c.text(c.strong(FamioSection.kids)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MedicationCard extends StatelessWidget {
  const _MedicationCard({required this.medication});

  final Medication medication;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m = medication;
    // 1 January 2024 was a Monday.
    final weekdays = [
      for (final d in m.weekdays.toList()..sort())
        DateFormat.E(appLanguage).format(DateTime(2024, 1, d)),
    ];
    final when = m.asNeeded
        ? tr.careAsNeeded
        : [...weekdays, ...m.times].join(', ');
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            m.personName.isEmpty ? m.name : '${m.name} · ${m.personName}',
            style: theme.textTheme.titleMedium,
          ),
          if (m.dose.isNotEmpty) Text(m.dose),
          if (when.isNotEmpty) Text(when),
          if (m.notes.isNotEmpty) Text(m.notes),
        ],
      ),
    );
  }
}
