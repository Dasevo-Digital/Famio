part of '../kids_screens.dart';

Future<void> showChildEditor(BuildContext context, {Child? existing}) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => _ChildEditor(existing: existing)),
    );

class _ChildEditor extends StatefulWidget {
  const _ChildEditor({this.existing});

  final Child? existing;

  @override
  State<_ChildEditor> createState() => _ChildEditorState();
}

class _ChildEditorState extends State<_ChildEditor> with UnsavedInput {
  late final _name = TextEditingController(text: widget.existing?.name);
  late DateTime? _birth = widget.existing?.birthDate;
  late int _color = widget.existing?.color ?? 0xFFDB4A7E;
  late FileRef? _photo = widget.existing?.photo;
  late ChildSex? _sex = widget.existing?.sex;
  // New children start with the family's adults (both parents): someone
  // left out does not see the child at all and would add it a second time.
  // Older children, guests and grandparents are added by hand.
  late final _guardians = <String>{
    ...?widget.existing?.guardianIds,
    if (widget.existing == null) ...[
      ?AppScope.read(context).me?.id,
      for (final m
          in AppScope.read(context).engine?.members ?? const <FamilyMember>[])
        if (m.role == MemberRole.adult) m.id,
    ],
  };
  var _busy = false;

  @override
  Object? get input => [_name, _birth, _color, _photo, _sex, _guardians, _busy];

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final picked = await pickFile(context, imagesOnly: true);
    if (picked == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final ref = await uploadPicked(context, picked);
      if (mounted) setState(() => _photo = ref);
    } on ApiError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _save() {
    if (_name.text.trim().isEmpty || _birth == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr.kidsPleaseEnterNameBirthday)));
      return;
    }
    AppScope.engineOf(context).saveChild(_edited(_birth!));
    Navigator.pop(context);
  }

  /// The child as entered.
  Child _edited(DateTime birthDate) => Child(
    id: widget.existing?.id ?? newId(),
    name: _name.text.trim(),
    birthDate: birthDate,
    color: _color,
    photo: _photo,
    guardianIds: _guardians.toList(),
    sex: _sex,
    emergency: widget.existing?.emergency ?? const EmergencyInfo(),
  );

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(tr.kidsRemoveChildName(widget.existing!.name)),
        content: Text(tr.kidsAllEntriesMilestonesMeasurements),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: Text(tr.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(tr.commonDelete),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    AppScope.engineOf(context).deleteChild(widget.existing!.id);
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final engine = AppScope.engineOf(context);
    final preview = Child(
      id: '',
      name: _name.text,
      birthDate: _birth ?? DateTime.now(),
      color: _color,
      photo: _photo,
    );
    return SectionPage(
      section: FamioSection.kids,
      title: widget.existing == null ? tr.kidsAddChild : tr.settingsEditProfile,
      actions: [
        ColorButton(
          label: tr.commonSave,
          color: Color(_color),
          onPressed: _busy ? null : _save,
        ),
      ],
      body: ListView(
        padding: EdgeInsets.only(top: 8, bottom: listBottomPadding(context)),
        children: [
          Center(
            child: GestureDetector(
              onTap: _busy ? null : _pickPhoto,
              child: Stack(
                children: [
                  _ChildPhoto(child: preview, size: 120),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: BubbleButton(
                      icon: AppIcons.camera,
                      tooltip: tr.kidsChoosePhoto,
                      onPressed: _busy ? null : _pickPhoto,
                      size: 38,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: tr.commonName),
          ),
          ListHeading(tr.commonBirthday),
          Align(
            alignment: Alignment.centerLeft,
            child: InputChip(
              avatar: const Icon(AppIcons.cake, size: 18),
              label: Text(
                _birth == null
                    ? tr.commonPickDate
                    : DateFormat.yMMMMd(appLanguage).format(_birth!),
              ),
              onPressed: () async {
                final now = DateTime.now();
                final picked = await showFamioDatePicker(
                  context: context,
                  initialDate: _birth ?? now,
                  firstDate: DateTime(now.year - 25),
                  lastDate: now,
                );
                if (picked != null) setState(() => _birth = picked);
              },
            ),
          ),
          ListHeading(tr.kidsGender),
          Wrap(
            spacing: 8,
            children: [
              for (final (value, label) in [
                (ChildSex.female, tr.pregnancyGirl),
                (ChildSex.male, tr.pregnancyBoy),
                (null, tr.kidsNotSpecified),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _sex == value,
                  onSelected: (_) => setState(() => _sex = value),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 4),
            child: Text(
              tr.kidsOnlyWhoGrowthCharts,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          ListHeading(tr.kidsColor),
          Wrap(
            children: [
              for (final (i, c) in famioPalette.indexed)
                ColorChoice(
                  color: Color(c),
                  selected: c == _color,
                  onTap: () => setState(() => _color = c),
                  index: i,
                  count: famioPalette.length,
                ),
            ],
          ),
          ListHeading(tr.kidsGuardians),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in engine.members)
                FilterChip(
                  avatar: MemberAvatar(m, radius: 10),
                  label: Text(m.name),
                  selected: _guardians.contains(m.id),
                  onSelected: (on) => setState(
                    () => on ? _guardians.add(m.id) : _guardians.remove(m.id),
                  ),
                ),
            ],
          ),
          WhoSees(
            collection: Collections.children,
            id: widget.existing?.id,
            data: (engine) =>
                engine.childData(_edited(_birth ?? DateTime.now())),
            choice: [_guardians],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 4),
            child: Text(
              tr.kidsOnlyTheySeeDevelopment,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (widget.existing != null) ...[
            const SizedBox(height: 28),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(AppIcons.trash, size: 18),
                label: Text(tr.kidsRemoveChild),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                onPressed: _delete,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
