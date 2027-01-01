import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../design/app_icons.dart';

import '../app_state.dart';
import '../data/family_data.dart';
import '../data/family_extras.dart';
import '../data/ocr.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../widgets/data_builder.dart';
import '../widgets/files.dart';
import '../widgets/member_avatar.dart';
import '../widgets/sheet_messenger.dart';
import '../widgets/sync_status_icon.dart';
import '../widgets/undo_delete.dart';
import '../widgets/unsaved_input.dart';
import '../widgets/who_sees.dart';
import '../l10n.dart';

(IconData, Color) categoryLook(DocumentCategory c) => switch (c) {
  DocumentCategory.identity => (
    AppIcons.identificationCard,
    const Color(0xFF3587D6),
  ),
  DocumentCategory.health => (AppIcons.firstAidKit, const Color(0xFFDB4A7E)),
  DocumentCategory.school => (AppIcons.backpack, const Color(0xFFE89B1A)),
  DocumentCategory.insurance => (AppIcons.umbrella, const Color(0xFF1AA3A3)),
  DocumentCategory.finance => (AppIcons.piggyBank, const Color(0xFF2A9D6E)),
  DocumentCategory.home => (AppIcons.houseLine, const Color(0xFFE8703A)),
  DocumentCategory.contracts => (AppIcons.signature, const Color(0xFF7B5BE0)),
  DocumentCategory.photos => (AppIcons.images, const Color(0xFFDB4A7E)),
  DocumentCategory.other => (AppIcons.folderOpen, const Color(0xFFB07A3C)),
};

class DocumentsScreen extends StatefulWidget {
  const DocumentsScreen({super.key});

  @override
  State<DocumentsScreen> createState() => _DocumentsScreenState();
}

class _DocumentsScreenState extends State<DocumentsScreen> {
  DocumentCategory? _category;
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final picked = await pickFile(context);
    if (picked == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DocumentEditor(picked: picked, category: _category),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final color = c.strong(FamioSection.documents);
    return SectionPage(
      section: FamioSection.documents,
      title: tr.sectionDocuments,
      subtitle: tr.docsImportantThingsSafelyOne,
      actions: const [SyncStatusIcon()],
      floating: AddButton(color: color, tooltip: tr.docsAdd, onPressed: _add),
      body: DataBuilder(
        collections: const {
          Collections.documents,
          Collections.externalDocuments,
          'members',
        },
        builder: (context, engine) {
          final all = engine.documents;
          final query = _search.text.trim().toLowerCase();
          final shown = all.where((d) {
            if (_category != null && d.category != _category) return false;
            if (query.isEmpty) return true;
            return d.title.toLowerCase().contains(query) ||
                d.notes.toLowerCase().contains(query) ||
                d.content.toLowerCase().contains(query) ||
                (d.file?.name.toLowerCase().contains(query) ?? false);
          }).toList();
          final used = {for (final d in all) d.category};

          return Column(
            children: [
              TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: tr.docsSearch,
                  prefixIcon: Icon(AppIcons.magnifyingGlass, size: 20),
                ),
              ),
              const SizedBox(height: 12),
              PillTabs<DocumentCategory?>(
                values: [null, ...DocumentCategory.values.where(used.contains)],
                selected: _category,
                label: (c) => c?.label ?? tr.docsAllCount(all.length),
                color: color,
                onChanged: (c) => setState(() => _category = c),
              ),
              Expanded(
                child: shown.isEmpty
                    ? EmptyHint(
                        icon: AppIcons.folderSimpleStar,
                        color: color,
                        text: all.isEmpty
                            ? tr.docsIdsDoctorSLetters
                            : tr.commonNothingFound,
                        action: all.isEmpty
                            ? ColorButton(
                                label: tr.docsAddFirstDocument,
                                color: color,
                                onPressed: _add,
                              )
                            : null,
                      )
                    : ListView.separated(
                        padding: EdgeInsets.only(
                          top: 16,
                          bottom: listBottomPadding(context),
                        ),
                        itemCount: shown.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, i) =>
                            _DocumentCard(document: shown[i], engine: engine),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DocumentCard extends StatelessWidget {
  const _DocumentCard({required this.document, required this.engine});

  final FamilyDocument document;
  final SyncEngine engine;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final theme = Theme.of(context);
    final (icon, color) = categoryLook(document.category);
    final expires = document.expiresAt;
    final soon =
        expires != null &&
        expires.isBefore(DateTime.now().add(const Duration(days: 90)));
    final about = [for (final id in document.memberIds) ?engine.member(id)];
    final restricted = document.visibleTo != null;

    return SoftCard(
      padding: const EdgeInsets.all(14),
      onTap: () => _showDetails(context),
      child: Row(
        children: [
          document.file != null && document.file!.isImage
              ? SizedBox.square(
                  dimension: 52,
                  child: CachedImage(document.file!, thumb: 160, radius: 16),
                )
              : IconBlob(icon, color: color, size: 52),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        document.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    if (restricted)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Tooltip(
                          message: tr.commonVisibleTo(
                            _names(engine, document.visibleTo!),
                          ),
                          child: Icon(
                            AppIcons.lock,
                            size: 15,
                            color: c.inkSoft,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    document.category.label,
                    if (document.fromArchive) 'Paperless-ngx',
                    if (document.file != null && document.file!.size > 0)
                      fileSizeLabel(document.file!.size),
                  ].join(' · '),
                  style: theme.textTheme.bodySmall,
                ),
                if (expires != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: soon
                            ? theme.colorScheme.errorContainer
                            : c.surfaceSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${expires.isBefore(DateTime.now()) ? tr.docsExpired : tr.docsValidUntil} '
                        '${DateFormat.yMd(appLanguage).format(expires)}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: soon
                              ? theme.colorScheme.onErrorContainer
                              : c.inkSoft,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          for (final m in about.take(3))
            Padding(
              padding: const EdgeInsets.only(left: 2),
              child: MemberAvatar(m, radius: 13),
            ),
        ],
      ),
    );
  }

  static String _names(SyncEngine engine, List<String> ids) =>
      [for (final id in ids) engine.member(id)?.name ?? '?'].join(', ');

  void _showDetails(BuildContext context) {
    final file = document.file;
    final (icon, color) = categoryLook(document.category);
    showModalBottomSheet<void>(
      context: context,
      // Above the floating navigation bar.
      useRootNavigator: true,
      isScrollControlled: true,
      // Below the status bar, so the handle stays reachable.
      useSafeArea: true,
      // An error opening the file over the sheet (#364).
      builder: (_) => SheetMessenger(
        // Below the messenger, so messages of the sheet show on it.
        child: Builder(
          builder: (sheet) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Long notes scroll; the buttons below always stay on
                  // screen, also with large text (#484).
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              IconBlob(icon, color: color),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  document.title,
                                  style: Theme.of(
                                    sheet,
                                  ).textTheme.headlineSmall,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          if (file != null && file.isImage)
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 280),
                              child: CachedImage(
                                file,
                                thumb: 1280,
                                fit: BoxFit.contain,
                              ),
                            ),
                          if (document.notes.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            SelectableText(document.notes),
                          ],
                          const SizedBox(height: 12),
                          Text(
                            document.visibleTo == null
                                ? tr.docsVisibleWholeFamily
                                : tr.commonVisibleTo(
                                    _names(engine, document.visibleTo!),
                                  ),
                            style: Theme.of(sheet).textTheme.bodySmall,
                          ),
                          if (document.fromArchive)
                            Text(
                              tr.docsFromPaperless,
                              style: Theme.of(sheet).textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      if (file != null)
                        ColorButton(
                          label: tr.commonOpen,
                          icon: AppIcons.arrowSquareOut,
                          color: color,
                          onPressed: () => openFileRef(sheet, file),
                        ),
                      if (!document.fromArchive) ...[
                        OutlinedButton.icon(
                          icon: const Icon(AppIcons.pencilSimple, size: 18),
                          label: Text(tr.commonEdit),
                          onPressed: () {
                            Navigator.pop(sheet);
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    DocumentEditor(existing: document),
                              ),
                            );
                          },
                        ),
                        TextButton.icon(
                          icon: const Icon(AppIcons.trash, size: 18),
                          label: Text(tr.commonDelete),
                          style: TextButton.styleFrom(
                            foregroundColor: Theme.of(sheet).colorScheme.error,
                          ),
                          onPressed: () async {
                            final ok = await showDialog<bool>(
                              context: sheet,
                              builder: (d) => AlertDialog(
                                title: Text(
                                  tr.commonDeleteName(document.title),
                                ),
                                content: Text(tr.docsDocumentRemovedEveryone),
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
                            if (ok == true && sheet.mounted) {
                              deleteWithUndo(
                                sheet,
                                what: document.title,
                                collections: const {Collections.documents},
                                delete: () =>
                                    engine.deleteDocument(document.id),
                              );
                              Navigator.pop(sheet);
                            }
                          },
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _Visibility { family, me, selected }

/// Create (from a freshly picked file) or edit a document.
class DocumentEditor extends StatefulWidget {
  const DocumentEditor({super.key, this.picked, this.existing, this.category});

  final PickedFile? picked;
  final FamilyDocument? existing;
  final DocumentCategory? category;

  @override
  State<DocumentEditor> createState() => _DocumentEditorState();
}

class _DocumentEditorState extends State<DocumentEditor> with UnsavedInput {
  late final _title = TextEditingController(
    text: widget.existing?.title ?? _titleFromName(widget.picked?.name ?? ''),
  );
  late final _notes = TextEditingController(text: widget.existing?.notes);
  late var _category =
      widget.existing?.category ?? widget.category ?? DocumentCategory.other;
  late final _about = {...?widget.existing?.memberIds};
  late DateTime? _expires = widget.existing?.expiresAt;
  late var _visibility = switch (widget.existing?.visibleTo) {
    _ when widget.existing == null => _startingVisibility(_category),
    null => _Visibility.family,
    // Only the one who filed it: "Nur ich", not "Ich und …" (HAU-115).
    [final only] when only == AppScope.read(context).engine!.memberId =>
      _Visibility.me,
    _ => _Visibility.selected,
  };
  late final _audience = {...?widget.existing?.visibleTo};
  var _saving = false;

  /// The new file once it has arrived: saving again does not send it twice.
  FileRef? _uploaded;
  var _visibilityChosen = false;

  /// The file's text for the search, recognised on the device.
  late var _content = widget.existing?.content ?? '';
  var _reading = false;
  var _readNothing = false;

  @override
  Object? get input => [
    _title,
    _notes,
    _category,
    _about,
    _expires,
    _visibility,
    _audience,
  ];

  /// A new file is stored nowhere before it is saved here.
  @override
  bool get prefilled => widget.picked != null;

  @override
  void initState() {
    super.initState();
    final picked = widget.picked;
    if (picked != null &&
        (picked.bytes != null || picked.path != null) &&
        Ocr.readable(picked.mime)) {
      _reading = true;
      _read(
        () => picked.bytes != null
            ? Ocr.textOf(picked.bytes!, picked.mime)
            : Ocr.textOfFile(picked.path!, picked.mime),
      );
    }
  }

  /// Reads in the background; [_reading] is set by the caller.
  Future<void> _read(Future<String?> Function() recognize) async {
    String? text;
    try {
      text = await recognize();
    } catch (_) {
      text = null; // Not fetched or not readable: no text either.
    }
    if (!mounted) return;
    setState(() {
      _reading = false;
      _content = text?.trim() ?? _content;
      _readNothing = text == null;
    });
  }

  static _Visibility _startingVisibility(DocumentCategory category) =>
      category == DocumentCategory.health ? _Visibility.me : _Visibility.family;

  /// A child files health documents only for itself and the people it
  /// chooses: the server refuses them for the whole family (HAU-157).
  bool _familyAllowed(SyncEngine engine) =>
      engine.myRole != MemberRole.child || _category != DocumentCategory.health;

  /// An existing file: fetched (or from the cache) and read.
  void _readExisting(FileRef file) {
    final files = AppScope.read(context).files!;
    setState(() {
      _reading = true;
      _readNothing = false;
    });
    _read(() async => Ocr.textOfFile(await files.openable(file), file.mime));
  }

  static String _titleFromName(String name) {
    final dot = name.lastIndexOf('.');
    return (dot > 0 ? name.substring(0, dot) : name)
        .replaceAll(RegExp(r'[_-]+'), ' ')
        .trim();
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) return;
    final engine = AppScope.engineOf(context);
    setState(() => _saving = true);
    try {
      final file = widget.picked == null
          ? widget.existing?.file
          : _uploaded ??= await uploadPicked(context, widget.picked!);
      // What changed on another device meanwhile stays (#483).
      engine.saveDocument(_edited(engine, file), opened: widget.existing);
      if (mounted) Navigator.pop(context);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } on DeviceStorageException {
      // Told already; once there is room, it can be saved from here (#733).
      if (mounted) setState(() => _saving = false);
    }
  }

  /// The document as entered, with its [file].
  FamilyDocument _edited(SyncEngine engine, FileRef? file) => FamilyDocument(
    id: widget.existing?.id ?? newId(),
    title: _title.text.trim(),
    category: _category,
    file: file,
    notes: _notes.text.trim(),
    memberIds: _about.toList(),
    expiresAt: _expires,
    visibleTo: switch (_visibility) {
      _Visibility.family when !_familyAllowed(engine) => [engine.memberId],
      _Visibility.family => null,
      _Visibility.me => [engine.memberId],
      _Visibility.selected => {..._audience, engine.memberId}.toList(),
    },
    createdAt: widget.existing?.createdAt ?? DateTime.now(),
    content: _content,
  );

  @override
  Widget build(BuildContext context) {
    final engine = AppScope.engineOf(context);
    final c = FamioColors.of(context);
    final color = c.strong(FamioSection.documents);
    final theme = Theme.of(context);
    final others = engine.members
        .where((m) => m.id != engine.memberId)
        .toList();
    final fileName = widget.picked?.name ?? widget.existing?.file?.name;

    return SectionPage(
      section: FamioSection.documents,
      title: widget.existing == null ? tr.docsNewDocument : tr.docsEditDocument,
      subtitle: fileName,
      actions: [
        _saving
            ? const SizedBox.square(
                dimension: 28,
                child: CircularProgressIndicator(strokeWidth: 3),
              )
            : ColorButton(label: tr.commonSave, color: color, onPressed: _save),
      ],
      body: ListView(
        padding: EdgeInsets.only(top: 8, bottom: listBottomPadding(context)),
        children: [
          TextField(
            controller: _title,
            decoration: InputDecoration(labelText: tr.commonTitle),
          ),
          if (_reading)
            Padding(
              padding: const EdgeInsets.only(top: 10, left: 4),
              child: Row(
                children: [
                  const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                  Text(tr.docsReadingText, style: theme.textTheme.bodySmall),
                ],
              ),
            )
          else if (_content.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10, left: 4),
              child: Text(
                tr.docsTextFound(_content.length),
                style: theme.textTheme.bodySmall,
              ),
            )
          else if (widget.existing?.file case final file?
              when widget.picked == null && Ocr.readable(file.mime))
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(AppIcons.scanText),
                label: Text(
                  _readNothing ? tr.docsNoTextFound : tr.docsRecognizeText,
                ),
                onPressed: _readNothing ? null : () => _readExisting(file),
              ),
            ),
          ListHeading(tr.commonCategory),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final cat in DocumentCategory.values)
                ChoiceChip(
                  avatar: Icon(
                    categoryLook(cat).$1,
                    size: 18,
                    color: categoryLook(cat).$2,
                  ),
                  label: Text(cat.label),
                  selected: _category == cat,
                  selectedColor: categoryLook(cat).$2.withValues(alpha: 0.2),
                  onSelected: (_) => setState(() {
                    // A new letter from the doctor starts out as the
                    // author's; sharing it is a decision.
                    if (widget.existing == null && !_visibilityChosen) {
                      _visibility = _startingVisibility(cat);
                    }
                    _category = cat;
                    if (!_familyAllowed(engine) &&
                        _visibility == _Visibility.family) {
                      _visibility = _Visibility.me;
                    }
                  }),
                ),
            ],
          ),
          ListHeading(tr.docsWhomDoesConcern),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in engine.members)
                FilterChip(
                  avatar: MemberAvatar(m, radius: 10),
                  label: Text(m.name),
                  selected: _about.contains(m.id),
                  onSelected: (on) => setState(
                    () => on ? _about.add(m.id) : _about.remove(m.id),
                  ),
                ),
            ],
          ),
          ListHeading(tr.docsValidUntilOptional),
          Align(
            alignment: Alignment.centerLeft,
            child: InputChip(
              avatar: const Icon(AppIcons.calendarX, size: 18),
              label: Text(
                _expires == null
                    ? tr.docsNoExpiryDate
                    : DateFormat.yMMMMd(appLanguage).format(_expires!),
              ),
              onPressed: () async {
                final now = DateTime.now();
                final picked = await showFamioDatePicker(
                  context: context,
                  initialDate: _expires ?? DateUtils.addDaysToDate(now, 365),
                  firstDate: DateTime(now.year - 10),
                  lastDate: DateTime(now.year + 30),
                );
                if (picked != null) setState(() => _expires = picked);
              },
              onDeleted: _expires == null
                  ? null
                  : () => setState(() => _expires = null),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 4),
            child: Text(
              tr.docsFamioRemindsYouGood,
              style: theme.textTheme.bodySmall,
            ),
          ),
          ListHeading(tr.commonWhoMaySee),
          if (!engine.mayChooseAudience(
            isNew: widget.existing == null,
            visibleTo: widget.existing?.visibleTo,
          ))
            Text(tr.commonAudienceSetByAdults)
          else ...[
            SoftCard(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: RadioGroup<_Visibility>(
                groupValue: _visibility,
                onChanged: (v) => setState(() {
                  _visibility = v!;
                  _visibilityChosen = true;
                }),
                child: Column(
                  children: [
                    RadioListTile(
                      value: _Visibility.family,
                      enabled: _familyAllowed(engine),
                      title: Text(tr.commonWholeFamily),
                      subtitle: _familyAllowed(engine)
                          ? null
                          : Text(tr.docsChildHealthAudience),
                      secondary: Icon(AppIcons.usersThree),
                    ),
                    RadioListTile(
                      value: _Visibility.me,
                      title: Text(tr.docsOnlyMe),
                      secondary: Icon(AppIcons.lockKey),
                    ),
                    if (others.isNotEmpty)
                      RadioListTile(
                        value: _Visibility.selected,
                        title: Text(tr.docsMe),
                        secondary: Icon(AppIcons.userList),
                      ),
                  ],
                ),
              ),
            ),
            if (_visibility == _Visibility.selected) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final m in others)
                    FilterChip(
                      avatar: MemberAvatar(m, radius: 10),
                      label: Text(m.name),
                      selected: _audience.contains(m.id),
                      onSelected: (on) => setState(
                        () => on ? _audience.add(m.id) : _audience.remove(m.id),
                      ),
                    ),
                ],
              ),
            ],
            WhoSees(
              collection: Collections.documents,
              id: widget.existing?.id,
              data: (engine) => engine.documentData(
                _edited(engine, widget.existing?.file),
                opened: widget.existing,
              ),
              choice: [_visibility, _audience, _category],
            ),
          ],
          ListHeading(tr.commonNotes),
          TextField(
            controller: _notes,
            minLines: 2,
            maxLines: 6,
            decoration: InputDecoration(hintText: tr.docsEGIdNumber),
          ),
        ],
      ),
    );
  }
}
