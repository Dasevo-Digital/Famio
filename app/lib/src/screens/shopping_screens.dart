import 'dart:io';

import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../data/shopping_history.dart';
import '../data/shopping_text.dart';
import '../design/app_icons.dart';

import '../app_state.dart';
import '../data/family_data.dart';
import '../data/edit_merge.dart';
import '../data/family_extras.dart';
import 'list_templates.dart';
import 'pantry_screens.dart';
import 'purchase_dialog.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../widgets/data_builder.dart';
import '../widgets/dispose_with.dart';
import '../widgets/member_avatar.dart';
import '../widgets/sync_status_icon.dart';
import 'list_connect_screen.dart';
import '../widgets/preppsuite_import.dart';
import '../widgets/sheet_messenger.dart';
import '../widgets/undo_delete.dart';
import '../widgets/who_sees.dart';
import '../l10n.dart';
import '../security/app_lock.dart';

const _shopping = {
  Collections.shoppingLists,
  Collections.shoppingItems,
  Collections.pantryItems,
  // Who sees the budget, for "Einkauf ins Haushaltsbuch".
  Collections.budgetSettings,
  Collections.shoppingHistory,
};

class ShoppingListsScreen extends StatelessWidget {
  const ShoppingListsScreen({super.key});

  Future<void> _create(BuildContext context) async {
    final name = await _askName(context, title: tr.shoppingNewShoppingList);
    if (name == null || !context.mounted) return;
    final engine = AppScope.engineOf(context);
    final list = ShoppingList(
      id: newId(),
      name: name,
      sort: engine.shoppingLists.length,
    );
    engine.saveShoppingList(list);
    _open(context, list.id);
  }

  void _open(BuildContext context, String listId) => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => ShoppingListScreen(listId: listId)),
  );

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final color = c.strong(FamioSection.shopping);
    // Guests tick off and add items; lists are for the family (#537).
    final mayCreate = AppScope.engineOf(
      context,
    ).mayWrite(Collections.shoppingLists);
    return SectionPage(
      maxBodyWidth: 960,
      section: FamioSection.shopping,
      title: tr.sectionShopping,
      subtitle: tr.shoppingWhatDoWeNeed,
      actions: [
        if (mayCreate)
          BubbleButton(
            icon: AppIcons.template,
            tooltip: tr.shoppingListTemplate,
            onPressed: () => showTemplatePicker(context),
          ),
        if (canConnectLists(AppScope.of(context)))
          BubbleButton(
            icon: AppIcons.arrowsLeftRight,
            tooltip: tr.commonConnectOtherApps,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const ListConnectScreen(),
              ),
            ),
          ),
        const SyncStatusIcon(),
      ],
      floating: mayCreate
          ? AddButton(
              color: color,
              tooltip: tr.shoppingNewList,
              onPressed: () => _create(context),
            )
          : null,
      body: DataBuilder(
        collections: _shopping,
        builder: (context, engine) {
          final lists = engine.shoppingLists;
          if (lists.isEmpty) {
            return ListView(
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: PantryCard(),
                ),
                EmptyHint(
                  icon: AppIcons.basket,
                  color: color,
                  text: tr.homeNoShoppingListYet,
                  action: mayCreate
                      ? ColorButton(
                          label: tr.shoppingCreateFirstList,
                          color: color,
                          onPressed: () => _create(context),
                        )
                      : null,
                ),
              ],
            );
          }
          return ListView.separated(
            padding: EdgeInsets.only(
              top: 8,
              bottom: listBottomPadding(context),
            ),
            itemCount: lists.length + 1,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, i) {
              if (i == 0) return const PantryCard();
              final list = lists[i - 1];
              final items = engine.shoppingItems(list.id);
              final open = items.where((i) => !i.checked).length;
              return SoftCard(
                onTap: () => _open(context, list.id),
                child: Row(
                  children: [
                    IconBlob(
                      AppIcons.shoppingCartSimple,
                      color: color,
                      size: 52,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            list.name,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          Text(
                            open == 0
                                ? (items.isEmpty
                                      ? tr.shoppingEmpty
                                      : tr.shoppingEverythingCart)
                                : tr.commonOpenCount(open),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          if (list.visibleTo case final ids?)
                            _VisibleTo(engine: engine, ids: ids),
                        ],
                      ),
                    ),
                    if (open > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: c.tint(FamioSection.shopping),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Text(
                          '$open',
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(
                                color: FamioColors.of(context).text(color),
                              ),
                        ),
                      ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class ShoppingListScreen extends StatefulWidget {
  const ShoppingListScreen({super.key, required this.listId});

  final String listId;

  @override
  State<ShoppingListScreen> createState() => _ShoppingListScreenState();
}

class _ShoppingListScreenState extends State<ShoppingListScreen> {
  final _input = TextEditingController();
  final _focus = FocusNode();

  /// Packing lists: only this member's things (null: everyone's).
  String? _who;

  @override
  void initState() {
    super.initState();
    // Suggestions follow what is typed.
    _input.addListener(() => setState(() {}));
    // Staples that are due go back on the list when someone opens one.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final added = AppScope.engineOf(context).addDueStaples();
      if (added > 0) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr.shoppingStaplesAdded(added))));
      }
    });
  }

  /// A suggestion becomes an item, with the amount bought last time.
  void _pick(SyncEngine engine, BoughtItem b) {
    _put(
      engine,
      newShoppingItem(
        engine,
        widget.listId,
        b.name,
      ).copyWith(quantity: b.quantity),
    );
    _input.clear();
  }

  /// One entry per thing: a ticked-off one comes back, an open one is
  /// only pointed out.
  void _put(SyncEngine engine, ShoppingItem item) {
    if (engine.putOnList(item, amount: true)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr.shoppingAlreadyOnList(item.name))),
      );
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _add(SyncEngine engine) {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _put(engine, newShoppingItem(engine, widget.listId, text, memberId: _who));
    _input.clear();
    _focus.requestFocus();
  }

  Future<void> _rename(SyncEngine engine, ShoppingList list) async {
    final name = await _askName(
      context,
      title: tr.shoppingRenameList,
      initial: list.name,
    );
    if (name != null) engine.saveShoppingList(list.copyWith(name: name));
  }

  Future<void> _audience(SyncEngine engine, ShoppingList list) async {
    final chosen = await showDialog<({List<String>? ids})>(
      context: context,
      builder: (_) => _AudienceDialog(engine: engine, list: list),
    );
    if (chosen == null) return;
    engine.saveShoppingList(list.copyWith(visibleTo: () => chosen.ids));
  }

  void _saveTemplate(SyncEngine engine, ShoppingList list) {
    final replaces = engine.templateNamed(list.name) != null;
    late final ListTemplate saved;
    final undo = undoable(engine, const {
      Collections.listTemplates,
    }, () => saved = engine.templateFromList(list));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        persist: false,
        content: Text(
          replaces
              ? tr.shoppingNameUpdatedTemplate(saved.name)
              : tr.shoppingNameSavedTemplate(saved.name),
        ),
        // What the template had before is gone otherwise.
        action: replaces
            ? SnackBarAction(label: tr.commonUndo, onPressed: undo)
            : null,
      ),
    );
  }

  /// The phones and the Mac have a share sheet; elsewhere (Windows, Linux,
  /// the browser) the text goes to the clipboard.
  static bool get _canShare =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);

  /// The open items as text for someone without Famio.
  Future<void> _shareText(SyncEngine engine, ShoppingList list) async {
    final text = shoppingListText(engine, list);
    if (!_canShare) {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr.shoppingTextCopied)));
      }
      return;
    }
    // The iPad and the Mac anchor the share sheet to a place on screen.
    final box = context.findRenderObject() as RenderBox?;
    await AppLock.picking(
      () => SharePlus.instance.share(
        ShareParams(
          text: text,
          subject: list.name,
          sharePositionOrigin: box == null
              ? null
              : box.localToGlobal(Offset.zero) & box.size,
        ),
      ),
    );
  }

  Future<void> _deleteList(SyncEngine engine, ShoppingList list) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr.commonDeleteName(list.name)),
        content: Text(tr.shoppingListAllItsEntries),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr.commonDelete),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    deleteWithUndo(
      context,
      what: list.name,
      collections: const {Collections.shoppingLists, Collections.shoppingItems},
      delete: () => engine.deleteShoppingList(list.id),
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final color = c.strong(FamioSection.shopping);
    return DataBuilder(
      collections: _shopping,
      builder: (context, engine) {
        final list = engine.shoppingList(widget.listId);
        if (list == null) {
          return SectionPage(
            maxBodyWidth: 960,
            section: FamioSection.shopping,
            title: tr.sectionShopping,
            body: Center(child: Text(tr.shoppingListNoLongerExists)),
          );
        }
        final all = engine.shoppingItems(list.id);
        final owners = [
          for (final m in engine.members)
            if (all.any((i) => i.memberId == m.id)) m,
        ];
        final who = owners.any((m) => m.id == _who) ? _who : null;
        // A member's view of a packing list: theirs and everyone's things.
        final items = [
          for (final i in all)
            if (who == null || i.memberId == null || i.memberId == who) i,
        ];
        final open = items.where((i) => !i.checked).toList();
        final done = items.where((i) => i.checked).toList();
        // Open items by aisle, in the order of a walk through the store.
        final learned = engine.learnedShoppingCategories;
        final byAisle = <String, List<ShoppingItem>>{
          for (final c in shoppingCategories) c.key: [],
        };
        for (final i in open) {
          byAisle[engine.shoppingCategoryOf(i, learned)]!.add(i);
        }
        final aisles = byAisle.entries.where((e) => e.value.isNotEmpty);
        final canBook =
            !list.packing &&
            done.isNotEmpty &&
            canBookPurchase(AppScope.of(context), engine);
        // Renaming, deleting and who sees it: not for guests (#537).
        final mayManage = engine.mayWrite(Collections.shoppingLists);

        return SectionPage(
          maxBodyWidth: 960,
          section: FamioSection.shopping,
          title: list.name,
          subtitle: list.packing
              ? tr.shoppingDoneTotalPacked(done.length, items.length)
              : open.isEmpty
              ? tr.shoppingAllDone
              : tr.commonOpenCount(open.length),
          actions: [
            const SyncStatusIcon(),
            PopupMenuButton<String>(
              tooltip: tr.navMore,
              icon: const Icon(AppIcons.dotsThreeVertical),
              onSelected: (action) => switch (action) {
                'clear' => deleteWithUndo(
                  context,
                  message: done.length == 1
                      ? tr.shopping1CheckedItemRemoved
                      : tr.shoppingCountCheckedItemsRemoved(done.length),
                  collections: const {Collections.shoppingItems},
                  delete: () {
                    for (final i in done) {
                      engine.deleteShoppingItem(i.id);
                    }
                  },
                ),
                'uncheck' => [
                  for (final i in done)
                    engine.saveShoppingItem(i.copyWith(checked: false)),
                ],
                'budget' => bookPurchase(context, list, done),
                'share' => _shareText(engine, list),
                'staples' => showStaples(context),
                'template' => _saveTemplate(engine, list),
                'preppsuite' => importFromPreppSuite(context, engine, list),
                'rename' => _rename(engine, list),
                'audience' => _audience(engine, list),
                'delete' => _deleteList(engine, list),
                _ => null,
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'clear',
                  enabled: done.isNotEmpty,
                  child: Text(tr.shoppingRemoveCheckedItems),
                ),
                PopupMenuItem(
                  value: 'uncheck',
                  enabled: done.isNotEmpty,
                  child: Text(tr.shoppingRemoveAllCheckmarks),
                ),
                if (canBook)
                  PopupMenuItem(value: 'budget', child: Text(tr.purchaseTitle)),
                if (!list.packing)
                  PopupMenuItem(
                    value: 'staples',
                    child: Text(tr.shoppingStaples),
                  ),
                PopupMenuItem(
                  value: 'share',
                  enabled: open.isNotEmpty,
                  child: Text(
                    _canShare ? tr.shoppingShareText : tr.shoppingCopyText,
                  ),
                ),
                if (engine.mayWrite(Collections.listTemplates))
                  PopupMenuItem(
                    value: 'template',
                    enabled: items.isNotEmpty,
                    child: Text(tr.shoppingSaveTemplate),
                  ),
                PopupMenuItem(
                  value: 'preppsuite',
                  child: Text(tr.shoppingPreppSuiteMenu),
                ),
                if (mayManage)
                  PopupMenuItem(value: 'rename', child: Text(tr.commonRename)),
                if (mayManage &&
                    engine.mayChooseAudience(
                      isNew: false,
                      visibleTo: list.visibleTo,
                    ))
                  PopupMenuItem(
                    value: 'audience',
                    child: Text(tr.shoppingWhoSees),
                  ),
                if (mayManage)
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(tr.shoppingDeleteList),
                  ),
              ],
            ),
          ],
          body: Column(
            children: [
              TextField(
                controller: _input,
                focusNode: _focus,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: list.packing
                      ? tr.shoppingAddEGDiving
                      : tr.shoppingAddItemEG,
                  prefixIcon: const Icon(AppIcons.plus, size: 20),
                  suffixIcon: BubbleButton(
                    icon: AppIcons.arrowUp,
                    tooltip: tr.commonAdd,
                    color: Colors.white,
                    background: color,
                    size: 38,
                    onPressed: () => _add(engine),
                  ),
                ),
                onSubmitted: (_) => _add(engine),
              ),
              if (!list.packing)
                _Suggestions(
                  items: engine.shoppingSuggestions(
                    list.id,
                    typed: _input.text,
                  ),
                  typing: _input.text.trim().isNotEmpty,
                  onPick: (b) => _pick(engine, b),
                ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.only(
                    top: 12,
                    bottom: listBottomPadding(context),
                  ),
                  children: [
                    if (list.packing && owners.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ChoiceChip(
                              label: Text(tr.commonEveryone),
                              selected: who == null,
                              onSelected: (_) => setState(() => _who = null),
                            ),
                            for (final m in owners)
                              ChoiceChip(
                                avatar: MemberAvatar(m, radius: 10),
                                label: Text(
                                  m.id == engine.memberId
                                      ? tr.shoppingMe
                                      : m.name,
                                ),
                                selected: who == m.id,
                                onSelected: (_) => setState(() => _who = m.id),
                              ),
                          ],
                        ),
                      ),
                    if (list.packing)
                      for (final (heading, group) in _packingGroups(
                        engine,
                        open,
                      )) ...[
                        if (heading != null) _AisleHeading(heading),
                        for (final item in group)
                          _ItemTile(item: item, engine: engine, packing: true),
                      ]
                    // One aisle needs no heading.
                    else if (aisles.length < 2)
                      for (final item in open)
                        _ItemTile(item: item, engine: engine)
                    else
                      for (final aisle in aisles) ...[
                        _AisleHeading(shoppingCategory(aisle.key)!.label),
                        for (final item in aisle.value)
                          _ItemTile(item: item, engine: engine),
                      ],
                    if (done.isNotEmpty) ...[
                      ListHeading(
                        list.packing
                            ? tr.shoppingPackedCount(done.length)
                            : tr.shoppingCartCount(done.length),
                        color: color,
                      ),
                      if (canBook)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            icon: const Icon(AppIcons.receipt, size: 18),
                            label: Text(tr.purchaseButton),
                            onPressed: () => bookPurchase(context, list, done),
                          ),
                        ),
                      for (final item in done)
                        _ItemTile(
                          item: item,
                          engine: engine,
                          packing: list.packing,
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Open things of a packing list: everyone's first, then per member, each
/// sorted by category; one group needs no heading. Things of someone no
/// longer in the family count as everyone's, so they can still be ticked.
List<(String?, List<ShoppingItem>)> _packingGroups(
  SyncEngine engine,
  List<ShoppingItem> open,
) {
  int byCategory(ShoppingItem a, ShoppingItem b) {
    final c = a.category.compareTo(b.category);
    return c != 0 ? c : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }

  final members = {for (final m in engine.members) m.id};
  final groups = <(String?, List<ShoppingItem>)>[
    (
      tr.shoppingEveryone,
      [
        for (final i in open)
          if (i.memberId == null || !members.contains(i.memberId)) i,
      ],
    ),
    for (final m in engine.members)
      (
        m.id == engine.memberId ? tr.shoppingMyThings : m.name,
        [
          for (final i in open)
            if (i.memberId == m.id) i,
        ],
      ),
  ].where((g) => g.$2.isNotEmpty).toList();
  for (final g in groups) {
    g.$2.sort(byCategory);
  }
  if (groups.length == 1) return [(null, groups.single.$2)];
  return groups;
}

class _AisleHeading extends StatelessWidget {
  const _AisleHeading(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
    child: Text(
      label,
      style: Theme.of(
        context,
      ).textTheme.labelLarge?.copyWith(color: FamioColors.of(context).inkSoft),
    ),
  );
}

class _ItemTile extends StatelessWidget {
  const _ItemTile({
    required this.item,
    required this.engine,
    this.packing = false,
  });

  final ShoppingItem item;
  final SyncEngine engine;

  /// On a packing list: no aisles.
  final bool packing;

  Future<void> _edit(BuildContext context) async {
    final name = TextEditingController(text: item.name);
    final quantity = TextEditingController(text: item.quantity);
    var category = engine.shoppingCategoryOf(item);
    var chosen = false;
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => DisposeWith(
        controllers: [name, quantity],
        child: AlertDialog(
          title: Text(tr.shoppingEditItem),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                autofocus: true,
                decoration: InputDecoration(labelText: tr.shoppingItem),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: quantity,
                decoration: InputDecoration(
                  labelText: tr.commonQuantity,
                  hintText: tr.shoppingEG2500,
                ),
                onSubmitted: (_) => Navigator.pop(context, true),
              ),
              if (!packing) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: category,
                  decoration: InputDecoration(labelText: tr.shoppingAisle),
                  items: [
                    for (final c in shoppingCategories)
                      DropdownMenuItem(value: c.key, child: Text(c.label)),
                  ],
                  // Remembered: next time this article lands there.
                  onChanged: (v) {
                    category = v ?? category;
                    chosen = true;
                  },
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr.commonCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr.commonSave),
            ),
          ],
        ),
      ),
    );
    final called = name.text.trim();
    if (save != true || called.isEmpty) return;
    // Corrected from "Mlch": the aisle was guessed for that (#698).
    if (!packing && !chosen && called != item.name) {
      category = guessShoppingCategory(
        called,
        learned: engine.learnedShoppingCategories,
      );
    }
    if (!packing && chosen) engine.rememberShoppingCategory(called, category);
    // Only what was changed here: meanwhile it may have been ticked off in
    // the shop.
    engine.putEdited(
      Collections.shoppingItems,
      item.id,
      item
          .copyWith(
            name: called,
            quantity: quantity.text.trim(),
            category: packing ? null : category,
          )
          .toData(),
      opened: item.toData(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = FamioColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Dismissible(
        key: ValueKey(item.id),
        direction: DismissDirection.endToStart,
        background: Container(
          decoration: BoxDecoration(
            color: theme.colorScheme.errorContainer,
            borderRadius: BorderRadius.circular(26),
          ),
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Icon(
            AppIcons.trash,
            color: theme.colorScheme.onErrorContainer,
          ),
        ),
        onDismissed: (_) => deleteWithUndo(
          context,
          what: item.name,
          collections: const {Collections.shoppingItems},
          delete: () => engine.deleteShoppingItem(item.id),
        ),
        child: SoftCard(
          padding: const EdgeInsets.fromLTRB(6, 4, 8, 4),
          color: item.checked ? c.surfaceSoft : null,
          onTap: () => _setChecked(engine, item, !item.checked),
          child: Row(
            children: [
              RoundCheck(
                label: item.name,
                value: item.checked,
                color: c.strong(FamioSection.shopping),
                onChanged: (checked) => _setChecked(engine, item, checked),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  item.name,
                  style: theme.textTheme.titleMedium?.copyWith(
                    decoration: item.checked
                        ? TextDecoration.lineThrough
                        : null,
                    color: item.checked ? c.inkSoft : null,
                  ),
                ),
              ),
              if (item.quantity.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: c.tint(FamioSection.shopping),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    item.quantity,
                    style: theme.textTheme.labelMedium,
                  ),
                ),
              IconButton(
                icon: Icon(AppIcons.pencilSimple, size: 18, color: c.inkSoft),
                tooltip: tr.commonEdit,
                onPressed: () => _edit(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<String?> _askName(
  BuildContext context, {
  required String title,
  String initial = '',
}) async {
  final controller = TextEditingController(text: initial);
  final name = await showDialog<String>(
    context: context,
    builder: (context) => DisposeWith(
      controllers: [controller],
      child: AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: tr.commonName,
            hintText: tr.shoppingEGWeeklyShopping,
          ),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text(tr.commonOk),
          ),
        ],
      ),
    ),
  );
  final trimmed = name?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

/// Ticks [item] on or off; ticking off counts it as bought (suggestions,
/// staples).
void _setChecked(SyncEngine engine, ShoppingItem item, bool checked) {
  engine.saveShoppingItem(item.copyWith(checked: checked));
  if (checked && !item.checked) engine.noteBought(item);
}

/// What the family buys: quick picks under the input, or what matches the
/// typed text.
class _Suggestions extends StatelessWidget {
  const _Suggestions({
    required this.items,
    required this.typing,
    required this.onPick,
  });

  final List<BoughtItem> items;
  final bool typing;
  final ValueChanged<BoughtItem> onPick;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox(height: 4);
    final c = FamioColors.of(context);
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.only(top: 8),
        children: [
          if (!typing)
            Padding(
              padding: const EdgeInsets.only(right: 8, top: 8),
              child: Text(
                tr.shoppingFrequent,
                style: Theme.of(
                  context,
                ).textTheme.labelMedium?.copyWith(color: c.inkSoft),
              ),
            ),
          for (final b in items)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ActionChip(
                avatar: Icon(
                  b.everyDays == null ? AppIcons.plus : AppIcons.repeat,
                  size: 16,
                ),
                label: Text(b.name),
                onPressed: () => onPick(b),
              ),
            ),
        ],
      ),
    );
  }
}

/// "Stammartikel": what the family bought, with a rhythm after which an
/// article goes back on the list by itself.
Future<void> showStaples(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  // "Rückgängig" after "Vergessen" over the sheet, where it can be tapped.
  builder: (_) => const SheetMessenger(child: _StaplesSheet()),
);

class _StaplesSheet extends StatelessWidget {
  const _StaplesSheet();

  static const _rhythms = [null, 7, 14, 28];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = DateFormat.MMMd(appLanguage);
    return DataBuilder(
      collections: const {Collections.shoppingHistory},
      builder: (context, engine) {
        final items = engine.boughtItems
          ..sort((a, b) {
            // Staples first, then by how often.
            if ((a.everyDays == null) != (b.everyDays == null)) {
              return a.everyDays == null ? 1 : -1;
            }
            return b.count.compareTo(a.count);
          });
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.8,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
              children: [
                Text(tr.shoppingStaples, style: theme.textTheme.titleLarge),
                const SizedBox(height: 4),
                Text(tr.shoppingStaplesHint, style: theme.textTheme.bodySmall),
                const SizedBox(height: 8),
                if (items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(tr.shoppingStaplesEmpty),
                  ),
                for (final b in items) _stapleTile(context, engine, b, date),
              ],
            ),
          ),
        );
      },
    );
  }

  /// A staple with its rhythm and "forget"; with large text both go under
  /// the name, which would have no room beside them (#485).
  Widget _stapleTile(
    BuildContext context,
    SyncEngine engine,
    BoughtItem b,
    DateFormat date,
  ) {
    final large = largeText(context);
    final rhythm = DropdownButton<int?>(
      value: _rhythms.contains(b.everyDays) ? b.everyDays : null,
      isExpanded: large,
      underline: const SizedBox.shrink(),
      items: [
        for (final days in _rhythms)
          DropdownMenuItem(
            value: days,
            child: Text(switch (days) {
              null => tr.shoppingRhythmNone,
              7 => tr.shoppingRhythmWeekly,
              _ => tr.shoppingRhythmWeeks(days ~/ 7),
            }),
          ),
      ],
      onChanged: (days) =>
          engine.saveBoughtItem(b.copyWith(everyDays: () => days)),
    );
    final forget = IconButton(
      icon: const Icon(AppIcons.trash),
      tooltip: tr.shoppingForget,
      onPressed: () => deleteWithUndo(
        context,
        what: b.name,
        collections: const {Collections.shoppingHistory},
        delete: () => engine.forgetBoughtItem(b.key),
      ),
    );
    final details = Text(
      [
        tr.shoppingBoughtTimes(b.count),
        if (b.nextDue case final due?) tr.shoppingNextOn(date.format(due)),
      ].join(' · '),
    );
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(b.quantity.isEmpty ? b.name : '${b.quantity} ${b.name}'),
      subtitle: large
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                details,
                Row(
                  children: [
                    Expanded(child: rhythm),
                    forget,
                  ],
                ),
              ],
            )
          : details,
      trailing: large
          ? null
          : Row(mainAxisSize: MainAxisSize.min, children: [rhythm, forget]),
    );
  }
}

/// A new item for [listId] from typed or shared text. An amount in front
/// becomes the quantity: "3 Äpfel", "500 g Mehl" (see [shoppingEntry]).
/// [memberId]: whose thing it is on a packing list.
ShoppingItem newShoppingItem(
  SyncEngine engine,
  String listId,
  String text, {
  String? memberId,
}) {
  final (:quantity, :name) = shoppingEntry(text);
  final packing = engine.shoppingList(listId)?.packing ?? false;
  return ShoppingItem(
    id: newId(),
    listId: listId,
    name: name,
    quantity: quantity,
    // Packing lists have no aisles.
    category: packing
        ? ''
        : guessShoppingCategory(
            name,
            learned: engine.learnedShoppingCategories,
          ),
    memberId: packing ? memberId : null,
  );
}

/// "Sichtbar für: Mama, Papa" with a lock, under a list only some see.
class _VisibleTo extends StatelessWidget {
  const _VisibleTo({required this.engine, required this.ids});

  final SyncEngine engine;
  final List<String> ids;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    final names = [
      for (final id in ids) engine.member(id)?.name ?? '?',
    ].join(', ');
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          Icon(AppIcons.lockKey, size: 14, color: style?.color),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              tr.commonVisibleTo(names),
              style: style,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

enum _Audience { family, me, selected }

/// Who sees a list – and so its items, on every device and in every
/// connected app (the server gives each item its list's audience).
class _AudienceDialog extends StatefulWidget {
  const _AudienceDialog({required this.engine, required this.list});

  final SyncEngine engine;
  final ShoppingList list;

  @override
  State<_AudienceDialog> createState() => _AudienceDialogState();
}

class _AudienceDialogState extends State<_AudienceDialog> {
  late final _me = widget.engine.memberId;
  late var _choice = switch (widget.list.visibleTo) {
    null => _Audience.family,
    final ids when ids.every((id) => id == _me) => _Audience.me,
    _ => _Audience.selected,
  };
  late final _chosen = {...?widget.list.visibleTo}..remove(_me);

  List<String>? get _ids => switch (_choice) {
    _Audience.family => null,
    _Audience.me => [_me],
    _Audience.selected => [_me, ..._chosen],
  };

  @override
  Widget build(BuildContext context) {
    final others = [
      for (final m in widget.engine.members)
        if (m.id != _me) m,
    ];
    return AlertDialog(
      title: Text(tr.shoppingWhoSees),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RadioGroup<_Audience>(
              groupValue: _choice,
              onChanged: (v) => setState(() => _choice = v!),
              child: Column(
                children: [
                  RadioListTile(
                    value: _Audience.family,
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr.commonWholeFamily),
                    secondary: const Icon(AppIcons.usersThree),
                  ),
                  RadioListTile(
                    value: _Audience.me,
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr.docsOnlyMe),
                    secondary: const Icon(AppIcons.lockKey),
                  ),
                  if (others.isNotEmpty)
                    RadioListTile(
                      value: _Audience.selected,
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr.docsMe),
                      secondary: const Icon(AppIcons.userList),
                    ),
                ],
              ),
            ),
            if (_choice == _Audience.selected) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final m in others)
                    FilterChip(
                      avatar: MemberAvatar(m, radius: 10),
                      label: Text(m.name),
                      selected: _chosen.contains(m.id),
                      onSelected: (on) => setState(
                        () => on ? _chosen.add(m.id) : _chosen.remove(m.id),
                      ),
                    ),
                ],
              ),
            ],
            WhoSees(
              collection: Collections.shoppingLists,
              id: widget.list.id,
              data: (_) => widget.list.copyWith(visibleTo: () => _ids).toData(),
              choice: [_choice, _chosen],
            ),
            const SizedBox(height: 12),
            Text(
              tr.shoppingWhoSeesHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr.commonCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (ids: _ids)),
          child: Text(tr.commonSave),
        ),
      ],
    );
  }
}
