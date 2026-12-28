import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api/hermes_rpc.dart';
import '../api/models.dart';
import '../api/marketplace_hobs.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import '../state/chat_controller.dart';
import '../state/chat_timeline.dart';
import 'chat_timeline.dart';
import '../state/chat_voice.dart';
import '../state/voice_call.dart';
import '../state/voice_reply_buffer.dart';
import '../state/composer_draft.dart';
import 'placeholders.dart';
import 'prompt_card.dart';
import 'message_quote.dart';
import 'prompt_time.dart';
import 'prompt_completion.dart';
import 'sheets.dart';
import 'attachments_ui.dart';
import 'chat_search_bar.dart';
import 'chat_send_shortcut.dart';
import 'chat_composer_frame.dart';
import 'chat_detail_style.dart';
import 'chat_voice_controls.dart';
import 'voice_call_screen.dart';
import '../state/mentions.dart';
import 'hob_avatar.dart';
import 'offline_bar.dart';
import 'message_links.dart';
import 'model_picker.dart';
import 'hob_detail_screen.dart';
import 'cron_sheet.dart';
import 'format.dart';
import 'pull_up_reload.dart';
import 'theme.dart';

class ChatScreen extends StatelessWidget {
  const ChatScreen({super.key, required this.hob, this.embedded = false});

  final Hob hob;

  /// True when shown beside the hob list (no back button).
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final controller = app.chatFor(hob);
    return ChangeNotifierProvider.value(
      value: controller,
      child: ChangeNotifierProvider.value(
        value: app.draftFor(hob),
        child: ChatView(key: ObjectKey(controller), embedded: embedded),
      ),
    );
  }
}

class ChatView extends StatefulWidget {
  const ChatView({super.key, this.embedded = false});

  final bool embedded;

  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> with ChatVoiceLifecycle<ChatView> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  bool _awayFromBottom = false;
  int _countWhenLeft = 0;
  bool _promptExpanded = false;

  /// The newest question and the message list, to tell whether that
  /// question is still on screen. Only once it scrolls away does the
  /// pinned copy above the list show.
  final _lastUserKey = GlobalKey();
  final _listKey = GlobalKey();
  bool _promptOffscreen = false;

  /// Search within the chat: the typed words, the messages that hold them
  /// (newest first) and the one on screen.
  bool _searching = false;
  final _query = TextEditingController();
  final _queryFocus = FocusNode();
  List<ChatMessage> _matches = const [];
  int _match = 0;
  final _matchKeys = Expando<GlobalKey>();
  MessageQuote? _quote;
  ChatMessage? _highlight;

  TimelinePage? _timeline;
  TimelineScope? _unsupported;

  TimelineScope? _scope(AppState? app, ChatController c) {
    final session = c.timelineSession;
    final http = app?.http;
    if (http == null ||
        app!.locked ||
        session == null ||
        session.isEmpty ||
        c.showingSavedHistory) {
      return null;
    }
    return (http: http, profile: c.hob.name, session: session);
  }

  Future<void> _openTimeline(
    BuildContext host,
    ChatController c,
    TimelineScope scope,
  ) async {
    _focus.unfocus();
    stopVoice();
    final app = host.read<AppState>();
    bool active() =>
        mounted &&
        _scope(app, c) == scope &&
        !isOffline(context, listen: false);
    if (!active()) return;
    final page = await showModalBottomSheet<TimelinePage>(
      context: host,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(host).colorScheme.surface,
      constraints: const BoxConstraints(maxWidth: 580),
      builder: (context) => FractionallySizedBox(
        heightFactor: .84,
        child: TimelineSheet(
          scope: scope,
          active: active,
          changes: Listenable.merge([app, c]),
          previous: _timeline,
          onUnsupported: () {
            if (active()) setState(() => _unsupported = scope);
          },
        ),
      ),
    );
    if (page == null || !active()) return;
    setState(() {
      _timeline = page;
      _awayFromBottom = false;
      _promptOffscreen = false;
    });
  }

  void _leaveTimeline() {
    if (_timeline == null) return;
    setState(() => _timeline = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  Widget _timelineMessages(TimelinePage page, ChatController c, Strings s) {
    final items = page.messages;
    return ChatColumn(
      child: SelectionArea(
        child: ListView.builder(
          key: ObjectKey(page),
          primary: false,
          padding: chatHistoryPadding.copyWith(top: 0),
          itemCount: items.length + (page.more ? 1 : 0),
          itemBuilder: (context, index) {
            if (index == items.length) {
              return TextButton(
                onPressed: () => _openTimeline(context, c, page.scope),
                child: Text(s.timelineMore),
              );
            }
            final m = items[index];
            final row = _MessageRow(
              controller: c,
              message: m,
              queued: false,
              selected: index == 0,
              onQuote: c.ready && !c.sendingFollowUp && m.canQuote
                  ? () => _selectQuote(m)
                  : null,
              showTime:
                  m.role == ChatRole.assistant &&
                  (index + 1 == items.length ||
                      items[index + 1].role == ChatRole.user),
              readButton: messageReadButton(
                m,
                m.displayedText,
                profile: m.role == ChatRole.assistant ? c.hob.name : null,
              ),
            );
            if (index != 0 && sameDay(items[index - 1].time, m.time)) {
              return row;
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DaySeparator(
                  label: index == 0
                      ? '${dayLabel(m.time)} · ${clockTime(m.time)}'
                      : dayLabel(m.time),
                ),
                row,
              ],
            );
          },
        ),
      ),
    );
  }

  void _selectQuote(ChatMessage message) {
    if (!mounted || !message.canQuote) return;
    HapticFeedback.selectionClick();
    setState(() => _quote = message.asQuote());
    _focus.requestFocus();
  }

  Future<void> _jumpToQuote(ChatController chat, MessageQuote quote) async {
    final target = chat.messages.where(quote.matches).firstOrNull;
    if (target == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(Strings.of(context).quoteUnavailable)),
      );
      return;
    }
    _focus.unfocus();
    setState(() => _highlight = target);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    await _reveal(target, older: true);
    await Future<void>.delayed(const Duration(milliseconds: 1250));
    if (mounted && identical(_highlight, target)) {
      setState(() => _highlight = null);
    }
  }

  final _voiceMessages = Expando<bool>();

  void _openSearch() {
    _leaveTimeline();
    stopVoice();
    setState(() {
      _searching = true;
      _query.clear();
      _matches = const [];
    });
    // The composer may hold the focus: take it, or typing would go there.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _queryFocus.requestFocus();
    });
  }

  void _closeSearch() => setState(() {
    _searching = false;
    _matches = const [];
  });

  void _runSearch(ChatController c) {
    final q = _query.text.trim().toLowerCase();
    final found = q.isEmpty
        ? const <ChatMessage>[]
        : [
            for (final m in c.messages.reversed)
              if ((m.role == ChatRole.user || m.role == ChatRole.assistant) &&
                  (m.text.toLowerCase().contains(q) ||
                      (m.scheduledJob != null &&
                          (m.displayedText.toLowerCase().contains(q) ||
                              m.scheduledJob!.toLowerCase().contains(q)))))
                m,
          ];
    setState(() {
      _matches = found;
      _match = 0;
    });
    if (found.isNotEmpty) _reveal(found.first, older: true);
  }

  /// Steps to the next older ([delta] 1) or newer (-1) match.
  void _step(int delta) {
    if (_matches.isEmpty) return;
    setState(
      () => _match = (_match + delta + _matches.length) % _matches.length,
    );
    _reveal(_matches[_match], older: delta >= 0);
  }

  /// Scrolls until [m] is built, then brings it into view. The list builds
  /// rows lazily, so a far one is reached a screen at a time.
  Future<void> _reveal(ChatMessage m, {required bool older}) async {
    final query = _query.text.trim().toLowerCase();
    if (m.hasOriginal &&
        m.text.toLowerCase().contains(query) &&
        !m.displayedText.toLowerCase().contains(query)) {
      m.expanded = true;
    }
    final key = _matchKeys[m] ??= GlobalKey();
    final still = MediaQuery.disableAnimationsOf(context);
    for (var i = 0; i < 80 && mounted; i++) {
      final ctx = key.currentContext;
      if (ctx != null && ctx.mounted) {
        await Scrollable.ensureVisible(
          ctx,
          alignment: 0.4,
          duration: still ? Duration.zero : const Duration(milliseconds: 220),
        );
        return;
      }
      if (!_scroll.hasClients) return;
      final pos = _scroll.position;
      // The list is reversed: older messages lie at larger offsets.
      final next = (pos.pixels + (older ? 1 : -1) * pos.viewportDimension * 0.8)
          .clamp(pos.minScrollExtent, pos.maxScrollExtent);
      if (next == pos.pixels) older = !older;
      _scroll.jumpTo(next);
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  /// The `@word` being typed and the Hobs it can become.
  ({int start, String query})? _mention;
  List<Hob> _mentionOptions = const [];
  int _mentionIndex = 0;

  /// `@` position the user dismissed with Escape; stays closed until they
  /// start another mention.
  int? _mentionDismissedAt;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _input.addListener(_onInputChanged);
    _focus.addListener(_refreshHistory);
  }

  void _refreshHistory() {
    if (!_focus.hasFocus || !mounted) return;
    final chat = context.read<ChatController>();
    if (chat.ready) unawaited(chat.promptHistory.refresh());
  }

  void _onInputChanged() {
    _refreshHistory();
    final sel = _input.selection;
    final active = sel.isValid && sel.isCollapsed
        ? Mentions.activeQuery(_input.text, sel.baseOffset)
        : null;
    if (active?.start != _mentionDismissedAt) _mentionDismissedAt = null;
    final options = active == null || _mentionDismissedAt != null
        ? const <Hob>[]
        : context.read<ChatController>().mentionCandidates(active.query);
    if (options.isEmpty && _mentionOptions.isEmpty) {
      _mention = active;
      return;
    }
    setState(() {
      if (active?.query != _mention?.query) _mentionIndex = 0;
      _mention = active;
      _mentionOptions = options;
      if (_mentionIndex >= options.length) _mentionIndex = 0;
    });
  }

  bool get _mentionOpen => _mentionOptions.isNotEmpty && _mention != null;

  void _pickMention(Hob hob) {
    final m = _mention;
    if (m == null) return;
    final c = context.read<ChatController>();
    final text = _input.text;
    final end = (m.start + 1 + m.query.length).clamp(0, text.length);
    final insert = '@${c.mentionTag(hob)} ';
    final next = text.replaceRange(m.start, end, insert);
    _input.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: m.start + insert.length),
    );
    _focus.requestFocus();
  }

  void _moveMention(int delta) {
    if (!_mentionOpen) return;
    setState(() {
      final n = _mentionOptions.length;
      _mentionIndex = (_mentionIndex + delta + n) % n;
    });
  }

  void _dismissMention() {
    final m = _mention;
    if (m == null) return;
    setState(() {
      _mentionDismissedAt = m.start;
      _mentionOptions = const [];
    });
  }

  /// Whether the newest question has left the list's visible area (a row
  /// the list has not even built is far off screen).
  void _checkPrompt() {
    if (!mounted) return;
    final row = _lastUserKey.currentContext?.findRenderObject() as RenderBox?;
    final list = _listKey.currentContext?.findRenderObject() as RenderBox?;
    var off = true;
    if (row != null && row.attached && list != null && list.attached) {
      final top = row.localToGlobal(Offset.zero).dy;
      final bottom = top + row.size.height;
      final listTop = list.localToGlobal(Offset.zero).dy;
      final listBottom = listTop + list.size.height;
      off = bottom < listTop + 12 || top > listBottom - 12;
    }
    if (off != _promptOffscreen) setState(() => _promptOffscreen = off);
  }

  void _onScroll() {
    _checkPrompt();
    // The list is reversed: offset 0 is the newest message.
    final away = _scroll.hasClients && _scroll.offset > 240;
    if (away != _awayFromBottom) {
      setState(() {
        _awayFromBottom = away;
        if (away) {
          _countWhenLeft = context.read<ChatController>().messages.length;
        }
      });
    }
  }

  void _jumpToBottom() {
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  @override
  void dispose() {
    _input.dispose();
    _query.dispose();
    _queryFocus.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send(ChatController c, {bool steer = false}) async {
    if (chatVoice.dictating(this) ||
        (voiceCallsSupported && voiceCall.active)) {
      return;
    }
    // Finish picking the highlighted Hob before sending.
    if (_mentionOpen) {
      _pickMention(_mentionOptions[_mentionIndex]);
      return;
    }
    final draft = context.read<ComposerDraft>();
    final text = _input.text;
    if (!c.ready || c.sendingFollowUp || !draft.ready) return;
    if (c.needsModel) {
      pickSessionModel(context, c);
      return;
    }
    if (text.trim().isEmpty && draft.isEmpty) return;
    HapticFeedback.lightImpact();
    final quote = _quote;
    if (c.queueMode || steer) {
      final items = draft.items.toList();
      final history = c.promptHistory;
      final accepted = await c.sendFollowUp(
        text,
        attachments: [for (final item in items) ?item.uploaded],
        steer: steer,
        quote: quote,
      );
      if (!accepted) return;
      unawaited(history.remember(text));
      for (final item in items) {
        draft.remove(item);
      }
      if (!mounted) return;
      if (identical(_quote, quote)) setState(() => _quote = null);
      if (_input.text == text) _input.clear();
    } else {
      _input.clear();
      setState(() => _quote = null);
      unawaited(
        c.send(
          text,
          attachments: draft.take(),
          fromComposer: true,
          quote: quote,
        ),
      );
    }
    _leaveTimeline();
    _focus.requestFocus();
    if (_scroll.hasClients) _jumpToBottom();
  }

  bool _canCall(ChatController c) =>
      c.ready &&
      !c.showingSavedHistory &&
      !c.queueMode &&
      !c.needsModel &&
      c.approval == null &&
      c.clarify == null;

  Stream<VoiceReplyChunk> _voiceExchange(
    ChatController c,
    String words,
    Future<void> ended,
    VoidCallback submitted,
  ) async* {
    if (!_canCall(c)) throw VoiceIssue.callUnavailable;
    final previous = c.messages.lastOrNull;
    final sending = c.send(words);
    final prompt = c.messages.lastOrNull;
    if (prompt == null ||
        identical(prompt, previous) ||
        prompt.role != ChatRole.user) {
      await sending;
      throw VoiceIssue.callUnavailable;
    }
    _voiceMessages[prompt] = true;
    submitted();
    await sending;
    final speech = VoiceReplyBuffer();
    yield* watchVoiceReply(
      c,
      ended,
      () {
        final index = c.messages.indexOf(prompt);
        final turn = c.messages
            .skip(index + 1)
            .takeWhile((message) => message.role != ChatRole.user)
            .where((m) => m.role == ChatRole.assistant && !m.interrupted);
        final complete = !c.busy;
        return (
          chunks: [
            for (final text in speech.update(
              turn.map((m) => m.text),
              complete: complete,
            ))
              (text: text, speakerId: null),
          ],
          done: complete,
        );
      },
      failed: () => !c.ready || c.error != null || !c.messages.contains(prompt),
      awaitingInput: () => c.approval != null || c.clarify != null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: chatDetailTheme(theme),
      child: voiceScope(buildVoiceChat(_buildChat)),
    );
  }

  Widget _buildChat(BuildContext context) {
    final c = context.watch<ChatController>();
    final offline = isOffline(context);
    final readingSaved = c.showingSavedHistory || offline;
    final canCompose =
        !readingSaved || (!offline && c.phase == ChatPhase.starting);
    final draft = context.watch<ComposerDraft>();
    if (draft.prefill != null) {
      // Text shared from another app: into the field, never sent by itself.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final shared = draft.takePrefill();
        if (shared == null || !mounted) return;
        final current = _input.text.trim();
        _input.text = current.isEmpty ? shared : '$current\n\n$shared';
      });
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final s = Strings.of(context);
    final working = c.busy || c.hob.workingNow;
    var prompt = c.lastPrompt;
    if (prompt != null && prompt.isEmpty) {
      // An attachment-only message: pin its file names instead.
      final last = c.messages.lastWhere((m) => m.role == ChatRole.user);
      prompt = last.attachments.map((a) => a.name).join(', ');
    }
    final inCall = voiceCallsSupported && voiceCall.active;
    if (readingSaved && (chatVoice.dictating(this) || inCall)) {
      stopVoiceAfterBuild();
    }
    VoiceCallPanel? callPanel;
    if (inCall && !readingSaved) {
      callPanel = VoiceCallPanel(
        call: voiceCall,
        hobName: c.hob.displayName,
        hobAvatar: (size) => HobAvatar(hob: c.hob, size: size),
        awaitingInput: c.approval != null || c.clarify != null,
      );
    }

    final scope = readingSaved || inCall
        ? null
        : context.select<AppState?, TimelineScope?>((app) => _scope(app, c));
    if (_timeline?.scope != scope) _timeline = null;
    final page = _timeline;
    final requests = [
      if (c.approval != null)
        _ApprovalCard(controller: c, inlineReview: inCall),
      if (c.clarify != null)
        _ClarifyCard(key: ObjectKey(c.clarify), controller: c),
    ];
    return Scaffold(
      appBar: _searching && callPanel == null
          ? ChatSearchBar(
              height: textBarHeight(context, text: 38, rest: 18),
              query: _query,
              focusNode: _queryFocus,
              matchCount: _matches.length,
              matchIndex: _match,
              onChanged: (_) => _runSearch(c),
              onStep: _step,
              onClose: _closeSearch,
            )
          : AppBar(
              toolbarHeight: chatToolbarHeight(context),
              automaticallyImplyLeading: !widget.embedded,
              titleSpacing: widget.embedded ? 20 : 0,
              leadingWidth: 64,
              shape: Border(bottom: BorderSide(color: colors.outlineVariant)),
              leading: callPanel != null && !widget.embedded
                  ? BackButton(onPressed: voiceCall.hangUp)
                  : null,
              title: callPanel != null
                  ? Text(c.hob.displayName, overflow: TextOverflow.ellipsis)
                  : Row(
                      children: [
                        SizedBox.square(
                          dimension: 48,
                          child: Tooltip(
                            message: s.editHob(c.hob.displayName),
                            child: InkResponse(
                              onTap: () => HobDetailScreen.open(context, c.hob),
                              radius: 24,
                              child: Center(
                                child: HobHero(
                                  name: c.hob.name,
                                  enabled: !widget.embedded,
                                  child: HobAvatar(
                                    hob: c.hob,
                                    size: 40,
                                    working: working,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ChatHeading(
                            title: c.hob.displayName,
                            subtitle: _subtitle(c, s),
                            subtitleColor: c.busy
                                ? HobsColors.of(context).working
                                : colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
              actions: callPanel != null
                  ? null
                  : [
                      if (c.busy)
                        TextButton(
                          onPressed: c.ready ? c.interrupt : null,
                          child: Text(s.stop),
                        ),
                      PopupMenuButton<String>(
                        tooltip: s.chatMenu,
                        position: PopupMenuPosition.under,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.all(Radius.circular(16)),
                        ),
                        child: const ChatHeaderMenuIcon(),
                        onSelected: (v) {
                          if (v == 'search') _openSearch();
                          if (v == 'timeline' && scope != null) {
                            _openTimeline(context, c, scope);
                          }
                          if (v == 'cron') showCronSheet(context, c.hob);
                          if (v == 'profile') {
                            HobDetailScreen.open(context, c.hob);
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'search',
                            child: _MenuLine(
                              icon: Icons.search,
                              label: s.searchInChat,
                            ),
                          ),
                          if (scope != null && scope != _unsupported)
                            PopupMenuItem(
                              value: 'timeline',
                              child: _MenuLine(
                                icon: Icons.history,
                                label: s.timeline,
                              ),
                            ),
                          if (!readingSaved)
                            PopupMenuItem(
                              value: 'profile',
                              child: _MenuLine(
                                icon: Icons.badge_outlined,
                                label: s.hobProfile,
                              ),
                            ),
                          if (!readingSaved)
                            PopupMenuItem(
                              value: 'cron',
                              child: _MenuLine(
                                icon: Icons.event_repeat_outlined,
                                label: s.scheduledJobs,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(width: 12),
                    ],
            ),
      body: Column(
        children: [
          if (!c.showingSavedHistory &&
              c.connection != ConnectionStatus.connected &&
              c.phase != ChatPhase.starting &&
              !offline)
            InlineBanner(
              icon: Icons.wifi_off,
              message: s.connectionLost,
              actionLabel: s.reconnectNow,
              onAction: () => context.read<AppState>().onAppResumed(),
            ),
          if (page != null)
            Material(
              color: colors.surfaceContainerLow,
              child: ChatColumn(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: TextButton.icon(
                          icon: const Icon(Icons.history, size: 18),
                          label: Text(s.timeline),
                          onPressed: () =>
                              _openTimeline(context, c, page.scope),
                        ),
                      ),
                      Flexible(
                        child: TextButton.icon(
                          icon: const Icon(Icons.arrow_downward, size: 18),
                          iconAlignment: IconAlignment.end,
                          label: Text(s.jumpToEnd),
                          onPressed: _leaveTimeline,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          // The question this reply answers, once it scrolled away.
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: page == null && prompt != null && _promptOffscreen
                ? _PinnedPrompt(
                    text: prompt,
                    expanded: _promptExpanded,
                    onTap: () =>
                        setState(() => _promptExpanded = !_promptExpanded),
                  )
                : const SizedBox(width: double.infinity),
          ),
          Expanded(
            child: _ConversationArea(
              review: !readingSaved && !inCall && requests.isNotEmpty
                  ? ChatColumn(
                      child: SingleChildScrollView(
                        primary: false,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: requests,
                        ),
                      ),
                    )
                  : null,
              transcript: page != null
                  ? _timelineMessages(page, c, s)
                  : Stack(
                      children: [
                        PullUpReload(
                          onReload: c.reload,
                          child: ChatColumn(
                            child: ChatHistory(
                              child:
                                  !offline &&
                                      c.phase == ChatPhase.starting &&
                                      c.messages.isEmpty
                                  ? null
                                  : _buildMessages(
                                      c,
                                      theme,
                                      offline: offline,
                                      call: callPanel?.call,
                                    ),
                            ),
                          ),
                        ),
                        if (_awayFromBottom)
                          Positioned(
                            bottom: 10,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: AppearIn(
                                child: FilledButton.tonalIcon(
                                  style: FilledButton.styleFrom(
                                    elevation: 3,
                                    shadowColor: theme.colorScheme.shadow
                                        .withValues(alpha: 0.3),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  onPressed: _jumpToBottom,
                                  icon: const Icon(
                                    Icons.arrow_downward,
                                    size: 18,
                                  ),
                                  label: Text(
                                    c.messages.length > _countWhenLeft
                                        ? s.newMessages(
                                            c.messages.length - _countWhenLeft,
                                          )
                                        : s.jumpToEnd,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ),
          if (!readingSaved && c.promptOutcome != null)
            ChatColumn(
              child: InlineBanner(
                icon: c.promptOutcome == PromptOutcome.expired
                    ? Icons.timer_off_outlined
                    : Icons.check_circle_outline,
                message: c.promptOutcome == PromptOutcome.expired
                    ? s.promptExpired
                    : s.promptResolved,
                actionLabel: MaterialLocalizations.of(context).closeButtonLabel,
                onAction: c.dismissPromptOutcome,
              ),
            ),
          if (c.error != null && !readingSaved)
            Container(
              width: double.infinity,
              color: theme.colorScheme.errorContainer,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      c.error!,
                      style: TextStyle(
                        color: theme.colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                  if (c.phase == ChatPhase.failed)
                    TextButton(onPressed: c.start, child: Text(s.tryAgain)),
                ],
              ),
            ),
          if (!readingSaved && !inCall && _mentionOpen)
            _MentionSuggestions(
              options: _mentionOptions,
              highlighted: _mentionIndex,
              tagOf: c.mentionTag,
              onPick: _pickMention,
            ),
          if (callPanel != null) ...[
            if (requests.isNotEmpty)
              Flexible(
                flex: 2,
                child: ListView(primary: false, children: requests),
              ),
            callPanel,
          ] else if (canCompose)
            CallbackShortcuts(
              bindings: _mentionOpen
                  ? {
                      const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                          _moveMention(1),
                      const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                          _moveMention(-1),
                      const SingleActivator(LogicalKeyboardKey.tab): () =>
                          _pickMention(_mentionOptions[_mentionIndex]),
                      const SingleActivator(LogicalKeyboardKey.escape):
                          _dismissMention,
                    }
                  : const {},
              child: ChatComposerFooter(
                child: _Composer(
                  quote: _quote,
                  onCancelQuote: () => setState(() => _quote = null),
                  completionEnabled:
                      !_mentionOpen && !chatVoice.dictating(this),
                  controller: _input,
                  focusNode: _focus,
                  chat: c,
                  draft: draft,
                  onStartCall: !_canCall(c)
                      ? null
                      : () => startVoiceCall(
                          canStart: () =>
                              _canCall(c) && !isOffline(context, listen: false),
                          focus: _focus,
                          input: _input,
                          scroll: _scroll,
                          prompts: c,
                          awaitingInput: () =>
                              c.approval != null || c.clarify != null,
                          exchange: (words, ended, submitted) =>
                              _voiceExchange(c, words, ended, submitted),
                        ),
                  onSend: () => _send(c),
                  onSteer: () => _send(c, steer: true),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _subtitle(ChatController c, Strings s) {
    if (c.phase == ChatPhase.starting) return s.openingChat;
    if (c.busy) return s.workingOn(c.statusText);
    if (c.hob.workingNow) return s.workingInBackground;
    final last = c.hob.lastActive;
    return last != null ? s.activeSince(last) : c.hob.description;
  }

  String? _marketplaceIntroId;
  Future<MarketplaceHob>? _marketplaceIntroRequest;

  Widget _marketplaceIntro(MarketplaceHob template, ThemeData theme) {
    final s = Strings.of(context);
    final copy = template.copyFor(s.code);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(copy.greeting),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () {
              if (_input.text.trim().isEmpty) {
                _input.value = TextEditingValue(
                  text: copy.exampleInput,
                  selection: TextSelection.collapsed(
                    offset: copy.exampleInput.length,
                  ),
                );
              }
              _focus.requestFocus();
            },
            child: Text(s.marketplaceInsertSample),
          ),
        ],
      ),
    );
  }

  Widget _emptyChat(Hob hob, ThemeData theme) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HobAvatar(hob: hob, size: 64),
            const SizedBox(height: 12),
            Text(
              Strings.of(context).writeTo(hob.displayName),
              style: theme.textTheme.titleMedium,
            ),
            if (hob.description.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                hob.description,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMessages(
    ChatController c,
    ThemeData theme, {
    required bool offline,
    VoiceCall? call,
  }) {
    if (offline && c.messages.isEmpty) {
      return Center(
        child: Text(
          Strings.of(context).noSavedMessages,
          textAlign: TextAlign.center,
        ),
      );
    }
    if (call == null && c.messages.isEmpty && c.queuedMessages.isEmpty) {
      if (c.clarify != null || c.approval != null) {
        return const SizedBox.shrink();
      }
      final hob = c.hob;
      final id = hob.meta['marketplaceHob'];
      if (id is! String || !MarketplaceHob.supportsId(id)) {
        return _emptyChat(hob, theme);
      }
      final catalog = context.read<AppState>().teamCatalog;
      final cached = catalog.cachedHob(id);
      if (cached != null) return _marketplaceIntro(cached, theme);
      if (_marketplaceIntroId != id) {
        _marketplaceIntroId = id;
        _marketplaceIntroRequest = catalog.fetchHob(id);
      }
      return FutureBuilder<MarketplaceHob>(
        key: ValueKey(id),
        future: _marketplaceIntroRequest,
        builder: (context, snapshot) {
          final template = snapshot.data;
          return template == null
              ? _emptyChat(hob, theme)
              : _marketplaceIntro(template, theme);
        },
      );
    }
    final queued = c.queuedMessages.toSet();
    final items = [...queued.toList().reversed, ...c.messages.reversed];
    final showHistoryLoading = !offline && c.loadingHistory;
    // The call panel already shows waiting. A typing row would move the
    // freshly submitted voice bubble up before any reply has arrived.
    final showTyping =
        !showHistoryLoading &&
        call == null &&
        c.busy &&
        c.messages.lastOrNull?.role == ChatRole.user;
    bool endOfTurn(int i) {
      final m = items[i];
      return m.role == ChatRole.assistant &&
          !m.streaming &&
          (i == 0 || items[i - 1].role == ChatRole.user);
    }

    final newestUser = items.indexWhere(
      (m) => m.role == ChatRole.user && !queued.contains(m),
    );
    // Rows move as replies stream in: recheck the question after layout.
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkPrompt());
    return SelectionArea(
      child: ListView.builder(
        key: _listKey,
        controller: _scroll,
        reverse: true,
        padding: chatHistoryPadding,
        itemCount:
            items.length +
            (showHistoryLoading || showTyping ? 1 : 0) +
            (call == null ? 0 : 1),
        itemBuilder: (context, i) {
          if (call != null) {
            if (i == 0) {
              return VoiceTranscriptRow(
                call: call,
                bubble: (text) => Opacity(
                  opacity: 0.75,
                  child: _MessageRow(
                    message: ChatMessage(role: ChatRole.user, text: text),
                    queued: false,
                    controller: c,
                  ),
                ),
              );
            }
            i -= 1;
          }
          if (showHistoryLoading || showTyping) {
            if (i == 0) {
              return showHistoryLoading
                  ? _NewMessagesSkeleton(
                      label: Strings.of(context).loadingNewMessages,
                    )
                  : _TypingRow(status: c.statusText);
            }
            i -= 1;
          }
          final m = items[i];
          final searchHit = _matches.contains(m);
          final highlighted = identical(_highlight, m);
          final hit = searchHit || highlighted;
          final current =
              highlighted || (searchHit && identical(_matches[_match], m));
          final canQuote =
              !offline &&
              !c.showingSavedHistory &&
              c.ready &&
              !c.sendingFollowUp &&
              call == null &&
              !queued.contains(m) &&
              m.canQuote;
          final row = _MessageRow(
            key: i == newestUser ? _lastUserKey : null,
            onQuote: canQuote ? () => _selectQuote(m) : null,
            onJump: m.quote == null ? null : () => _jumpToQuote(c, m.quote!),
            message: m,
            readButton: m.streaming
                ? null
                : messageReadButton(
                    m,
                    m.displayedText,
                    profile:
                        m.role == ChatRole.assistant || m.scheduledJob != null
                        ? c.hob.name
                        : null,
                  ),
            queued: queued.contains(m),
            showTime: endOfTurn(i),
            controller: c,
          );
          // Just written or just started: it slides in. Older rows built
          // again by scrolling stay put.
          final interactive = canQuote
              ? SwipeToQuote(
                  key: ObjectKey(m),
                  onQuote: () => _selectQuote(m),
                  child: row,
                )
              : row;
          final fresh =
              _voiceMessages[m] != true &&
                  DateTime.now().difference(m.time) < const Duration(seconds: 2)
              ? AppearIn(key: ValueKey(m), child: interactive)
              : interactive;
          // A search hit: keyed so the search can scroll to it, and lit
          // while it is the current one.
          final shown = !hit
              ? fresh
              : KeyedSubtree(
                  key: _matchKeys[m] ??= GlobalKey(),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      // Only the hit on screen is lit; the bar counts the rest.
                      color: current
                          ? theme.colorScheme.secondaryContainer.withValues(
                              alpha: 0.7,
                            )
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: fresh,
                  ),
                );
          // The first message of a day carries the day above it (the list
          // runs newest first, so "first" is the next item's neighbour).
          final older = i + 1 < items.length ? items[i + 1] : null;
          if (older != null && sameDay(older.time, m.time)) return shown;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              DaySeparator(label: dayLabel(m.time)),
              shown,
            ],
          );
        },
      ),
    );
  }
}

class _NewMessagesSkeleton extends StatelessWidget {
  const _NewMessagesSkeleton({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SkeletonPulse(
              child: FractionallySizedBox(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: .55,
                child: SkeletonBox(height: 32, radius: 16),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// [text] with every `@tag` that names a Hob in [mentionStyle].
TextSpan _withMentions(
  String text,
  ChatController chat,
  TextStyle mentionStyle,
) {
  final spans = <InlineSpan>[];
  var last = 0;
  final pattern = RegExp(r'(^|\s)(@[a-z0-9][a-z0-9_-]*)', caseSensitive: false);
  for (final m in pattern.allMatches(text)) {
    final tag = m.group(2)!;
    if (!chat.mentionsHob(tag)) continue;
    final start = m.start + m.group(1)!.length;
    if (start > last) spans.add(TextSpan(text: text.substring(last, start)));
    spans.add(TextSpan(text: tag, style: mentionStyle));
    last = start + tag.length;
  }
  if (spans.isEmpty) return TextSpan(text: text);
  if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
  return TextSpan(children: spans);
}

/// The Hobs an `@word` in the composer can become.
class _MentionSuggestions extends StatelessWidget {
  const _MentionSuggestions({
    required this.options,
    required this.highlighted,
    required this.tagOf,
    required this.onPick,
  });

  final List<Hob> options;
  final int highlighted;
  final String Function(Hob) tagOf;
  final void Function(Hob) onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
      child: Material(
        key: const ValueKey('mention-suggestions'),
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 232),
          child: ListView.builder(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 4),
            itemCount: options.length,
            itemBuilder: (context, i) {
              final hob = options[i];
              return ListTile(
                dense: true,
                selected: i == highlighted,
                selectedTileColor: cs.primaryContainer,
                selectedColor: cs.onPrimaryContainer,
                leading: HobAvatar(hob: hob, size: 28),
                title: Text(hob.displayName, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  '@${tagOf(hob)}',
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                onTap: () => onPick(hob),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _PinnedPrompt extends StatelessWidget {
  const _PinnedPrompt({
    required this.text,
    required this.expanded,
    required this.onTap,
  });

  final String text;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Material(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.push_pin_outlined,
                  size: 15,
                  color: cs.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    text,
                    maxLines: expanded ? 8 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
                Icon(
                  expanded ? Icons.expand_less : Icons.expand_more,
                  size: 16,
                  color: cs.outline,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MessageRow extends StatelessWidget {
  const _MessageRow({
    super.key,
    required this.message,
    required this.queued,
    required this.controller,
    this.onQuote,
    this.onJump,
    this.selected = false,
    this.showTime = false,
    this.readButton,
  });

  final ChatMessage message;
  final bool queued;
  final ChatController controller;
  final bool selected;
  final bool showTime;
  final VoidCallback? onQuote;
  final VoidCallback? onJump;
  final Widget? readButton;

  /// Announce the author while keeping each link and action accessible.
  static Widget _spoken(BuildContext context, String who, Widget child) =>
      Semantics(
        container: true,
        explicitChildNodes: true,
        label: Strings.of(context).messageFrom(who),
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    switch (message.role) {
      case ChatRole.user when message.system != null:
        return _SystemTurnRow(
          message: message,
          onToggle: () => controller.toggleActivity(message),
        );
      case ChatRole.user when message.scheduledJob != null:
        return _spoken(
          context,
          Strings.of(context).scheduledRun,
          _ScheduledOutputCard(message: message, readButton: readButton),
        );
      case ChatRole.user:
        // Your side of the conversation: on the right, never full width,
        // the corner nearest the composer a little sharper. A screen
        // reader hears who wrote it first.
        return _spoken(
          context,
          Strings.of(context).you,
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: LayoutBuilder(
              builder: (context, box) => Align(
                alignment: Alignment.centerRight,
                child: MessageReadSide(
                  button: onQuote == null
                      ? readButton
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              onPressed: onQuote,
                              tooltip: Strings.of(context).quoteMessage,
                              icon: const Icon(Icons.reply_rounded, size: 19),
                            ),
                            ?readButton,
                          ],
                        ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: (box.maxWidth * 0.78).clamp(0, 620),
                    ),
                    child: ChatOutgoingBubble(
                      selected: selected,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (message.quote case final quote?)
                            QuoteStrip(
                              quote: quote,
                              hobName: controller.hob.displayName,
                              onJump: onJump,
                            ),
                          if (message.attachments.isNotEmpty)
                            Padding(
                              padding: EdgeInsets.only(
                                bottom: message.text.isEmpty ? 0 : 8,
                              ),
                              child: MessageAttachments(
                                attachments: message.attachments,
                                profile: controller.hob.name,
                              ),
                            ),
                          if (message.text.isNotEmpty)
                            MessageText(
                              message.text,
                              plainSpan: (text) => _withMentions(
                                text,
                                controller,
                                const TextStyle(fontWeight: FontWeight.w600),
                              ),
                              style: chatMessageStyle(
                                theme,
                                color: cs.onPrimary,
                              ),
                            ),
                          if (queued)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                Strings.of(context).queuedMessage,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: cs.onPrimary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      case ChatRole.assistant:
        final body = ChatReplyCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MessageMarkdown(
                data: message.text + (message.streaming ? ' ▍' : ''),
              ),
              if (message.interrupted)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    Strings.of(context).interruptedTag,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              if (!message.streaming &&
                  (message.text.trim().isNotEmpty || showTime))
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: MessageActionBar(
                    key: ObjectKey(message),
                    onQuote: onQuote,
                    text: message.text,
                    readButton: readButton,
                    time: showTime ? message.time : null,
                  ),
                ),
            ],
          ),
        );
        return _spoken(context, controller.hob.displayName, body);
      case ChatRole.activity:
        return _ActivityRow(
          message: message,
          onToggle: () => controller.toggleActivity(message),
        );
      case ChatRole.notice:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(
            message.text,
            style: theme.textTheme.bodySmall?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
        );
      case ChatRole.error:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: cs.errorContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(Icons.error_outline, color: cs.onErrorContainer, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    message.text,
                    style: TextStyle(color: cs.onErrorContainer),
                  ),
                ),
              ],
            ),
          ),
        );
    }
  }
}

/// A run has one primary result. Its source stays selectable in the disclosure.
class _ScheduledOutputCard extends StatefulWidget {
  const _ScheduledOutputCard({required this.message, this.readButton});

  final ChatMessage message;
  final Widget? readButton;

  @override
  State<_ScheduledOutputCard> createState() => _ScheduledOutputCardState();
}

class _ScheduledOutputCardState extends State<_ScheduledOutputCard> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = Strings.of(context);
    final m = widget.message;
    final text = m.displayedText;
    final name = Text(
      m.scheduledJob!,
      style: theme.textTheme.labelLarge?.copyWith(color: cs.primary),
    );
    final time = Text(
      clockTime(m.time),
      style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
    );

    return ChatReplyCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.schedule, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    if (box.maxWidth <
                        MediaQuery.textScalerOf(context).scale(280)) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [name, time],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: name),
                        const SizedBox(width: 8),
                        time,
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
          if (text.isNotEmpty) ...[
            const SizedBox(height: 10),
            MessageMarkdown(data: text),
          ],
          if (m.hasOriginal) ...[
            Semantics(
              expanded: m.expanded,
              child: TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  alignment: AlignmentDirectional.centerStart,
                ),
                onPressed: () => setState(() => m.expanded = !m.expanded),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      m.expanded ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                    ),
                    const SizedBox(width: 4),
                    Flexible(child: Text(s.originalJobOutput)),
                  ],
                ),
              ),
            ),
            if (m.expanded)
              MessageMarkdown(
                data: m.text,
                paragraphStyle: theme.textTheme.bodyMedium?.copyWith(
                  color: cs.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
          ],
          if (m.replyTools.isNotEmpty)
            _ActivityRow(
              message: m.replyActivity,
              onToggle: () => setState(
                () => m.replyActivity.expanded = !m.replyActivity.expanded,
              ),
            ),
          if (text.isNotEmpty)
            MessageActionBar(
              key: ObjectKey(m),
              text: text,
              readButton: widget.readButton,
            ),
        ],
      ),
    );
  }
}

/// A turn the gateway wrote in the user's place, as one quiet line that
/// opens on tap: another Hob's message with this Hob's answer to it, or a
/// note that background work finished. Neither is the user's to read
/// first, so neither is a bubble on their side.
class _SystemTurnRow extends StatelessWidget {
  const _SystemTurnRow({required this.message, required this.onToggle});

  final ChatMessage message;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = Strings.of(context);
    final turn = message.system!;
    final handle = turn.handle;
    final name = handle == null
        ? null
        : context.read<AppState>().hobNamed(handle)?.displayName;
    final sender = name ?? turn.sender;
    final title = turn.title(s, name: name);
    final reply = message.reply;
    final line = [
      title,
      if (turn.kind == SystemTurnKind.agentMessage && reply != null)
        s.withReply
      else if (turn.summary.isNotEmpty)
        turn.summary,
    ].join(' · ');
    final icon = switch (turn.kind) {
      SystemTurnKind.agentMessage => Icons.smart_toy_outlined,
      SystemTurnKind.delegationDone || SystemTurnKind.delegationBatch => Icons.task_alt,
      SystemTurnKind.delegationFailed => Icons.error_outline,
      SystemTurnKind.processDone => Icons.terminal,
    };

    Widget block(IconData icon, String heading, String body) => Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: cs.outline),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  heading,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          if (body.isNotEmpty) ...[
            const SizedBox(height: 4),
            MessageMarkdown(
              data: body,
              paragraphStyle: theme.textTheme.bodySmall?.copyWith(height: 1.45),
              blockSpacing: 8,
            ),
          ],
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: AnimatedSize(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topLeft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              button: true,
              expanded: message.expanded,
              child: _ChatActivityChip(
                onTap: onToggle,
                expanded: message.expanded,
                icon: Icon(icon, size: 15, color: cs.onSurfaceVariant),
                label: line,
              ),
            ),
            if (message.expanded) ...[
              block(icon, title, message.text),
              if (reply != null && reply.isNotEmpty)
                block(
                  Icons.reply,
                  [
                    s.replyTo(sender),
                    if (message.replyTools.isNotEmpty)
                      s.toolCallCount(message.replyTools.length),
                  ].join(' · '),
                  reply,
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ChatActivityChip extends StatelessWidget {
  const _ChatActivityChip({
    required this.onTap,
    required this.expanded,
    required this.icon,
    required this.label,
  });

  final VoidCallback onTap;
  final bool expanded;
  final Widget icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final radius = BorderRadius.circular(24);
    return InkWell(
      onTap: onTap,
      borderRadius: radius,
      child: Container(
        constraints: const BoxConstraints(minHeight: 32),
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: colors.brightness == Brightness.dark
              ? colors.surfaceContainer
              : colors.surfaceContainerLow,
          border: Border.all(color: colors.outlineVariant),
          borderRadius: radius,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            icon,
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              expanded ? Icons.expand_less : Icons.chevron_right,
              size: 15,
              color: colors.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({required this.message, required this.onToggle});

  final ChatMessage message;
  final VoidCallback onToggle;

  String _summary(Strings s) {
    String label(String tool) => s.toolLabel(tool) ?? tool.replaceAll('_', ' ');

    final tools = message.tools;
    final running = tools.where((t) => t.state == ToolState.running).toList();
    if (running.isNotEmpty) {
      final t = running.last;
      final detail = t.progress ?? t.preview;
      return '${label(t.name)}${detail != null && detail.isNotEmpty ? ' · $detail' : ''}';
    }
    final counts = <String, int>{};
    for (final t in tools) {
      final l = label(t.name);
      counts[l] = (counts[l] ?? 0) + 1;
    }
    return counts.entries
        .map((e) => e.value > 1 ? '${e.key} ×${e.value}' : e.key)
        .join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: cs.onSurfaceVariant,
    );
    final running = message.toolsRunning;
    final failed = message.tools.any((t) => t.state == ToolState.failed);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: AnimatedSize(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topLeft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              button: true,
              expanded: message.expanded,
              label: Strings.of(context).toolsUsed,
              child: _ChatActivityChip(
                onTap: onToggle,
                expanded: message.expanded,
                label: _summary(Strings.of(context)),
                icon: running
                    ? const SizedBox.square(
                        dimension: 15,
                        child: CircularProgressIndicator(strokeWidth: 1.6),
                      )
                    : Icon(
                        failed ? Icons.error_outline : Icons.build_outlined,
                        size: 15,
                        color: failed ? cs.error : cs.onSurfaceVariant,
                      ),
              ),
            ),
            if (message.expanded)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 0, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final t in message.tools)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              switch (t.state) {
                                ToolState.running => Icons.more_horiz,
                                ToolState.done => Icons.check,
                                ToolState.failed => Icons.close,
                              },
                              size: 13,
                              color: t.state == ToolState.failed
                                  ? cs.error
                                  : cs.outline,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: t.name,
                                      style: const TextStyle(
                                        fontFamily: HobsTheme.monoFamily,
                                      ),
                                    ),
                                    if ((t.summary ?? t.preview) != null)
                                      TextSpan(
                                        text: '  ${t.summary ?? t.preview}',
                                      ),
                                    if (t.durationS != null)
                                      TextSpan(
                                        text:
                                            '  ${t.durationS!.toStringAsFixed(1)} s',
                                      ),
                                  ],
                                ),
                                style: muted,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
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

class _TypingRow extends StatelessWidget {
  const _TypingRow({this.status});

  final String? status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            const SizedBox(
              width: 13,
              height: 13,
              child: CircularProgressIndicator(strokeWidth: 1.6),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                status ?? Strings.of(context).thinking,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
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
    required this.quote,
    required this.onCancelQuote,
    required this.completionEnabled,
    required this.focusNode,
    required this.chat,
    required this.draft,
    required this.onSend,
    required this.onStartCall,
    required this.onSteer,
  });

  final MessageQuote? quote;
  final VoidCallback onCancelQuote;
  final bool completionEnabled;
  final TextEditingController controller;
  final FocusNode focusNode;
  final ChatController chat;
  final ComposerDraft draft;
  final VoidCallback onSend;
  final VoidCallback? onStartCall;
  final VoidCallback onSteer;

  static const _effortLabels = {
    'minimal': 'Min',
    'low': 'Low',
    'medium': 'Med',
    'high': 'High',
    'xhigh': 'Max',
  };

  static const _approvalIcons = {
    'manual': Icons.front_hand_outlined,
    'smart': Icons.auto_awesome_outlined,
    'off': Icons.bolt,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = Strings.of(context);
    final canAttach = chat.ready || chat.busy;
    final canSend = chat.ready && draft.ready && !chat.sendingFollowUp;
    final chipStyle = theme.textTheme.labelSmall?.copyWith(
      color: cs.onSurfaceVariant,
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: chatComposerPadding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (quote case final selected?)
              QuoteStrip(
                quote: selected,
                hobName: chat.hob.displayName,
                onCancel: onCancelQuote,
              ),
            DraftStrip(draft: draft),
            ChatComposerFrame(
              focusNode: focusNode,
              padding: const EdgeInsets.all(4),
              child: PromptCompletion(
                history: chat.promptHistory,
                input: controller,
                focus: focusNode,
                enabled:
                    completionEnabled && chat.ready && !chat.sendingFollowUp,
                child: Row(
                  children: [
                    AttachButton(draft: draft, enabled: canAttach),
                    Expanded(
                      child: ChatSendShortcut(
                        onSend: onSend,
                        child: PromptField(
                          field: TextField(
                            controller: controller,
                            focusNode: focusNode,
                            readOnly: chat.sendingFollowUp,
                            textAlignVertical: TextAlignVertical.center,
                            minLines: 1,
                            maxLines: 6,
                            style: chatMessageStyle(theme),
                            textInputAction: TextInputAction.newline,
                            // Android keyboards insert clipboard images and GIFs.
                            contentInsertionConfiguration:
                                ContentInsertionConfiguration(
                                  onContentInserted: (content) {
                                    final data = content.data;
                                    if (!canAttach ||
                                        data == null ||
                                        data.isEmpty) {
                                      return;
                                    }
                                    draft.addImage(
                                      data,
                                      Uri.tryParse(content.uri)
                                              ?.pathSegments
                                              .lastOrNull ??
                                          'pasted-image',
                                      mime: content.mimeType,
                                    );
                                  },
                                ),
                            decoration: chatMessageDecoration(
                              theme,
                              s.messageHint,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (voiceCallsSupported)
                      VoiceCallButton(onStart: onStartCall),
                    if (chat.queueMode)
                      _BusySendButton(
                        onSend: canSend ? onSend : null,
                        onSteer: canSend && draft.isEmpty && quote == null
                            ? onSteer
                            : null,
                        showOptions: chat.canSteer && quote == null,
                        controller: controller,
                      )
                    else
                      IconButton.filled(
                        tooltip: !draft.ready
                            ? s.waitForUploads
                            : chat.needsModel
                            ? s.chooseModel
                            : s.send,
                        onPressed: canSend ? onSend : null,
                        icon: Icon(
                          chat.needsModel
                              ? Icons.memory_outlined
                              : Icons.arrow_upward,
                          size: 20,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: _ChatSettingsChip(chat: chat, style: chipStyle),
            ),
          ],
        ),
      ),
    );
  }
}

class _BusySendButton extends StatelessWidget {
  const _BusySendButton({
    required this.onSend,
    required this.onSteer,
    required this.showOptions,
    required this.controller,
  });

  final VoidCallback? onSend;
  final VoidCallback? onSteer;
  final bool showOptions;
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final cs = Theme.of(context).colorScheme;
    if (!showOptions || onSend == null) {
      return QueueSendButton(onPressed: onSend);
    }
    return Material(
      color: cs.primary,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          QueueSendButton(onPressed: onSend, split: true),
          SizedBox(
            height: 20,
            width: 1,
            child: ColoredBox(color: cs.onPrimary.withValues(alpha: 0.45)),
          ),
          PopupMenuButton<bool>(
            tooltip: s.sendOptions,
            iconColor: cs.onPrimary,
            icon: const Icon(Icons.expand_more),
            onSelected: (steer) => steer ? onSteer?.call() : onSend?.call(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: false,
                child: _SendMenuLabel(s.queueSendFull, s.queueSendHint),
              ),
              PopupMenuItem(
                value: true,
                enabled: onSteer != null && controller.text.trim().isNotEmpty,
                child: _SendMenuLabel(s.steerReply, s.steerReplyHint),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SendMenuLabel extends StatelessWidget {
  const _SendMenuLabel(this.label, this.hint);

  final String label;
  final String hint;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label),
        Text(hint, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );
}

/// Size the scrollable review after the composer and keyboard have taken
/// their space. Give wrapped choices room without pushing the composer away.
class _ConversationArea extends StatelessWidget {
  const _ConversationArea({required this.transcript, required this.review});

  final Widget transcript;
  final Widget? review;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Column(
      children: [
        Expanded(child: transcript),
        if (review != null)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: math.min(
                constraints.maxHeight * 0.9,
                MediaQuery.sizeOf(context).height * 0.6,
              ),
            ),
            child: review,
          ),
      ],
    ),
  );
}

class _ApprovalCard extends StatelessWidget {
  const _ApprovalCard({required this.controller, this.inlineReview = false});

  final ChatController controller;
  final bool inlineReview;

  static String _label(Strings s, String choice) => switch (choice) {
    'once' => s.allowOnce,
    'session' => s.allowSession,
    'always' => s.allowAlways,
    'deny' => s.deny,
    _ => choice,
  };

  @override
  Widget build(BuildContext context) {
    final a = controller.approval!;
    final ref = controller.approvalRef;
    final s = Strings.of(context);
    final cs = Theme.of(context).colorScheme;
    void answer(String choice) {
      if (ref != null &&
          identical(controller.approval, a) &&
          controller.answerApprovalFor(ref, choice)) {
        HapticFeedback.selectionClick();
      }
    }

    // Deny and allow-once are the main pair; any other choice the server
    // offers (this chat, always) sits quieter below.
    final more = [
      for (final c in a.choices)
        if (c != 'deny' && c != 'once') c,
    ];
    return PromptCard(
      inlineReview: inlineReview,
      tone: PromptTone.approval,
      icon: Icons.shield_outlined,
      title: s.approvalTitle(a.toolName),
      subtitle: a.deadline == null ? s.approvalWaiting : null,
      deadline: a.deadline,
      body: a.description.isEmpty
          ? null
          : Text(
              s.approvalRisk(a.description),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
      command: a.command,
      actions: [
        if (a.choices.contains('deny'))
          OutlinedButton(
            style: promptButtonStyle().merge(
              OutlinedButton.styleFrom(foregroundColor: cs.error),
            ),
            onPressed: () => answer('deny'),
            child: Text(s.deny),
          ),
        if (a.choices.contains('once'))
          FilledButton(
            style: promptButtonStyle(),
            onPressed: () => answer('once'),
            child: Text(s.allowOnce),
          ),
      ],
      secondary: [
        for (final c in more)
          TextButton(onPressed: () => answer(c), child: Text(_label(s, c))),
      ],
    );
  }
}

class _ClarifyCard extends StatefulWidget {
  const _ClarifyCard({super.key, required this.controller});

  final ChatController controller;

  @override
  State<_ClarifyCard> createState() => _ClarifyCardState();
}

class _ClarifyCardState extends State<_ClarifyCard> {
  final Map<String, String?> _answers = {};
  final Map<String, TextEditingController> _text = {};

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _submit(List<ClarifyQuestion> qs) {
    if (!mounted || !identical(qs, widget.controller.clarify)) return;
    final out = <String, String?>{};
    for (final q in qs) {
      final typed = _text[q.qid]?.text.trim();
      out[q.qid] = (typed != null && typed.isNotEmpty)
          ? typed
          : _answers[q.qid];
    }
    widget.controller.answerClarify(out);
  }

  @override
  Widget build(BuildContext context) {
    final qs = widget.controller.clarify!;
    final restored = qs.length == 1 && qs.first.restored;
    final theme = Theme.of(context);
    final s = Strings.of(context);
    return PromptCard(
      inlineReview: true, // Both layouts already provide a scroll view.
      tone: PromptTone.question,
      icon: restored ? Icons.history : Icons.help_outline,
      title: restored ? s.restoredQuestion : s.hobAsks,
      subtitle: qs.length == 1 && qs.first.deadline != null
          ? null
          : s.clarifyWaiting,
      deadline: qs.length == 1 ? qs.first.deadline : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final q in qs) ...[
            if (qs.length > 1 && q.deadline != null)
              PromptTime(
                end: q.deadline!,
                label: q.restored ? s.restoredQuestion : null,
              )
            else if (qs.length > 1 && q.restored)
              Text(s.restoredQuestion),
            Text(q.question, style: theme.textTheme.bodyLarge),
            const SizedBox(height: 8),
            if (q.choices != null && q.choices!.isNotEmpty) ...[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final ch in q.choices!)
                    ChoiceChip(
                      label: Text(s.questionChoice(ch)),
                      selected: _answers[q.qid] == ch,
                      side: BorderSide.none,
                      color: WidgetStateProperty.resolveWith(
                        (st) => st.contains(WidgetState.selected)
                            ? theme.colorScheme.primary
                            : theme.colorScheme.surfaceContainerHigh,
                      ),
                      onSelected: (_) => setState(
                        () =>
                            _answers[q.qid] = _answers[q.qid] == ch ? null : ch,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            TextField(
              controller: _text.putIfAbsent(q.qid, TextEditingController.new),
              onChanged: (_) => setState(() {}),
              minLines: 1,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                isDense: true,
                hintText: (q.choices?.isNotEmpty ?? false)
                    ? s.orOwnAnswer
                    : s.answerHint,
              ),
            ),
            const SizedBox(height: 12),
          ],
        ],
      ),
      actions: [
        OutlinedButton(
          style: promptButtonStyle(),
          onPressed: () {
            if (mounted && identical(qs, widget.controller.clarify)) {
              widget.controller.answerClarify(null);
            }
          },
          child: Text(s.skip),
        ),
        FilledButton(
          style: promptButtonStyle(),
          onPressed:
              qs.every(
                (q) =>
                    _answers[q.qid] != null ||
                    (_text[q.qid]?.text.trim().isNotEmpty ?? false),
              )
              ? () => _submit(qs)
              : null,
          child: Text(s.answer),
        ),
      ],
    );
  }
}

/// The chat's settings in one chip under the composer: the model, the
/// reasoning level and the approval mode. Tapping it opens them in a sheet.
/// A model off the Hob's default and approvals turned off stand out.
class _ChatSettingsChip extends StatelessWidget {
  const _ChatSettingsChip({required this.chat, required this.style});

  final ChatController chat;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final cs = Theme.of(context).colorScheme;
    final unasked = chat.approvalMode == 'off';
    final choice = chat.sessionModel;
    final model = choice == null ? s.chooseModel : modelChoiceLabel(s, choice);
    final effort = _Composer._effortLabels[chat.reasoningEffort];
    final parts = [model, ?effort];
    return Tooltip(
      message: s.chatSettings,
      child: InkWell(
        key: const ValueKey('chat-settings'),
        borderRadius: BorderRadius.circular(24),
        onTap: chat.ready ? () => showChatSettings(context, chat) : null,
        child: Container(
          constraints: const BoxConstraints(minHeight: 32),
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: cs.brightness == Brightness.dark
                ? cs.surfaceContainer
                : cs.surfaceContainerLow,
            border: Border.all(color: unasked ? cs.error : cs.outlineVariant),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _Composer._approvalIcons[chat.approvalMode] ?? Icons.tune,
                size: 14,
                color: unasked ? cs.error : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  parts.join('  ·  '),
                  style: chat.modelOverridden
                      ? style?.copyWith(color: cs.primary)
                      : style,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.expand_more, size: 16, color: cs.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

/// The chat's model, reasoning level and approval mode in one sheet. Every
/// choice applies at once; the sheet stays open until dismissed.
Future<void> showChatSettings(BuildContext context, ChatController chat) {
  return showContentSheet<void>(
    context,
    kind: SheetKind.bottom,
    builder: (context) => ListenableBuilder(
      listenable: chat,
      builder: (context, _) {
        final s = Strings.of(context);
        final theme = Theme.of(context);
        final cs = theme.colorScheme;
        Widget heading(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
          child: Text(
            text,
            style: theme.textTheme.titleSmall?.copyWith(
              color: cs.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
        final choice = chat.sessionModel;
        final model = choice == null ? null : modelChoiceLabel(s, choice);
        return Padding(
          padding: EdgeInsets.only(
            top: isWideWindow(context) ? 16 : sheetHandleGap - 8,
            bottom: 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(s.chatSettings, style: theme.textTheme.titleLarge),
              ),
              heading(s.modelLabel),
              ListTile(
                key: const ValueKey('session-model'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: const Icon(Icons.memory_outlined),
                title: Text(
                  model ?? s.chooseModel,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: chat.modelOverridden ? Text(s.sessionModelTag) : null,
                trailing: const Icon(Icons.chevron_right),
                onTap: () => pickSessionModel(context, chat),
              ),
              heading(s.reasoningLevel),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final l in ChatController.effortLevels)
                      ChoiceChip(
                        label: Text(_Composer._effortLabels[l] ?? l),
                        selected: chat.reasoningEffort == l,
                        showCheckmark: false,
                        side: BorderSide.none,
                        color: WidgetStateProperty.resolveWith(
                          (states) => states.contains(WidgetState.selected)
                              ? cs.primary
                              : cs.surfaceContainerHigh,
                        ),
                        onSelected: (_) => chat.setReasoningEffort(l),
                      ),
                  ],
                ),
              ),
              heading(s.approvalHeading),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
                child: Text(
                  s.approvalScope,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              for (final m in ChatController.approvalModes)
                ListTile(
                  key: m == chat.approvalMode
                      ? const ValueKey('approval-mode')
                      : null,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  leading: Icon(
                    _Composer._approvalIcons[m],
                    color: m == 'off' ? cs.error : null,
                  ),
                  title: Text(s.approvalModeLabel(m)),
                  subtitle: Text(s.approvalModeHint(m)),
                  trailing: m == chat.approvalMode
                      ? Icon(Icons.check, color: cs.primary)
                      : null,
                  selected: m == chat.approvalMode,
                  onTap: () => chat.setApprovalMode(m),
                ),
            ],
          ),
        );
      },
    ),
  );
}

/// An icon and a label in a popup menu.
class _MenuLine extends StatelessWidget {
  const _MenuLine({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 20),
      const SizedBox(width: 12),
      Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
    ],
  );
}
