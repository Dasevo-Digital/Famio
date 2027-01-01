import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../design/app_icons.dart';

import '../app_state.dart';
import '../data/family_data.dart';
import '../data/family_extras.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../format.dart';
import '../widgets/too_long.dart';
import '../widgets/unsaved_input.dart';
import '../widgets/data_builder.dart';
import '../widgets/files.dart';
import '../widgets/member_avatar.dart';
import '../widgets/sync_status_icon.dart';
import '../l10n.dart';
import '../security/app_lock.dart';
import '../widgets/section_shown.dart';

const _chatCollections = {
  Collections.chatMessages,
  Collections.chatReads,
  Collections.pollVotes,
  'members',
};

/// The family chat plus one direct chat per other member. On wide screens
/// (tablets, desktop) the open chat sits next to the list.
class ChatListScreen extends StatefulWidget {
  const ChatListScreen({super.key});

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen> {
  var _open = (ChatIds.family, tr.settingsFamily);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth < 900) return _list(context, null);
      final (chatId, title) = _open;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: 380, child: _list(context, chatId)),
          Expanded(
            child: ChatScreen(
              key: ValueKey(chatId),
              chatId: chatId,
              title: title,
            ),
          ),
        ],
      );
    },
  );

  /// [selected]: the chat shown beside the list, else chats open full size.
  Widget _list(BuildContext context, String? selected) {
    final c = FamioColors.of(context);
    void open(String chatId, String title) => selected == null
        ? Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ChatScreen(chatId: chatId, title: title),
            ),
          )
        : setState(() => _open = (chatId, title));
    return SectionPage(
      section: FamioSection.chat,
      title: tr.sectionChat,
      subtitle: tr.chatMessagesFamily,
      actions: const [SyncStatusIcon()],
      body: DataBuilder(
        collections: _chatCollections,
        builder: (context, engine) {
          final others = engine.members
              .where((m) => m.id != engine.memberId)
              .toList();
          // Service accounts (Home Assistant) are no chat partners, but
          // what they sent ("Waschmaschine fertig") must be readable.
          final services = [
            for (final m in engine.allMembers)
              if (m.isService &&
                  m.id != engine.memberId &&
                  engine
                      .chatMessages(ChatIds.direct(engine.memberId, m.id))
                      .isNotEmpty)
                m,
          ];
          return ListView(
            padding: EdgeInsets.only(
              top: 8,
              bottom: listBottomPadding(context),
            ),
            children: [
              _ChatTile(
                chatId: ChatIds.family,
                title: tr.settingsFamily,
                leading: IconBlob(
                  AppIcons.usersThree,
                  color: c.strong(FamioSection.chat),
                  size: 52,
                ),
                engine: engine,
                selected: selected == ChatIds.family,
                onTap: () => open(ChatIds.family, tr.settingsFamily),
              ),
              if (others.isNotEmpty) ListHeading(tr.chatOneOneChats),
              for (final m in others)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _ChatTile(
                    chatId: ChatIds.direct(engine.memberId, m.id),
                    title: m.name,
                    leading: MemberAvatar(m, radius: 26),
                    engine: engine,
                    selected: selected == ChatIds.direct(engine.memberId, m.id),
                    onTap: () =>
                        open(ChatIds.direct(engine.memberId, m.id), m.name),
                  ),
                ),
              for (final m in services)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _ChatTile(
                    chatId: ChatIds.direct(engine.memberId, m.id),
                    title: m.name,
                    leading: IconBlob(
                      AppIcons.bot,
                      color: c.strong(FamioSection.chat),
                      size: 52,
                    ),
                    engine: engine,
                    selected: selected == ChatIds.direct(engine.memberId, m.id),
                    onTap: () =>
                        open(ChatIds.direct(engine.memberId, m.id), m.name),
                  ),
                ),
              if (others.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    tr.chatSoonMoreFamilyMembers,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ChatTile extends StatelessWidget {
  const _ChatTile({
    required this.chatId,
    required this.title,
    required this.leading,
    required this.engine,
    required this.onTap,
    this.selected = false,
  });

  final String chatId;
  final String title;
  final Widget leading;
  final SyncEngine engine;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final last = engine.lastChatMessage(chatId);
    final unread = engine.unreadCount(chatId);
    final author = last == null ? null : engine.member(last.authorId);
    final preview = last == null
        ? tr.chatNoMessagesYetSay
        : '${last.authorId == engine.memberId ? tr.chatYou : (ChatIds.isDirect(chatId) ? '' : '${author?.name ?? '?'}: ')}'
              '${last.poll != null
                  ? '📊 ${last.poll!.question}'
                  : last.text.isNotEmpty
                  ? last.text
                  : '📎 ${last.attachment?.name ?? tr.commonAttachment}'}';
    return SoftCard(
      padding: const EdgeInsets.all(14),
      color: selected ? c.tint(FamioSection.chat) : null,
      onTap: onTap,
      child: Row(
        children: [
          leading,
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  preview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: unread > 0 ? c.ink : c.inkSoft,
                    fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (last != null)
                Text(
                  _shortTime(last.sentAt),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              const SizedBox(height: 4),
              if (unread > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: c.fill(c.strong(FamioSection.chat)),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '$unread',
                    style: TextStyle(
                      color: c.onStrong,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

String _shortTime(DateTime t) => DateUtils.isSameDay(t, DateTime.now())
    ? timeLabel(t)
    : DateFormat.Md(appLanguage).format(t);

/// The name a chat is shown under: the family's, or the other person's.
String chatTitle(SyncEngine engine, String chatId) {
  if (chatId == ChatIds.family) return tr.settingsFamily;
  for (final m in engine.members) {
    if (ChatIds.direct(engine.memberId, m.id) == chatId) {
      return m.name;
    }
  }
  return tr.sectionChat;
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.chatId, required this.title});

  final String chatId;
  final String title;

  /// The page of [navigator] that shows [chatId], also beside the list of
  /// chats; null when the chat is not open there.
  static Route<Object?>? openIn(NavigatorState navigator, String chatId) =>
      openInputPages(navigator)
          .whereType<_ChatScreenState>()
          .where((chat) => chat.widget.chatId == chatId)
          .lastOrNull
          ?.openRoute;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with UnsavedInput {
  late final _drafts = AppScope.read(context).chatDrafts;
  late final _input = TextEditingController(text: _drafts[widget.chatId])
    ..addListener(_keepDraft);
  final _focus = FocusNode();
  UploadStep? _uploading;

  /// Back in the app or unlocked: what is on screen now counts as read.
  late final _resumed = AppLifecycleListener(onResume: _look);
  AppLock? _lock;

  void _look() {
    if (mounted) setState(() {});
  }

  /// The text itself stays as a draft; only an attachment on its way would
  /// not be sent any more.
  @override
  Object? get input => _uploading == null ? null : true;

  void _keepDraft() {
    final text = _input.text;
    text.trim().isEmpty
        ? _drafts.remove(widget.chatId)
        : _drafts[widget.chatId] = text;
  }

  /// Only messages somebody can actually see count as read: not while the
  /// app is in the background or locked, nor from a chat that stays
  /// mounted behind another section or page.
  static bool get _windowed =>
      kIsWeb ||
      const {
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      }.contains(defaultTargetPlatform);

  bool get _inView {
    final state = WidgetsBinding.instance.lifecycleState;
    // A desktop or browser window without the focus is still on screen
    // (the Home Assistant panel, a second display); on phones inactive
    // means covered by the system (#400).
    final unfocused = state == AppLifecycleState.inactive && _windowed;
    if (state != null && state != AppLifecycleState.resumed && !unfocused) {
      return false;
    }
    final lock = _lock;
    return lock == null || !(lock.locked || lock.covered);
  }

  @override
  void initState() {
    super.initState();
    _resumed;
    _lock = AppScope.read(context).lock..addListener(_look);
    _focus.onKeyEvent = (node, event) {
      // Enter sends, Shift+Enter makes a new line (desktop keyboards).
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.enter &&
          !HardwareKeyboard.instance.isShiftPressed) {
        _send();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    };
  }

  @override
  void dispose() {
    _resumed.dispose();
    _lock?.removeListener(_look);
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _send() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    if (!textsFitSync([text])) {
      // Kept in the field to be shortened (#426).
      showTextTooLong(context);
      return;
    }
    AppScope.engineOf(context).sendChatMessage(widget.chatId, text: text);
    _input.clear();
    _focus.requestFocus();
  }

  /// Each file as a message of its own, in the order they were picked; what
  /// was typed goes with the first.
  Future<void> _attach() async {
    final engine = AppScope.engineOf(context);
    String? text;
    await pickAndUpload(
      context,
      onStep: (step) => setState(() {
        // What is typed from here on is the next message, no caption (#383).
        if (_uploading == null) text = _input.text.trim();
        _uploading = step;
      }),
      onFile: (file) {
        // Sent on its own or changed meanwhile, it is no caption any more.
        final typed = _input.text.trimLeft();
        final caption = typed.startsWith(text ?? '') ? text ?? '' : '';
        text = null;
        engine.sendChatMessage(widget.chatId, text: caption, attachment: file);
        if (caption.isEmpty) return;
        final next = typed.substring(caption.length).trimLeft();
        _input.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: next.length),
        );
      },
    );
  }

  Future<void> _createPoll() async {
    // Sent to this chat even when a tapped notification has closed it or
    // shows another one meanwhile (#673).
    final engine = AppScope.engineOf(context);
    final chatId = widget.chatId;
    final poll = await showPollEditor(context);
    if (poll != null) engine.sendPoll(chatId, poll);
  }

  Future<void> _deleteMessage(ChatMessage m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr.chatDeleteMessage),
        content: Text(tr.chatDisappearsEveryone),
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
    if (ok == true && mounted) {
      AppScope.engineOf(context).deleteChatMessage(m.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final color = c.strong(FamioSection.chat);
    // Hidden behind another section (which keeps it, see the home shell)
    // or covered by another page or dialog, also one over the whole app.
    final shown =
        TickerMode.valuesOf(context).enabled &&
        SectionShown.of(context) &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    return SectionPage(
      section: FamioSection.chat,
      title: widget.title,
      subtitle: ChatIds.isDirect(widget.chatId)
          ? tr.chatPrivateJustTwoYou
          : tr.chatEveryoneFamily,
      bodyPadding: EdgeInsets.zero,
      body: DataBuilder(
        collections: _chatCollections,
        builder: (context, engine) {
          final messages = engine.chatMessages(widget.chatId);
          // Everything visible counts as read.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (shown && mounted && _inView && messages.isNotEmpty) {
              engine.markChatRead(widget.chatId, at: messages.last.sentAt);
            }
          });
          final otherId = engine
              .chatAudience(widget.chatId)
              ?.firstWhere((id) => id != engine.memberId, orElse: () => '');
          final otherRead = otherId == null || otherId.isEmpty
              ? null
              : engine.lastRead(widget.chatId, otherId);
          final lastMine = messages.lastWhere(
            (m) => m.authorId == engine.memberId,
            orElse: () => _none,
          );

          return Column(
            children: [
              Expanded(
                child: messages.isEmpty
                    ? EmptyHint(
                        icon: AppIcons.chatCircleDots,
                        color: color,
                        text: tr.chatQuietHereSoFar,
                      )
                    : ListView.builder(
                        reverse: true,
                        // The newest message stays above a section's tip.
                        padding: EdgeInsets.fromLTRB(
                          16,
                          8,
                          16,
                          8 + TipInset.of(context),
                        ),
                        itemCount: messages.length,
                        itemBuilder: (context, i) {
                          final index = messages.length - 1 - i;
                          final m = messages[index];
                          final previous = index > 0
                              ? messages[index - 1]
                              : null;
                          final newDay =
                              previous == null ||
                              !DateUtils.isSameDay(previous.sentAt, m.sentAt);
                          final sameAuthor =
                              !newDay && previous.authorId == m.authorId;
                          return Column(
                            children: [
                              if (newDay) _DaySeparator(m.sentAt),
                              _Bubble(
                                message: m,
                                mine: m.authorId == engine.memberId,
                                author: engine.member(m.authorId),
                                showAuthor:
                                    !sameAuthor &&
                                    !ChatIds.isDirect(widget.chatId),
                                read:
                                    m.id == lastMine.id &&
                                    otherRead != null &&
                                    !otherRead.isBefore(m.sentAt),
                                onLongPress: m.authorId == engine.memberId
                                    ? () => _deleteMessage(m)
                                    : null,
                                poll: m.poll == null
                                    ? null
                                    : _PollView(message: m, engine: engine),
                              ),
                            ],
                          );
                        },
                      ),
              ),
              _Composer(
                controller: _input,
                focus: _focus,
                color: color,
                uploading: _uploading,
                onSend: _send,
                onAttach: _attach,
                onPoll: _createPoll,
              ),
            ],
          );
        },
      ),
    );
  }
}

final _none = ChatMessage(
  id: '',
  chatId: '',
  authorId: '',
  sentAt: DateTime(0),
);

class _DaySeparator extends StatelessWidget {
  const _DaySeparator(this.day);

  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          decoration: BoxDecoration(
            color: c.surfaceSoft,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            dayLabel(day),
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: c.inkSoft),
          ),
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.message,
    required this.mine,
    required this.author,
    required this.showAuthor,
    required this.read,
    this.onLongPress,
    this.poll,
  });

  final Widget? poll;
  final ChatMessage message;
  final bool mine;
  final FamilyMember? author;
  final bool showAuthor;
  final bool read;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final theme = Theme.of(context);
    final background = mine ? c.fill(c.strong(FamioSection.chat)) : c.surface;
    final foreground = mine ? c.onStrong : c.ink;
    final attachment = message.attachment;
    final maxWidth =
        MediaQuery.sizeOf(context).width *
        (MediaQuery.sizeOf(context).width > 720 ? 0.45 : 0.75);

    final bubble = GestureDetector(
      onLongPress: onLongPress,
      onSecondaryTap: onLongPress,
      child: Container(
        constraints: BoxConstraints(maxWidth: maxWidth),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(22),
            topRight: const Radius.circular(22),
            bottomLeft: Radius.circular(mine ? 22 : 6),
            bottomRight: Radius.circular(mine ? 6 : 22),
          ),
          boxShadow: mine ? null : c.softShadow,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showAuthor && !mine && author != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  author!.name,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: Color(author!.color ?? 0xFF636A8A),
                  ),
                ),
              ),
            if (attachment != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: attachment.isImage
                    ? Semantics(
                        container: true,
                        button: true,
                        label: openFileLabel(attachment),
                        child: GestureDetector(
                          onTap: () => openFileRef(context, attachment),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 280),
                            child: CachedImage(
                              attachment,
                              thumb: 480,
                              fit: BoxFit.cover,
                              radius: 16,
                            ),
                          ),
                        ),
                      )
                    : _FileChip(ref: attachment, onColor: mine),
              ),
            ?poll,
            if (message.text.isNotEmpty)
              Text(
                message.text,
                style: theme.textTheme.bodyLarge?.copyWith(color: foreground),
              ),
            const SizedBox(height: 2),
            Align(
              alignment: Alignment.bottomRight,
              child: Text(
                '${timeLabel(message.sentAt)}${read ? tr.chatRead : ''}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: mine ? Colors.white.withValues(alpha: 0.8) : c.inkSoft,
                  fontSize: 10.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return Padding(
      padding: EdgeInsets.only(top: showAuthor ? 8 : 3),
      child: Row(
        mainAxisAlignment: mine
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!mine && author != null) ...[
            Opacity(
              opacity: showAuthor ? 1 : 0,
              child: MemberAvatar(author!, radius: 14),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(child: bubble),
        ],
      ),
    );
  }
}

class _FileChip extends StatelessWidget {
  const _FileChip({required this.ref, required this.onColor});

  final FileRef ref;
  final bool onColor;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final fg = onColor ? Colors.white : c.ink;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => openFileRef(context, ref),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: onColor ? Colors.white.withValues(alpha: 0.18) : c.surfaceSoft,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(fileIcon(ref.mime), color: fg, size: 28),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ref.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(
                      context,
                    ).textTheme.labelLarge?.copyWith(color: fg),
                  ),
                  Text(
                    fileSizeLabel(ref.size),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: fg.withValues(alpha: 0.75),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.focus,
    required this.color,
    required this.uploading,
    required this.onSend,
    required this.onAttach,
    required this.onPoll,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final Color color;
  final UploadStep? uploading;
  final VoidCallback onSend;
  final VoidCallback onAttach;
  final VoidCallback onPoll;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    return SafeArea(
      top: false,
      child: Container(
        margin: EdgeInsets.fromLTRB(
          12,
          4,
          12,
          MediaQuery.sizeOf(context).width < 720 ? 92 : 12,
        ),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(30),
          boxShadow: c.softShadow,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            switch (uploading) {
              final step? => SizedBox.square(
                dimension: BubbleButton.minTarget,
                child: Center(child: UploadProgress(step, size: 20)),
              ),
              null => BubbleButton(
                icon: AppIcons.paperclip,
                tooltip: tr.chatSendPhotoFile,
                background: c.surfaceSoft,
                onPressed: onAttach,
              ),
            },
            const SizedBox(width: 4),
            BubbleButton(
              icon: AppIcons.poll,
              tooltip: tr.chatPoll,
              background: c.surfaceSoft,
              onPressed: onPoll,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focus,
                minLines: 1,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.newline,
                decoration: InputDecoration(
                  hintText: tr.chatMessage,
                  filled: false,
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 12,
                  ),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
              ),
            ),
            BubbleButton(
              icon: AppIcons.paperPlaneRight,
              tooltip: tr.commonSend,
              color: Colors.white,
              background: color,
              onPressed: onSend,
            ),
          ],
        ),
      ),
    );
  }
}

/// Votes of a chat poll, tappable while open.
class _PollView extends StatelessWidget {
  const _PollView({required this.message, required this.engine});

  final ChatMessage message;
  final SyncEngine engine;

  @override
  Widget build(BuildContext context) {
    final poll = message.poll!;
    final c = FamioColors.of(context);
    final theme = Theme.of(context);
    final mine = message.authorId == engine.memberId;
    final fg = mine ? c.onStrong : c.ink;
    final votes = engine.pollVotes(message.id);
    final myVote = votes
        .where((v) => v.memberId == engine.memberId)
        .firstOrNull;
    final chosen = {...?myVote?.optionIds};
    final voters = votes.length;
    final canVote = !poll.closed;

    void toggle(String optionId) {
      if (!canVote) return;
      final next = poll.multiple
          ? (chosen.contains(optionId)
                ? (chosen..remove(optionId))
                : (chosen..add(optionId)))
          : (chosen.contains(optionId) ? <String>{} : {optionId});
      engine.vote(message, next.toList());
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(AppIcons.poll, size: 18, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  poll.question,
                  style: theme.textTheme.titleMedium?.copyWith(color: fg),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final o in poll.options) ...[
            () {
              final count = votes
                  .where((v) => v.optionIds.contains(o.id))
                  .length;
              final names = [
                for (final v in votes)
                  if (v.optionIds.contains(o.id))
                    engine.member(v.memberId)?.name ?? '?',
              ];
              return InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: canVote ? () => toggle(o.id) : null,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                  decoration: BoxDecoration(
                    color: mine
                        ? Colors.white.withValues(alpha: 0.16)
                        : c.surfaceSoft,
                    borderRadius: BorderRadius.circular(12),
                    border: chosen.contains(o.id)
                        ? Border.all(color: fg, width: 2)
                        : null,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              o.text,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                color: fg,
                              ),
                            ),
                          ),
                          Text(
                            '$count',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: fg,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: voters == 0 ? 0 : count / voters,
                          minHeight: 5,
                          color: mine
                              ? Colors.white
                              : c.strong(FamioSection.chat),
                          backgroundColor: mine
                              ? Colors.white.withValues(alpha: 0.25)
                              : c.line,
                        ),
                      ),
                      if (names.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            names.join(', '),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: fg.withValues(alpha: 0.8),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            }(),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  [
                    '$voters ${voters == 1 ? tr.chatVote : tr.chatVotes}',
                    if (poll.multiple) tr.chatMultipleAnswersPossible,
                    if (poll.closed) tr.chatPollClosed,
                  ].join(' · '),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: fg.withValues(alpha: 0.8),
                  ),
                ),
              ),
              if (mine && !poll.closed)
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: fg,
                    // Compact padding, but a full 48 dp tap target.
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () => engine.closePoll(message),
                  child: Text(tr.commonEnd2),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Asks for question and answers of a new poll.
Future<Poll?> showPollEditor(BuildContext context) =>
    showDialog<Poll>(context: context, builder: (_) => const _PollEditor());

class _PollEditor extends StatefulWidget {
  const _PollEditor();

  @override
  State<_PollEditor> createState() => _PollEditorState();
}

class _PollEditorState extends State<_PollEditor> {
  final _question = TextEditingController();
  final _options = [TextEditingController(), TextEditingController()];
  var _multiple = false;

  @override
  void dispose() {
    _question.dispose();
    for (final o in _options) {
      o.dispose();
    }
    super.dispose();
  }

  void _send() {
    final question = _question.text.trim();
    final options = [
      for (final o in _options)
        if (o.text.trim().isNotEmpty) o.text.trim(),
    ];
    if (question.isEmpty || options.length < 2) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr.chatQuestionLeastTwoAnswers)));
      return;
    }
    Navigator.pop(
      context,
      Poll(
        question: question,
        multiple: _multiple,
        options: [
          for (final (i, text) in options.indexed)
            PollOption(id: 'o$i', text: text),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(tr.chatPoll),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _question,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: tr.chatQuestion,
              hintText: tr.chatEGWhereGo,
            ),
          ),
          const SizedBox(height: 12),
          for (final (i, o) in _options.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TextField(
                controller: o,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: tr.chatAnswerNumber(i + 1),
                ),
              ),
            ),
          if (_options.length < 10)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(AppIcons.plus),
                label: Text(tr.chatAnswer),
                onPressed: () =>
                    setState(() => _options.add(TextEditingController())),
              ),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr.chatAllowMultipleAnswers),
            value: _multiple,
            onChanged: (v) => setState(() => _multiple = v),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr.commonCancel),
      ),
      FilledButton(onPressed: _send, child: Text(tr.commonSend)),
    ],
  );
}
