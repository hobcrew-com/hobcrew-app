import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/attachments.dart';
import '../api/hermes_rpc.dart';
import '../api/models.dart';
import '../l10n/strings.dart';
import 'mentions.dart';
import 'notifications.dart';
import 'prompt_history.dart';

enum ExternalTurn { other, hob, scheduled }

enum PromptOutcome { expired, resolved }

enum ChatPhase { starting, idle, running, failed }

/// The hob's forever-chat ("Bot Chat"), as the Hermes dashboard uses it.
///
/// Open: `session.resume` the profile's canonical session (history included),
/// or, on a hob's first-ever chat, `session.create {title: "Bot Chat"}` and
/// claim the title with `session.title`. Then `prompt.submit` -> stream of
/// `message.*` / `tool.*` events -> `message.complete`. The runtime session id
/// changes after a reconnect; the durable id does not.
///
/// A [watchOnly] controller only listens, so a Hob whose chat is not open
/// can still notify: it attaches the existing Bot Chat without its history
/// (`omit_messages`), never creates one, and skips the model and approval
/// mode reads. [promote] turns it into a full chat when the user opens it.
class ChatController extends ChangeNotifier {
  ChatController({
    required this.rpc,
    required Hob hob,
    this.findCanonical,
    this.onTurnSettled,
    this.onAlert,
    this.onPromptSent,
    this.externalTurn,
    this.roster,
    this._watchOnly = false,
    this.queue,
    this.loadHistory,
    this.saveHistory,
  }) {
    _hob = hob;
    promptHistory = PromptHistory(rpc, hob.name);
    _eventSub = rpc.events.listen(_onEvent);
    _requestSub = rpc.serverRequests.listen(_onServerRequest);
    _reconnectSub = rpc.onReconnected.listen((_) {
      // Watchers re-attach one after another, not all at once.
      final q = queue;
      if (_watchOnly && q != null) {
        unawaited(q(_reattach));
      } else {
        unawaited(_reattach());
      }
    });
    _statusSub = rpc.statusStream.listen((status) {
      if (status != ConnectionStatus.connected) {
        promptHistory.reset();
        _clearPrompts();
      }
      if (status == ConnectionStatus.connected &&
          !_watchOnly &&
          _sessionId == null &&
          phase == ChatPhase.failed) {
        unawaited(start());
      }
      _notify();
    });
  }

  final Future<List<ChatMessage>> Function()? loadHistory;
  final Future<void> Function(Iterable<ChatMessage>)? saveHistory;
  bool showingSavedHistory = false;
  bool _readSavedHistory = false;
  final _failedMessages = <ChatMessage>{};
  int? _turnStart;
  // A typed delivery supplies its source before the response streams. Only
  // expose it when the turn ends, so two versions never flash in the chat.
  ChatMessage? _foldedSource;
  // Replies addressed to another Hob must not flash as public assistant text.
  final _privateReply = <ChatMessage>[];
  List<ChatMessage> get _replyRows =>
      _foldedSource?.system != null ? _privateReply : messages;

  bool _watchOnly;

  /// Runs a watcher's (re)attach in turn with the other watchers.
  final Future<void> Function(Future<void> Function() job)? queue;

  /// True while this chat only watches for notifications (see the class).
  bool get watchOnly => _watchOnly;

  String? _watchTried;
  DateTime? _watchTriedAt;

  /// Attaches a watcher, unless it is attached already. A failed attach is
  /// retried when the Bot Chat changed or a while has passed.
  Future<void> watch() {
    if (!_watchOnly || _disposed || _sessionId != null) return Future.value();
    final id = _storedId ?? _hob.canonical?.resumeId;
    if (id == null) return Future.value();
    final at = _watchTriedAt;
    if (id == _watchTried &&
        at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 2)) {
      return Future.value();
    }
    _watchTried = id;
    _watchTriedAt = DateTime.now();
    return start();
  }

  /// The user opened this chat: load it fully (history, model, approval
  /// mode). What the watcher already alerted stays known.
  Future<void> promote() async {
    if (!_watchOnly) return;
    _watchOnly = false;
    final pending = _starting;
    if (pending != null) await pending;
    if (_disposed) return;
    await reload();
  }

  final HermesRpc rpc;
  late Hob _hob;
  late PromptHistory promptHistory;

  /// Re-reads the roster and returns the hob's current canonical session.
  final Future<SessionSummary?> Function(String profile)? findCanonical;

  /// Called after a turn ends (roster preview / unread bookkeeping).
  final void Function(Hob hob)? onTurnSettled;

  /// A finished reply or a prompt that blocks the hob, as it happens live.
  /// Never fired for what a `session.resume` replays, and at most once per
  /// prompt / turn, so a reconnect does not repeat it.
  final void Function(Hob hob, HobAlert alert)? onAlert;

  /// The user sent a prompt (a good moment to ask for notifications).
  final void Function()? onPromptSent;

  /// An external turn's origin may only be available in the stored transcript.
  final Future<ExternalTurn> Function(Hob hob, String storedId)? externalTurn;

  /// This chat sent the running turn's prompt itself.
  bool _ownTurn = false;

  /// The Hobs this one can @-mention (the visible roster).
  final List<Hob> Function()? roster;

  /// Hobs offered for an `@query` typed in this chat.
  List<Hob> mentionCandidates(String query) =>
      Mentions.candidates(query, roster?.call() ?? const [], _hob.name);

  /// True when [tag] (`@name`) names another Hob of the roster.
  bool mentionsHob(String tag) =>
      Mentions.resolve(tag, roster?.call() ?? const [], _hob.name).isNotEmpty;

  /// The tag picking [other] inserts, without the `@`.
  String mentionTag(Hob other) =>
      Mentions.tag(other, roster?.call() ?? const []);

  late final StreamSubscription<GatewayEvent> _eventSub;
  late final StreamSubscription<ServerRequest> _requestSub;
  late final StreamSubscription<void> _reconnectSub;
  late final StreamSubscription<ConnectionStatus> _statusSub;

  final List<ChatMessage> messages = [];
  final _serverQueue = <String, ChatMessage>{};
  final _noticeQueue = <String, GatewayNotice>{};
  final _legacyQueue = <ChatMessage>[];
  Iterable<ChatMessage> get queuedMessages =>
      rpc.canonical ? _serverQueue.values : _legacyQueue;

  bool sendingFollowUp = false;
  bool get queueMode => busy || queuedMessages.isNotEmpty || _followUp != null;
  bool get canSteer => rpc.canonical && busy && _startedGeneration != null;

  Completer<void>? _submittingTurn;
  int? _startedGeneration;

  // A retry after a lost response must use the same prepared input and identity.
  _FollowUpSubmission? _followUp;
  String? _lastStartedAdmission;
  // The gateway can resend a typed start for the same automation turn.
  (String?, Object)? _lastAutomationNotice;
  (String?, int)? _settledNoticeGeneration;
  bool _automationRunning = false;
  String? _directSubmissionId;
  int _queueRevision = 0;

  ChatPhase phase = ChatPhase.starting;
  String? error;
  String? statusText;

  /// The model this session runs on, and its provider. A session-only
  /// switch shows here, not in the hob's profile.
  String? model;
  String? modelProvider;
  String? reasoningEffort;

  /// The hob's own model (its profile default, resolved), from
  /// `model.options {profile}`. Null until known.
  ModelChoice? defaultModel;

  /// Providers the session can switch to, from `model.options`.
  List<ModelProvider> modelProviders = const [];
  int _modelOptionsRequest = 0;

  /// A switch the server will apply after the running turn (`deferred`).
  ModelChoice? _deferredModel;

  /// Canonical: the confirmation token the server issued for an expensive
  /// model, keyed by the choice it was issued for.
  final Map<ModelChoice, String> _modelConfirmTokens = {};

  /// Profile-wide `approvals.mode` (manual / smart / off). Null until known.
  String? approvalMode;

  String? _sessionId; // runtime id, valid for this socket
  String? _storedId; // durable id, survives reconnects
  ChatMessage? _current; // assistant row being streamed
  bool _segmentBreak = false;
  bool _disposed = false;
  Future<void>? _starting;
  int _historyReattaches = 0;

  ServerRequest? _approvalRequest;
  PendingApproval? approval;
  ServerRequest? _clarifyRequest;
  List<ClarifyQuestion>? clarify;

  // Canonical dialect (session authority) bookkeeping: controls and prompt
  // answers are fenced by the turn's execution generation, edits by the
  // session revision; approval/clarify arrive as `*.request` events.
  int? _generation;
  int? _revision;
  String? _approvalPromptId;
  int? _approvalGeneration;
  final Map<String, int> _clarifyPrompts = {}; // prompt_id -> generation

  /// Prompts (`prompt:<id>`, `request:<id>`) and turns (`turn:<generation>`)
  /// already alerted or seen in a snapshot, so replays don't alert again.
  /// Server-request ids are only unique while the request is open (a new
  /// socket may count from the start again), so `request:` keys are dropped
  /// once the request is answered or its turn ends.
  final Set<String> _alerted = {};

  void _forgetRequestAlerts() =>
      _alerted.removeWhere((k) => k.startsWith('request:'));

  /// True after the first `session.resume` / `session.create` of this chat.
  /// Prompts in that first snapshot are what the user opens the chat to;
  /// prompts first seen in a later (reconnect) snapshot arrived while the
  /// socket was down and still deserve an alert.
  bool _attached = false;

  Hob get hob => _hob;
  String? get timelineSession => _storedId ?? _hob.canonical?.resumeId;
  ConnectionStatus get connection => rpc.status;
  bool get busy => phase == ChatPhase.running;
  bool get loadingHistory =>
      !_watchOnly && (phase == ChatPhase.starting || _historyReattaches > 0);
  bool get ready =>
      _sessionId != null &&
      phase != ChatPhase.starting &&
      connection == ConnectionStatus.connected;

  /// Text of the newest user prompt (pinned at the top of the chat).
  String? get lastPrompt {
    for (final m in messages.reversed) {
      if (m.role != ChatRole.user) continue;
      final job = m.scheduledJob;
      if (job != null) return Strings.current.scheduledRunPrompt(job);
      final system = m.system;
      if (system != null) return system.title(Strings.current);
      return m.text;
    }
    return null;
  }

  void updateHob(Hob hob) {
    final old = _hob;
    if (old.name != hob.name) {
      promptHistory.dispose();
      promptHistory = PromptHistory(rpc, hob.name);
    }
    _hob = hob;
    // An edited profile shows in the chat header right away.
    if (old.name != hob.name ||
        old.displayName != hob.displayName ||
        old.shape != hob.shape ||
        old.color != hob.color ||
        old.description != hob.description) {
      notifyListeners();
    }
  }

  Future<void> start() =>
      _starting ??= _open().whenComplete(() => _starting = null);

  /// Re-reads the transcript from the server.
  Future<void> reload() {
    _sessionId = null;
    return start();
  }

  Future<void> _open() async {
    if (_disposed) return;
    phase = ChatPhase.starting;
    error = null;
    _notify();
    if (!_watchOnly && !_readSavedHistory && loadHistory != null) {
      _readSavedHistory = true;
      final saved = await loadHistory!();
      if (_disposed) return;
      if (saved.isNotEmpty) {
        messages
          ..clear()
          ..addAll(saved);
        showingSavedHistory = true;
        _notify();
      }
    }
    try {
      await rpc.connect();
      if (_disposed) return;
      final stored = _storedId ?? _hob.canonical?.resumeId;
      if (stored != null) {
        try {
          await _resume(stored, history: !_watchOnly);
          return;
        } on RpcException catch (e) {
          // Only a vanished row (archived, deleted) mints a new Bot Chat;
          // anything else (bad params, server error) must surface.
          if (!e.isNotFound) rethrow;
        }
      }
      // A watcher never creates the Bot Chat: there is nothing to watch.
      if (_watchOnly) throw StateError('no Bot Chat');
      await _createCanonical();
    } catch (e) {
      phase = ChatPhase.failed;
      error = Strings.current.openChatFailed(e);
      _notify();
    }
  }

  /// Attaches the session. Without [history] the server leaves the
  /// transcript out (`omit_messages`): a watcher needs only the live events.
  Future<void> _resume(String storedId, {bool history = true}) async {
    final params = rpc.canonical
        // The canonical resume contract has no close_on_disconnect /
        // inline_images; display_projection returns display rows (text,
        // tool name + context) instead of raw model messages.
        ? {
            'session_id': storedId,
            'profile': _hob.name,
            'display_projection': true,
            if (!history) 'omit_messages': true,
          }
        : {
            'session_id': storedId,
            'profile': _hob.name,
            'close_on_disconnect': false,
            'inline_images': false,
            if (!history) 'omit_messages': true,
          };
    final res = await rpc.requestWith(
      'session.resume',
      params,
      timeout: const Duration(seconds: 90),
    ) as Map;
    if (_disposed) return;
    final previousSession = _storedId;
    final previousGeneration = _startedGeneration;
    _sessionId = res['session_id'] as String?;
    _storedId = (res['stored_session_id'] as String?) ?? storedId;
    _adoptSnapshot(res);
    _adoptQueue(res['pending']);
    messages
      ..clear()
      ..addAll(historyToMessages(res['display_messages'] ?? res['messages']));
    showingSavedHistory = false;
    _failedMessages.clear();
    _turnStart = null;
    if (history) _saveHistory();
    _current = null;
    final running = res['running'] == true || res['inflight'] == true;
    phase = running ? ChatPhase.running : ChatPhase.idle;
    final continuing =
        running &&
        previousSession == _storedId &&
        previousGeneration != null &&
        previousGeneration == _generation;
    if (!continuing) {
      _foldedSource = null;
      _ownTurn = false;
      _automationRunning = false;
    }
    _privateReply.clear();
    // A resumed in-flight exchange can already include the incoming row.
    // Reuse it instead of inserting a second card when the reply completes.
    if (continuing && _foldedSource != null) {
      final tail = messages.lastOrNull;
      if (tail != null &&
          tail.foldsReply &&
          tail.scheduledJob == _foldedSource!.scheduledJob &&
          tail.system?.handle == _foldedSource!.system?.handle &&
          tail.text == _foldedSource!.text) {
        _foldedSource = messages.removeLast();
      }
      _turnStart = messages.length;
    }
    _startedGeneration = running ? _generation : null;
    _clearPrompts();
    final prompts = res['prompts'];
    if (prompts is List) {
      for (final pr in prompts.whereType<Map>()) {
        _onCanonicalPrompt(
          '${pr['kind']}.request',
          Map<String, dynamic>.from(pr),
          (pr['execution_generation'] as num?)?.toInt(),
          alert: _attached,
          fromResume: true,
        );
      }
    }
    final pending = res['open_requests'];
    // Server requests from before the reconnect are gone unless the server
    // still lists them; their ids may be reused by the new socket.
    final stillOpen = {
      if (pending is List)
        for (final r in pending.whereType<Map>()) 'request:${r['id']}',
    };
    _alerted.removeWhere(
      (k) => k.startsWith('request:') && !stillOpen.contains(k),
    );
    if (pending is List) {
      for (final r in pending.whereType<Map>()) {
        // Requests opened before we attached: answer through request.answer.
        final id = r['id'];
        final method = r['method']?.toString();
        final params = r['params'];
        if (id != null && method != null && params is Map) {
          _onServerRequest(
            ServerRequest.detached(
              rpc,
              id,
              method,
              Map<String, dynamic>.from(params)
                ..putIfAbsent('session_id', () => _sessionId),
            ),
            alert: _attached,
            fromResume: true,
          );
        }
      }
    }
    _attached = true;
    _notify();
  }

  Future<void> _createCanonical() async {
    final res = await rpc.requestWith(
      'session.create',
      rpc.canonical
          ? {
              'profile': _hob.name,
              'title': Hob.canonicalTitle,
              'hidden': true,
              'follow_profile_config': true,
              'request_id': uuidV4(),
              'source': 'gui',
            }
          : {
              'profile': _hob.name,
              'title': Hob.canonicalTitle,
              'hidden': true,
              'follow_profile_config': true,
              'close_on_disconnect': false,
            },
      timeout: const Duration(seconds: 90),
    ) as Map;
    if (_disposed) return;
    final runtime = res['session_id'] as String?;
    _sessionId = runtime;
    _storedId = (res['stored_session_id'] as String?) ?? runtime;
    _adoptSnapshot(res);
    // The canonical owner records the create's title itself; the legacy
    // dispatcher defers it, so claim it explicitly there.
    if (runtime != null && !rpc.canonical) {
      try {
        // Materialize the row and claim the canonical title right away, so a
        // second open (here or in the dashboard) finds it instead of minting
        // a duplicate.
        await rpc.request('session.title', {
          'session_id': runtime,
          'title': Hob.canonicalTitle,
        });
      } on RpcException catch (e) {
        if (e.message.toLowerCase().contains('already in use') &&
            findCanonical != null) {
          // Someone else created the Bot Chat meanwhile: adopt theirs.
          final winner = await findCanonical!(_hob.name);
          if (winner != null) {
            rpc.request('session.close', {'session_id': runtime}).ignore();
            await _resume(winner.resumeId);
            return;
          }
        }
      }
    }
    if (_disposed) return;
    messages.clear();
    _foldedSource = null;
    _privateReply.clear();
    showingSavedHistory = false;
    _failedMessages.clear();
    _turnStart = null;
    _saveHistory();
    phase = ChatPhase.idle;
    _attached = true;
    _notify();
  }

  Future<void> _reattach({bool drainQueued = true}) async {
    final stored = _storedId;
    if (stored == null || _disposed) return;
    final wasRunning = phase == ChatPhase.running;
    final visible = !_watchOnly;
    if (visible) {
      _historyReattaches++;
      _notify();
    }
    try {
      // A watcher fetches the transcript only when a turn may have ended
      // meanwhile: the reply is in it.
      await _resume(stored, history: visible || wasRunning);
      if (drainQueued) _drainLegacyQueue();
      if (wasRunning &&
          phase != ChatPhase.running &&
          approval == null &&
          clarify == null) {
        // The turn ended while the socket was down: its message.complete
        // never reached us, so this is the only chance to tell the user.
        // Only with a reply after the prompt: a turn lost to a server
        // restart did not "finish".
        final reply = _lastAssistantText();
        if (reply.isNotEmpty) _alertReply(reply, key: null);
        onTurnSettled?.call(_hob);
      }
    } catch (e) {
      error = Strings.current.recoverFailed(e);
      _notify();
    } finally {
      if (visible) {
        _historyReattaches--;
        _notify();
      }
    }
  }

  /// Maps `session.resume` / `session.history` rows to transcript rows.
  /// Tool calls share an activity line. Scheduled output and messages from
  /// other Hobs keep the response up to the next user turn in the same row.
  static List<ChatMessage> historyToMessages(Object? rows) {
    final out = <ChatMessage>[];
    if (rows is! List) return out;
    // The turn being answered. Even a hidden user message ends the turn.
    ChatMessage? answering;
    for (final r in rows.whereType<Map>()) {
      final role = r['role']?.toString();
      final rowId = r['row_id'] is int && r['row_id'] > 0
          ? r['row_id'] as int
          : null;
      final messageId = r['message_id'] is String
          ? r['message_id'] as String
          : null;
      final meta = r['display_metadata'];
      final time = epochToDate(r['timestamp']);
      final text = (r['text'] ?? r['content'])?.toString() ?? '';
      if (role == 'user') answering = null;
      // Model scaffolding the dashboard keeps out of sight (a compaction
      // summary).
      if (r['display_kind'] == 'hidden') continue;
      if (r['display_kind'] == 'failed_turn' || role == 'error') {
        answering = null;
      }
      switch (role) {
        case 'assistant' when answering != null:
          answering.appendReply(text);
        case 'tool' when answering != null:
          answering.replyTools.add(
            ToolActivity(
              id:
                  r['tool_call_id']?.toString() ??
                  '${answering.replyTools.length}',
              name: r['name']?.toString() ?? 'tool',
              preview: r['context']?.toString(),
              state: ToolState.done,
            ),
          );
        case 'user':
          final notice = GatewayNotice.parse(text, r);
          if (notice != null) {
            final row = notice.message(time: time);
            if (row != null) {
              out.add(row);
              if (row.foldsReply) answering = row;
            }
            continue;
          }
          // Images are appended after the text, the mention note sits at
          // its end: take the references out first.
          final parsed = parseAttachmentRefs(text);
          final typed = Mentions.stripNote(parsed.text);
          if (typed.trim().isEmpty && parsed.attachments.isEmpty) continue;
          out.add(
            ChatMessage(
                role: ChatRole.user,
                text: typed,
                time: time,
                rowId: rowId,
                messageId: messageId,
                quote: MessageQuote.fromJson(
                  meta is Map ? meta['reply_to'] : null,
                ),
              )
              ..authored = true
              ..attachments.addAll(parsed.attachments),
          );
        case 'assistant':
          if (text.trim().isEmpty) continue;
          out.add(
            ChatMessage(
              role: ChatRole.assistant,
              text: text,
              time: time,
              rowId: rowId,
              messageId: messageId,
            ),
          );
        case 'tool':
          final last = out.isNotEmpty ? out.last : null;
          final row = (last != null && last.role == ChatRole.activity)
              ? last
              : (ChatMessage(role: ChatRole.activity, time: time)
                  ..let(out.add));
          row.tools.add(
            ToolActivity(
              id: r['tool_call_id']?.toString() ?? '${row.tools.length}',
              name: r['name']?.toString() ?? 'tool',
              preview: r['context']?.toString(),
              state: ToolState.done,
            ),
          );
        default:
          // system rows are model scaffolding; skip.
          break;
      }
    }
    return out;
  }

  /// Sends [text] with already uploaded [attachments] (see
  /// `ComposerDraft`), the way the dashboard composer does.
  Future<void> send(
    String text, {
    bool fromComposer = false,
    MessageQuote? quote,
    List<ChatAttachment> attachments = const [],
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty && attachments.isEmpty) return;
    if (!ready) {
      error = Strings.current.chatNotReady;
      _notify();
      return;
    }
    if (needsModel) {
      error = Strings.current.chooseModel;
      _notify();
      return;
    }
    if (queueMode) {
      await sendFollowUp(trimmed, attachments: attachments, quote: quote);
      return;
    }
    await _sendTurn(
      trimmed,
      attachments,
      quote: quote,
      history: fromComposer ? promptHistory : null,
    );
  }

  Future<void> _sendTurn(
    String trimmed,
    List<ChatAttachment> attachments, {
    PromptHistory? history,
    MessageQuote? quote,
    bool fromLegacyQueue = false,
  }) async {
    final submitting = _submittingTurn = Completer<void>();
    final submissionId = _directSubmissionId = uuidV4();
    _turnStart = messages.length;
    messages.add(
      ChatMessage(role: ChatRole.user, text: trimmed, quote: quote)
        ..authored = true
        ..attachments.addAll(attachments),
    );
    // Tagged Hobs get an identification note, like on the dashboard; the
    // transcript keeps the text as typed.
    final prompt = Mentions.annotate(
      trimmed,
      roster?.call() ?? const [],
      _hob.name,
    );
    phase = ChatPhase.running;
    promptOutcome = null;
    _ownTurn = true;
    error = null;
    statusText = null;
    _notify();
    onPromptSent?.call();
    try {
      await _submit(
        prompt,
        attachments,
        submissionId: submissionId,
        queued: fromLegacyQueue,
        quote: quote,
      );
      unawaited(history?.remember(trimmed));
    } on RpcException catch (e) {
      if (e.isSessionGone && _storedId != null) {
        await _reattach(drainQueued: false);
        try {
          await _submit(
            prompt,
            attachments,
            submissionId: submissionId,
            queued: fromLegacyQueue,
            quote: quote,
          );
          unawaited(history?.remember(trimmed));
          return;
        } catch (e2) {
          _failTurn('$e2');
          return;
        }
      }
      _failTurn(e.message);
    } catch (e) {
      _failTurn('$e');
    } finally {
      if (identical(_submittingTurn, submitting)) _submittingTurn = null;
      submitting.complete();
    }
  }

  Future<PreparedTurn> _prepare(
    String text,
    List<ChatAttachment> attachments,
  ) async => attachments.isEmpty
      ? PreparedTurn(text, const [])
      : await prepareTurn(
          rpc,
          sessionId: _sessionId!,
          text: text,
          attachments: attachments,
          scoped: _scoped,
        );

  Future<void> _submit(
    String text,
    List<ChatAttachment> attachments, {
    required String submissionId,
    MessageQuote? quote,
    bool queued = false,
  }) async {
    final turn = await _prepare(text, attachments);
    await _submitPrepared(
      turn,
      submissionId: submissionId,
      queued: queued,
      quote: quote,
    );
  }

  Future<dynamic> _submitPrepared(
    PreparedTurn turn, {
    required String submissionId,
    MessageQuote? quote,
    bool queued = false,
  }) async {
    Future<dynamic> submit({required bool structured}) => rpc.requestWith(
      'prompt.submit',
      _scoped({
        'session_id': _sessionId,
        'text': !structured && quote != null
            ? '> ${quote.excerpt}\n\n${turn.text}'
            : turn.text,
        if (structured && quote != null) 'reply_to': quote.toJson(),
        if (turn.images.isNotEmpty) 'attachments': turn.images,
        if (rpc.canonical) 'submission_id': submissionId,
        if (queued) 'queued': true,
      }),
      timeout: queued
          ? const Duration(seconds: 15)
          : const Duration(minutes: 5),
    );
    try {
      return await submit(structured: rpc.canonical);
    } on RpcException catch (e) {
      // Only a definitive parameter refusal is safe to retry. Keep the same
      // submission id and the quoted context on pre-1.0.8 servers.
      if (quote == null || !rpc.canonical || !e.isInvalidParams) rethrow;
      return submit(structured: false);
    }
  }

  Future<bool> sendFollowUp(
    String text, {
    List<ChatAttachment> attachments = const [],
    bool steer = false,
    MessageQuote? quote,
  }) async {
    final body = text.trim();
    if (!ready || sendingFollowUp || (body.isEmpty && attachments.isEmpty)) {
      return false;
    }
    if (steer && (!canSteer || quote != null || attachments.isNotEmpty)) {
      error = Strings.current.steerUnavailable;
      _notify();
      return false;
    }
    final generation = steer ? _startedGeneration : null;
    sendingFollowUp = true;
    error = null;
    _notify();
    try {
      final current = _submittingTurn;
      if (current != null) await current.future;
      if (_disposed || !ready || (steer && generation != _startedGeneration)) {
        error = steer
            ? Strings.current.steerUnavailable
            : Strings.current.chatNotReady;
        return false;
      }
      if (generation != null) return await _steer(body, generation);
      final message = ChatMessage(role: ChatRole.user, text: body, quote: quote)
        ..authored = true
        ..attachments.addAll(attachments);
      if (!rpc.canonical) {
        _legacyQueue.add(message);
        _drainLegacyQueue();
        return true;
      }

      final target = _storedId;
      final previous = _followUp;
      final submission =
          previous != null &&
              previous.session == target &&
              previous.text == body &&
              previous.quote == quote &&
              listEquals(previous.attachments, attachments)
          ? previous
          : _FollowUpSubmission(
              target,
              body,
              List.of(attachments),
              quote,
              uuidV4(),
              await _prepare(
                Mentions.annotate(body, roster?.call() ?? const [], _hob.name),
                attachments,
              ),
            );
      if (!ready || !rpc.canonical || _storedId != target) {
        error = Strings.current.chatNotReady;
        return false;
      }
      _followUp = submission;
      final revision = _queueRevision;
      final reply = await _submitPrepared(
        submission.turn,
        submissionId: submission.id,
        quote: submission.quote,
        queued: true,
      );
      if (reply is! Map ||
          reply['admission_id'] is! String ||
          !const {'queued', 'started', 'terminal'}.contains(reply['status'])) {
        error = Strings.current.queueUnconfirmed;
        return false;
      }
      final id = reply['admission_id'] as String;
      if (reply['status'] == 'queued' &&
          revision == _queueRevision &&
          id != _lastStartedAdmission) {
        _serverQueue[id] = message;
      }
      _followUp = null;
      onPromptSent?.call();
      return true;
    } on RpcException catch (e) {
      if (!steer && e.local == null) _followUp = null;
      error = steer && e.local == null
          ? Strings.current.steerUnavailable
          : steer
          ? Strings.current.steerUnconfirmed
          : Strings.current.queueUnconfirmed;
      return false;
    } catch (_) {
      error = steer
          ? Strings.current.steerUnconfirmed
          : Strings.current.queueUnconfirmed;
      return false;
    } finally {
      sendingFollowUp = false;
      _notify();
    }
  }

  Future<bool> _steer(String body, int generation) async {
    final result = await rpc.request(
      'session.steer',
      _scoped({
        'session_id': _sessionId,
        'execution_generation': generation,
        'text': Mentions.annotate(body, roster?.call() ?? const [], _hob.name),
      }),
    );
    if (result is! Map || result['status'] != 'queued') {
      error = result is Map && result['delivered'] == false
          ? Strings.current.steerUnavailable
          : Strings.current.steerUnconfirmed;
      return false;
    }
    messages.add(
      ChatMessage(
        role: ChatRole.notice,
        text: Strings.current.steerAccepted(body),
      ),
    );
    return true;
  }

  void _adoptQueue(Object? pending) {
    if (pending is! List) return;
    _queueRevision++;
    final rows = <String, ChatMessage>{};
    final notices = <String, GatewayNotice>{};
    for (final item in pending.whereType<Map>()) {
      if (item['status'] != 'queued' ||
          (_directSubmissionId != null &&
              item['input_id'] == _directSubmissionId)) {
        continue;
      }
      final id = item['admission_id'];
      final text = item['text'];
      if (id is! String || text is! String) continue;
      final local = _followUp;
      if (local != null && item['input_id'] == local.id) {
        rows[id] =
            ChatMessage(
                role: ChatRole.user,
                text: local.text,
                quote: local.quote,
              )
              ..authored = true
              ..attachments.addAll(local.attachments);
      } else {
        final notice = GatewayNotice.parse(text, item);
        if (notice != null) {
          notices[id] = notice;
          continue;
        }
        final parsed = parseAttachmentRefs(text);
        rows[id] =
            _serverQueue[id] ??
            (ChatMessage(
                role: ChatRole.user,
                text: Mentions.stripNote(parsed.text),
                quote: MessageQuote.fromJson(item['reply_to']),
              )
              ..authored = true
              ..attachments.addAll(parsed.attachments));
      }
    }
    _noticeQueue
      ..clear()
      ..addAll(notices);
    _serverQueue
      ..clear()
      ..addAll(rows);
  }

  void _drainLegacyQueue() {
    if (_disposed || rpc.canonical || !ready || busy || _legacyQueue.isEmpty) {
      return;
    }
    final next = _legacyQueue.removeAt(0);
    unawaited(
      _sendTurn(
        next.text,
        next.attachments,
        fromLegacyQueue: true,
        quote: next.quote,
      ),
    );
  }

  /// Canonical dialect: the gateway routes every frame by its `profile` to
  /// that profile's owner, and the `session.resume` subscription lives there.
  /// A session verb without it lands on the launch profile's owner, which
  /// refuses the stranger (4001 `permission_denied`).
  Map<String, dynamic> _scoped(Map<String, dynamic> params) =>
      rpc.canonical ? {'profile': _hob.name, ...params} : params;

  Future<void> interrupt() async {
    final sid = _sessionId;
    if (sid == null) return;
    try {
      await rpc.request(
        'session.interrupt',
        _scoped({
          'session_id': sid,
          if (rpc.canonical && _generation != null)
            'execution_generation': _generation,
        }),
      );
    } catch (e) {
      error = Strings.current.interruptFailed(e);
      _notify();
    }
  }

  static const effortLevels = ['minimal', 'low', 'medium', 'high', 'xhigh'];

  /// Session-scoped reasoning effort (like the dashboard's "Med" chip).
  Future<void> setReasoningEffort(String level) async {
    final sid = _sessionId;
    if (sid == null) return;
    final previous = reasoningEffort;
    reasoningEffort = level;
    _notify();
    try {
      if (rpc.canonical) {
        // Canonical: a revision-fenced `session.mutate` of the frozen policy.
        final res = await rpc.request(
          'session.mutate',
          _scoped({
            'session_id': sid,
            'request_id': uuidV4(),
            'expected_revision': _revision ?? 0,
            'operation': 'reasoning',
            'payload': {'effort': level},
            'expected_generation': ?_generation,
          }),
        );
        if (res is Map && res['revision'] is num) {
          _revision = (res['revision'] as num).toInt();
        }
      } else {
        await rpc.request('config.set', {
          'session_id': sid,
          'key': 'reasoning',
          'value': level,
          'scope': 'session',
        });
      }
    } catch (e) {
      reasoningEffort = previous;
      error = Strings.current.reasoningChangeFailed(e);
      _notify();
    }
  }

  static const approvalModes = ['manual', 'smart', 'off'];

  /// Persistent `approvals.mode` of this hob's profile, the same setting as
  /// the dashboard's approval mode. It applies to every session of the hob,
  /// not only this chat, so it is sent with the profile, not as a session
  /// mutation.
  Future<void> setApprovalMode(String mode) async {
    final previous = approvalMode;
    approvalMode = mode;
    _notify();
    try {
      final res = await rpc.request('config.set', {
        'profile': _hob.name,
        'session_id': ?_sessionId,
        'key': 'approvals.mode',
        'value': mode,
      });
      final v = res is Map ? res['value'] : null;
      if (v is String && approvalModes.contains(v)) approvalMode = v;
      _notify();
    } catch (e) {
      approvalMode = previous;
      error = Strings.current.approvalModeChangeFailed(e);
      _notify();
    }
  }

  /// Reads the current mode when the session snapshot did not carry it
  /// (canonical sessions report only `yolo`). Failure keeps the chip blank.
  Future<void> _loadApprovalMode() async {
    try {
      final res = await rpc.request('config.get', {
        'profile': _hob.name,
        'key': 'approvals.mode',
      });
      final v = res is Map ? res['value'] : null;
      if (v is String && approvalModes.contains(v)) {
        approvalMode = v;
        _notify();
      }
    } catch (_) {}
  }

  // --- session model -------------------------------------------------------

  ModelChoice? get sessionModel => model == null
      ? null
      : ModelChoice(provider: modelProvider ?? '', model: model!);

  bool get needsModel =>
      model == null &&
      (modelProvider == 'openai-codex' || modelProvider == 'xai-oauth');

  /// True when this chat runs on another model than the hob's default.
  bool get modelOverridden {
    final current = sessionModel;
    final fallback = defaultModel;
    return current != null && fallback != null && !current.same(fallback);
  }

  /// Re-reads the session's model, the hob's default and the providers
  /// (`model.options` with and without the session). Failure keeps what is
  /// known.
  Future<void> loadModels() async {
    final sid = _sessionId;
    final request = ++_modelOptionsRequest;
    try {
      final results = await Future.wait([
        if (sid != null)
          rpc.requestWith('model.options', {
            'profile': _hob.name,
            'session_id': sid,
          }, timeout: const Duration(seconds: 30)),
        rpc.requestWith('model.options', {
          'profile': _hob.name,
        }, timeout: const Duration(seconds: 30)),
      ]);
      if (sid != _sessionId || request != _modelOptionsRequest) return;
      final fallbackResponse = results.last;
      final sessionResponse = sid == null ? null : results.first;
      final fallback = ModelOptions.fromJson(fallbackResponse);
      final session = sid == null
          ? null
          : ModelOptions.fromJson(sessionResponse);
      if (fallbackResponse is Map && fallbackResponse['model'] is String) {
        defaultModel = fallback.current;
      }
      final providers = session?.providers.isNotEmpty == true
          ? session!.providers
          : fallback.providers;
      if (providers.isNotEmpty) modelProviders = providers;
      final current = session?.current;
      if (_deferredModel == null &&
          sessionResponse is Map &&
          sessionResponse['model'] is String) {
        model = current?.model;
        final provider = sessionResponse['provider'];
        modelProvider = provider is String ? provider.trim() : null;
      }
      _notify();
    } catch (_) {}
  }

  /// Switches the model of this session only; the hob's profile keeps its
  /// default. Returns the server's question when the model needs an explicit
  /// confirmation (an expensive one): call again with [confirmed].
  Future<ModelSwitch> setSessionModel(
    ModelChoice choice, {
    bool confirmed = false,
  }) async {
    final sid = _sessionId;
    if (sid == null) return const ModelSwitch.failed();
    final previous = sessionModel;
    final previousProvider = modelProvider;
    try {
      final res = await _switchModel(sid, choice, confirmed);
      if (res is Map &&
          (res['confirm_required'] == true ||
              res['status'] == 'confirmation_required')) {
        final token = res['confirm'];
        if (token is String) _modelConfirmTokens[choice] = token;
        return ModelSwitch.confirm(res['confirm_message']?.toString() ?? '');
      }
      _modelConfirmTokens.remove(choice);
      _modelOptionsRequest++;
      model = choice.model;
      modelProvider = choice.provider;
      final deferred = res is Map && res['status'] == 'deferred';
      _deferredModel = deferred ? choice : null;
      error = null;
      _notify();
      if (!deferred) unawaited(loadModels());
      return deferred ? const ModelSwitch.deferred() : const ModelSwitch.done();
    } catch (e) {
      model = previous?.model;
      modelProvider = previousProvider;
      error = Strings.current.modelChangeFailed(e);
      _notify();
      return const ModelSwitch.failed();
    }
  }

  /// Puts this session back on the hob's default model. There is no
  /// "forget the session model" call, so this switches to the default.
  Future<ModelSwitch> useDefaultModel({bool confirmed = false}) async {
    final fallback = defaultModel;
    if (fallback == null) return const ModelSwitch.failed();
    return setSessionModel(fallback, confirmed: confirmed);
  }

  Future<Object?> _switchModel(
    String sid,
    ModelChoice choice,
    bool confirmed, {
    bool retried = false,
  }) async {
    if (!rpc.canonical) {
      // Legacy dispatcher: the dashboard's `/model … --session` as config.
      return rpc.request('config.set', {
        'session_id': sid,
        'key': 'model',
        'value': '${choice.model} --provider ${choice.provider} --session',
        if (confirmed) 'confirm_expensive_model': true,
      });
    }
    // Canonical: a revision-fenced `session.mutate` of the session's model;
    // an expensive model is confirmed by echoing the server's token.
    final token = confirmed ? _modelConfirmTokens[choice] : null;
    try {
      final res = await rpc.request(
        'session.mutate',
        _scoped({
          'session_id': sid,
          'request_id': uuidV4(),
          'expected_revision': _revision ?? 0,
          'operation': 'model',
          'payload': {
            'model': choice.model,
            'provider': choice.provider,
            'confirm': ?token,
          },
          'expected_generation': ?_generation,
        }),
      );
      if (res is Map && res['revision'] is num) {
        _revision = (res['revision'] as num).toInt();
      }
      return res;
    } on RpcException catch (e) {
      // Someone else edited the session meanwhile: adopt and retry once.
      final data = e.data;
      final reason = data is Map ? data['reason'] : null;
      if (retried ||
          data is! Map ||
          (reason != 'revision_conflict' && reason != 'stale_generation')) {
        rethrow;
      }
      if (data['revision'] is num) {
        _revision = (data['revision'] as num).toInt();
      }
      if (data['execution_generation'] is num) {
        _generation = (data['execution_generation'] as num).toInt();
      }
      return _switchModel(sid, choice, confirmed, retried: true);
    }
  }

  void toggleActivity(ChatMessage m) {
    m.expanded = !m.expanded;
    _notify();
  }

  // --- approvals / clarify -------------------------------------------------

  PromptOutcome? promptOutcome;

  void dismissPromptOutcome() {
    promptOutcome = null;
    _notify();
  }

  Timer? _expiry;
  bool _checkingPrompts = false;

  bool _expired(DateTime? end) => end != null && !end.isAfter(DateTime.now());

  void _scheduleExpiry() {
    _expiry?.cancel();
    final dates = [
      ?approval?.deadline,
      for (final question in clarify ?? const <ClarifyQuestion>[])
        ?question.deadline,
    ]..sort();
    if (dates.isNotEmpty && !_disposed) {
      _expiry = Timer(
        dates.first.difference(DateTime.now()),
        checkPromptExpiry,
      );
    }
  }

  /// Also called on foregrounding, when the OS may have suspended our timer.
  void checkPromptExpiry() {
    if (_disposed) return;
    final expired = [
      if (_expired(approval?.deadline)) ?_approvalPromptId,
      for (final q in clarify ?? const <ClarifyQuestion>[])
        if (_expired(q.deadline)) q.qid,
    ];
    for (final id in expired) {
      _onPromptSettled(id);
    }
    _scheduleExpiry();
    if (expired.isNotEmpty) {
      promptOutcome = PromptOutcome.expired;
      _notify();
      unawaited(_checkPrompts());
    }
  }

  Future<void> _checkPrompts() async {
    // A prompt can arrive before prompt.submit is acknowledged. Resume only
    // after submission, and only if we still own the same session.
    final submitting = _submittingTurn;
    if (submitting != null) {
      final session = _sessionId;
      await submitting.future;
      if (_sessionId != session) return;
    }
    if (_disposed ||
        !ready ||
        _checkingPrompts ||
        loadingHistory ||
        _submittingTurn != null) {
      return;
    }
    _checkingPrompts = true;
    try {
      await _reattach();
    } finally {
      _checkingPrompts = false;
    }
  }

  Future<void> _respond(
    String method,
    String id,
    int generation,
    Map<String, String> answer,
  ) async {
    final session = _sessionId;
    try {
      final result = await rpc.request(
        method,
        _scoped({
          'session_id': session,
          'execution_generation': generation,
          'prompt_id': id,
          ...answer,
        }),
      );
      if (_disposed || session != _sessionId) return;
      if (result is Map && result['status'] == 'already_resolved') {
        promptOutcome = PromptOutcome.resolved;
        _notify();
      }
    } catch (e) {
      if (_disposed || session != _sessionId) return;
      final data = e is RpcException ? e.data : null;
      if (data is Map && data['field'] == 'deadline_at') {
        promptOutcome = PromptOutcome.expired;
      } else {
        error = method == 'approval.respond'
            ? Strings.current.approvalAnswerFailed(e)
            : Strings.current.clarifyAnswerFailed(e);
      }
      _notify();
      // Re-read the authoritative requests. Never replay a decision.
      await _checkPrompts();
    }
  }

  void answerApproval(String choice) {
    if (!ready || approval == null || _expired(approval?.deadline)) {
      checkPromptExpiry();
      return;
    }
    final promptId = _approvalPromptId;
    if (promptId != null) {
      unawaited(
        _respond(
          'approval.respond',
          promptId,
          _approvalGeneration ?? _generation ?? 0,
          {'choice': choice},
        ),
      );
    }
    final answered = _approvalRequest;
    answered?.respond({'choice': choice});
    if (answered != null) _alerted.remove('request:${answered.id}');
    _approvalRequest = null;
    _approvalPromptId = null;
    approval = null;
    _scheduleExpiry();
    _notify();
  }

  void answerClarify(Map<String, String?>? answers) {
    if (!ready || clarify == null) return;
    if (clarify!.any((q) => _expired(q.deadline))) {
      checkPromptExpiry();
      return;
    }
    for (final e in _clarifyPrompts.entries) {
      unawaited(
        _respond('clarify.respond', e.key, e.value, {
          'answer': answers?[e.key] ?? '',
        }),
      );
    }
    _clarifyPrompts.clear();
    final req = _clarifyRequest;
    if (req != null) {
      _alerted.remove('request:${req.id}');
      req.respond(
        answers == null ? {} : {'answers': answers, 'outcome': 'submitted'},
      );
    }
    _clarifyRequest = null;
    clarify = null;
    _scheduleExpiry();
    _notify();
  }

  void _clearPrompts() {
    _expiry?.cancel();
    _approvalRequest = null;
    _approvalPromptId = null;
    approval = null;
    _clarifyRequest = null;
    _clarifyPrompts.clear();
    clarify = null;
  }

  /// Snapshot fields of `session.resume` / `session.create` results.
  void _adoptSnapshot(Map res) {
    _applyInfo(res['info']);
    final g = res['execution_generation'];
    if (g is num) _generation = g.toInt();
    final r = res['revision'];
    if (r is num) _revision = r.toInt();
    if (_watchOnly) return;
    if (approvalMode == null) unawaited(_loadApprovalMode());
    // The snapshot's info may describe the profile, not a session-only
    // switch (a lazy runtime): re-read the session's model on every attach.
    unawaited(loadModels());
  }

  /// Canonical `approval.request` / `clarify.request` (live event or a
  /// snapshot's pending prompt).
  void _onCanonicalPrompt(
    String type,
    Map<String, dynamic> p,
    int? generation, {
    required bool alert,
    bool fromResume = false,
  }) {
    final promptId = p['prompt_id']?.toString();
    if (promptId == null || promptId.isEmpty) return;
    final deadline = promptDeadline(p);
    if (_expired(deadline) ||
        (p['restored'] == true && type != 'clarify.request')) {
      _onPromptSettled(promptId);
      // A live event carries only an absolute deadline, so a clock that runs
      // ahead sees a fresh prompt as expired. A resume has the seconds left.
      if (!fromResume && p['restored'] != true && p['remaining_s'] == null) {
        unawaited(_checkPrompts());
      }
      return;
    }
    final kind = switch (type) {
      'approval.request' => AlertKind.approval,
      'clarify.request' => AlertKind.clarify,
      _ => null,
    };
    if (kind != null) {
      _raise(
        'prompt:$promptId',
        HobAlert(
          kind,
          kind == AlertKind.approval
              ? _approvalText(p)
              : p['question']?.toString() ?? '',
        ),
        live: alert,
      );
    }
    promptOutcome = null;
    final gen = generation ?? _generation ?? 0;
    final choices =
        (p['choices'] as List?)?.map((e) => e.toString()).toList() ?? const [];
    if (type == 'approval.request') {
      _approvalPromptId = promptId;
      _approvalGeneration = gen;
      approval = PendingApproval(
        command: p['command']?.toString() ?? '',
        description: p['description']?.toString() ?? '',
        choices: choices.isEmpty ? const ['once', 'deny'] : choices,
        deadline: deadline,
        toolName: p['tool_name']?.toString(),
      );
    } else if (type == 'clarify.request') {
      _clarifyPrompts[promptId] = gen;
      final list = [...?clarify]..removeWhere((q) => q.qid == promptId);
      list.add(
        ClarifyQuestion(
          qid: promptId,
          deadline: deadline,
          // Hermes marks server recovery. A client restart also restores
          // pending questions, even when the owner never restarted.
          restored: fromResume || p['restored'] == true,
          question: p['question']?.toString() ?? '',
          choices: choices.isEmpty ? null : choices,
          multiSelect: p['multi_select'] == true,
        ),
      );
      clarify = list;
    }
    _scheduleExpiry();
  }

  void _onPromptSettled(String promptId) {
    if (_approvalPromptId == promptId) {
      _approvalPromptId = null;
      approval = null;
    }
    if (_clarifyPrompts.remove(promptId) != null) {
      final list = [...?clarify]..removeWhere((q) => q.qid == promptId);
      clarify = list.isEmpty ? null : list;
    }
    _scheduleExpiry();
  }

  void _onServerRequest(
    ServerRequest req, {
    bool alert = true,
    bool fromResume = false,
  }) {
    if (req.sessionId == null || req.sessionId != _sessionId) return;
    final p = req.params;
    switch (req.method) {
      case 'approval':
        _raise(
          'request:${req.id}',
          HobAlert(AlertKind.approval, _approvalText(p)),
          live: alert,
        );
        _approvalRequest = req;
        approval = PendingApproval(
          command: p['command']?.toString() ?? '',
          description: p['description']?.toString() ?? '',
          choices:
              (p['choices'] as List?)?.map((e) => e.toString()).toList() ??
              const ['once', 'deny'],
          toolName: p['tool_name']?.toString(),
        );
        _notify();
      case 'clarify':
        final qs = (p['questions'] as List?) ?? const [];
        final first = qs.whereType<Map>().firstOrNull;
        _raise(
          'request:${req.id}',
          HobAlert(AlertKind.clarify, first?['question']?.toString() ?? ''),
          live: alert,
        );
        _clarifyRequest = req;
        clarify = [
          for (final q in qs.whereType<Map>())
            ClarifyQuestion(
              qid: q['qid']?.toString() ?? '',
              restored: fromResume || q['restored'] == true,
              question: q['question']?.toString() ?? '',
              choices: (q['choices'] as List?)
                  ?.map((e) => e.toString())
                  .toList(),
              multiSelect: q['multi_select'] == true,
            ),
        ];
        _notify();
      default:
        break;
    }
  }

  // --- events --------------------------------------------------------------

  ChatMessage _newAssistant() {
    final m = ChatMessage(role: ChatRole.assistant, streaming: true);
    _replyRows.add(m);
    _current = m;
    _segmentBreak = false;
    return m;
  }

  /// Tool calls go into the activity row right after the current text; a
  /// later delta then opens a fresh assistant row below it.
  ChatMessage _activityRow() {
    final last = _replyRows.isNotEmpty ? _replyRows.last : null;
    if (last != null && last.role == ChatRole.activity) return last;
    final cur = _current;
    if (cur != null) {
      cur.streaming = false;
      if (cur.text.isEmpty) _replyRows.remove(cur);
      _current = null;
    }
    final row = ChatMessage(role: ChatRole.activity);
    _replyRows.add(row);
    return row;
  }

  void _onEvent(GatewayEvent ev) {
    if (ev.sessionId == null || ev.sessionId != _sessionId) return;
    final p = ev.payload;
    final gen = ev.generation;
    // A rehydrated question can belong to a turn older than the active one.
    // Accept its settlement only for the exact generation currently shown.
    if (ev.type == 'clarify.settled') {
      final id = p['prompt_id']?.toString();
      final owner = _clarifyPrompts[id];
      if (id != null && owner != null && (gen == null || owner == gen)) {
        _onPromptSettled(id);
        _notify();
      }
      return;
    }
    if (gen != null) {
      if (_settledNoticeGeneration == (_storedId, gen) &&
          (ev.type.startsWith('message.') || ev.type.startsWith('tool.'))) {
        return;
      }
      // Generation fence: a frame from an older turn is stale.
      if (_generation != null && gen < _generation!) return;
      _generation = gen;
    }
    if (ev.type == 'session.info' && p['revision'] is num) {
      _revision = (p['revision'] as num).toInt();
    }
    switch (ev.type) {
      case 'approval.request' || 'clarify.request':
        _onCanonicalPrompt(ev.type, p, gen, alert: true);
      case 'approval.settled':
        final id = p['prompt_id']?.toString();
        if (id != null) _onPromptSettled(id);
      case 'message.start':
        final admission = ev.admissionId;
        final queued = _serverQueue.remove(admission);
        final pending = _noticeQueue.remove(admission);
        final input = p['text'];
        // A start may omit the input or carry only the generic notification
        // kind. Prefer the queue's complete, already classified source then.
        GatewayNotice? notice;
        if (!_ownTurn && !GatewayNotice.authored(p)) {
          if (p['display_kind'] == 'hidden') {
            notice = GatewayNotice.hidden;
          } else if (queued == null || p['display_kind'] != null) {
            notice = input is String && input.trim().isNotEmpty
                ? GatewayNotice.parse(input, p) ?? pending
                : pending ?? GatewayNotice.parse(queued?.text ?? '', p);
            // A generic start can omit the title already present in the queue.
            if (pending?.job != null && notice?.job == null) {
              notice = pending;
            }
          }
        }
        final turnId = p['turn_id'];
        final Object? noticeId =
            admission ?? (turnId is String ? turnId : null) ?? gen;
        if (noticeId != null) {
          final key = (_storedId, noticeId);
          if (key == _lastAutomationNotice) return;
          if (notice != null) _lastAutomationNotice = key;
        }
        _automationRunning = notice != null;
        _startedGeneration = gen;
        _turnStart ??= messages.length;
        if (admission != null && admission != _lastStartedAdmission) {
          _lastStartedAdmission = admission;
          if (queued != null && notice == null) {
            messages.add(queued);
            _ownTurn = true;
          }
        }
        final row = notice?.message();
        if (row != null) {
          if (row.foldsReply) {
            _foldedSource = row;
          } else {
            messages.add(row);
          }
        }
        phase = ChatPhase.running;
      case 'message.delta':
        final t = p['text'];
        if (t is String) {
          final m = _current ?? _newAssistant();
          if (_segmentBreak && m.text.isNotEmpty && !m.text.endsWith('\n')) {
            m.text += '\n\n';
          }
          _segmentBreak = false;
          m.text += t;
          statusText = null;
        } else {
          _segmentBreak = true;
        }
      case 'message.interim':
        final t = p['text'];
        final m = _current;
        if (m != null) {
          if (t is String && t.isNotEmpty) m.text = t;
          m.streaming = false;
          if (m.text.isEmpty) _replyRows.remove(m);
          _current = null;
        } else if (t is String &&
            t.isNotEmpty &&
            p['already_streamed'] != true) {
          _replyRows.add(ChatMessage(role: ChatRole.assistant, text: t));
        }
      case 'tool.generating':
        statusText = Strings.current.preparingTool(p['name']?.toString());
      case 'tool.start':
        final row = _activityRow();
        row.tools.add(
          ToolActivity(
            id: p['tool_id']?.toString() ?? '${row.tools.length}',
            name: p['name']?.toString() ?? 'tool',
            preview: (p['preview'] ?? p['context'])?.toString(),
          ),
        );
        statusText = p['name']?.toString();
      case 'tool.progress':
        final tool = _findTool(p['tool_id']?.toString());
        if (tool != null) {
          tool.progress = p['message']?.toString() ?? p['progress']?.toString();
        }
      case 'tool.complete':
        final tool = _findTool(p['tool_id']?.toString());
        if (tool != null) {
          tool.state = p['error'] != null ? ToolState.failed : ToolState.done;
          tool.summary = p['summary']?.toString();
          tool.durationS = (p['duration_s'] as num?)?.toDouble();
          tool.progress = null;
        }
        statusText = null;
      case 'status.update':
        final t = p['text']?.toString();
        statusText = (t == null || t.isEmpty) ? null : t;
      case 'thinking.delta':
        final t = p['text']?.toString();
        if (t != null && t.trim().isNotEmpty) statusText = t.trim();
      case 'session.info':
        _adoptQueue(p['pending']);
        _applyInfo(p);
      case 'message.complete':
        // A complete without a running turn is a replay (or a turn this
        // chat never saw start): render it, but don't alert.
        final live = phase == ChatPhase.running;
        final privateReply = _foldedSource?.system != null;
        final completedGeneration = gen ?? _startedGeneration;
        if (_automationRunning && completedGeneration != null) {
          _settledNoticeGeneration = (_storedId, completedGeneration);
        }
        _automationRunning = false;
        _completeTurn(p);
        final own = _ownTurn;
        _ownTurn = false;
        if (live && !privateReply && p['status'] != 'interrupted') {
          final reply = _lastAssistantText();
          final key = gen != null ? 'turn:$gen' : null;
          final check = externalTurn;
          final stored = _storedId;
          if (own || check == null || stored == null) {
            _alertReply(reply, key: key);
          } else {
            unawaited(_checkExternalTurn(check, stored, reply, key));
          }
        }
        _drainLegacyQueue();
      case 'request.cancel':
        final id = p['id'];
        if (_approvalRequest?.id == id) {
          _approvalRequest = null;
          approval = null;
        }
        if (_clarifyRequest?.id == id) {
          _clarifyRequest = null;
          clarify = null;
        }
      case 'approval.cancelled':
        _approvalRequest = null;
        approval = null;
      case 'error':
        final msg = p['message']?.toString() ?? Strings.current.unknownError;
        messages.add(ChatMessage(role: ChatRole.error, text: msg));
        if (phase == ChatPhase.running) {
          _discardUnconfirmedTurn();
          _finishTurn();
        }
      case 'notice':
        final t = (p['text'] ?? p['message'])?.toString();
        if (t != null && t.isNotEmpty) {
          messages.add(ChatMessage(role: ChatRole.notice, text: t));
        }
      default:
        return; // ignore without repaint
    }
    _notify();
  }

  ToolActivity? _findTool(String? id) {
    for (final m in _replyRows.reversed) {
      for (final t in m.tools) {
        if (t.id == id) return t;
      }
    }
    return null;
  }

  void _completeTurn(Map<String, dynamic> p) {
    final status = p['status']?.toString() ?? 'complete';
    final finalText = (p['text'] as String?)?.isNotEmpty == true
        ? p['text'] as String
        : (p['rendered'] as String? ?? '');
    final m = _current;
    if (finalText.isNotEmpty) {
      final last = _replyRows.isNotEmpty ? _replyRows.last : null;
      // An already-sealed interim row with the same text: don't duplicate it.
      if (m == null &&
          last?.role == ChatRole.assistant &&
          last!.text == finalText) {
        // keep
      } else {
        (m ?? _newAssistant()).text = finalText;
      }
    }
    final receipt = p['persisted_turn'];
    if (receipt is Map && receipt['complete'] == true) {
      final userId = receipt['user_row_id'];
      final assistantId = receipt['final_assistant_row_id'];
      final start = _turnStart;
      if (_ownTurn &&
          start != null &&
          start < messages.length &&
          messages[start].role == ChatRole.user &&
          userId is int &&
          userId > 0) {
        messages[start].rowId = userId;
      }
      if (_current != null && assistantId is int && assistantId > 0) {
        _current!.rowId = assistantId;
      }
    }
    if (status == 'interrupted') {
      final target = _current ?? m;
      if (target != null) {
        target.interrupted = true;
      } else {
        messages.add(
          ChatMessage(
            role: ChatRole.notice,
            text: Strings.current.interruptedNotice,
          ),
        );
      }
    } else if (status == 'error') {
      final err = p['error'];
      final msg = err is Map
          ? (err['message'] ?? err.toString())
          : (err ?? Strings.current.replyFailed);
      messages.add(ChatMessage(role: ChatRole.error, text: msg.toString()));
    }
    _finishFoldedReply(success: status == 'complete');
    final w = p['warning'];
    if (w is String && w.trim().isNotEmpty) {
      messages.add(ChatMessage(role: ChatRole.notice, text: w.trim()));
    }
    if (status == 'error') _discardUnconfirmedTurn();
    _finishTurn();
    _turnStart = null;
    if (status != 'error') _saveHistory();
    onTurnSettled?.call(_hob);
    if (_deferredModel != null) {
      _deferredModel = null;
      unawaited(loadModels());
    }
  }

  void _finishFoldedReply({required bool success}) {
    final source = _foldedSource;
    _foldedSource = null;
    final start = _turnStart;
    if (source == null || start == null || start > messages.length) return;
    final private = source.system != null;
    final parts = private ? _privateReply : messages.skip(start);
    // Keep interrupted and failed public replies visible beside the job.
    if (private ||
        (success &&
            parts.every(
              (m) =>
                  m.role == ChatRole.assistant || m.role == ChatRole.activity,
            ))) {
      for (final m in parts) {
        source.appendReply(m.text);
        for (final tool in m.tools) {
          if (tool.state == ToolState.running) tool.state = ToolState.done;
          source.replyTools.add(tool);
        }
      }
      if (private) {
        _privateReply.clear();
      } else {
        messages.removeRange(start, messages.length);
      }
    }
    messages.insert(start, source);
  }

  // --- alerts --------------------------------------------------------------

  static String _approvalText(Map p) {
    // Notification previews may include a description, never the command.
    return p['description']?.toString().trim() ?? '';
  }

  String _lastAssistantText() {
    for (final m in messages.reversed) {
      if (m.scheduledJob != null) return m.displayedText;
      if (m.role == ChatRole.user) break;
      if (m.role == ChatRole.assistant && m.text.trim().isNotEmpty) {
        return m.text;
      }
    }
    return '';
  }

  /// Alerts a reply that nobody in this chat asked for, unless it answers
  /// another Hob. When the check fails, the alert goes out as usual.
  Future<void> _checkExternalTurn(
    Future<ExternalTurn> Function(Hob hob, String storedId) check,
    String stored,
    String reply,
    String? key,
  ) async {
    final tail = messages.lastOrNull;
    final generation = _generation;
    var scheduled = false;
    try {
      final origin = await check(_hob, stored);
      scheduled = origin == ExternalTurn.scheduled;
      if (origin == ExternalTurn.hob) return;
      // Some gateways stream only the assistant text for a Bot Chat delivery.
      // Let the server restore the turn boundary instead of guessing by time
      // or text. Never replace a newer turn or a pending local submission.
      if (scheduled &&
          !_disposed &&
          !_watchOnly &&
          _storedId == stored &&
          _generation == generation &&
          phase == ChatPhase.idle &&
          identical(tail, messages.lastOrNull) &&
          tail?.scheduledJob == null &&
          tail?.role != ChatRole.error &&
          !queueMode &&
          _submittingTurn == null) {
        await reload();
      }
    } catch (_) {}
    if (!_disposed) _alertReply(reply, key: key, scheduled: scheduled);
  }

  void _alertReply(
    String text, {
    required String? key,
    bool scheduled = false,
  }) {
    _raise(
      key ?? 'turn:${DateTime.now().microsecondsSinceEpoch}',
      HobAlert(scheduled ? AlertKind.scheduledReply : AlertKind.reply, text),
      live: true,
    );
  }

  /// Alerts once per [key]. A snapshot ([live] false) only marks the key as
  /// known, so the same prompt arriving live later stays quiet too.
  void _raise(String key, HobAlert alert, {required bool live}) {
    if (!_alerted.add(key) || !live || _disposed) return;
    onAlert?.call(_hob, HobAlert(alert.kind, alert.text, id: key));
  }

  /// The pending approval's id, as its alert carried it.
  String? get approvalRef {
    final prompt = _approvalPromptId;
    if (prompt != null) return 'prompt:$prompt';
    final req = _approvalRequest;
    return req == null ? null : 'request:${req.id}';
  }

  /// Answers the approval [ref] names, if it is still the one waiting: a
  /// button on an old notification never answers a newer request.
  bool answerApprovalFor(String ref, String choice) {
    if (!ready ||
        approval == null ||
        approvalRef != ref ||
        _expired(approval?.deadline)) {
      return false;
    }
    if (choice != 'deny' && !(approval?.choices.contains(choice) ?? false)) {
      return false;
    }
    answerApproval(choice);
    return true;
  }

  void _finishTurn() {
    final m = _current;
    if (m != null) {
      m.streaming = false;
      if (m.text.isEmpty) messages.remove(m);
    }
    for (final msg in messages) {
      msg.streaming = false;
      for (final t in msg.tools) {
        if (t.state == ToolState.running) t.state = ToolState.done;
      }
    }
    _current = null;
    _clearPrompts();
    _forgetRequestAlerts();
    statusText = null;
    phase = ChatPhase.idle;
    _startedGeneration = null;
    _directSubmissionId = null;
    // A watcher keeps only the tail: nobody reads its transcript.
    if (_watchOnly && messages.length > 4) {
      messages.removeRange(0, messages.length - 4);
    }
  }

  void _saveHistory() {
    if (_watchOnly || _disposed || showingSavedHistory || saveHistory == null) {
      return;
    }
    unawaited(
      saveHistory!(messages.where((m) => !_failedMessages.contains(m))),
    );
  }

  void _discardUnconfirmedTurn() {
    _finishFoldedReply(success: false);
    final start = _turnStart;
    if (start != null) _failedMessages.addAll(messages.skip(start));
    _turnStart = null;
  }

  void _failTurn(String msg) {
    _discardUnconfirmedTurn();
    messages.add(ChatMessage(role: ChatRole.error, text: msg));
    _finishTurn();
    _notify();
  }

  void _applyInfo(Object? info) {
    if (info is! Map) return;
    final m = info['model'];
    // A pending (deferred) switch wins over the model of the running turn.
    if (m is String && _deferredModel == null) {
      model = m.isEmpty ? null : m;
      final p = info['provider'];
      modelProvider = p is String ? p : null;
    }
    final r = info['reasoning_effort'];
    if (r is String && r.isNotEmpty) reasoningEffort = r;
    final a = info['approval_mode'];
    if (a is String && approvalModes.contains(a)) approvalMode = a;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _expiry?.cancel();
    _disposed = true;
    promptHistory.dispose();
    _eventSub.cancel();
    _requestSub.cancel();
    _reconnectSub.cancel();
    _statusSub.cancel();
    // The Bot Chat is a forever-chat: never close it, just detach (the server
    // reaps the idle runtime after its grace period).
    super.dispose();
  }
}

class _FollowUpSubmission {
  const _FollowUpSubmission(
    this.session,
    this.text,
    this.attachments,
    this.quote,
    this.id,
    this.turn,
  );

  final String? session;
  final String text;
  final List<ChatAttachment> attachments;
  final MessageQuote? quote;
  final String id;
  final PreparedTurn turn;
}

/// Outcome of a session model switch.
class ModelSwitch {
  const ModelSwitch.done() : ok = true, deferred = false, question = null;
  const ModelSwitch.deferred() : ok = true, deferred = true, question = null;
  const ModelSwitch.failed() : ok = false, deferred = false, question = null;

  /// The server wants the switch confirmed ([question] may be empty).
  const ModelSwitch.confirm(String this.question)
    : ok = false,
      deferred = false;

  final bool ok;

  /// Applies after the running turn.
  final bool deferred;
  final String? question;
}

extension _Let<T> on T {
  T let(void Function(T) f) {
    f(this);
    return this;
  }
}
