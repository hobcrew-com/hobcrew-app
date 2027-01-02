import 'dart:convert';

import '../l10n/strings.dart';
import 'attachments.dart';
import 'hermes_rpc.dart' show uuidV4;

/// Summary of a session row as `profiles.list {include_sessions: true}` reports it.
class SessionSummary {
  SessionSummary({
    required this.id,
    this.resolvedId,
    this.preview = '',
    this.lastActive,
    this.messageCount = 0,
  });

  final String id;

  /// Live tip after context compression; resume this one.
  final String? resolvedId;
  final String preview;
  final DateTime? lastActive;
  final int messageCount;

  String get resumeId =>
      (resolvedId != null && resolvedId!.isNotEmpty) ? resolvedId! : id;

  static SessionSummary? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    return SessionSummary(
      id: id,
      resolvedId: j['resolved_id']?.toString(),
      preview: (j['preview']?.toString() ?? '').trim(),
      lastActive: epochToDate(j['last_active']),
      messageCount: (j['message_count'] as num?)?.toInt() ?? 0,
    );
  }
}

DateTime? epochToDate(Object? v) {
  if (v is! num || v <= 0) return null;
  // Hermes stores Unix seconds (float); tolerate milliseconds too.
  final ms = v > 1e12 ? v.toInt() : (v * 1000).toInt();
  return DateTime.fromMillisecondsSinceEpoch(ms);
}

/// A Hermes profile — each profile is an independent agent ("hob").
///
/// Bot Mode appearance lives in `profile.yaml` under `ui_meta['hermes-bots']`
/// (`title`, `sectionId`/`sectionName`, `color`, `shape`, `pinned`, `hidden`).
class Hob {
  Hob({
    required this.name,
    required this.displayName,
    this.description = '',
    this.model,
    this.provider,
    this.isDefault = false,
    this.sectionId,
    this.sectionName,
    this.color,
    this.shape,
    this.pinned = false,
    this.hidden = false,
    this.canonical,
    this.lastSession,
    this.workerActiveAt,
    this.meta = const {},
    this.metaRevision,
    this.roleTitle = '',
    this.profileDisplayName = '',
    this.previousNames = const [],
  });

  final String name;
  final String displayName;
  final String description;
  final String? model;
  final String? provider;
  final bool isDefault;
  final String? sectionId;
  final String? sectionName;
  final String? color;
  final String? shape;
  final bool pinned;
  final bool hidden;

  /// The hob's forever-chat: the session titled "Bot Chat" on its profile.
  final SessionSummary? canonical;
  final SessionSummary? lastSession;

  /// Heartbeat of the newest background worker (cron/kanban) session.
  final DateTime? workerActiveAt;

  /// Raw `ui_meta['hermes-bots']`. A write replaces the whole block, so edits
  /// send this map back with the changed keys.
  final Map<String, dynamic> meta;

  /// `ui_meta_revisions['hermes-bots']`: compare-and-swap guard for writes.
  /// Null when the server did not send revisions.
  final int? metaRevision;

  /// The profile's `title` (its role) as `profiles.list` reports it.
  final String roleTitle;

  /// The core profile display name (`hermes profile rename`).
  final String profileDisplayName;

  /// Names the profile had before a rename; old @handles still resolve.
  final List<String> previousNames;

  static const metaKey = 'hermes-bots';
  static const canonicalTitle = 'Bot Chat';

  factory Hob.fromJson(Map<String, dynamic> j) {
    String str(Object? v) => (v is String) ? v.trim() : '';
    final uiMeta = j['ui_meta'];
    final meta = (uiMeta is Map && uiMeta['hermes-bots'] is Map)
        ? Map<String, dynamic>.from(uiMeta['hermes-bots'] as Map)
        : const <String, dynamic>{};
    final name = str(j['name']);
    final display = [
      str(meta['title']),
      str(j['display_name']),
      str(j['bot_title']),
      name,
    ].firstWhere((s) => s.isNotEmpty, orElse: () => name);
    final worker = j['worker_session'];
    final model = str(j['model']);
    final revisions = j['ui_meta_revisions'];
    final revision = revisions is Map ? revisions[metaKey] : null;
    return Hob(
      name: name,
      displayName: display,
      description: str(j['description']).isNotEmpty
          ? str(j['description'])
          : str(meta['description']),
      model: model.isEmpty ? null : model,
      provider: str(j['provider']).isEmpty ? null : str(j['provider']),
      isDefault: j['is_default'] == true,
      sectionId: str(meta['sectionId']).isEmpty ? null : str(meta['sectionId']),
      sectionName: str(meta['sectionName']).isEmpty
          ? null
          : str(meta['sectionName']),
      color: str(meta['color']).isEmpty ? null : str(meta['color']),
      shape: str(meta['shape']).isEmpty ? null : str(meta['shape']),
      pinned: meta['pinned'] == true,
      hidden: meta['hidden'] == true,
      canonical: SessionSummary.fromJson(j['canonical_session']),
      lastSession: SessionSummary.fromJson(j['last_session']),
      workerActiveAt: worker is Map ? epochToDate(worker['last_active']) : null,
      meta: meta,
      metaRevision: revision is int ? revision : null,
      roleTitle: str(j['title']).isNotEmpty
          ? str(j['title'])
          : str(j['bot_title']),
      profileDisplayName: str(j['display_name']),
      previousNames: [
        for (final n
            in (j['previous_names'] is List
                ? j['previous_names'] as List
                : const []))
          if (n is String && n.trim().isNotEmpty) n.trim(),
      ],
    );
  }

  /// This hob as it reads once [meta] replaced its `hermes-bots` block: what
  /// the roster shows before the server confirms a write.
  Hob withMeta(Map<String, dynamic> meta) {
    String? str(Object? v) =>
        v is String && v.trim().isNotEmpty ? v.trim() : null;
    return Hob(
      name: name,
      displayName: displayName,
      description: description,
      model: model,
      provider: provider,
      isDefault: isDefault,
      sectionId: str(meta['sectionId']),
      sectionName: str(meta['sectionName']),
      color: str(meta['color']),
      shape: str(meta['shape']),
      pinned: meta['pinned'] == true,
      hidden: meta['hidden'] == true,
      canonical: canonical,
      lastSession: lastSession,
      workerActiveAt: workerActiveAt,
      meta: meta,
      metaRevision: metaRevision,
    );
  }

  /// The title the user typed for this hob; empty when the name stands in.
  String get customTitle {
    final t = meta['title'];
    return t is String ? t.trim() : '';
  }

  /// What the roster row shows: the Bot Chat's latest message.
  String get preview {
    final text = canonical?.preview ?? '';
    // Hermes may retain the silence marker in the stored conversation.
    return text.trim() == '[SILENT]' ? '' : text;
  }

  DateTime? get lastActive {
    final a = canonical?.lastActive;
    final w = workerActiveAt;
    if (a == null) return w;
    if (w == null) return a;
    return a.isAfter(w) ? a : w;
  }

  /// A worker heartbeat within two minutes means the hob is busy right now.
  bool get workingNow {
    final w = workerActiveAt;
    return w != null &&
        DateTime.now().difference(w) < const Duration(minutes: 2);
  }

  String get initials {
    final parts = displayName
        .split(RegExp(r'[\s_\-]+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }
}

/// One model provider of `model.options` with the models it offers.
class ModelProvider {
  ModelProvider({
    required this.slug,
    this.name = '',
    this.models = const [],
    this.authenticated = true,
  });

  final String slug;
  final String name;
  final List<String> models;

  /// False when the server has no credentials for it (`authenticated:false`):
  /// a session can't run on it, though a profile may still name it.
  final bool authenticated;

  String get label => name.isEmpty || name == slug ? slug : '$name ($slug)';

  static ModelProvider? fromJson(Object? j) {
    if (j is! Map) return null;
    final slug = j['slug']?.toString().trim() ?? '';
    if (slug.isEmpty) return null;
    final models = <String>[];
    for (final m in (j['models'] as List? ?? const [])) {
      final id = m is Map
          ? (m['id'] ?? m['name'])?.toString() ?? ''
          : m?.toString() ?? '';
      if (id.isNotEmpty && !models.contains(id)) models.add(id);
    }
    return ModelProvider(
      slug: slug,
      name: j['name']?.toString().trim() ?? '',
      models: models,
      authenticated: j['authenticated'] != false,
    );
  }
}

/// A model on a provider, as `model.options` and the model switches name it.
class ModelChoice {
  const ModelChoice({required this.provider, required this.model});

  final String provider;
  final String model;

  /// Short label for chips: the model id without a vendor prefix
  /// ("anthropic/claude-opus-5.5" -> "claude-opus-5.5").
  String get shortLabel => model.contains('/') ? model.split('/').last : model;

  bool same(ModelChoice? o) =>
      o != null &&
      o.model == model &&
      (o.provider.isEmpty || provider.isEmpty || o.provider == provider);

  @override
  bool operator ==(Object other) =>
      other is ModelChoice &&
      other.provider == provider &&
      other.model == model;

  @override
  int get hashCode => Object.hash(provider, model);

  @override
  String toString() => provider.isEmpty ? model : '$provider:$model';
}

/// `model.options` result: the providers with their models, and the model in
/// effect. With a `session_id` that is the session's model (including a
/// session-only switch); with only a `profile` it is the profile's default.
class ModelOptions {
  const ModelOptions({this.providers = const [], this.current});

  final List<ModelProvider> providers;
  final ModelChoice? current;

  static ModelOptions fromJson(Object? j) {
    if (j is! Map) return const ModelOptions();
    final model = j['model']?.toString().trim() ?? '';
    return ModelOptions(
      providers: (j['providers'] as List? ?? const [])
          .map(ModelProvider.fromJson)
          .nonNulls
          .toList(),
      current: model.isEmpty
          ? null
          : ModelChoice(
              provider: j['provider']?.toString().trim() ?? '',
              model: model,
            ),
    );
  }
}

/// What `profiles.describe` reports beyond the roster: the model the profile
/// runs on and its SOUL.md. An empty provider and model mean the profile
/// inherits the model of the launch profile.
class HobSetup {
  const HobSetup({this.provider = '', this.model = '', this.soul = ''});

  final String provider;
  final String model;

  /// The profile's SOUL.md: its persona and standing instructions.
  final String soul;
}

enum ChatRole { user, assistant, activity, notice, error }

/// Kinds of turns the gateway hands a Hob in the user's place.
enum SystemTurnKind {
  /// Another Hob wrote (its `message_agent` tool): "Message from 🤖 …".
  agentMessage,

  /// A background subagent the Hob dispatched is done.
  delegationDone,
  delegationBatch,
  delegationFailed,

  /// A background process the Hob started has ended.
  processDone,
}

/// A user turn the gateway wrote rather than the user: a message from
/// another Hob, or a note that background work finished. The dashboard
/// marks these rows with `display_kind` (`internal_notification`,
/// `async_delegation_complete`, `process_complete`) and shows them as
/// quiet, folded lines; their text is recognised as well, for history rows
/// that come without the mark.
class SystemTurn {
  const SystemTurn({
    required this.kind,
    this.sender,
    this.handle,
    this.summary = '',
  });

  final SystemTurnKind kind;

  /// For [SystemTurnKind.agentMessage]: the writer's name and profile.
  final String? sender;
  final String? handle;

  /// One line saying what it is about: the dashboard's `display_text`, the
  /// subagent's goal or the process's command.
  final String summary;

  static final _fromHob = RegExp(
    r'^Message from 🤖\s*(.+?)\s*\(@([^)\s]+)\):\s*',
  );
  static final _fromHobLoose = RegExp(r'^Message from 🤖\s*([^:\n]+):\s*');
  static final _fromAgent = RegExp(r"^Message from agent '([^']+)':\s*");
  static final _delegation = RegExp(r'^\[ASYNC DELEGATION COMPLETE\b');
  static bool isDelegation(String text) =>
      _delegation.hasMatch(text.trimLeft());

  static final _batch = RegExp(r'^\[ASYNC DELEGATION BATCH COMPLETE\b');
  static final _failure = RegExp(r'^\[ASYNC DELEGATION TASK FAILED\b');
  static final _task = RegExp(r'^Task:[ \t]*(.+)$', multiLine: true);
  static final _process = RegExp(
    r'^\[IMPORTANT: (?:Background process\b|\d+ background processes completed\b)',
  );
  static final _goal = RegExp(r'^Original goal:\s*(.+)$', multiLine: true);
  static final _command = RegExp(r'^Command:\s*(.+)$', multiLine: true);

  static ({SystemTurn turn, String body}) _completedProcess(
    String body,
    String summary,
  ) => (
    turn: SystemTurn(
      kind: SystemTurnKind.processDone,
      summary: _command.firstMatch(body)?.group(1)?.trim() ?? summary,
    ),
    body: body,
  );

  /// What [text] is, with the body to show, or null for the user's own
  /// words. [kind] and [meta] are the row's `display_kind` and
  /// `display_metadata` when the server sends them.
  static ({SystemTurn turn, String body})? parse(
    String text, {
    String? kind,
    Object? meta,
  }) {
    final t = text.trim();
    // A scheduled job's output carries the same `internal_notification`
    // mark as a message from another Hob, but it is this Hob's own job:
    // it has its own card (see [ScheduledOutput]).
    if (ScheduledOutput.jobOf(t) != null) return null;
    final display = meta is Map ? meta['display_text']?.toString() : null;
    var m = _fromHob.firstMatch(t);
    if (m != null) {
      return (
        turn: SystemTurn(
          kind: SystemTurnKind.agentMessage,
          sender: m.group(1)!.trim(),
          handle: m.group(2),
          summary: display ?? '',
        ),
        body: t.substring(m.end).trim(),
      );
    }
    m = _fromAgent.firstMatch(t) ?? _fromHobLoose.firstMatch(t);
    if (m != null) {
      final who = m.group(1)!.trim();
      return (
        turn: SystemTurn(
          kind: SystemTurnKind.agentMessage,
          sender: who,
          handle: _fromAgent.hasMatch(t) ? who : null,
          summary: display ?? '',
        ),
        body: t.substring(m.end).trim(),
      );
    }
    if (_failure.hasMatch(t) || _batch.hasMatch(t)) {
      final failed = _failure.hasMatch(t);
      return (
        turn: SystemTurn(
          kind: failed
              ? SystemTurnKind.delegationFailed
              : SystemTurnKind.delegationBatch,
          summary: failed ? _task.firstMatch(t)?.group(1)?.trim() ?? '' : '',
        ),
        body: t,
      );
    }
    if (kind == 'async_delegation_complete' || isDelegation(t)) {
      return (
        turn: SystemTurn(
          kind: SystemTurnKind.delegationDone,
          summary: _goal.firstMatch(t)?.group(1)?.trim() ?? display ?? '',
        ),
        body: t,
      );
    }
    if (kind == 'process_complete' || _process.hasMatch(t)) {
      return _completedProcess(t, display ?? '');
    }
    if (kind == 'internal_notification') {
      return (
        turn: SystemTurn(
          kind: SystemTurnKind.agentMessage,
          summary: display ?? '',
        ),
        body: t,
      );
    }
    return null;
  }

  /// The row's heading: "Message from CTO", "Background task done", …
  /// [name] is the writer as the roster names it, when known.
  String title(Strings s, {String? name}) => switch (kind) {
    SystemTurnKind.agentMessage => s.messageFromHob(name ?? sender),
    SystemTurnKind.delegationDone => s.delegationDone,
    SystemTurnKind.delegationBatch => s.delegationBatch,
    SystemTurnKind.delegationFailed => s.delegationFailed,
    SystemTurnKind.processDone => s.processDone,
  };
}

/// A gateway-authored input. A null result means an ordinary human prompt.
/// Keep hidden receipts distinct from human text even when the start event
/// carries no body and the only copy came from the queue.
class GatewayNotice {
  const GatewayNotice._(this.body, {this.job, this.system});
  static const hidden = GatewayNotice._('');
  final String body;
  final String? job;
  final SystemTurn? system;

  static bool authored(Map fields) {
    final meta = fields['display_metadata'];
    return meta is Map && meta['presentation'] == 'user';
  }

  static GatewayNotice? parse(String text, [Map fields = const {}]) {
    final kind = fields['display_kind']?.toString();
    if (kind == 'hidden') return hidden;
    if (authored(fields)) return null;
    final scheduled = ScheduledOutput.parse(text);
    if (scheduled != null) {
      return GatewayNotice._(scheduled.output, job: scheduled.job);
    }
    // A receipt without output or a truncated cron header has no public body.
    if (ScheduledOutput.jobOf(text) != null) return hidden;
    final meta = fields['display_metadata'];
    final display =
        (meta is Map ? meta['display_text'] : null) ?? fields['display_text'];
    // Hermes 1.1.3 projects the report into text and the title into
    // display_metadata. The queue may carry the presentation without a kind.
    if (kind == 'internal_notification' ||
        (kind == null && meta is Map && meta['presentation'] == 'notice')) {
      final job = ScheduledOutput.displayJob(display);
      if (job != null) {
        final output = text.trim();
        if (output.isEmpty || output == display) return hidden;
        return GatewayNotice._(output, job: job);
      }
    }
    final body = text.trim().isEmpty && display is String
        ? display.trim()
        : text;
    final notice = SystemTurn.parse(
      body,
      kind: kind,
      meta: {'display_text': display},
    );
    if (notice == null) {
      // A newer producer may use a header this client has never seen.
      if (fields['automation'] == true ||
          (meta is Map && meta['presentation'] == 'notice')) {
        return hidden;
      }
      return null;
    }
    if (body.trim().isEmpty) return hidden;
    return GatewayNotice._(notice.body, system: notice.turn);
  }

  ChatMessage? message({DateTime? time}) => this == hidden
      ? null
      : (ChatMessage(role: ChatRole.user, text: body, time: time)
          ..scheduledJob = job
          ..system = system);

  static String? preview(String text, Strings strings) {
    final job = ScheduledOutput.jobOf(text);
    if (job != null) return strings.scheduledRunPrompt(job);
    final notice = parse(text);
    final turn = notice?.system;
    if (turn == null) return null;
    final title = turn.title(strings);
    if (turn.kind == SystemTurnKind.agentMessage && notice!.body.isNotEmpty) {
      return '$title: ${notice.body}';
    }
    return title;
  }
}

/// A scheduled job's output that the gateway hands to the Hob whose chat
/// the job delivers to, as a user turn headed like
///
///     [Cronjob "Morning briefing" output — scheduled job, not the user. …]
///
/// followed by the output itself.
class ScheduledOutput {
  ScheduledOutput._();

  static final _displayTitle = RegExp(r'^Cronjob "([^\r\n]*)" output$');

  /// Only for a server notice, never infer a job from a user's plain text.
  static String? displayJob(Object? title) {
    if (title is! String) return null;
    final raw = _displayTitle.firstMatch(title.trim())?.group(1);
    return raw == null ? null : _name(raw);
  }

  static final _header = RegExp(r'^\s*\[Cronjob "(.*?)" output\b[^\n]*\]\s*');

  // Manual runs report status to the invoking chat. The actual delivery
  // is separate, except when Hermes includes a local output excerpt.
  static final _manualGoal = RegExp(
    r"^Original goal: Manual run of cron job '(.+)' \([^)\r\n]+\)",
    multiLine: true,
  );
  static final _cronRole = RegExp(r'^Role: cron_run\b', multiLine: true);
  static final _excerpt = RegExp(r'^--- JOB OUTPUT ---\r?\n', multiLine: true);

  static String? manualJob(String text) {
    if (!SystemTurn.isDelegation(text)) return null;
    final name = _manualGoal.firstMatch(text)?.group(1);
    if (name != null) return _name(name);
    return _cronRole.hasMatch(text) ? Strings.current.jobFallback : null;
  }

  /// The job's name and its output, or null for anything else.
  static ({String job, String output})? parse(String text) {
    final job = manualJob(text);
    if (job != null) {
      final marker = _excerpt.firstMatch(text);
      if (marker == null) return null;
      return (job: job, output: text.substring(marker.end).trim());
    }
    final m = _header.firstMatch(text);
    if (m == null) return null;
    return (job: _name(m.group(1)!), output: text.substring(m.end).trim());
  }

  static final _start = RegExp(r'^\s*\[Cronjob "([^"]*)');

  /// The job's name from the start of such a turn, which may be cut short
  /// (a session preview), or null.
  static String? jobOf(String text) {
    final raw = _start.firstMatch(text)?.group(1);
    return raw == null ? manualJob(text) : _name(raw);
  }

  static String _name(String raw) {
    final name = CronJob.displayName(raw.trim()).trim();
    return name.isEmpty || name.startsWith('[bot:')
        ? Strings.current.jobFallback
        : name;
  }
}

enum ToolState { running, done, failed }

class ToolActivity {
  ToolActivity({
    required this.id,
    required this.name,
    this.preview,
    this.state = ToolState.running,
  });

  final String id;
  final String name;
  String? preview;
  String? summary;
  String? progress;
  double? durationS;
  ToolState state;
}

/// A renderer id works immediately, even before Hermes assigns a durable row.
class MessageQuote {
  const MessageQuote._(this.author, this.excerpt, this.messageId, this.rowId);
  final ChatRole author;
  final String excerpt;
  final String? messageId;
  final int? rowId;

  static MessageQuote? fromJson(Object? value) {
    if (value is! Map) return null;
    final author = switch (value['author']) {
      'user' => ChatRole.user,
      'assistant' => ChatRole.assistant,
      _ => null,
    };
    final text = value['excerpt'];
    final id = value['message_id'];
    final row = value['row_id'];
    final messageId = id is String && id.isNotEmpty && id.length <= 256
        ? id
        : null;
    final rowId = row is int && row > 0 ? row : null;
    if (author == null ||
        text is! String ||
        text.trim().isEmpty ||
        (messageId == null && rowId == null)) {
      return null;
    }
    return MessageQuote._(
      author,
      String.fromCharCodes(text.trim().runes.take(2000)),
      messageId,
      rowId,
    );
  }

  Map<String, dynamic> toJson() => {
    'author': author.name,
    'excerpt': excerpt,
    'message_id': ?messageId,
    'row_id': ?rowId,
  };

  bool matches(ChatMessage message) =>
      author == message.role &&
      (rowId != null && message.rowId != null
          ? rowId == message.rowId
          : messageId == message.messageId);
}

/// The gateway sends epoch seconds on live events and the owner's actual
/// remaining time on reconnect. A snapshot never starts a fresh timeout.
DateTime? promptDeadline(Map data, {DateTime? now}) {
  final left = data['remaining_s'];
  final end = data['deadline_at'];
  final current = now ?? DateTime.now();
  if (left == null && end == null) return null;
  final seconds = left ?? end;
  if (seconds is! num ||
      !seconds.isFinite ||
      seconds < 0 ||
      seconds > 8640000000000) {
    return current;
  }
  final ms = (seconds * 1000).floor();
  if (left != null && ms > 8640000000000000 - current.millisecondsSinceEpoch) {
    return current;
  }
  return left != null
      ? current.add(Duration(milliseconds: ms))
      : DateTime.fromMillisecondsSinceEpoch(ms);
}

/// One row of the transcript. `activity` rows group consecutive tool calls
/// into the single collapsible line the dashboard shows between replies.
class ChatMessage {
  ChatMessage({
    required this.role,
    this.text = '',
    this.streaming = false,
    this.rowId,
    this.quote,
    String? messageId,
    DateTime? time,
  }) : _id = messageId,
       time = time ?? DateTime.now();

  String? _id;
  String get messageId => _id ??= uuidV4();
  int? rowId;
  final MessageQuote? quote;

  // Preserve explicit human authorship when reading older wire formats offline.
  bool authored = false;

  bool get foldsReply =>
      scheduledJob != null || system?.kind == SystemTurnKind.agentMessage;

  bool get canQuote =>
      !streaming &&
      system == null &&
      scheduledJob == null &&
      (role == ChatRole.user || role == ChatRole.assistant) &&
      text.trim().isNotEmpty;

  MessageQuote asQuote() {
    final line = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    final excerpt = line.runes.length > 240
        ? '${String.fromCharCodes(line.runes.take(239))}…'
        : line;
    return MessageQuote._(role, excerpt, messageId, rowId);
  }

  final ChatRole role;
  String text;
  bool streaming;
  DateTime time;
  final List<ToolActivity> tools = [];

  /// For a user row that is a scheduled job's output handed to the Hob
  /// (see [ScheduledOutput]): the job's name. [text] is then the output.
  String? scheduledJob;

  /// For a user row the gateway wrote, not the user (see [SystemTurn]):
  /// what it is. [text] is then its body.
  SystemTurn? system;

  /// The Hob's response to a scheduled output or another Hob. Keep the
  /// original in [text] so it stays searchable and available offline.
  String? reply;
  late final replyActivity = ChatMessage(role: ChatRole.activity);
  List<ToolActivity> get replyTools => replyActivity.tools;

  String get displayedText => scheduledJob == null ? text : reply ?? text;

  bool get hasOriginal =>
      scheduledJob != null &&
      reply != null &&
      text.trim().isNotEmpty &&
      text.trim() != reply!.trim();

  void appendReply(String part) {
    final value = part.trim();
    if (value.isEmpty || (scheduledJob != null && value == '[SILENT]')) return;
    reply = reply == null || reply!.isEmpty ? part : '$reply\n\n$part';
  }

  /// Images, files and links sent with a user message.
  final List<ChatAttachment> attachments = [];
  bool interrupted = false;
  bool expanded = false;

  bool get toolsRunning => tools.any((t) => t.state == ToolState.running);
}

/// An approval request for a dangerous command (`approval` server request).
class PendingApproval {
  PendingApproval({
    required this.command,
    required this.description,
    required this.choices,
    this.toolName,
    this.deadline,
  });

  final DateTime? deadline;

  final String command;
  final String description;
  final List<String> choices;
  final String? toolName;
}

class ClarifyQuestion {
  ClarifyQuestion({
    required this.qid,
    required this.question,
    this.choices,
    this.multiSelect = false,
    this.deadline,
    this.restored = false,
  });

  final DateTime? deadline;
  final bool restored;

  final String qid;
  final String question;
  final List<String>? choices;
  final bool multiSelect;
}

/// A positive delivery signal is independent of the run's success. A silent
/// or local run, and an older server without a verdict, have no delivery UI.
enum CronDelivery {
  delivered,
  queued,
  failed;

  static CronDelivery? parse(Map? verdict) {
    if (verdict?['status'] != 'completed') return null;
    return switch (verdict?['delivery_outcome']) {
      'delivered' => delivered,
      'queued' => queued,
      'failed' => failed,
      _ => null,
    };
  }
}

/// A scheduled (cron) job, as `GET /api/cron/jobs` reports it (the richer
/// shape) or `cron.manage {action: "list"}` (older servers).
class CronJob {
  CronJob({
    required this.id,
    required this.name,
    required this.schedule,
    this.prompt = '',
    this.enabled = true,
    this.state,
    this.nextRun,
    this.lastRun,
    this.lastStatus,
    this.lastError,
    this.deliver,
    this.repeatTimes,
    this.repeatCompleted = 0,
    this.running = false,
    this.profile,
    this.executionId,
    this.startedAt,
    this.latestId,
    this.latestStatus,
    this._delivery,
    this.latestStartedAt,
  });

  final String id;

  /// The name as people read it: without the `[bot:<profile>] ` tag the
  /// dashboard puts in front of the jobs it creates for a bot.
  final String name;
  final String schedule;
  final String prompt;
  final bool enabled;
  final String? state;
  final DateTime? nextRun;
  final DateTime? lastRun;
  final String? lastStatus;
  final String? lastError;

  /// Where a run's output goes: `local` (run history only),
  /// `bot-chat:<profile>` (that Hob's chat, which answers it), or another
  /// gateway target.
  final String? deliver;

  /// How many runs the job makes before it stops; null for no end.
  final int? repeatTimes;
  final int repeatCompleted;

  /// A run is going on right now.
  final bool running;
  final String? profile;
  final String? executionId;
  final DateTime? startedAt;
  final String? latestId;
  final String? latestStatus;
  final DateTime? latestStartedAt;
  final CronDelivery? _delivery;

  bool get sendsToChat =>
      deliverHob?.trim().isNotEmpty == true || deliver == 'bot-chat';
  CronDelivery? get delivery =>
      sendsToChat && !running && !stopped && !failed ? _delivery : null;
  bool get completed =>
      delivery != null ||
      lastStatus == 'ok' ||
      lastStatus == 'delivery_failed' ||
      lastStatus == 'delivery_queued';

  // A refused Run Now can leave a newer failed row over a still-live run.
  // Stop targets live_execution, never latest_execution or a chat session.
  bool get canStop => running && executionId != null && profile != null;
  bool finishedExecution(String? id) =>
      !running &&
      id != null &&
      latestId == id &&
      const {
        'cancelled',
        'completed',
        'failed',
        'missed',
      }.contains(latestStatus);
  bool get stopped => !running && lastStatus == 'cancelled';
  bool get hasNextRun =>
      !paused &&
      nextRun != null &&
      (repeatTimes == null || repeatCompleted + 1 < repeatTimes!);

  bool get paused => !enabled || state == 'paused';

  bool get failed =>
      lastStatus == 'error' || lastStatus == 'failed' || lastError != null;

  /// The Hob whose chat gets the output, or null.
  String? get deliverHob => deliver != null && deliver!.startsWith('bot-chat:')
      ? deliver!.substring('bot-chat:'.length)
      : null;

  static final _botTag = RegExp(r'^\[bot:[^\]]*\]\s*');

  /// [raw] without its `[bot:<profile>] ` tag.
  static String displayName(String raw) => raw.replaceFirst(_botTag, '');

  static DateTime? _date(Object? v) {
    if (v is num) return epochToDate(v);
    if (v is String && v.isNotEmpty) return DateTime.tryParse(v)?.toLocal();
    return null;
  }

  /// A JSON object the server may also send as a JSON string.
  static Map? _object(Object? v) {
    if (v is Map) return v;
    if (v is String && v.startsWith('{')) {
      try {
        final d = jsonDecode(v);
        if (d is Map) return d;
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  static String _schedule(Map<String, dynamic> j) {
    final display = j['schedule_display'];
    if (display is String && display.isNotEmpty) return display;
    final raw = j['schedule'];
    final o = _object(raw);
    if (o != null) {
      return (o['display'] ?? o['expr'] ?? o['value'] ?? '?').toString();
    }
    return raw?.toString() ?? '?';
  }

  factory CronJob.fromJson(Map<String, dynamic> j, {String? profile}) {
    final live = _object(j['live_execution']);
    final latest = _object(j['latest_execution']);
    final id = j['job_id']?.toString() ?? j['id']?.toString() ?? '';
    final latestId = latest?['id'];
    final matches =
        latestId is String &&
        latestId.trim().isNotEmpty &&
        (latest?['job_id'] == null || latest?['job_id'] == id);
    final execution = live?['id'];
    final valid =
        execution is String &&
        execution.trim().isNotEmpty &&
        (live?['job_id'] == null || live?['job_id'] == id) &&
        (live?['status'] == null ||
            live?['status'] == 'claimed' ||
            live?['status'] == 'running');
    final repeat = _object(j['repeat']);
    final times = repeat?['times'] ?? (j['repeat'] is num ? j['repeat'] : null);
    final raw = j['name']?.toString() ?? '';
    final name = displayName(raw).trim();
    return CronJob(
      id: id,
      name: name.isEmpty ? Strings.current.jobFallback : name,
      schedule: _schedule(j),
      prompt: (j['prompt'] ?? j['prompt_preview'])?.toString() ?? '',
      enabled: j['enabled'] != false,
      state: j['state']?.toString(),
      nextRun: _date(j['next_run_at']),
      lastRun: _date(j['last_run_at']),
      lastStatus: j['last_status']?.toString(),
      lastError: j['last_error']?.toString(),
      deliver: j['deliver']?.toString(),
      repeatTimes: times is num ? times.toInt() : null,
      repeatCompleted: (repeat?['completed'] as num?)?.toInt() ?? 0,
      running: live != null,
      profile: profile,
      executionId: valid ? execution : null,
      startedAt: _date(live?['started_at'] ?? live?['claimed_at']),
      latestId: latestId?.toString(),
      delivery: matches ? CronDelivery.parse(latest) : null,
      latestStartedAt: matches ? _date(latest?['claimed_at']) : null,
      latestStatus: latest?['status']?.toString(),
    );
  }
}

/// One run of a [CronJob]: the session it ran in, as
/// `GET /api/cron/jobs/<id>/runs` lists it.
class CronRun {
  CronRun({
    required this.id,
    this.startedAt,
    this.endedAt,
    this.endReason,
    this.toolCalls = 0,
    this.active = false,
    this.outcome,
    this.delivery,
    this.executionId,
  });

  final String id;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final String? endReason;
  final int toolCalls;
  final bool active;
  final String? outcome;
  final CronDelivery? delivery;
  final String? executionId;

  bool get stopped => outcome == 'cancelled' || endReason == 'cancelled';

  Duration? get duration => startedAt != null && endedAt != null
      ? endedAt!.difference(startedAt!)
      : null;

  bool get failed =>
      !active &&
      !stopped &&
      (outcome != null
          ? outcome == 'failed' || outcome == 'missed'
          : endReason != null &&
                endReason != 'cron_complete' &&
                endReason != 'completed');

  factory CronRun.fromJson(Map<String, dynamic> j) {
    // Hermes 1.0.8 has structured verdicts for sessions. Script-only
    // ledger rows carry the verdict in their server-generated title.
    final verdict = CronJob._object(j['execution_outcome']);
    final execution = j['cron_execution_id'];
    final outcome =
        verdict?['status']?.toString() ??
        (j['source'] == 'cron_output'
            ? switch (j['title']?.toString().split(' · ').first) {
                'CANCELLED' => 'cancelled',
                'FAILED' => 'failed',
                'MISSED' => 'missed',
                'COMPLETED' => 'completed',
                _ => null,
              }
            : null);
    return CronRun(
      id: j['id']?.toString() ?? '',
      executionId: execution?.toString(),
      delivery:
          execution is String &&
              execution.trim().isNotEmpty &&
              j['end_reason'] != 'cancelled' &&
              j['is_active'] != true
          ? CronDelivery.parse(verdict)
          : null,
      startedAt: CronJob._date(j['started_at']),
      endedAt: CronJob._date(j['ended_at']),
      endReason: j['end_reason']?.toString(),
      outcome: outcome,
      toolCalls: (j['tool_call_count'] as num?)?.toInt() ?? 0,
      active:
          outcome == null &&
          j['end_reason'] == null &&
          (j['is_active'] == true ||
              (j['is_active'] == null && j['ended_at'] == null)),
    );
  }
}
