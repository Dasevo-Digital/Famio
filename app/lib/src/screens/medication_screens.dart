import 'package:clock/clock.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/country.dart';
import '../data/family_data.dart';
import '../data/family_extras.dart';
import '../design/app_icons.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../format.dart';
import '../widgets/data_builder.dart';
import '../widgets/member_avatar.dart';
import '../widgets/sync_status_icon.dart';
import '../widgets/undo_delete.dart';
import '../l10n.dart';
import '../widgets/notification_ask.dart';
import '../widgets/unsaved_input.dart';
import '../widgets/who_sees.dart';

const _collections = {
  Collections.medications,
  Collections.medicationIntakes,
  Collections.shoppingLists,
  'members',
};

List<String> get _weekdayShort => weekdaysShort();

/// Medication plans: today's doses to tick off, supplies and refills.
class MedicationScreen extends StatelessWidget {
  const MedicationScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final color = c.strong(FamioSection.health);
    return SectionPage(
      maxBodyWidth: 960,
      section: FamioSection.health,
      title: tr.commonMedications,
      subtitle: tr.medsDosesViewSupplyUnder,
      actions: const [SyncStatusIcon()],
      // Plans are for adults (the server sees to it as well).
      floating: AppScope.of(context).me?.isChild ?? false
          ? null
          : AddButton(
              color: color,
              tooltip: tr.medsAddMedication,
              onPressed: () => showMedicationEditor(context),
            ),
      body: DataBuilder(
        collections: _collections,
        builder: (context, engine) {
          final meds = engine.medications;
          final today = DateUtils.dateOnly(clock.now());
          final doses = [
            for (final m in meds)
              for (final at in m.dosesOn(today)) (m, at),
          ]..sort((a, b) => a.$2.compareTo(b.$2));
          return ListView(
            padding: EdgeInsets.only(bottom: listBottomPadding(context)),
            children: [
              const _Disclaimer(),
              if (meds.isEmpty)
                EmptyHint(
                  icon: AppIcons.pillBottle,
                  color: color,
                  text: tr.medsNoMedicationsYetFamio,
                ),
              if (doses.isNotEmpty) ...[
                ListHeading(tr.commonToday, color: color),
                for (final (m, at) in doses)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _DoseTile(medication: m, at: at, engine: engine),
                  ),
              ],
              if (meds.isNotEmpty) ListHeading(tr.medsAllMedications),
              for (final m in meds)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _MedicationCard(medication: m, engine: engine),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _Disclaimer extends StatelessWidget {
  const _Disclaimer();

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SoftCard(
        color: c.tint(FamioSection.health),
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(AppIcons.info, color: c.strong(FamioSection.health)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(switch (familyCountry) {
                FamilyCountry.de => tr.medsFamioOnlyRemindsYou,
                FamilyCountry.at => tr.medsFamioOnlyRemindsYouAt,
                FamilyCountry.ch => tr.medsFamioOnlyRemindsYouCh,
              }),
            ),
          ],
        ),
      ),
    );
  }
}

class _DoseTile extends StatelessWidget {
  const _DoseTile({
    required this.medication,
    required this.at,
    required this.engine,
  });

  final Medication medication;
  final DateTime at;
  final SyncEngine engine;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final theme = Theme.of(context);
    final intake = engine.intakeAt(medication, at);
    final overdue =
        intake == null &&
        DateTime.now().isAfter(at.add(const Duration(minutes: 30)));
    final status = intake == null
        ? (overdue ? tr.medsStillOpen : null)
        : intake.skipped
        ? tr.medsSkipped
        : tr.medsTakenTime(
            timeLabel(intake.at),
            intake.byId != engine.memberId
                ? ' · ${engine.member(intake.byId)?.name ?? ''}'
                : '',
          );
    final time = Text(
      timeLabel(at),
      style: theme.textTheme.titleMedium?.copyWith(
        color: overdue ? c.danger : null,
      ),
    );
    final what = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          [
            medication.name,
            if (medication.personName.isNotEmpty) medication.personName,
          ].join(' · '),
          style: theme.textTheme.titleSmall?.copyWith(
            decoration: intake != null ? TextDecoration.lineThrough : null,
          ),
        ),
        Text(
          [
            if (medication.dose.isNotEmpty) medication.dose,
            ?status,
          ].join(' · '),
          style: theme.textTheme.bodySmall?.copyWith(
            color: overdue ? c.danger : null,
          ),
        ),
      ],
    );
    final actions = [
      if (intake == null) ...[
        TextButton(
          onPressed: () =>
              engine.recordIntake(medication, scheduled: at, skipped: true),
          child: Text(tr.medsSkip),
        ),
        IconButton.filled(
          tooltip: tr.medsTaken,
          style: IconButton.styleFrom(
            backgroundColor: c.strong(FamioSection.health),
          ),
          icon: const Icon(AppIcons.check, color: Colors.white),
          onPressed: () => engine.recordIntake(medication, scheduled: at),
        ),
      ] else if (engine.mayChangeHealthRecord(
        Collections.medicationIntakes,
        intake.id,
      ))
        // Children take back only what they ticked off (#539).
        IconButton(
          tooltip: tr.commonUndo,
          icon: const Icon(AppIcons.rotateCcw),
          onPressed: () => engine.deleteIntake(intake.id),
        ),
    ];
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      // With large text the buttons go under the medicine, which would
      // have no room beside them (#485).
      child: largeText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                time,
                what,
                if (actions.isNotEmpty)
                  Wrap(alignment: WrapAlignment.end, children: actions),
              ],
            )
          : Row(
              children: [
                SizedBox(width: 52, child: time),
                Expanded(child: what),
                ...actions,
              ],
            ),
    );
  }
}

class _MedicationCard extends StatelessWidget {
  const _MedicationCard({required this.medication, required this.engine});

  final Medication medication;
  final SyncEngine engine;

  /// Shopping lists, not packing lists.
  List<ShoppingList> get _lists =>
      engine.shoppingLists.where((l) => !l.packing).toList();

  /// On a list everyone who cares for the plan sees, a list kept to some
  /// before the family's (a medicine is health data, the family's list also
  /// reaches guests and Home Assistant); with none such, the member picks
  /// one (#544: the first list could be a private one).
  Future<void> _toShopping(BuildContext context) async {
    final lists = _lists;
    if (lists.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final care = medication.careIds;
    bool reachesAll(ShoppingList l) =>
        l.visibleTo == null || care.every((id) => l.visibleTo!.contains(id));
    final list =
        lists.where((l) => l.visibleTo != null && reachesAll(l)).firstOrNull ??
        lists.where(reachesAll).firstOrNull ??
        (lists.length == 1
            ? lists.single
            : await showDialog<ShoppingList>(
                context: context,
                builder: (context) => SimpleDialog(
                  title: Text(tr.commonWhichList),
                  children: [
                    for (final l in lists)
                      SimpleDialogOption(
                        onPressed: () => Navigator.pop(context, l),
                        child: Text(l.name),
                      ),
                  ],
                ),
              ));
    if (list == null) return;
    engine.addToShoppingList(list.id, [
      Ingredient(name: tr.medsPharmacyItem(medication.name)),
    ]);
    messenger.showSnackBar(SnackBar(content: Text(tr.medsList(list.name))));
  }

  /// An as-needed dose has no tile to take it back on, so the message does
  /// (#481); later on the history in the editor.
  void _takeNow(BuildContext context) {
    final messenger = ScaffoldMessenger.of(context);
    final id = engine.recordIntake(medication);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          // With an action a snack bar would stay until tapped.
          persist: false,
          content: Text(
            tr.medsIntakeNoted(medication.name, timeLabel(DateTime.now())),
          ),
          action: SnackBarAction(
            label: tr.commonUndo,
            onPressed: () => engine.deleteIntake(id),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final theme = Theme.of(context);
    final m = medication;
    final supply = engine.supplyOf(m, clock.now());
    final left = supply?.left;
    final low = supply?.low ?? false;
    final last = m.asNeeded ? engine.intakes(m.id).firstOrNull : null;
    final schedule = m.asNeeded
        ? tr.medsNeeded
        : [
            m.times.join(', '),
            if (m.weekdays.isNotEmpty && m.weekdays.length < 7)
              (m.weekdays.toList()..sort())
                  .map((d) => _weekdayShort[d - 1])
                  .join(', '),
            if (m.end != null)
              tr.medsCardUntil(DateFormat.yMd(appLanguage).format(m.end!)),
          ].join(' · ');
    return SoftCard(
      onTap: engine.me?.isChild ?? false
          ? null
          : () => showMedicationEditor(context, medication: m),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconBlob(
                AppIcons.pill,
                color: c.strong(FamioSection.health),
                size: 40,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(m.name, style: theme.textTheme.titleMedium),
                    Text(
                      [
                        if (m.personName.isNotEmpty) m.personName,
                        if (m.dose.isNotEmpty) m.dose,
                        schedule,
                      ].join(' · '),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              for (final id in m.careIds.take(3))
                if (engine.member(id) case final member?)
                  Padding(
                    padding: const EdgeInsets.only(left: 2),
                    child: MemberAvatar(member, radius: 11),
                  ),
            ],
          ),
          if (left != null || m.asNeeded) const SizedBox(height: 8),
          if (left != null)
            Row(
              children: [
                Icon(
                  low ? AppIcons.warningCircle : AppIcons.package,
                  size: 18,
                  color: low ? c.danger : c.inkSoft,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    left <= 0
                        ? tr.medsSupplyUsedUp
                        : tr.medsCountLeftLasts(
                            exact(left, 2),
                            supply!.untilEnd
                                ? tr.medsLastsUntilEnd
                                : switch (supply.days) {
                                    null || < 0 => '',
                                    final days => tr.medsLastsAboutDaysDays(
                                      days,
                                    ),
                                  },
                          ),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: low ? c.danger : null,
                    ),
                  ),
                ),
                if (low && _lists.isNotEmpty)
                  TextButton(
                    onPressed: () => _toShopping(context),
                    child: Text(tr.medsBuyMore),
                  ),
              ],
            ),
          if (m.asNeeded)
            Row(
              children: [
                Expanded(
                  child: Text(
                    last == null
                        ? tr.medsNotTakenYet
                        : tr.medsLastTime(dateTimeLabel(last.at)),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(AppIcons.check, size: 18),
                  label: Text(tr.medsTakenNow),
                  onPressed: () => _takeNow(context),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Why the plan cannot be saved yet, below the choice it is about.
class _Error extends StatelessWidget {
  const _Error(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.error,
        ),
      ),
    );
  }
}

Future<void> showMedicationEditor(
  BuildContext context, {
  Medication? medication,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => _MedicationEditor(medication: medication),
  ),
);

class _MedicationEditor extends StatefulWidget {
  const _MedicationEditor({this.medication});

  final Medication? medication;

  @override
  State<_MedicationEditor> createState() => _MedicationEditorState();
}

class _MedicationEditorState extends State<_MedicationEditor>
    with UnsavedInput {
  late final Medication? _old = widget.medication;
  late final _name = TextEditingController(text: _old?.name);
  late final _person = TextEditingController(text: _old?.personName);

  /// The child the plan is for, when chosen as one of the family's
  /// children (#342): its report for the doctor lists the plan. Typing
  /// another name in the field undoes it.
  late String? _childId = _old?.childId;
  late final _dose = TextEditingController(text: _old?.dose);
  late final _perDose = TextEditingController(text: exact(_old?.perDose ?? 1));
  late final _notes = TextEditingController(text: _old?.notes);

  /// What the stock field shows when the editor opens: what is left.
  /// Read with the field, before anything is typed (a late field read
  /// first at saving would hold the typed text, #480).
  late final String _stockBefore = _old?.stock == null
      ? ''
      : exact(
          _old!.left(AppScope.engineOf(context).takenSinceCount(_old)) ?? 0,
        );
  late final _stock = TextEditingController(text: _stockBefore);
  late var _refillDays = _old?.refillDays ?? 7;
  late final _times = [...?_old?.times];
  late var _weekdays = {...?_old?.weekdays};
  late var _start = _old?.start ?? DateUtils.dateOnly(DateTime.now());
  late DateTime? _end = _old?.end;
  late var _asNeeded = _old?.asNeeded ?? false;
  late final List<String> _careIds = [
    ...?_old?.careIds,
    if (_old == null) AppScope.engineOf(context).memberId,
  ];

  @override
  Object? get input => [
    _name,
    _person,
    _childId,
    _dose,
    _perDose,
    _notes,
    _stock,
    _refillDays,
    {..._times},
    _weekdays,
    _start,
    _end,
    _asNeeded,
    {..._careIds},
  ];

  @override
  void dispose() {
    for (final c in [_name, _person, _dose, _perDose, _notes, _stock]) {
      c.dispose();
    }
    super.dispose();
  }

  /// What keeps the plan from being saved, shown where it is (#544); the
  /// editor scrolls to the first such message, which may be out of sight.
  String? _nameError, _timesError, _endError, _stockError, _perDoseError;
  final _nameKey = GlobalKey(),
      _timesKey = GlobalKey(),
      _endKey = GlobalKey(),
      _stockKey = GlobalKey();

  void _showFirstError() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final key = _nameError != null
          ? _nameKey
          : _timesError != null
          ? _timesKey
          : _endError != null
          ? _endKey
          : _stockKey;
      final at = key.currentContext;
      if (at != null && at.mounted) {
        Scrollable.ensureVisible(
          at,
          alignment: 0.3,
          duration: const Duration(milliseconds: 250),
        );
      }
    });
  }

  void _save() {
    final name = _name.text.trim();
    setState(() {
      _nameError = name.isEmpty ? tr.kidsLogPleaseEnterMedication : null;
      // Without times and not "only as needed" a plan never shows up.
      _timesError = !_asNeeded && _times.isEmpty ? tr.medsTimesMissing : null;
      _endError = !_asNeeded && _end != null && _end!.isBefore(_start)
          ? tr.commonEndBeforeStart
          : null;
      _stockError =
          _stock.text.trim().isNotEmpty &&
              _stock.text != _stockBefore &&
              plainNumber(_stock.text) == null
          ? tr.commonNumberNeeded
          : null;
      // A dose of nothing would last forever.
      _perDoseError =
          _perDose.text.trim().isNotEmpty &&
              (plainNumber(_perDose.text) ?? 0) <= 0
          ? tr.commonNumberNeeded
          : null;
    });
    if (_nameError != null ||
        _timesError != null ||
        _endError != null ||
        _stockError != null ||
        _perDoseError != null) {
      _showFirstError();
      return;
    }
    final engine = AppScope.engineOf(context);
    engine.saveMedication(_edited(engine), opened: _old);
    // Planned doses remind whoever cares for them (#503).
    if (!_asNeeded && _careIds.contains(engine.memberId)) {
      askForNotifications(context);
    }
    Navigator.pop(context);
  }

  /// The plan as entered.
  Medication _edited(SyncEngine engine) {
    // Only a changed count restarts the stock calculation. The field shows
    // what is left; untouched, the stored count and its day stay, or the
    // doses taken since would be taken off once more (#480). Another number
    // of pieces per dose holds from now on: what is left is the new count,
    // or it would change the doses taken before, too (#653).
    final perDose = plainNumber(_perDose.text) ?? 1;
    final typed = _stock.text != _stockBefore;
    final recount = typed || (_old != null && perDose != _old.perDose);
    final stock = typed
        ? plainNumber(_stock.text)
        : recount
        ? _old!.left(engine.takenSinceCount(_old))
        : _old?.stock;
    return Medication(
      id: _old?.id ?? newId(),
      name: _name.text.trim(),
      personName: _person.text.trim(),
      childId: _childId,
      dose: _dose.text.trim(),
      perDose: perDose,
      times: _asNeeded ? const [] : (_times..sort()),
      weekdays: _weekdays,
      start: _start,
      end: _end,
      stock: stock,
      stockAt: stock == null
          ? null
          : recount || _old?.stockAt == null
          ? DateTime.now()
          : _old!.stockAt,
      refillDays: _refillDays,
      notes: _notes.text.trim(),
      careIds: _careIds,
      asNeeded: _asNeeded,
    );
  }

  Future<void> _addTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 8, minute: 0),
    );
    if (picked == null) return;
    final text =
        '${picked.hour.toString().padLeft(2, '0')}:'
        '${picked.minute.toString().padLeft(2, '0')}';
    if (!_times.contains(text)) setState(() => _times.add(text));
  }

  Future<DateTime?> _pickDay(DateTime initial, {DateTime? notBefore}) {
    final first = notBefore ?? DateTime(initial.year - 2);
    return showFamioDatePicker(
      context: context,
      initialDate: initial.isBefore(first) ? first : initial,
      firstDate: first,
      lastDate: DateTime(initial.year + 3),
    );
  }

  @override
  Widget build(BuildContext context) {
    final engine = AppScope.engineOf(context);
    final c = FamioColors.of(context);
    final tint = c.tint(FamioSection.health);
    final day = DateFormat.yMd(appLanguage);
    // Members and children apart: a child chosen is linked by its id, a
    // member who has the same name is not.
    final members = {
      for (final m in engine.members.where((m) => !m.isGuest)) m.name,
    }.toList();
    final children = engine.children;
    return SectionPage(
      maxBodyWidth: 720,
      section: FamioSection.health,
      title: _old == null ? tr.medsNewMedication : _old.name,
      actions: [
        if (_old != null)
          BubbleButton(
            icon: AppIcons.trash,
            tooltip: tr.commonDelete,
            color: c.danger,
            onPressed: () {
              deleteWithUndo(
                context,
                what: _old.name,
                collections: const {
                  Collections.medications,
                  Collections.medicationIntakes,
                },
                delete: () => engine.deleteMedication(_old.id),
              );
              Navigator.pop(context);
            },
          ),
        BubbleButton(
          icon: AppIcons.check,
          tooltip: tr.commonSave,
          color: Colors.white,
          background: c.strong(FamioSection.health),
          onPressed: _save,
        ),
      ],
      body: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: _nameKey,
              controller: _name,
              autofocus: _old == null,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) {
                if (_nameError != null) setState(() => _nameError = null);
              },
              decoration: InputDecoration(
                labelText: tr.kidsLogMedication,
                errorText: _nameError,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _person,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: tr.medsWhom),
              onChanged: (text) {
                final child = children
                    .where((c) => c.id == _childId)
                    .firstOrNull;
                if (child != null && text.trim() != child.name.trim()) {
                  setState(() => _childId = null);
                }
              },
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final name in members)
                  ActionChip(
                    label: Text(name),
                    onPressed: () => setState(() {
                      _person.text = name;
                      _childId = null;
                    }),
                  ),
                for (final child in children)
                  ActionChip(
                    avatar: const Icon(AppIcons.baby, size: 18),
                    label: Text(child.name),
                    onPressed: () => setState(() {
                      _person.text = child.name;
                      _childId = child.id;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _dose,
              decoration: InputDecoration(
                labelText: tr.medsDosePrescribed,
                hintText: tr.medsEG1Tablet,
                helperText: tr.medsPrescribedDoctorPackageLeaflet,
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr.medsOnlyNeeded),
              subtitle: Text(tr.medsWithoutFixedTimesReminders),
              value: _asNeeded,
              onChanged: (v) => setState(() => _asNeeded = v),
            ),
            if (!_asNeeded) ...[
              ListHeading(tr.medsTimesTakeReminder),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in _times..sort())
                    InputChip(
                      avatar: const Icon(AppIcons.alarm, size: 18),
                      label: Text(t),
                      onDeleted: () => setState(() => _times.remove(t)),
                    ),
                  ActionChip(
                    avatar: const Icon(AppIcons.plus, size: 18),
                    label: Text(tr.commonTime),
                    onPressed: _addTime,
                  ),
                ],
              ),
              if (_timesError != null && _times.isEmpty)
                _Error(_timesError!, key: _timesKey),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var d = 1; d <= 7; d++)
                    FilterChip(
                      label: Text(_weekdayShort[d - 1]),
                      showCheckmark: false,
                      selectedColor: tint,
                      selected: _weekdays.isEmpty || _weekdays.contains(d),
                      onSelected: (on) {
                        final days = _weekdays.isEmpty
                            ? {1, 2, 3, 4, 5, 6, 7}
                            : {..._weekdays};
                        on ? days.add(d) : days.remove(d);
                        if (days.isEmpty) return;
                        setState(
                          () => _weekdays = days.length == 7 ? {} : days,
                        );
                      },
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  InputChip(
                    label: Text(tr.medsDate(day.format(_start))),
                    onPressed: () async {
                      final d = await _pickDay(_start);
                      if (d != null) setState(() => _start = d);
                    },
                  ),
                  InputChip(
                    label: Text(
                      _end == null
                          ? tr.medsPermanently
                          : tr.medsUntilDate(day.format(_end!)),
                    ),
                    onPressed: () async {
                      // The last day cannot lie before the first.
                      final d = await _pickDay(
                        _end ?? _start,
                        notBefore: _start,
                      );
                      if (d != null) {
                        setState(() {
                          _end = d;
                          _endError = null;
                        });
                      }
                    },
                    onDeleted: _end == null
                        ? null
                        : () => setState(() {
                            _end = null;
                            _endError = null;
                          }),
                  ),
                ],
              ),
              if (_endError != null && _end != null && _end!.isBefore(_start))
                _Error(_endError!, key: _endKey),
            ],
            ListHeading(tr.conflictsPantry),
            Row(
              key: _stockKey,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: _stock,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) {
                      if (_stockError != null) {
                        setState(() => _stockError = null);
                      }
                    },
                    decoration: InputDecoration(
                      labelText: tr.medsPiecesStock,
                      helperText: tr.medsLeaveEmptyIfDoesn,
                      errorText: _stockError,
                      errorMaxLines: 4,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _perDose,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) {
                      if (_perDoseError != null) {
                        setState(() => _perDoseError = null);
                      }
                    },
                    decoration: InputDecoration(
                      labelText: tr.medsPiecesPerDose,
                      errorText: _perDoseError,
                      errorMaxLines: 4,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            DropdownListTile<int>(
              contentPadding: EdgeInsets.zero,
              title: tr.medsWarnWhenSupplyLasts,
              value: _refillDays,
              items: [
                for (final d in [3, 5, 7, 10, 14, 21])
                  DropdownMenuItem(
                    value: d,
                    child: Text(tr.commonDaysCount(d)),
                  ),
              ],
              onChanged: (v) => setState(() => _refillDays = v ?? 7),
            ),
            ListHeading(tr.medsWhoSeesGetsReminded),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final m in engine.members.where(
                  (m) => !m.isGuest && !m.isService,
                ))
                  FilterChip(
                    avatar: MemberAvatar(m, radius: 10),
                    label: Text(m.name),
                    selectedColor: tint,
                    selected: _careIds.contains(m.id),
                    // Someone has to stay: nobody chosen is not "everyone".
                    onSelected: !_careIds.contains(m.id) || _careIds.length > 1
                        ? (on) => setState(
                            () =>
                                on ? _careIds.add(m.id) : _careIds.remove(m.id),
                          )
                        : null,
                  ),
              ],
            ),
            WhoSees(
              collection: Collections.medications,
              id: _old?.id,
              data: (engine) =>
                  engine.medicationData(_edited(engine), opened: _old),
              choice: [_careIds],
            ),
            const SizedBox(height: 4),
            Text(
              tr.medsHealthDataOnlyThose,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notes,
              minLines: 2,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: tr.commonNotes,
                hintText: tr.medsEGFoodPrescribed,
              ),
            ),
            if (_old != null) ...[
              ListHeading(tr.pregnancyHistory),
              DataBuilder(
                collections: const {Collections.medicationIntakes},
                builder: (context, engine) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final i in engine.intakes(_old.id).take(20))
                      _IntakeTile(intake: i, engine: engine),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One dose in the history: its time can be corrected, the entry deleted
/// (#481).
class _IntakeTile extends StatelessWidget {
  const _IntakeTile({required this.intake, required this.engine});

  final MedicationIntake intake;
  final SyncEngine engine;

  /// Asks for the time only. One that is still to come today was yesterday:
  /// the evening's dose, entered in the morning.
  Future<void> _changeTime(BuildContext context) async {
    final before = intake.at;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(before),
    );
    if (picked == null) return;
    DateTime on(int day) =>
        DateTime(before.year, before.month, day, picked.hour, picked.minute);
    final at = on(before.day);
    engine.moveIntake(
      intake.id,
      at.isAfter(DateTime.now()) ? on(before.day - 1) : at,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final i = intake;
    final mayChange = engine.mayChangeHealthRecord(
      Collections.medicationIntakes,
      i.id,
    );
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        i.skipped ? AppIcons.x : AppIcons.check,
        color: i.skipped ? c.inkSoft : c.strong(FamioSection.health),
      ),
      title: Text(
        i.skipped
            ? tr.medsSkippedTime(timeLabel(i.scheduled ?? i.at))
            : tr.medsTakenTime2(dateTimeLabel(i.at)),
      ),
      subtitle: Text(engine.member(i.byId)?.name ?? ''),
      trailing: !mayChange
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!i.skipped)
                  IconButton(
                    icon: const Icon(AppIcons.pencilSimple, size: 18),
                    tooltip: tr.medsIntakeChangeTime,
                    onPressed: () => _changeTime(context),
                  ),
                IconButton(
                  icon: const Icon(AppIcons.trash, size: 18),
                  tooltip: tr.medsIntakeDelete,
                  onPressed: () => deleteWithUndo(
                    context,
                    message: tr.medsIntakeDeleted,
                    collections: const {Collections.medicationIntakes},
                    delete: () => engine.deleteIntake(i.id),
                  ),
                ),
              ],
            ),
    );
  }
}
