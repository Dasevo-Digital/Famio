import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../design/app_icons.dart';

import '../app_state.dart';
import '../data/family_data.dart';
import '../design/components.dart';
import '../widgets/famio_glyph.dart';
import '../widgets/pixel_snap.dart';
import '../widgets/refused_changes.dart';
import '../widgets/storage_notice.dart';
import '../widgets/section_shown.dart';
import '../widgets/section_tips.dart';
import '../widgets/trust_certificate.dart';
import '../widgets/unsaved_input.dart';
import '../design/palette.dart';
import '../widgets/data_builder.dart';
import '../widgets/famio_tour.dart';
import '../platform/opened_files.dart';
import 'ics_import_screen.dart';
import '../data/family_extras.dart';
import 'calendar_screen.dart';
import 'chores_screens.dart';
import 'chat_screens.dart';
import 'contacts_screens.dart';
import 'documents_screen.dart';
import 'home_screen.dart';
import 'kiosk_screen.dart';
import 'settings_screen.dart';
import 'sos_screens.dart';
import '../sos/sos_device.dart';
import 'shopping_screens.dart';
import 'tasks_screen.dart';
import '../environment.dart';
import '../widgets/whats_new.dart';
import '../l10n.dart';
import 'deferred_sections.dart';
import 'open_target.dart';
import 'share_target.dart';
import '../widgets/file_drop.dart';

/// Rarely opened sections are loaded on first use in the web app (see
/// DeferredPage).
Widget _pageFor(FamioSection section) => switch (section) {
  FamioSection.home => const HomeScreen(),
  FamioSection.tasks => const TasksScreen(),
  FamioSection.shopping => const ShoppingListsScreen(),
  FamioSection.calendar => const CalendarScreen(),
  FamioSection.chat => const ChatListScreen(),
  FamioSection.documents => const DocumentsScreen(),
  FamioSection.kids => kidsPage(),
  FamioSection.timetable => timetablePage(),
  FamioSection.location => locationPage(),
  FamioSection.chores => const ChoresScreen(),
  FamioSection.meals => mealsPage(),
  FamioSection.budget => budgetPage(),
  FamioSection.health => medicationPage(),
  FamioSection.contacts => const ContactsScreen(),
  FamioSection.settings => const SettingsScreen(),
};

/// Sections in the phone bar; the rest sits behind "Mehr".
const _barSections = [
  FamioSection.home,
  FamioSection.tasks,
  FamioSection.shopping,
  FamioSection.calendar,
  FamioSection.chat,
];

/// Guests (grandparents, babysitters) see no documents, health data,
/// finances or locations – the server does not send them anyway.
const _guestHidden = {
  FamioSection.documents,
  FamioSection.kids,
  FamioSection.timetable,
  FamioSection.location,
  FamioSection.budget,
  FamioSection.health,
};

/// The sections [role] sees, without those the family switched off
/// ([hidden], by name; see `ServerSettings.hiddenModules`) and without the
/// timetable as long as no child needs one ([school]).
List<FamioSection> sectionsFor(
  MemberRole role, {
  Set<String> hidden = const {},
  required bool school,
}) => [
  for (final s in FamioSection.values)
    if ((role != MemberRole.guest || !_guestHidden.contains(s)) &&
        (school || s != FamioSection.timetable) &&
        !hidden.contains(s.name))
      s,
];

/// The sections of the member [engine] is signed in for.
List<FamioSection> sectionsOf(SyncEngine engine, Set<String> hidden) =>
    sectionsFor(
      engine.myRole,
      hidden: hidden,
      school: engine.timetableChildren.isNotEmpty,
    );

/// Lets any page switch sections, e.g. the dashboard tiles.
class FamioNav extends InheritedWidget {
  const FamioNav({
    super.key,
    required this.go,
    required this.current,
    required super.child,
  });

  final ValueChanged<FamioSection> go;
  final FamioSection current;

  static FamioNav of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FamioNav>()!;

  @override
  bool updateShouldNotify(FamioNav old) => old.current != current;
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  var _section = FamioSection.home;

  /// Sections whose own navigator shows a page above their start page.
  final _deeper = <FamioSection>{};

  /// The area whose tip is shown (first visit), or null.
  FamioSection? _tip;

  /// How tall the shown tip is: the pages keep that much free at the bottom.
  double _tipHeight = 0;

  /// Sections for the member's role, updated with the member list.
  var _sections = FamioSection.values;

  /// The phone bar: its usual sections that are switched on.
  List<FamioSection> get _bar => [
    for (final s in _barSections)
      if (_sections.contains(s)) s,
  ];

  /// Sections are built on their first visit only, so e.g. the map does not
  /// load tiles at every app start.
  final _visited = {FamioSection.home};

  // One navigator per section keeps each section's page stack.
  final _navigators = {
    for (final s in FamioSection.values) s: GlobalKey<NavigatorState>(),
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SosDevice.onLaunch = _sosLaunch;
    OpenedFiles.listen();
    OpenedFiles.onOpened = _openedFile;
    // Kitchen tablet: straight to the wall display.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      // Started for an emergency: the countdown alone, "what is new" waits
      // for the next start.
      final sos = await SosDevice.takeLaunch();
      if (!mounted) return;
      if (sos) {
        _sosLaunch();
      } else if (AppScope.read(context).kioskAutostart) {
        openKiosk(context);
      } else {
        // After an update, once: what is new.
        maybeShowWhatsNew(context);
      }
      _openedFile();
      final state = AppScope.read(context);
      // Tapped notifications (#385): the one that started the app, and
      // those tapped while it runs.
      _openRequests = state.openRequest..addListener(_openRequested);
      _openRequested();
      if (state.localDataSetAside) {
        state.localDataSetAside = false;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              state.localMode ? tr.localDataSetAside : tr.appLocalDataSetAside,
            ),
            duration: const Duration(seconds: 12),
          ),
        );
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (SosDevice.onLaunch == _sosLaunch) SosDevice.onLaunch = null;
    if (OpenedFiles.onOpened == _openedFile) OpenedFiles.onOpened = null;
    _openRequests?.removeListener(_openRequested);
    super.dispose();
  }

  ValueNotifier<NoticeTarget?>? _openRequests;

  void _openRequested() {
    if (!mounted) return;
    final target = AppScope.read(context).takeOpenRequest();
    if (target != null) _open(target);
  }

  Future<void> _open(NoticeTarget target) => openNoticeTarget(
    context,
    target,
    go: _show,
    navigatorOf: (section) => _navigators[section]?.currentState,
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _checkSosLaunch();
    AppScope.read(context).files?.sweepTemp();
    // What another app handed over meanwhile (an iPhone's share sheet
    // leaves it for the app, which it may not open itself).
    _openedFile();
  }

  /// Opened from the "Famio Notruf" tile or the app shortcut (Android).
  Future<void> _checkSosLaunch() async {
    if (await SosDevice.takeLaunch()) _sosLaunch();
  }

  /// A notification tapped outside Famio, or a link. Never in line behind
  /// what else was handed over, nor behind the page an earlier one opened
  /// or a question about unsaved input: it may be an emergency (#658).
  Future<void> _openedNotice() async {
    if (!mounted) return;
    final state = AppScope.read(context);
    final engine = state.engine;
    if (engine == null) return;
    final target = await OpenedFiles.takeTarget(
      resolve: engine.api.noticeTarget,
      tapped: state.notificationTaps.add,
    );
    if (target != null && mounted && identical(state.engine, engine)) {
      await _open(target);
    }
  }

  bool _openingFiles = false;
  bool _openFilesAgain = false;

  /// Handles one native signal at a time and shows queued shares in order.
  Future<void> _openedFile() async {
    unawaited(_openedNotice());
    if (_openingFiles) {
      _openFilesAgain = true;
      return;
    }
    if (!mounted) return;
    final state = AppScope.read(context);
    final engine = state.engine;
    if (engine == null) return;
    bool active() => mounted && identical(state.engine, engine);
    if (!active()) return;
    _openingFiles = true;
    try {
      do {
        _openFilesAgain = false;
        final file = await OpenedFiles.take();
        if (file != null && active()) await _importCalendarFile(file);
        while (active()) {
          final share = await OpenedFiles.takeShare();
          if (share == null || !mounted || !identical(state.engine, engine)) {
            break;
          }
          await showShareTarget(
            context,
            share,
            go: _bring,
            navigatorOf: (section) => _navigators[section]?.currentState,
          );
        }
      } while (active() && _openFilesAgain);
    } finally {
      _openingFiles = false;
    }
  }

  /// Files dropped onto the window (desktop): a calendar file goes to the
  /// import, anything else to "Teilen an Famio".
  Future<void> _dropped(List<SharedFile> files) async {
    if (files.length == 1 && files.single.name.toLowerCase().endsWith('.ics')) {
      final file = File(files.single.path);
      final bytes = await file.readAsBytes();
      await file.delete();
      if (mounted) {
        await _importCalendarFile((name: files.single.name, bytes: bytes));
      }
      return;
    }
    if (!mounted) return;
    await showShareTarget(
      context,
      SharedContent(files: files),
      go: _bring,
      navigatorOf: (section) => _navigators[section]?.currentState,
    );
  }

  /// Reads a calendar file and shows in the calendar what can be taken
  /// over.
  Future<void> _importCalendarFile(
    ({String name, Uint8List bytes}) file,
  ) async {
    final engine = AppScope.read(context).engine;
    final api = engine?.api;
    if (engine == null || api == null) return;
    final messenger = ScaffoldMessenger.of(context);
    // Guests read appointments only: the server would drop the import.
    if (!engine.mayWrite(Collections.events)) {
      messenger.showSnackBar(SnackBar(content: Text(tr.eventGuestReadOnly)));
      return;
    }
    if (file.bytes.length > 10 * 1024 * 1024) {
      messenger.showSnackBar(SnackBar(content: Text(tr.importIcsTooLarge)));
      return;
    }
    try {
      final preview = await api.readIcsFile(
        utf8.decode(file.bytes, allowMalformed: true),
      );
      if (!mounted) return;
      _bring(FamioSection.calendar);
      // The calendar's page stack exists from the next frame on.
      await WidgetsBinding.instance.endOfFrame;
      await _navigators[FamioSection.calendar]!.currentState?.push(
        MaterialPageRoute<bool>(
          builder: (_) => IcsImportScreen(preview: preview),
        ),
      );
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr.importIcsFailed('$e'))));
    }
  }

  void _sosLaunch() {
    if (mounted) startSosCountdown(context);
  }

  Future<void> _go(FamioSection section) async {
    final navigator = _navigators[section]!.currentState;
    if (section == _section && navigator != null) {
      // Tapping the current section again returns to its start page, but
      // not without asking when something entered there would be lost.
      if (unsavedInput(navigator) != null) {
        final may = await mayCloseInput(
          context,
          navigator,
          place: section.title(context),
        );
        if (!may || !mounted) return;
      }
      navigator.popUntil((r) => r.isFirst);
    }
    _show(section);
  }

  /// [section] for what another app handed over: at its start page, unless
  /// something entered there would be lost; then the new page goes on top.
  void _bring(FamioSection section) {
    final navigator = _navigators[section]!.currentState;
    if (section == _section &&
        navigator != null &&
        unsavedInput(navigator) == null) {
      navigator.popUntil((r) => r.isFirst);
    }
    _show(section);
  }

  /// Switches to [section] and leaves its pages as they are.
  void _show(FamioSection section) {
    setState(() {
      _section = section;
      _visited.add(section);
      // A tip belongs to its area.
      if (_tip != section) _tip = null;
    });
    _offerTip(section);
  }

  Future<void> _offerTip(FamioSection section) async {
    if (!await SectionTips.due(section)) return;
    if (mounted && _section == section) setState(() => _tip = section);
  }

  Future<void> _closeTip({required bool noMore}) async {
    final tip = _tip;
    setState(() => _tip = null);
    if (tip == null) return;
    noMore ? await SectionTips.setEnabled(false) : await SectionTips.seen(tip);
  }

  Future<void> _showMore() async {
    final picked = await showModalBottomSheet<FamioSection>(
      context: context,
      // Above the floating navigation bar.
      useRootNavigator: true,
      isScrollControlled: true,
      // Below the status bar, so the handle stays reachable.
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Three per row: all sections fit on small phones.
            const gap = 10.0;
            final width = (constraints.maxWidth - 32 - gap * 2) / 3;
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final s in _sections.where((s) => !_bar.contains(s)))
                    SizedBox(
                      width: width,
                      child: _MoreTile(
                        section: s,
                        onTap: () => Navigator.pop(context, s),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
    if (picked != null) _go(picked);
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 720;
    // A dialog or page on the app's own navigator covers every section.
    final onTop = ModalRoute.of(context)?.isCurrent ?? true;
    final pages = IndexedStack(
      index: FamioSection.values.indexOf(_section),
      children: [
        for (final s in FamioSection.values)
          if (_visited.contains(s))
            // Kept, but not running: animations stop and pages know they
            // cannot be seen (the chat does not mark messages read).
            TickerMode(
              enabled: s == _section,
              child: SectionShown(
                shown: s == _section && onTop,
                child: HeroControllerScope.none(
                  // Which sections Android's back button leads back within;
                  // the shell decides (below), not each section on its own.
                  child: NotificationListener<NavigationNotification>(
                    onNotification: (n) {
                      if (n.canHandlePop != _deeper.contains(s)) {
                        setState(
                          () => n.canHandlePop
                              ? _deeper.add(s)
                              : _deeper.remove(s),
                        );
                      }
                      return true;
                    },
                    child: Navigator(
                      key: _navigators[s],
                      onGenerateRoute: (_) =>
                          MaterialPageRoute<void>(builder: (_) => _pageFor(s)),
                    ),
                  ),
                ),
              ),
            )
          else
            const SizedBox.shrink(),
      ],
    );
    final c = FamioColors.of(context);
    final changed = AppScope.of(context).changedCertificate;
    final tip = _tip;
    final body = FileDropZone(
      onFiles: _dropped,
      child: Column(
        children: [
          if (changed != null) _CertificateBanner(fingerprint: changed),
          const SosBanner(),
          Expanded(
            child: Stack(
              children: [
                // A tip sits above the bottom of the page: lists keep that
                // space free below their last entry, so it hides nothing
                // (in the chat it covered the newest message).
                Positioned.fill(
                  child: TipInset(
                    height: tip == null ? 0 : _tipHeight + 12,
                    child: pages,
                  ),
                ),
                Positioned(
                  left: 16,
                  right: 16,
                  // Above the add button (and the floating bar on phones).
                  bottom: wide ? 100 : listBottomPadding(context),
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: AnimatedSwitcher(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 220),
                        child: tip == null
                            ? const SizedBox.shrink()
                            : _ReportHeight(
                                key: ValueKey(tip),
                                onHeight: (h) {
                                  if (mounted && h != _tipHeight) {
                                    setState(() => _tipHeight = h);
                                  }
                                },
                                child: SectionTipCard(
                                  section: tip,
                                  onGotIt: () => _closeTip(noMore: false),
                                  onNoMore: () => _closeTip(noMore: true),
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    // Android's back button: first the open page of the current section,
    // then from another section to the start page; only there it leaves.
    final page = PopScope(
      canPop: _section == FamioSection.home && !_deeper.contains(_section),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final navigator = _navigators[_section]?.currentState;
        if (navigator != null && navigator.canPop()) {
          navigator.maybePop();
        } else if (_section != FamioSection.home) {
          _go(FamioSection.home);
        }
      },
      child: FamioNav(
        go: _go,
        current: _section,
        child: DataBuilder(
          collections: const {
            Collections.chatMessages,
            Collections.chatReads,
            // The timetable appears with the first child of school age.
            Collections.children,
            Collections.timetables,
            'members',
          },
          builder: (context, engine) {
            final unread = engine.totalUnread;
            _sections = sectionsOf(engine, AppScope.of(context).hiddenModules);
            if (!_sections.contains(_section)) {
              // Switched off while open: back to the start page.
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => mounted ? _go(FamioSection.home) : null,
              );
            }
            final shell = wide
                ? Scaffold(
                    backgroundColor: c.background,
                    body: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _SideRail(
                          sections: _sections,
                          current: _section,
                          onSelect: _go,
                          unread: unread,
                        ),
                        // The pages of a section block the semantics of
                        // what is painted before them; without a boundary
                        // of their own that is the rail, and screen readers
                        // could not reach the areas.
                        Expanded(
                          child: Semantics(container: true, child: body),
                        ),
                      ],
                    ),
                  )
                : Scaffold(
                    backgroundColor: c.background,
                    extendBody: true,
                    body: body,
                    bottomNavigationBar: _FloatingBar(
                      bar: _bar,
                      current: _section,
                      onSelect: _go,
                      onMore: _showMore,
                      unread: unread,
                    ),
                  );
            return FamioTourScope(sections: _sections, go: _go, child: shell);
          },
        ),
      ),
    );
    // Own edits the server turned down are told once (#539).
    final engine = AppScope.of(context).engine;
    return engine == null
        ? page
        : RefusedChangesNotice(
            engine: engine,
            child: StorageNotice(engine: engine, child: page),
          );
  }
}

class _SideRail extends StatelessWidget {
  const _SideRail({
    required this.sections,
    required this.current,
    required this.onSelect,
    required this.unread,
  });

  final List<FamioSection> sections;
  final FamioSection current;
  final ValueChanged<FamioSection> onSelect;
  final int unread;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    return Container(
      width: 108,
      margin: const EdgeInsets.fromLTRB(12, 12, 0, 12),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(32),
        boxShadow: c.softShadow,
      ),
      child: SafeArea(
        right: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // The rail divides all available height between its logo and
            // items, so it stays calm on a 13" laptop and a tall window
            // alike. Items keep at least 48 dp to tap (an iPad uses this
            // rail too), a little less where a mouse points: the logo gives
            // way first, and only below that the rail scrolls.
            const outerPadding = 12.0;
            final minItem = switch (defaultTargetPlatform) {
              TargetPlatform.macOS ||
              TargetPlatform.windows ||
              TargetPlatform.linux => 44.0,
              _ => 48.0,
            };
            final usableHeight = math.max(
              0.0,
              constraints.maxHeight - outerPadding * 2,
            );
            var logoExtent = (usableHeight * 0.11).clamp(52.0, 88.0).toDouble();
            if (sections.isNotEmpty &&
                usableHeight - logoExtent < minItem * sections.length) {
              // A smaller logo without the name first (a 1366 × 768
              // laptop still needs no scrolling), then none: every area
              // in sight counts more (an iPad on its side).
              final rest = usableHeight - minItem * sections.length;
              logoExtent = rest >= 44 ? rest : 0;
            }
            final itemExtent = sections.isEmpty
                ? 0.0
                : math.max(
                    minItem,
                    (usableHeight - logoExtent) / sections.length,
                  );
            final scrolls =
                logoExtent + itemExtent * sections.length > usableHeight + 0.5;
            // Below this there is not enough room for a useful text label.
            // Tooltips keep every destination discoverable in icon mode.
            final showLabel = itemExtent >= 44;
            final iconSize = (itemExtent * (showLabel ? 0.42 : 0.64))
                .clamp(18.0, 36.0)
                .toDouble();
            final labelSize = (itemExtent * 0.18).clamp(9.0, 13.0).toDouble();
            final children = [
              if (logoExtent > 0)
                SizedBox(
                  height: logoExtent,
                  child: _Logo(
                    size: (logoExtent * 0.62).clamp(32.0, 52.0).toDouble(),
                  ),
                ),
              for (final s in sections)
                SizedBox(
                  height: itemExtent,
                  child: KeyedSubtree(
                    key: TourTargets.sections[s],
                    child: _RailItem(
                      section: s,
                      selected: s == current,
                      showLabel: showLabel,
                      iconSize: iconSize,
                      labelSize: labelSize,
                      badge: s == FamioSection.chat ? unread : 0,
                      onTap: () => onSelect(s),
                    ),
                  ),
                ),
            ];
            const padding = EdgeInsets.symmetric(vertical: outerPadding);
            return scrolls
                ? SingleChildScrollView(
                    padding: padding,
                    child: Column(children: children),
                  )
                : Padding(
                    padding: padding,
                    child: Column(children: children),
                  );
          },
        ),
      ),
    );
  }
}

class _Logo extends StatelessWidget {
  const _Logo({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final showName = size >= 42;
    // Its place comes from the window height and often lands between two
    // pixels: on whole pixels the edges stay sharp.
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        PixelSnap(
          child: AnimatedContainer(
            duration: _railAnimationDuration(context),
            curve: Curves.easeOutCubic,
            width: size,
            height: size,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFFFFB38A), Color(0xFFF26B8F)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(size * 0.34),
            ),
            child: FamioGlyph(size: size),
          ),
        ),
        if (showName) ...[
          const SizedBox(height: 4),
          // Large text would not fit below the glyph in the rail's box: the
          // name shrinks instead of running over (GRU-092).
          Flexible(
            child: PixelSnap(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  AppEnv.appName,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontSize: (size * 0.36).clamp(14.0, 18.0).toDouble(),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.section,
    required this.selected,
    required this.onTap,
    required this.iconSize,
    required this.labelSize,
    this.badge = 0,
    this.showLabel = true,
  });

  final FamioSection section;
  final bool showLabel;
  final bool selected;
  final VoidCallback onTap;
  final int badge;
  final double iconSize;
  final double labelSize;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final color = c.strong(section);
    // The whole height of the item is the tap target (48 dp and more);
    // the highlight keeps a little gap to its neighbours.
    final item = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: AnimatedContainer(
              duration: _railAnimationDuration(context),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                color: selected ? c.tint(section) : Colors.transparent,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PixelSnap(
                      child: _Badge(
                        count: badge,
                        child: AnimatedScale(
                          duration: _railAnimationDuration(context),
                          curve: Curves.easeOutCubic,
                          scale: selected ? 1.07 : 1,
                          child: Icon(
                            section.icon,
                            color: selected ? color : c.inkSoft,
                            size: iconSize,
                          ),
                        ),
                      ),
                    ),
                    if (showLabel) ...[
                      SizedBox(
                        height: (iconSize * 0.12).clamp(2.0, 5.0).toDouble(),
                      ),
                      // Long names such as "Einstellungen" shrink a little
                      // instead of being cut off at the rail's edge, and so
                      // does large text in a low item (GRU-092).
                      Flexible(
                        child: PixelSnap(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: AnimatedDefaultTextStyle(
                                duration: _railAnimationDuration(context),
                                curve: Curves.easeOutCubic,
                                maxLines: 1,
                                overflow: TextOverflow.fade,
                                softWrap: false,
                                style: Theme.of(context).textTheme.labelSmall!
                                    .copyWith(
                                      color: selected ? c.ink : c.inkSoft,
                                      fontSize: labelSize,
                                      fontWeight: selected
                                          ? FontWeight.w800
                                          : FontWeight.w700,
                                    ),
                                child: Text(section.title(context)),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return showLabel
        ? item
        : Tooltip(
            message: section.title(context),
            child: Semantics(label: section.title(context), child: item),
          );
  }
}

Duration _railAnimationDuration(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 180);

class _FloatingBar extends StatelessWidget {
  const _FloatingBar({
    required this.bar,
    required this.current,
    required this.onSelect,
    required this.onMore,
    required this.unread,
  });

  /// The sections in the bar itself.
  final List<FamioSection> bar;
  final FamioSection current;
  final ValueChanged<FamioSection> onSelect;
  final VoidCallback onMore;
  final int unread;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final inMore = !bar.contains(current);
    return SafeArea(
      child: Container(
        margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(34),
          boxShadow: [
            BoxShadow(
              color: c.shadow,
              blurRadius: 30,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Row(
          children: [
            for (final s in bar)
              Expanded(
                child: KeyedSubtree(
                  key: TourTargets.sections[s],
                  child: _BarItem(
                    icon: s.icon,
                    label: s.title(context),
                    color: c.strong(s),
                    tint: c.tint(s),
                    selected: s == current,
                    badge: s == FamioSection.chat ? unread : 0,
                    onTap: () => onSelect(s),
                  ),
                ),
              ),
            Expanded(
              key: TourTargets.more,
              child: _BarItem(
                icon: AppIcons.dotsThreeCircle,
                label: inMore ? current.title(context) : context.l10n.navMore,
                color: inMore ? c.strong(current) : c.inkSoft,
                tint: inMore ? c.tint(current) : c.surfaceSoft,
                selected: inMore,
                onTap: onMore,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BarItem extends StatelessWidget {
  const _BarItem({
    required this.icon,
    required this.label,
    required this.color,
    required this.tint,
    required this.selected,
    required this.onTap,
    this.badge = 0,
  });

  final IconData icon;
  final String label;
  final Color color;
  final Color tint;
  final bool selected;
  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    return Tooltip(
      message: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          height: 56,
          decoration: BoxDecoration(
            color: selected ? tint : Colors.transparent,
            borderRadius: BorderRadius.circular(28),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _Badge(
                count: badge,
                child: Icon(
                  icon,
                  color: selected ? color : c.inkSoft,
                  size: 26,
                ),
              ),
              if (selected)
                // The names of the areas behind "Mehr" are longer than
                // those of the bar: smaller, not cut off.
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: c.ink,
                        fontSize: 10.5,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MoreTile extends StatelessWidget {
  const _MoreTile({required this.section, required this.onTap});

  final FamioSection section;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    return Material(
      color: c.tint(section),
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          child: Column(
            children: [
              Icon(section.icon, color: c.strong(section), size: 28),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  section.title(context),
                  maxLines: 1,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (count == 0) return child;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        Positioned(
          right: -8,
          top: -4,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            constraints: const BoxConstraints(minWidth: 18),
            decoration: BoxDecoration(
              color: FamioColors.of(
                context,
              ).fill(FamioColors.of(context).strong(FamioSection.kids)),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: FamioColors.of(context).surface,
                width: 2,
              ),
            ),
            child: Text(
              count > 99 ? '99+' : '$count',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: FamioColors.of(context).onStrong,
                fontSize: 10,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The server shows a key other than the confirmed one: offline until the
/// user compares the new fingerprint.
class _CertificateBanner extends StatelessWidget {
  const _CertificateBanner({required this.fingerprint});

  final String fingerprint;

  Future<void> _check(BuildContext context) async {
    final state = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    if (!await confirmCertificate(context, fingerprint)) return;
    try {
      await state.acceptChangedCertificate();
      messenger.showSnackBar(
        SnackBar(content: Text(tr.shellConnectionRestored)),
      );
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: SoftCard(
          color: c.tint(FamioSection.home),
          child: Row(
            children: [
              Icon(AppIcons.shield, color: c.strong(FamioSection.home)),
              const SizedBox(width: 12),
              Expanded(child: Text(tr.shellServerSCertificateHas)),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => _check(context),
                child: Text(tr.shellCheck),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tells [onHeight] its child's height after each layout that changed it.
class _ReportHeight extends SingleChildRenderObjectWidget {
  const _ReportHeight({super.key, required this.onHeight, super.child});

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReportHeight(onHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderReportHeight r) =>
      r.onHeight = onHeight;
}

class _RenderReportHeight extends RenderProxyBox {
  _RenderReportHeight(this.onHeight);

  ValueChanged<double> onHeight;
  double? _reported;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    if (height == _reported) return;
    _reported = height;
    // Not during layout: the shell rebuilds with it.
    WidgetsBinding.instance.addPostFrameCallback((_) => onHeight(height));
  }
}
