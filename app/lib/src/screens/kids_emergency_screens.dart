import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../data/country.dart';
import '../data/family_data.dart';
import '../data/health_logic.dart';
import '../data/kids_logic.dart';
import '../design/app_icons.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../widgets/data_builder.dart';
import '../widgets/phone.dart';
import '../widgets/unsaved_input.dart';
import 'contacts_screens.dart';
import '../format.dart';
import '../l10n.dart';

/// A number to call and what it is for. [dial] is null for a service
/// without one number (the Swiss doctors' service differs by canton).
typedef EmergencyNumber = ({String? dial, String title, String subtitle});

/// The numbers of the family's country (official lists, see the sources
/// page); the first one is the emergency number. 112 works in all three.
List<EmergencyNumber> get emergencyNumbers => switch (familyCountry) {
  FamilyCountry.de => [
    (
      dial: '112',
      title: '112 – ${tr.kidsEmergency}',
      subtitle: tr.kidsAmbulanceFireBrigade,
    ),
    (
      dial: '116117',
      title: tr.kidsOutHoursMedicalService,
      subtitle: tr.kids116117WhenPractice,
    ),
    (
      dial: '03019240',
      title: tr.kidsPoisonControl,
      subtitle: tr.kids03019240ReachableNationwide,
    ),
  ],
  // oesterreich.gv.at, gesundheit.gv.at (Ärztenotdienst, VIZ), 1450.at.
  FamilyCountry.at => [
    (
      dial: '144',
      title: '144 – ${tr.emergencyRescue}',
      subtitle: tr.emergencyRescueNote,
    ),
    (
      dial: '1450',
      title: tr.emergencyHealthLineAt,
      subtitle: tr.emergencyHealthLineAtNote,
    ),
    (
      dial: '141',
      title: tr.emergencyDoctorsAt,
      subtitle: tr.emergencyDoctorsAtNote,
    ),
    (
      dial: '+4314064343',
      title: tr.emergencyPoisonAt,
      subtitle: tr.emergencyPoisonAtNote,
    ),
  ],
  // BAKOM (Notrufnummern), Tox Info Suisse.
  FamilyCountry.ch => [
    (
      dial: '144',
      title: '144 – ${tr.emergencyRescue}',
      subtitle: tr.emergencyRescueNote,
    ),
    // l10n: Name des Dienstes
    (dial: '145', title: 'Tox Info Suisse', subtitle: tr.emergencyPoisonChNote),
    (
      dial: null,
      title: tr.emergencyDoctorsCh,
      subtitle: tr.emergencyDoctorsChNote,
    ),
  ],
};

/// The emergency numbers as large buttons; the first one large and red.
List<Widget> emergencyNumberCards(BuildContext context) {
  final theme = Theme.of(context);
  final danger = theme.colorScheme.error;
  final numbers = emergencyNumbers;
  return [
    for (final (i, n) in numbers.indexed)
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: SoftCard(
          color: i == 0 ? danger : danger.withValues(alpha: 0.12),
          onTap: n.dial == null ? null : () => callNumber(context, n.dial!),
          padding: EdgeInsets.symmetric(
            horizontal: 18,
            vertical: i == 0 ? 18 : 12,
          ),
          child: Row(
            children: [
              Icon(
                i == 0
                    ? AppIcons.siren
                    : n.dial == null
                    ? AppIcons.info
                    : AppIcons.phoneCall,
                color: i == 0 ? Colors.white : danger,
                size: i == 0 ? 34 : 24,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      n.title,
                      style:
                          (i == 0
                                  ? theme.textTheme.headlineSmall
                                  : theme.textTheme.titleMedium)
                              ?.copyWith(color: i == 0 ? Colors.white : null),
                    ),
                    Text(
                      n.subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: i == 0
                            ? Colors.white.withValues(alpha: 0.9)
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
  ];
}

/// One line of facts on an emergency page; [important] ones in red.
class EmergencyFact extends StatelessWidget {
  const EmergencyFact(
    this.label,
    this.value, {
    super.key,
    this.important = false,
  });

  final String label;
  final String value;
  final bool important;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (value.trim().isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(label, style: theme.textTheme.bodySmall),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontWeight: important ? FontWeight.w800 : null,
                color: important ? theme.colorScheme.error : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The emergency page of [child]: works offline from the local copy.
Future<void> showEmergency(BuildContext context, Child child) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmergencyScreen(childId: child.id),
      ),
    );

class EmergencyScreen extends StatelessWidget {
  const EmergencyScreen({super.key, required this.childId});

  final String childId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final danger = theme.colorScheme.error;
    return DataBuilder(
      collections: const {
        Collections.children,
        Collections.childEntries,
        Collections.childLogs,
        Collections.contacts,
      },
      builder: (context, engine) {
        final child = engine.child(childId);
        if (child == null) {
          return SectionPage(
            section: FamioSection.kids,
            title: tr.kidsEmergencyTitle,
            body: SizedBox.shrink(),
          );
        }
        final info = child.emergency;
        final weight = engine
            .childEntries(child.id)
            .where((e) => e.weightKg != null && !e.dateUnknown)
            .lastOrNull;
        final logs = engine.childLogs(child.id);
        final now = DateTime.now();
        final recentMeds = logs
            .where(
              (l) =>
                  l.kind == LogKind.medication &&
                  now.difference(l.start).inHours < 24,
            )
            .toList();
        final lastTemp = logs
            .where(
              (l) =>
                  l.kind == LogKind.temperature &&
                  now.difference(l.start).inHours < 24,
            )
            .firstOrNull;
        final doctor = engine.contact(info.doctorContactId);
        final others = engine.contacts
            .where((c) => c.childIds.contains(child.id) && c.id != doctor?.id)
            .toList();
        final time = DateFormat.Md(appLanguage).add_jm();

        return SectionPage(
          section: FamioSection.kids,
          title: tr.kidsEmergencyName(child.name),
          subtitle: tr.kidsAlsoWorksWithoutInternet,
          actions: [
            if (!(AppScope.of(context).me?.isChild ?? false))
              BubbleButton(
                icon: AppIcons.pencilSimple,
                tooltip: tr.kidsEditEmergencyData,
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => _EmergencyEditor(child: child),
                  ),
                ),
              ),
          ],
          body: ListView(
            padding: EdgeInsets.only(
              top: 4,
              bottom: listBottomPadding(context),
            ),
            children: [
              ...emergencyNumberCards(context),
              if (doctor != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: ContactCard(contact: doctor, color: danger),
                ),
              const SizedBox(height: 4),
              SoftCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr.kidsPhone5WQuestions,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    for (final (w, text) in [
                      (tr.kidsWhere, tr.kidsDidHappenAddressFloor),
                      (tr.kidsWhat, tr.kidsHappened),
                      (tr.kidsHowMany, tr.kidsAffected),
                      (tr.kidsWhich, tr.kidsInjuriesSymptoms),
                      (tr.kidsWait, tr.kidsQuestionsDoNotHang),
                    ])
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: '$w ',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              TextSpan(text: text),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              SoftCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(child.name, style: theme.textTheme.titleLarge),
                    const SizedBox(height: 6),
                    EmergencyFact(
                      tr.kidsAge,
                      tr.kidsAgeBornBorn(
                        ageLabel(child),
                        DateFormat.yMd(appLanguage).format(child.birthDate),
                      ),
                    ),
                    if (weight != null)
                      EmergencyFact(
                        tr.kidsLogWeight,
                        tr.kidsWeightKgDate(
                          decimal(weight.weightKg!),
                          DateFormat.yMd(appLanguage).format(weight.date),
                        ),
                      ),
                    EmergencyFact(
                      tr.kidsAllergies,
                      info.allergies,
                      important: true,
                    ),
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
                    if (lastTemp?.temperatureC != null)
                      EmergencyFact(
                        tr.kidsLogTemperature,
                        tr.commonAtTime(
                          logText(lastTemp!),
                          time.format(lastTemp.start),
                        ),
                      ),
                    for (final m in recentMeds)
                      EmergencyFact(
                        tr.kidsLastGiven,
                        tr.commonAtTime(logText(m), time.format(m.start)),
                        important: true,
                      ),
                    if (info.isEmpty &&
                        !(AppScope.of(context).me?.isChild ?? false))
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: FilledButton.tonalIcon(
                          icon: const Icon(AppIcons.pencilSimple),
                          label: Text(tr.kidsAddAllergiesPediatricianCo),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => _EmergencyEditor(child: child),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (others.isNotEmpty) ...[
                ListHeading(tr.kidsOtherContacts),
                for (final c in others)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: ContactCard(contact: c),
                  ),
              ],
              const SizedBox(height: 12),
              Text(
                tr.kidsFirstAidChildrenBest,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _EmergencyEditor extends StatefulWidget {
  const _EmergencyEditor({required this.child});

  final Child child;

  @override
  State<_EmergencyEditor> createState() => _EmergencyEditorState();
}

class _EmergencyEditorState extends State<_EmergencyEditor> with UnsavedInput {
  late final EmergencyInfo _info = widget.child.emergency;
  late final _allergies = TextEditingController(text: _info.allergies);
  late final _conditions = TextEditingController(text: _info.conditions);
  late final _medications = TextEditingController(text: _info.medications);
  late final _blood = TextEditingController(text: _info.bloodType);
  late final _insurance = TextEditingController(text: _info.insurance);
  late final _insuranceNumber = TextEditingController(
    text: _info.insuranceNumber,
  );
  late final _note = TextEditingController(text: _info.note);
  late String? _doctor = _info.doctorContactId;

  @override
  Object? get input => [
    _allergies,
    _conditions,
    _medications,
    _blood,
    _insurance,
    _insuranceNumber,
    _note,
    _doctor,
  ];

  @override
  void dispose() {
    for (final c in [
      _allergies,
      _conditions,
      _medications,
      _blood,
      _insurance,
      _insuranceNumber,
      _note,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final engine = AppScope.engineOf(context);
    final current = engine.child(widget.child.id) ?? widget.child;
    engine.saveChild(
      Child(
        id: current.id,
        name: current.name,
        birthDate: current.birthDate,
        color: current.color,
        photo: current.photo,
        guardianIds: current.guardianIds,
        sex: current.sex,
        emergency: EmergencyInfo(
          allergies: _allergies.text.trim(),
          conditions: _conditions.text.trim(),
          medications: _medications.text.trim(),
          bloodType: _blood.text.trim(),
          insurance: _insurance.text.trim(),
          insuranceNumber: _insuranceNumber.text.trim(),
          doctorContactId: _doctor,
          note: _note.text.trim(),
        ),
      ),
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final engine = AppScope.engineOf(context);
    final doctors = engine.contacts
        .where(
          (c) =>
              c.role == ContactRole.pediatrician ||
              c.role == ContactRole.doctor ||
              c.id == _doctor,
        )
        .toList();
    Widget field(TextEditingController c, String label, {String? hint}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            controller: c,
            minLines: 1,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: label, hintText: hint),
          ),
        );
    return SectionPage(
      section: FamioSection.kids,
      title: tr.kidsEmergencyData,
      subtitle: widget.child.name,
      actions: [
        ColorButton(
          label: tr.commonSave,
          color: FamioColors.of(context).strong(FamioSection.kids),
          onPressed: _save,
        ),
      ],
      body: ListView(
        padding: EdgeInsets.only(top: 8, bottom: listBottomPadding(context)),
        children: [
          ListHeading(tr.kidsPediatrician),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final d in doctors)
                ChoiceChip(
                  label: Text(d.name),
                  selected: _doctor == d.id,
                  onSelected: (on) =>
                      setState(() => _doctor = on ? d.id : null),
                ),
              ActionChip(
                avatar: const Icon(AppIcons.plus, size: 16),
                label: Text(tr.commonNew),
                onPressed: () async {
                  final created = await showContactEditor(
                    context,
                    role: ContactRole.pediatrician,
                    childId: widget.child.id,
                  );
                  if (created != null) setState(() => _doctor = created.id);
                },
              ),
            ],
          ),
          const SizedBox(height: 16),
          field(_allergies, tr.kidsAllergies, hint: tr.kidsEGPeanutsPenicillin),
          field(_conditions, tr.kidsPreexisting, hint: tr.kidsEGAsthmaHeart),
          field(_medications, tr.kidsLongTermMedication),
          field(_blood, tr.kidsBloodType),
          field(_insurance, tr.kidsInsurance),
          field(_insuranceNumber, tr.kidsInsuranceNumber),
          field(_note, tr.kidsOtherNotes, hint: tr.kidsEGVaccinationRecord),
          Text(
            tr.kidsVisibleChildSGuardians,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
