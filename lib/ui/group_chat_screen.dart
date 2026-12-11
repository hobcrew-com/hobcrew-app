import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../api/group_attachments.dart';
import '../api/group_models.dart';
import '../api/hermes_rpc.dart';
import '../api/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import '../state/group_chat_controller.dart';
import '../state/chat_voice.dart';
import '../state/voice_call.dart';
import 'attachments_ui.dart';
import 'chat_search_bar.dart';
import 'chat_send_shortcut.dart';
import 'chat_composer_frame.dart';
import 'chat_detail_style.dart';
import 'chat_voice_controls.dart';
import 'voice_call_screen.dart';
import 'placeholders.dart';
import 'prompt_card.dart';
import 'sheets.dart';
import 'format.dart';
import 'hob_avatar.dart';
import 'message_links.dart';
import 'new_group_sheet.dart' show showNewGroupDialog;
import 'offline_bar.dart';
import 'theme.dart';

/// A group chat: the user and two to six Hobs in one room. Members answer in
/// rounds; `@handle` at the start of a message assigns it to one of them.
class GroupChatScreen extends StatelessWidget {
  const GroupChatScreen({
    super.key,
    required this.room,
    this.embedded = false,
    this.onClosed,
    this.onGroupCreated,
  });

  final GroupRoom room;

  /// True when shown beside the list (no back button).
  final bool embedded;

  /// Called after the group was disbanded from here.
  final VoidCallback? onClosed;
  final ValueChanged<GroupRoom>? onGroupCreated;

  @override
  Widget build(BuildContext context) {
    final controller = context.read<AppState>().groupChatFor(room);
    return ChangeNotifierProvider.value(
      value: controller,
      child: _GroupChatView(
        embedded: embedded,
        onClosed: onClosed,
        onGroupCreated: onGroupCreated,
      ),
    );
  }
}

class _GroupChatView extends StatefulWidget {
  const _GroupChatView({
    required this.embedded,
    this.onClosed,
    this.onGroupCreated,
  });

  final bool embedded;
  final VoidCallback? onClosed;
  final ValueChanged<GroupRoom>? onGroupCreated;

  @override
  State<_GroupChatView> createState() => _GroupChatViewState();
}

class _GroupChatViewState extends State<_GroupChatView>
    with ChatVoiceLifecycle<_GroupChatView> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  final _query = TextEditingController();
  final _queryFocus = FocusNode();
  final _messageKeys = Expando<GlobalKey>();
  final _voiceThreads = <String>{};
  bool _searching = false;
  int? _selectedSeq;
  int _searchRequest = 0;

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    _query.dispose();
    _queryFocus.dispose();
    super.dispose();
  }

  void _openSearch() {
    stopVoice();
    _focus.unfocus();
    setState(() => _searching = true);
  }

  void _closeSearch() {
    _query.clear();
    _queryFocus.unfocus();
    _searchRequest++;
    setState(() {
      _searching = false;
      _selectedSeq = null;
    });
  }

  void _selectResult(GroupEvent? target, {bool older = true}) {
    final request = ++_searchRequest;
    setState(() => _selectedSeq = target?.seq);
    if (target != null) _revealResult(target, request, older: older);
  }

  void _stepSearch(List<GroupEvent> matches, int direction) {
    if (matches.length < 2) return;
    final current = matches.indexWhere((e) => e.seq == _selectedSeq);
    final previous = matches[current < 0 ? 0 : current];
    final next =
        matches[((current < 0 ? 0 : current) + direction) % matches.length];
    _selectResult(next, older: next.seq < previous.seq);
  }

  Future<void> _revealResult(
    GroupEvent event,
    int request, {
    required bool older,
  }) async {
    final key = _messageKeys[event] ??= GlobalKey();
    var reachedEdge = false;
    while (true) {
      // Only visible rows of the reversed list have a mounted context.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || _searchRequest != request || !_scroll.hasClients) return;
      final target = key.currentContext;
      if (target != null && target.mounted) {
        await Scrollable.ensureVisible(
          target,
          alignment: 0.4,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
        );
        return;
      }
      final position = _scroll.position;
      if (!position.hasContentDimensions ||
          position.viewportDimension <= 0 ||
          !context.read<GroupChatController>().displayLog.contains(event)) {
        return;
      }
      final next =
          (position.pixels +
                  (older ? 1 : -1) * position.viewportDimension * 0.8)
              .clamp(position.minScrollExtent, position.maxScrollExtent);
      if (next == position.pixels) {
        if (reachedEdge) return;
        older = !older;
        reachedEdge = true;
      } else {
        _scroll.jumpTo(next);
      }
    }
  }

  Future<void> _send(GroupChatController c) async {
    if (chatVoice.dictating(this) ||
        (voiceCallsSupported && voiceCall.active)) {
      return;
    }
    final text = _input.text;
    final draft = c.draft;
    if (c.loading ||
        c.acting ||
        c.disbanded ||
        c.connection != ConnectionStatus.connected ||
        !draft.ready ||
        (text.trim().isEmpty && draft.isEmpty)) {
      return;
    }
    final items = draft.items.toList();
    final files = [for (final item in items) ?item.uploaded?.groupAttachment];
    HapticFeedback.lightImpact();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    final accepted = await c.send(text, attachments: files);
    if (!accepted) return;
    for (final item in items) {
      draft.remove(item);
    }
    if (!mounted) return;
    if (_input.text == text) _input.clear();
    _focus.requestFocus();
  }

  /// Puts `@handle` in front of the draft (once).
  void _mention(GroupMember m) {
    final tag = '@${m.handle}';
    final text = _input.text.trimLeft();
    if (!text.startsWith(tag)) {
      _input.text = '$tag $text';
    }
    _input.selection = TextSelection.collapsed(offset: _input.text.length);
    _focus.requestFocus();
  }

  Future<void> _addMember(GroupChatController chat) async {
    final s = Strings.of(context);
    final app = context.read<AppState>();
    final account = app.activeId;
    final seatedProfiles = {
      for (final m in chat.room.members)
        if (m.target?['kind'] != 'peer') m.profile,
    };
    final eligible = app.seatableProfiles;
    final candidates =
        app.hobs
            .where(
              (hob) =>
                  !seatedProfiles.contains(hob.name) &&
                  (eligible == null || eligible.contains(hob.name)),
            )
            .toList()
          ..sort(
            (a, b) => a.displayName.toLowerCase().compareTo(
              b.displayName.toLowerCase(),
            ),
          );
    final hob = await showScreenSheet<Hob>(
      context,
      kind: SheetKind.fullscreen,
      builder: (context) => Scaffold(
        appBar: AppBar(
          leading: const CloseButton(),
          title: Text(s.groupAddMember),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            if (candidates.isEmpty)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(s.groupAddMemberEmpty),
              ),
            for (final hob in candidates)
              ListTile(
                leading: HobAvatar(hob: hob, size: 36),
                title: Text(hob.displayName),
                subtitle: Text('@${hob.name}'),
                onTap: () => Navigator.pop(context, hob),
              ),
          ],
        ),
      ),
    );
    if (!mounted || hob == null || app.activeId != account) return;
    final confirmed = await showConfirmSheet(
      context,
      title: s.groupAddMemberTitle(hob.displayName),
      message: s.groupAddMemberHistory,
      confirmLabel: s.groupAddMember,
      cancelLabel: s.cancel,
    );
    if (!mounted || !confirmed || app.activeId != account) return;
    try {
      await chat.addMember(hob.name);
      if (mounted) showToast(context, s.groupMemberAdded(hob.displayName));
    } catch (error) {
      if (!mounted) return;
      final description = error is StateError
          ? AppState.describeError(error)
          : s.groupAddMemberFailed;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(description)));
    }
  }

  Future<void> _startGroupFrom(GroupRoom room) async {
    final app = context.read<AppState>();
    final account = app.activeId;
    final created = await showNewGroupDialog(
      context,
      initialProfiles: [for (final member in room.members) member.profile],
      fromExistingChat: true,
    );
    if (mounted && app.activeId == account && created != null) {
      widget.onGroupCreated?.call(created);
    }
  }

  Future<void> _rename(GroupChatController c) async {
    final s = Strings.of(context);
    final name = await showTextSheet(
      context,
      title: s.renameGroupTitle,
      label: s.groupNameLabel,
      initial: c.room.name,
      action: s.save,
      cancel: s.cancel,
    );
    if (name == null) return;
    await c.rename(name);
  }

  Future<void> _disband(GroupChatController c) async {
    final s = Strings.of(context);
    final app = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final ok = await showConfirmSheet(
      context,
      icon: Icons.delete_outline,
      title: s.disbandGroup,
      message: s.disbandGroupBody,
      confirmLabel: s.disband,
      cancelLabel: s.cancel,
      destructive: true,
    );
    if (!ok) return;
    try {
      await c.disband();
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(AppState.describeError(e))),
      );
      return;
    }
    app.forgetGroup(c.roomId);
    widget.onClosed?.call();
    if (!widget.embedded && navigator.canPop()) navigator.pop();
  }

  bool _canCall(GroupChatController c) =>
      !c.loading &&
      !c.acting &&
      !c.busy &&
      !c.disbanded &&
      !c.showingSavedHistory &&
      c.connection == ConnectionStatus.connected &&
      (c.driver?.actions.isEmpty ?? true);

  Stream<VoiceReplyChunk> _voiceExchange(
    GroupChatController c,
    String words,
    Future<void> ended,
    VoidCallback submitted,
  ) async* {
    if (!_canCall(c)) throw VoiceIssue.callUnavailable;
    String? thread;
    final accepted = await c.send(
      words,
      onSubmitted: (id) {
        thread = id;
        _voiceThreads.add(id);
        submitted();
      },
    );
    if (!accepted || thread == null) throw VoiceIssue.callUnavailable;
    final emitted = <String>{};
    yield* watchVoiceReply(
      c,
      ended,
      () {
        final replies = <VoiceReplyChunk>[
          for (final e in c.log)
            if (e.isMemberMessage &&
                (e.threadId == thread || e.discussionId == thread) &&
                emitted.add(e.eventId))
              (
                text: spokenReply(e.text),
                speakerId: e.memberId.isEmpty ? e.actorId : e.memberId,
              ),
        ];
        return (chunks: replies, done: emitted.isNotEmpty && !c.busy);
      },
      failed: () => c.disbanded || c.connection != ConnectionStatus.connected,
      awaitingInput: () => c.driver?.actions.isNotEmpty ?? false,
    );
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: chatDetailTheme(Theme.of(context)),
    child: voiceScope(buildVoiceChat(_buildChat)),
  );

  Widget _buildChat(BuildContext context) {
    final c = context.watch<GroupChatController>();
    final offline = isOffline(context);
    final readingSaved = c.showingSavedHistory || offline;
    final canCompose = !readingSaved || (!offline && c.loading);
    final app = context.watch<AppState>();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = Strings.of(context);
    final keyboardHeight = MediaQuery.viewInsetsOf(context).bottom;
    final showMembers =
        !_searching &&
        (keyboardHeight == 0 ||
            MediaQuery.sizeOf(context).height - keyboardHeight >= 500);
    final matches = _searching
        ? c.findMessages(_query.text)
        : const <GroupEvent>[];
    final selectedIndex = matches.indexWhere((e) => e.seq == _selectedSeq);
    final matchIndex = selectedIndex < 0 ? 0 : selectedIndex;
    final selected = matches.isEmpty ? null : matches[matchIndex];
    final members = c.room.members;
    final title = c.room.name.isEmpty ? s.groupChats : c.room.name;
    final working = [
      for (final m in members)
        if (c.stateOf(m.memberId) == MemberState.working) app.memberName(m),
    ];
    final inCall = voiceCallsSupported && voiceCall.active;
    final actions = c.driver?.actions ?? const <GroupAction>[];
    if ((readingSaved || c.disbanded) &&
        (chatVoice.dictating(this) || inCall)) {
      stopVoiceAfterBuild();
    }
    VoiceCallPanel? callPanel;
    if (inCall && !readingSaved && !c.disbanded) {
      final speaker = members
          .where((m) => m.memberId == voiceCall.speakerId)
          .firstOrNull;
      callPanel = VoiceCallPanel(
        call: voiceCall,
        hobName: speaker == null ? title : app.memberName(speaker),
        hobAvatar: (size) => speaker == null
            ? CircleAvatar(
                radius: size / 2,
                backgroundColor: HobsTheme.dark.surfaceContainerHigh,
                foregroundColor: HobsTheme.dark.onSurfaceVariant,
                child: Icon(Icons.group_work_outlined, size: size * .56),
              )
            : HobAvatar(hob: app.memberHob(speaker), size: size),
        awaitingInput: actions.isNotEmpty,
      );
    }

    final request = actions.isEmpty
        ? null
        : ListView(
            primary: false,
            children: [
              for (final action in actions)
                _ActionCard(
                  key: ValueKey(action.taskId),
                  chat: c,
                  action: action,
                  inlineReview: true,
                ),
            ],
          );
    return Scaffold(
      appBar: _searching && callPanel == null
          ? ChatSearchBar(
              height: textBarHeight(context, text: 38, rest: 18),
              query: _query,
              focusNode: _queryFocus,
              matchCount: matches.length,
              matchIndex: matchIndex,
              onChanged: (query) =>
                  _selectResult(c.findMessages(query).firstOrNull),
              onStep: (direction) => _stepSearch(matches, direction),
              onClose: _closeSearch,
            )
          : AppBar(
              toolbarHeight: chatToolbarHeight(context),
              automaticallyImplyLeading: !widget.embedded,
              titleSpacing: widget.embedded ? 20 : 0,
              leadingWidth: 64,
              shape: Border(bottom: BorderSide(color: cs.outlineVariant)),
              leading: callPanel != null && !widget.embedded
                  ? BackButton(onPressed: voiceCall.hangUp)
                  : null,
              title: callPanel != null
                  ? Text(title, overflow: TextOverflow.ellipsis)
                  : Row(
                      children: [
                        SizedBox.square(
                          dimension: 48,
                          child: Center(
                            child: GroupAvatars(
                              hobs: [for (final m in members) app.memberHob(m)],
                              size: 40,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ChatHeading(
                            title: title,
                            subtitle: working.isNotEmpty
                                ? s.groupWorking(working.join(', '))
                                : s.groupMembers(members.length),
                            subtitleColor: working.isNotEmpty
                                ? HobsColors.of(context).working
                                : cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
              actions: callPanel != null
                  ? null
                  : [
                      if (c.busy && !readingSaved)
                        TextButton(
                          onPressed: c.acting || offline ? null : c.stop,
                          child: Text(s.stop),
                        ),
                      IconButton(
                        tooltip: s.searchInChat,
                        icon: const Icon(Icons.search, size: 20),
                        onPressed: _openSearch,
                      ),
                      if (!c.disbanded && !readingSaved)
                        PopupMenuButton<String>(
                          tooltip: s.groupOptions,
                          position: PopupMenuPosition.under,
                          shape: const RoundedRectangleBorder(
                            borderRadius: BorderRadius.all(Radius.circular(16)),
                          ),
                          child: const ChatHeaderMenuIcon(),
                          onSelected: (v) {
                            if (v == 'add') _addMember(c);
                            if (v == 'new') _startGroupFrom(c.room);
                            if (v == 'rename') _rename(c);
                            if (v == 'disband') _disband(c);
                          },
                          itemBuilder: (_) => [
                            if (c.supportsMembershipUpdates)
                              PopupMenuItem(
                                value: 'add',
                                enabled: c.canAddMember,
                                child: _MenuRow(
                                  icon: Icons.person_add_alt_outlined,
                                  label: c.canAddMember
                                      ? s.groupAddMember
                                      : s.groupAddMemberUnavailable,
                                ),
                              ),
                            if (widget.onGroupCreated != null &&
                                app.groupsSupported == true)
                              PopupMenuItem(
                                value: 'new',
                                child: _MenuRow(
                                  icon: Icons.group_add_outlined,
                                  label: s.newGroupFromChat,
                                ),
                              ),
                            PopupMenuItem(
                              value: 'rename',
                              child: _MenuRow(
                                icon: Icons.edit_outlined,
                                label: s.renameGroup,
                              ),
                            ),
                            PopupMenuItem(
                              value: 'disband',
                              child: _MenuRow(
                                icon: Icons.delete_outline,
                                label: s.disbandGroup,
                                color: cs.error,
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
              !c.loading &&
              !offline)
            InlineBanner(
              icon: Icons.wifi_off,
              message: s.connectionLost,
              actionLabel: s.reconnectNow,
              onAction: app.onAppResumed,
            ),
          if (showMembers && callPanel == null) ...[
            _MemberStrip(chat: c, onMention: _mention),
            const Divider(height: 1),
          ],
          Expanded(
            child: ChatColumn(
              child: ChatHistory(
                child: !offline && c.loading && c.displayLog.isEmpty
                    ? null
                    : _buildLog(
                        c,
                        app,
                        theme,
                        offline: offline,
                        selected: selected,
                        call: callPanel?.call,
                      ),
              ),
            ),
          ),
          if (!readingSaved && (c.sendError != null || c.error != null))
            Container(
              width: double.infinity,
              color: cs.errorContainer,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                (c.sendError ?? c.error)!,
                style: TextStyle(color: cs.onErrorContainer),
              ),
            ),
          if (!readingSaved && !inCall)
            for (final a in actions)
              _ActionCard(key: ValueKey(a.taskId), chat: c, action: a),
          if (c.disbanded)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  s.groupDisbanded,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else if (callPanel != null) ...[
            if (request != null) Flexible(flex: 2, child: request),
            callPanel,
          ] else if (canCompose && !_searching)
            ChatComposerFooter(
              child: _GroupComposer(
                controller: _input,
                focusNode: _focus,
                chat: c,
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
                            c.driver?.actions.isNotEmpty ?? false,
                        exchange: (words, ended, submitted) =>
                            _voiceExchange(c, words, ended, submitted),
                      ),
                onSend: () => _send(c),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildLog(
    GroupChatController c,
    AppState app,
    ThemeData theme, {
    required bool offline,
    required GroupEvent? selected,
    VoiceCall? call,
  }) {
    if (offline && c.displayLog.isEmpty) {
      return Center(
        child: Text(
          Strings.of(context).noSavedMessages,
          textAlign: TextAlign.center,
        ),
      );
    }
    final rows = _rows(c, selected);
    if (call == null && rows.isEmpty && c.pendingText == null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GroupAvatars(
                hobs: [for (final m in c.room.members) app.memberHob(m)],
                size: 56,
              ),
              const SizedBox(height: 12),
              Text(
                Strings.of(context).groupEmpty,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
            ],
          ),
        ),
      );
    }
    final continuable = offline || c.showingSavedHistory ? null : c.continuable;
    final items = <Widget>[
      if (c.pendingText != null)
        _UserBubble(
          text: c.pendingText!,
          time: null,
          pending: true,
          reserveTime: call != null,
          attachments: _GroupMessageFiles(files: c.pendingAttachments),
        ),
      ...rows.reversed,
    ];
    final working = [
      for (final m in c.room.members)
        if (c.stateOf(m.memberId) == MemberState.working) m,
    ];
    return SelectionArea(
      child: ListView(
        controller: _scroll,
        reverse: true,
        padding: chatHistoryPadding,
        children: [
          if (call != null)
            VoiceTranscriptRow(
              call: call,
              bubble: (text) => _UserBubble(
                text: text,
                pending: true,
                reserveTime: true,
                attachments: const SizedBox.shrink(),
              ),
            ),
          if (continuable != null)
            _ContinueRow(onContinue: () => c.continueRound(continuable)),
          if (call == null)
            for (final m in working)
              _WorkingRow(
                hob: app.memberHob(m),
                name: app.memberName(m),
                tool: c.toolOf(m.memberId),
              ),
          ...items,
        ],
      ),
    );
  }

  /// The log as rows, oldest first: messages, failed and stopped turns.
  List<Widget> _rows(GroupChatController c, GroupEvent? selected) {
    final app = context.read<AppState>();
    final s = Strings.of(context);
    final byId = {for (final m in c.room.members) m.memberId: m};
    final rows = <Widget>[];
    DateTime? lastDay;
    for (final e in c.displayLog) {
      final at = e.createdAt;
      final files = e.attachments;
      final hasContent = e.text.trim().isNotEmpty || files.isNotEmpty;
      final attachments = _GroupMessageFiles(
        files: files,
        chat: c,
        eventId: e.eventId,
      );
      if (at != null &&
          (e.isUserMessage || e.isMemberMessage) &&
          hasContent &&
          (lastDay == null || !sameDay(lastDay, at))) {
        rows.add(DaySeparator(label: dayLabel(at)));
        lastDay = at;
      }
      final Widget message;
      if (e.isUserMessage) {
        if (!hasContent) continue;
        message = _UserBubble(
          text: e.text,
          time: e.createdAt,
          readButton: messageReadButton(e.eventId, e.text),
          queued: c.isQueued(e),
          reserveTime:
              _voiceThreads.contains(e.eventId) ||
              _voiceThreads.contains(e.threadId),
          attachments: attachments,
        );
      } else if (e.isMemberMessage) {
        if (!hasContent) continue;
        final m = byId[e.memberId.isNotEmpty ? e.memberId : e.actorId];
        message = _MemberMessage(
          key: ValueKey(e.eventId),
          hob: m == null ? null : app.memberHob(m),
          name: m == null ? e.actorId : app.memberName(m),
          text: e.text,
          readButton: messageReadButton(
            e.eventId,
            e.text,
            profile: e.actorProfile.isNotEmpty ? e.actorProfile : m?.profile,
          ),
          time: e.createdAt,
          attachments: attachments,
        );
      } else if (e.kind == 'turn.failed') {
        final m = byId[e.memberId];
        final reason = (e.payload['error'] ?? e.payload['reason_code'])
            ?.toString()
            .split('\n')
            .first
            .trim();
        rows.add(
          _Notice(
            text: s.turnFailed(
              m == null ? e.memberId : app.memberName(m),
              reason,
            ),
            error: true,
          ),
        );
        continue;
      } else if (e.kind == 'room.stop_requested') {
        rows.add(_Notice(text: s.turnCancelled));
        continue;
      } else {
        continue;
      }
      rows.add(
        identical(e, selected)
            ? DecoratedBox(
                key: _messageKeys[e] ??= GlobalKey(),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.secondaryContainer
                      .withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: message,
              )
            : message,
      );
    }
    return rows;
  }
}

/// Overlapping faces of a group's members (at most three).
class GroupAvatars extends StatelessWidget {
  const GroupAvatars({super.key, required this.hobs, this.size = 38});

  final List<Hob> hobs;
  final double size;

  @override
  Widget build(BuildContext context) {
    final shown = hobs.take(3).toList();
    final face = shown.length == 1 ? size : size * 0.62;
    final step = shown.length <= 1 ? 0.0 : (size - face) / (shown.length - 1);
    final bg = Theme.of(context).colorScheme.surface;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: step * i,
              top: shown.length <= 1 ? 0 : (i.isEven ? 0 : size - face),
              child: Container(
                decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                padding: const EdgeInsets.all(1),
                child: HobAvatar(hob: shown[i], size: face - 2),
              ),
            ),
        ],
      ),
    );
  }
}

/// The members with their state; tapping one starts the draft with `@handle`.
/// The members across the top: each face with a ring for what it is doing
/// (green working, grey queued, red failed) and a shield when it waits for
/// your approval, its name and state under it. Tapping one mentions it.
class _MemberStrip extends StatelessWidget {
  const _MemberStrip({required this.chat, required this.onMention});

  final GroupChatController chat;
  final void Function(GroupMember m) onMention;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = Strings.of(context);
    final hobs = HobsColors.of(context);
    final asking = {
      for (final a in chat.driver?.actions ?? const <GroupAction>[])
        if (a.kind == 'approval') a.memberId,
    };
    return SizedBox(
      height: textBarHeight(context, text: 30, rest: 58),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        children: [
          for (final m in chat.room.members)
            Builder(
              builder: (context) {
                final state = chat.stateOf(m.memberId);
                final waits = asking.contains(m.memberId);
                final (ring, label, labelColor) = waits
                    ? (hobs.attention, s.memberWaits, hobs.attention)
                    : switch (state) {
                        MemberState.working => (
                          hobs.working,
                          s.memberStateLabel(state.name),
                          hobs.working,
                        ),
                        MemberState.queued => (
                          cs.outline,
                          s.memberStateLabel(state.name),
                          cs.onSurfaceVariant,
                        ),
                        MemberState.failed => (
                          cs.error,
                          s.memberStateLabel(state.name),
                          cs.error,
                        ),
                        _ => (
                          Colors.transparent,
                          s.memberStateLabel(state.name),
                          cs.onSurfaceVariant,
                        ),
                      };
                final name = app.memberName(m);
                return Semantics(
                  button: !chat.disbanded,
                  label: '$name, $label',
                  hint: s.mention(m.handle),
                  excludeSemantics: true,
                  child: Tooltip(
                    message: s.mention(m.handle),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: chat.disbanded ? null : () => onMention(m),
                      child: SizedBox(
                        width: 72,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  padding: const EdgeInsets.all(2),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(color: ring, width: 2),
                                  ),
                                  child: HobAvatar(
                                    hob: app.memberHob(m),
                                    size: 32,
                                    working: state == MemberState.working,
                                  ),
                                ),
                                if (waits)
                                  Positioned(
                                    right: -4,
                                    bottom: -4,
                                    child: Container(
                                      padding: const EdgeInsets.all(2),
                                      decoration: BoxDecoration(
                                        color: cs.secondaryContainer,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: theme.scaffoldBackgroundColor,
                                          width: 2,
                                        ),
                                      ),
                                      child: Icon(
                                        Icons.shield_outlined,
                                        size: 12,
                                        color: cs.onSecondaryContainer,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: labelColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _GroupMessageFiles extends StatelessWidget {
  const _GroupMessageFiles({required this.files, this.chat, this.eventId = ''});

  final List<GroupAttachment> files;
  final GroupChatController? chat;
  final String eventId;

  @override
  Widget build(BuildContext context) {
    if (files.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 6,
      children: [
        for (final file in files)
          _GroupFileChip(
            key: ValueKey(file.id),
            file: file,
            onDownload:
                chat?.canDownloadAttachments == true && eventId.isNotEmpty
                ? () => chat!.attachmentApi.download(eventId, file)
                : null,
          ),
      ],
    );
  }
}

class _GroupFileChip extends StatefulWidget {
  const _GroupFileChip({super.key, required this.file, this.onDownload});

  final GroupAttachment file;
  final Future<Uint8List> Function()? onDownload;

  @override
  State<_GroupFileChip> createState() => _GroupFileChipState();
}

class _GroupFileChipState extends State<_GroupFileChip> {
  bool _downloading = false;

  Future<void> _open() async {
    if (_downloading) return;
    final file = widget.file;
    setState(() => _downloading = true);
    try {
      final bytes = await widget.onDownload!();
      if (!mounted) return;
      final box = context.findRenderObject() as RenderBox?;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(bytes, mimeType: file.mime)],
          fileNameOverrides: [file.name],
          sharePositionOrigin: box == null
              ? null
              : box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(Strings.of(context).groupAttachmentDownloadFailed),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = widget.file;
    final icon = switch (file.kind) {
      'image' => Icons.image_outlined,
      'pdf' => Icons.picture_as_pdf_outlined,
      _ => Icons.attach_file,
    };
    final label = Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis);
    final download = widget.onDownload;
    if (download == null) {
      return Chip(
        backgroundColor: chatPanelColor(Theme.of(context).colorScheme),
        avatar: Icon(icon, size: 18),
        label: label,
      );
    }
    return ActionChip(
      backgroundColor: chatPanelColor(Theme.of(context).colorScheme),
      avatar: _downloading
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(icon, size: 18),
      label: label,
      onPressed: _downloading ? null : _open,
    );
  }
}

class _UserBubble extends StatelessWidget {
  const _UserBubble({
    required this.text,
    required this.attachments,
    this.time,
    this.pending = false,
    this.queued = false,
    this.reserveTime = false,
    this.readButton,
  });

  final String text;
  final DateTime? time;
  final bool pending;
  final bool queued;
  final bool reserveTime;
  final Widget? readButton;
  final Widget attachments;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final t = time;
    final metadata = [
      if (queued) Strings.of(context).queuedMessage,
      if (t != null) clockTime(t),
    ].join(' · ');
    // Yours on the right like in a Hob's chat; the members answer on the
    // left under their faces.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: LayoutBuilder(
        builder: (context, box) => Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            MessageReadSide(
              button: readButton,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: (box.maxWidth * 0.78).clamp(0, 620),
                ),
                child: ChatOutgoingBubble(
                  pending: pending,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (text.isNotEmpty)
                        MessageText(
                          text,
                          style: chatMessageStyle(
                            theme,
                            color: pending
                                ? cs.onPrimaryContainer
                                : cs.onPrimary,
                          ),
                        ),
                      attachments,
                    ],
                  ),
                ),
              ),
            ),
            if (metadata.isNotEmpty || reserveTime)
              Padding(
                padding: const EdgeInsetsDirectional.only(top: 4, end: 4),
                child: Text(
                  metadata.isEmpty ? '\u00a0' : metadata,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MemberMessage extends StatelessWidget {
  const _MemberMessage({
    super.key,
    required this.hob,
    required this.name,
    required this.text,
    this.time,
    required this.attachments,
    this.readButton,
  });

  final Hob? hob;
  final String name;
  final String text;
  final DateTime? time;
  final Widget attachments;
  final Widget? readButton;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: Strings.of(context).messageFrom(name),
      child: ChatReplyCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Row(
                children: [
                  if (hob case final h?) ...[
                    HobAvatar(hob: h, size: 28),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      name,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            if (text.isNotEmpty) ...[
              const SizedBox(height: 8),
              MessageMarkdown(
                data: text,
                styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
                  p: chatMessageStyle(theme),
                  blockSpacing: 6,
                  code: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: HobsTheme.monoFamily,
                    backgroundColor: cs.surfaceContainerHighest,
                  ),
                  codeblockDecoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ],
            attachments,
            if (text.trim().isNotEmpty || time != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: MessageActionBar(
                  text: text,
                  readButton: readButton,
                  time: time,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.error = false});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(
            error ? Icons.error_outline : Icons.stop_circle_outlined,
            size: 15,
            color: error ? cs.error : cs.outline,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: error ? cs.error : cs.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WorkingRow extends StatelessWidget {
  const _WorkingRow({required this.hob, required this.name, this.tool});

  final Hob hob;
  final String name;
  final String? tool;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = Strings.of(context);
    final what = tool == null ? s.working : (s.toolLabel(tool!) ?? tool!);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          HobAvatar(hob: hob, size: 22, working: true),
          const SizedBox(width: 10),
          const SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 1.5),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '$name · $what',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ContinueRow extends StatelessWidget {
  const _ContinueRow({required this.onContinue});

  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = Strings.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              s.roundCapped,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          OutlinedButton(onPressed: onContinue, child: Text(s.continueRound)),
        ],
      ),
    );
  }
}

/// What waits on the user: a command to approve, or a failed turn.
class _ActionCard extends StatelessWidget {
  const _ActionCard({
    super.key,
    required this.chat,
    required this.action,
    this.inlineReview = false,
  });

  final GroupChatController chat;
  final GroupAction action;
  final bool inlineReview;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final theme = Theme.of(context);
    final s = Strings.of(context);
    GroupMember? member;
    for (final m in chat.room.members) {
      if (m.memberId == action.memberId) member = m;
    }
    final name = member == null ? action.memberId : app.memberName(member);
    final approval = action.kind == 'approval';
    final busy = chat.acting;
    final cs = theme.colorScheme;
    return PromptCard(
      inlineReview: inlineReview,
      tone: approval ? PromptTone.approval : PromptTone.problem,
      icon: approval ? Icons.shield_outlined : Icons.error_outline,
      title: approval ? s.memberAsks(name) : s.memberFailed(name),
      subtitle: approval ? s.approvalWaiting : null,
      body: action.description.isEmpty
          ? null
          : Text(action.description, style: theme.textTheme.bodyMedium),
      command: action.command,
      actions: approval
          ? [
              OutlinedButton(
                style: promptButtonStyle().merge(
                  OutlinedButton.styleFrom(foregroundColor: cs.error),
                ),
                onPressed: busy
                    ? null
                    : () => chat.answer(action, choice: 'deny'),
                child: Text(s.deny),
              ),
              if (action.choices.contains('once'))
                FilledButton(
                  style: promptButtonStyle(),
                  onPressed: busy
                      ? null
                      : () => chat.answer(action, choice: 'once'),
                  child: Text(s.allowOnce),
                ),
            ]
          : [
              OutlinedButton(
                style: promptButtonStyle(),
                onPressed: busy
                    ? null
                    : () => chat.answer(action, discard: true),
                child: Text(s.discardTurn),
              ),
              FilledButton(
                style: promptButtonStyle(),
                onPressed: busy ? null : () => chat.answer(action),
                child: Text(s.retry),
              ),
            ],
    );
  }
}

class _GroupComposer extends StatelessWidget {
  const _GroupComposer({
    required this.controller,
    required this.focusNode,
    required this.chat,
    required this.onSend,
    required this.onStartCall,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final GroupChatController chat;
  final VoidCallback onSend;
  final VoidCallback? onStartCall;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final theme = Theme.of(context);
    final ready =
        !chat.loading && chat.connection == ConnectionStatus.connected;
    final draft = chat.draft;
    final canSend = ready && !chat.acting;
    return ListenableBuilder(
      listenable: draft,
      builder: (context, _) => SafeArea(
        top: false,
        child: Padding(
          padding: chatComposerPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!draft.isEmpty)
                IgnorePointer(
                  ignoring: chat.acting,
                  child: DraftStrip(draft: draft),
                ),
              ChatComposerFrame(
                focusNode: focusNode,
                padding: EdgeInsetsDirectional.fromSTEB(
                  chat.canUploadAttachments ? 2 : 14,
                  3,
                  4,
                  3,
                ),
                child: Row(
                  children: [
                    if (chat.canUploadAttachments)
                      AttachButton(
                        draft: draft,
                        enabled: ready && !chat.acting,
                        allowLinks: false,
                        maxItems: maxGroupAttachments,
                      ),
                    Expanded(
                      child: ChatSendShortcut(
                        onSend: onSend,
                        child: TextField(
                          key: const ValueKey('group-input'),
                          controller: controller,
                          readOnly: chat.acting,
                          focusNode: focusNode,
                          textAlignVertical: TextAlignVertical.center,
                          minLines: 1,
                          maxLines: 6,
                          textInputAction: TextInputAction.newline,
                          style: chatMessageStyle(theme),
                          decoration: chatMessageDecoration(
                            theme,
                            s.groupMessageHint,
                          ),
                        ),
                      ),
                    ),
                    if (voiceCallsSupported)
                      VoiceCallButton(onStart: onStartCall),
                    if (chat.busy)
                      FilledButton(
                        onPressed: canSend && draft.ready ? onSend : null,
                        child: Text(s.queueSend),
                      )
                    else
                      IconButton.filled(
                        tooltip: draft.uploading ? s.waitForUploads : s.send,
                        onPressed: canSend && draft.ready ? onSend : null,
                        icon: const Icon(Icons.arrow_upward, size: 20),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.label, this.color});

  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 12),
        Flexible(
          child: Text(label, style: TextStyle(color: color)),
        ),
      ],
    );
  }
}
