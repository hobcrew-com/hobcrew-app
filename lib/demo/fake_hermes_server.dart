import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../state/hob_names.dart';

/// In-process stand-in for a gated Hermes dashboard: cookie login, ws-ticket,
/// and a JSON-RPC `/api/ws` socket that streams a scripted reply. The tests
/// drive it, and the app's demo mode ([DemoHermes]) serves demo data from it.
class FakeHermesServer {
  late HttpServer _server;
  final readMarkers = <String, int>{};
  int readStatus = 200;
  final Set<String> _tickets = {};
  final List<Map<String, dynamic>> received = [];
  String? lastWsOrigin;
  bool capabilitiesAnnounced = false;
  int sessionCounter = 0;

  /// Successful password sign-ins.
  int passwordLogins = 0;

  /// Lets tests hold the server sign-out open while checking the client UI.
  Completer<void>? holdLogout;
  Completer<void>? holdHistory;
  int logoutRequests = 0;

  /// Speak the canonical session-authority dialect (gateway Webapp): strict
  /// params, prompts as events, generation-fenced controls.
  bool canonical = false;
  bool supportsQuotes = true;
  bool alreadyResolved = false;
  // Null emulates a gateway predating prompt.history.
  Map<String, List<String>>? promptHistory;
  bool simulateBusyInput = false;
  final _turnQueues = <String, List<Map<String, dynamic>>>{};
  final _runningTurns = <String, int>{};
  final _turnReceipts = <(String, String), Map<String, dynamic>>{};
  int _nextTurnGeneration = 10;
  final List<Map<String, dynamic>> calls = [];

  /// Canonical: runtime session id -> profile whose owner holds the
  /// subscription. A session verb routed elsewhere is a stranger.
  final Map<String, String> _subscriptions = {};
  static const _sessionVerbs = {
    'prompt.submit',
    'file.attach',
    'session.interrupt',
    'session.steer',
    'session.mutate',
    'approval.respond',
    'clarify.respond',
  };

  static const _canonicalParams = {
    'session.resume': {
      'profile',
      'session_id',
      'title',
      'latest',
      'workspace',
      'source',
      'editor',
      'api_key',
      'defer_history',
      'omit_messages',
      'cols',
      'display_projection',
    },
    'session.create': {
      'profile',
      'request_id',
      'source',
      'cwd',
      'model',
      'provider',
      'toolsets',
      'reasoning',
      'title',
      'hidden',
      'follow_profile_config',
      'service_tier',
      'cwd_explicit',
    },
    'prompt.submit': {
      'profile',
      'session_id',
      'text',
      'submission_id',
      'input_id',
      'queued',
      'attachments',
      'reply_to',
    },
    'session.steer': {'profile', 'session_id', 'text', 'execution_generation'},
    'file.attach': {
      'session_id',
      'profile',
      'path',
      'data_url',
      'name',
      'staged_upload',
    },
    'session.interrupt': {'profile', 'session_id', 'execution_generation'},
    'clarify.respond': {
      'profile',
      'session_id',
      'execution_generation',
      'prompt_id',
      'answer',
    },
    'approval.respond': {
      'profile',
      'session_id',
      'execution_generation',
      'prompt_id',
      'choice',
    },
    'session.mutate': {
      'profile',
      'session_id',
      'request_id',
      'expected_revision',
      'operation',
      'payload',
      'expected_generation',
    },
  };
  final List<Map<String, dynamic>> createParams = [];
  final List<String> titled = [];
  final List<String> resumed = [];
  final List<Map<String, dynamic>> configSets = [];
  final List<Map<String, dynamic>> configures = [];

  /// Profiles whose `ui_meta` writes are always refused, as a stale revision.
  final Set<String> refuseMeta = {};

  final List<List<String>> cliCalls = [];

  /// Params of every `profiles.create`.
  final List<Map<String, dynamic>> profileCreates = [];

  /// What `profiles.describe` reports as the profile's model.
  Map<String, dynamic> profileModel = {
    'provider': 'nous',
    'default': 'hermes-4',
  };

  /// The profile's SOUL.md, as `profiles.describe` reports it.
  String profileSoul = '# CTO\n\nVede vývoj.\n';
  final _createdSouls = <String, String>{};

  /// Switching to this model needs `confirm_expensive_model`.
  String expensiveModel = 'hermes-4-pro';

  /// Session-only model switches: stored session id -> {provider, model}.
  /// `model.options {session_id}` reports them; the profile keeps its own.
  final Map<String, Map<String, String>> sessionModels = {};
  final Map<String, String> _storedOf = {}; // runtime id -> stored id

  /// Runtime id -> how to send a frame to the socket that attached it.
  final Map<String, void Function(Map<String, dynamic>)> _sessionSockets = {};
  final List<void Function(Map<String, dynamic>)> _socketSenders = [];

  /// Params of every `session.resume`.
  final List<Map<String, dynamic>> resumeParams = [];

  /// Runs a turn of the stored session [storedId] that another client
  /// (the dashboard, a cron job) started: the events go to every socket that
  /// attached it. With [approval] it first asks for one and waits for
  /// [approvalAnswer].
  Future<void> externalTurn(
    String storedId, {
    bool approval = false,
    String text = 'Hotovo z dashboardu.',
    Map<String, dynamic>? startPayload,
    int? generation,
    bool replayStart = false,
    bool startOnly = false,
    bool resumeReply = false,
    Map<String, dynamic>? queuedMetadata,
    bool? automation,
    String? queuedText,
  }) async {
    final targets = [
      for (final e in _storedOf.entries)
        if (e.value == storedId && _sessionSockets[e.key] != null) e.key,
    ];
    void each(String type, [Map<String, dynamic>? payload, int? gen]) {
      for (final sid in targets) {
        _sessionSockets[sid]!({
          'method': 'event',
          'params': {
            'type': type,
            'session_id': sid,
            if (queuedText != null && type != 'session.info')
              'admission_id': 'external-$generation',
            'execution_generation': ?(gen ?? generation),
            'payload': ?payload,
          },
        });
      }
    }

    if (queuedText != null) {
      each('session.info', {
        'pending': [
          {
            'admission_id': 'external-$generation',
            'status': 'queued',
            'text': queuedText,
            'display_metadata': ?queuedMetadata,
            'automation': ?automation,
          },
        ],
      });
    }
    if (!resumeReply) each('message.start', startPayload);
    if (startOnly) return;
    if (replayStart) each('message.start', startPayload);
    if (approval && canonical) {
      each('approval.request', {
        'prompt_id': 'p-ext',
        'kind': 'approval',
        'command': 'rm -rf build',
        'description': 'clean',
        'choices': ['once', 'deny'],
      }, 4);
      await approvalAnswer.future;
      each('approval.settled', {'prompt_id': 'p-ext'}, 4);
    } else if (approval) {
      for (final sid in targets) {
        _sessionSockets[sid]!({
          'id': 'srq-approval',
          'method': 'approval',
          'params': {
            'session_id': sid,
            'command': 'rm -rf build',
            'description': 'clean',
            'choices': ['once', 'deny'],
          },
        });
      }
      await approvalAnswer.future;
    }
    each('message.delta', {'text': text});
    each('message.complete', {'text': text, 'status': 'complete'});
  }

  /// A member of room [roomId] posts [text] on its own (another client's
  /// round): the log grows and every socket hears `groups.changed`.
  void postMemberMessage(String roomId, String memberId, String text) {
    final member = (rooms[roomId]!['members'] as List).cast<Map>().firstWhere(
      (m) => m['member_id'] == memberId,
    );
    _appendRoom(
      roomId,
      'message.member',
      {'id': memberId, 'kind': 'member', 'profile': member['profile']},
      {'member_id': memberId, 'text': text},
    );
    announceRoom(roomId);
  }

  /// Sends `groups.changed` for [roomId] to every socket.
  void announceRoom(String roomId) {
    for (final send in List.of(_socketSenders)) {
      send({
        'method': 'event',
        'params': {
          'type': 'groups.changed',
          'session_id': '',
          'payload': {
            'room_ids': [roomId],
            'broadcast_id': 'b:${++_broadcast}',
          },
        },
      });
    }
  }

  /// `driver_status.pending_actions` of every room.
  List<Map<String, dynamic>> groupPendingActions = [];

  /// Every `groups.state` / `groups.log` call: room ids.
  final List<String> groupStateCalls = [];
  static const _modelConfirmToken = 'confirm-expensive-1';
  final List<WebSocket> _sockets = [];

  /// A live prompt event, `{kind, prompt_id, …}` as a resume lists it.
  void sendPrompt(String storedId, Map<String, dynamic> prompt) {
    for (final entry in _storedOf.entries) {
      if (entry.value != storedId) continue;
      _sessionSockets[entry.key]?.call({
        'method': 'event',
        'params': {
          'type': '${prompt['kind']}.request',
          'session_id': entry.key,
          'execution_generation': prompt['execution_generation'],
          'payload': prompt,
        },
      });
    }
  }

  /// The owner publishes this when an answer from another client wins.
  void settleQuestion(String storedId, String promptId, int generation) {
    for (final entry in _storedOf.entries) {
      if (entry.value != storedId) continue;
      _sessionSockets[entry.key]?.call({
        'method': 'event',
        'params': {
          'type': 'clarify.settled',
          'session_id': entry.key,
          'execution_generation': generation,
          'payload': {'prompt_id': promptId},
        },
      });
    }
  }

  /// Closes every open socket, like a network drop (the client reconnects).
  Future<void> dropConnections() async {
    for (final ws in List.of(_sockets)) {
      await ws.close();
    }
    _sockets.clear();
  }

  Map<String, String> _profileDefault() {
    final model = profileModel['default']?.toString() ?? '';
    final provider = profileModel['provider']?.toString() ?? '';
    // An inheriting profile runs on the launch profile's model.
    return model.isEmpty && provider.isEmpty
        ? {'provider': 'nous', 'model': 'hermes-4'}
        : {'provider': provider, 'model': model};
  }

  /// Profile-wide `approvals.mode` served by `config.get`.
  String approvalMode = 'manual';

  /// Profile names sent to `DELETE /api/profiles/<name>`, in order.
  final List<String> deletedProfiles = [];

  /// Answers profile deletes with an error, leaving the roster as it is.
  bool refuseDelete = false;

  /// Scheduled jobs in the REST shape of `GET /api/cron/jobs`, each with
  /// the `profile` that runs it. `cron.manage list` serves them too.
  List<Map<String, dynamic>> cronJobs = [
    {
      'id': 'j1',
      'name': 'Vibee poptavky',
      'prompt': 'Find new web project requests from the last 30 days.',
      'schedule': {
        'kind': 'cron',
        'expr': '0 9 * * 1-5',
        'display': '0 9 * * 1-5',
      },
      'schedule_display': '0 9 * * 1-5',
      'repeat': {'times': 10, 'completed': 0},
      'enabled': true,
      'state': 'scheduled',
      'next_run_at': '2026-11-23T09:00:00+01:00',
      'last_run_at': null,
      'last_status': null,
      'last_error': null,
      'deliver': 'bot-chat:cto',
      'live_execution': null,
      'profile': 'cto',
    },
  ];

  /// Runs listed by `GET /api/cron/jobs/<id>/runs`, by job id.
  Map<String, List<Map<String, dynamic>>> cronRuns = {};

  /// Profile names whose next `profiles.create` fails (once each).
  final Set<String> refuseCreate = {};

  /// `cron.manage add` params, in order.
  final List<Map<String, dynamic>> cronAdds = [];

  /// REST calls that changed a job: "pause j1", "trigger j1", "delete j1".
  final List<String> cronActions = [];

  /// Give people time to try Stop in the demo. Other fixtures run instantly.
  Duration cronDuration = Duration.zero;
  final _cronTimers = <String, Timer>{};
  int? cancelError;

  String? vibeeProfile;
  int vibeeStatusRequests = 0;

  /// Rows returned by `profiles.list` (RPC) and `/api/profiles` (REST).
  List<Map<String, dynamic>> roster = [
    {
      'name': 'cto',
      'display_name': 'dev-cto',
      'ui_meta': {
        'hermes-bots': {
          'title': 'CTO',
          'sectionId': 's1',
          'sectionName': 'Vibee.one',
          'pinned': true,
          'color': '#F0997B',
          'shape': 'circle',
        },
      },
      'canonical_session': {
        'id': 'botchat-root',
        'resolved_id': 'botchat-tip',
        'preview': 'Analytik overil zdroje',
        'last_active': 1795187000,
        'message_count': 12,
      },
    },
    {
      'name': 'default',
      'display_name': '',
      'is_default': true,
      'model': 'hermes-4',
    },
    {
      'name': 'ghost',
      'ui_meta': {
        'hermes-bots': {'hidden': true},
      },
    },
  ];

  /// Transcript returned by `session.resume`.
  List<Map<String, dynamic>> history = [
    {'role': 'user', 'text': 'nastav monitoring', 'timestamp': 1795186000},
    {'role': 'tool', 'name': 'skill_view', 'context': 'vibee-market-listening'},
    {'role': 'tool', 'name': 'terminal', 'context': 'crontab -l'},
    {
      'role': 'assistant',
      'text': 'Monitoring sverim Analytikovi.',
      'timestamp': 1795186100,
    },
    {'role': 'system', 'text': 'scaffolding'},
  ];

  final searches = <({String profile, String query})>[];
  final searchFailures = <String>{};
  Completer<void>? holdSearch;

  /// Profile-specific transcripts for the REST history endpoint.
  final restHistoryByProfile = <String, List<Map<String, dynamic>>>{};

  /// Canonical: prompts still waiting for an answer, reported in the
  /// `session.resume` snapshot (`prompts`).
  List<Map<String, dynamic>> pendingPrompts = [];

  /// After a `session.resume`, send a stray `message.complete` for the
  /// resumed session, like a server replaying the last turn's events.
  bool replayCompleteOnResume = false;

  /// Images stored by `POST /api/chat/image-upload`: host path -> bytes.
  final Map<String, List<int>> images = {};

  /// Every upload request: `{route, profile, name, bytes}`.
  final List<Map<String, dynamic>> uploads = [];

  /// When set, uploads wait for it before answering (cancel tests).
  Completer<void>? holdUploads;

  /// `GET /api/fs/download` requests (paths).
  final List<String> downloads = [];

  /// Group chats (`groups.*`): room id -> room, and each room's log.
  bool groupsEnabled = true;
  bool groupAttachmentsEnabled = true;
  bool groupMembershipUpdatesEnabled = false;
  bool rejectNextGroupSend = false;
  final _groupUploads = <(String, String), Map<String, Object>>{};
  final Map<String, Map<String, dynamic>> rooms = {};
  final Map<String, List<Map<String, dynamic>>> roomLogs = {};

  /// When set, members wait for it before answering a group message.
  Completer<void>? groupHold;
  final List<Map<String, dynamic>> groupActivity = [];
  int _broadcast = 0;

  Map<String, dynamic> _roomState(String id) => {
    ...rooms[id]!,
    if (groupMembershipUpdatesEnabled) 'revision': rooms[id]!['revision'] ?? 0,
    'latest_seq': roomLogs[id]!.length,
  };

  void _appendRoom(
    String id,
    String kind,
    Map<String, dynamic> actor,
    Map<String, dynamic> payload, {
    String? eventId,
  }) {
    final log = roomLogs[id]!;
    log.add({
      'room_id': id,
      'seq': log.length + 1,
      'event_id': eventId ?? '$kind:${log.length + 1}',
      'kind': kind,
      'actor': actor,
      'authority_epoch': 1,
      'payload': payload,
      'created_at': 1795205956 + log.length,
    });
  }

  /// When true, the next prompt triggers an approval request before replying.
  bool askApproval = false;

  /// Pause between `message.start` and the rest of a turn (manual runs).
  Duration replyDelay = Duration.zero;
  Completer<void>? submitHold;
  Completer<void>? replyStartHold;
  Completer<void>? replyStreamHold;

  /// The scripted reply to a prompt: streamed in [replyParts] around a
  /// `web_search` tool call, then completed as [replyText].
  List<String> replyParts = ['Ahoj, ', 'svete'];
  String replyText = 'Ahoj, svete!';

  /// Optional reply to a published sample in the built-in demo.
  String? Function(String profile, String text)? demoReply;

  /// What each member of a group chat answers.
  String Function(String memberId) memberReply = (mid) => 'Ahoj od $mid';
  Completer<Map<String, dynamic>> approvalAnswer = Completer();

  Uri get baseUrl => Uri.parse('http://127.0.0.1:${_server.port}');

  Future<void> start({int port = 0}) async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _server.listen(_handle);
  }

  Future<void> stop() {
    for (final timer in _cronTimers.values) {
      timer.cancel();
    }
    return _server.close(force: true);
  }

  bool _authed(HttpRequest r) =>
      (r.headers.value(HttpHeaders.cookieHeader) ?? '').contains(
        'hermes_session_at=AT1',
      );

  Future<void> _json(
    HttpRequest r,
    int status,
    Object body, {
    List<String> cookies = const [],
  }) async {
    r.response.statusCode = status;
    r.response.headers.contentType = ContentType.json;
    for (final c in cookies) {
      r.response.headers.add(HttpHeaders.setCookieHeader, c);
    }
    r.response.write(jsonEncode(body));
    await r.response.close();
  }

  Future<void> _handle(HttpRequest r) async {
    final path = r.uri.path;
    if (path == '/auth/password-login' && r.method == 'POST') {
      final body = jsonDecode(await utf8.decodeStream(r)) as Map;
      if (body['provider'] == 'basic' &&
          body['username'] == 'u' &&
          body['password'] == 'p') {
        passwordLogins++;
        return _json(
          r,
          200,
          {'ok': true, 'next': '/'},
          cookies: [
            'hermes_session_at=AT1; HttpOnly; Path=/; Max-Age=43200; SameSite=Lax',
            'hermes_session_rt=RT1; HttpOnly; Path=/; Max-Age=2592000; SameSite=Lax',
            'hermes_session_provider=basic; Path=/; Expires=Wed, 21 Oct 2099 07:28:00 GMT',
          ],
        );
      }
      return _json(r, 401, {'detail': 'Invalid credentials'});
    }
    if (path == '/api/ws' && WebSocketTransformer.isUpgradeRequest(r)) {
      final ticket = r.uri.queryParameters['ticket'];
      lastWsOrigin = r.headers.value('origin');
      if (ticket == null || !_tickets.remove(ticket)) {
        r.response.statusCode = 403;
        return r.response.close();
      }
      final ws = await WebSocketTransformer.upgrade(r);
      return _serveWs(ws);
    }
    if (!_authed(r)) {
      return _json(r, 401, {'error': 'unauthenticated', 'reason': 'no_cookie'});
    }
    if (path == '/api/hobcrew/read-markers' && r.method == 'POST') {
      final Map body;
      try {
        body = jsonDecode(await utf8.decodeStream(r)) as Map;
      } on IOException {
        // App closed the connection during sign-out.
        return;
      }
      if (readStatus != 200) return _json(r, readStatus, {});
      for (final entry in (body['markers'] as Map).entries) {
        final value = entry.value as int;
        if (value > (readMarkers[entry.key] ?? 0)) {
          readMarkers[entry.key as String] = value;
        }
      }
      return _json(r, 200, {'markers': readMarkers});
    }
    if (path == '/auth/logout' && r.method == 'POST') {
      logoutRequests++;
      await holdLogout?.future;
      return _json(r, 200, {'ok': true});
    }
    final profile = r.uri.queryParameters['profile'] ?? 'default';
    final home = '/srv/hermes/profiles/$profile';
    if (path == '/api/chat/image-upload' && r.method == 'POST') {
      final body = jsonDecode(await utf8.decodeStream(r)) as Map;
      await holdUploads?.future;
      final dataUrl = body['data_url'] as String;
      final comma = dataUrl.indexOf(',');
      final mime = dataUrl.substring(5, dataUrl.indexOf(';'));
      final bytes = base64Decode(dataUrl.substring(comma + 1));
      final name = body['filename'] as String;
      final stored = '$home/cache/images/dashboard_1_$name';
      images[stored] = bytes;
      uploads.add({
        'route': 'image',
        'profile': profile,
        'name': name,
        'bytes': bytes,
      });
      return _json(r, 200, {
        'ok': true,
        'path': stored,
        'name': 'dashboard_1_$name',
        'bytes': bytes.length,
        'mime_type': mime,
      });
    }
    if (path == '/api/chat/file-upload' && r.method == 'POST') {
      final raw = await r.fold<List<int>>([], (a, b) => a..addAll(b));
      await holdUploads?.future;
      final text = latin1.decode(raw);
      final name = utf8.decode(
        latin1.encode(
          RegExp(r'filename="([^"]*)"').firstMatch(text)!.group(1)!,
        ),
      );
      final start = text.indexOf('\r\n\r\n') + 4;
      final end = text.lastIndexOf('\r\n--');
      final bytes = raw.sublist(start, end);
      final stored = '$home/uploads/u1_$name';
      uploads.add({
        'route': 'file',
        'profile': profile,
        'name': name,
        'bytes': bytes,
        'contentType': r.headers.contentType?.mimeType,
      });
      return _json(r, 200, {
        'ok': true,
        'path': stored,
        'size': bytes.length,
        'staged_upload': {
          'install_id': 'i1',
          'path': stored,
          'profile_home': home,
        },
      });
    }
    if (path.startsWith('/api/profiles/') && r.method == 'DELETE') {
      final name = Uri.decodeComponent(path.substring('/api/profiles/'.length));
      deletedProfiles.add(name);
      if (refuseDelete) return _json(r, 409, {'detail': 'gateway busy'});
      final before = roster.length;
      roster.removeWhere((row) => row['name'] == name);
      _createdSouls.remove(name);
      if (roster.length == before) {
        return _json(r, 404, {'detail': "Profile '$name' does not exist."});
      }
      return _json(r, 200, {'ok': true, 'path': '/profiles/$name'});
    }
    if (path == '/api/cron/jobs' || path.startsWith('/api/cron/jobs/')) {
      return _cron(r, path);
    }
    if (path == '/api/sessions/search' && r.method == 'GET') {
      final query = r.uri.queryParameters['q']?.trim() ?? '';
      searches.add((profile: profile, query: query));
      await holdSearch?.future;
      if (searchFailures.contains(profile)) return _json(r, 503, {});
      final hob = roster.where((p) => p['name'] == profile).firstOrNull;
      final session = hob?['canonical_session'];
      final terms = foldAccents(query).split(RegExp(r'\s+'));
      if (session is Map && query.isNotEmpty) {
        for (final row in (restHistoryByProfile[profile] ?? history).reversed) {
          if (row['display_kind'] == 'hidden' ||
              (row['role'] != 'assistant' && row['role'] != 'user')) {
            continue;
          }
          final text = (row['text'] ?? row['content'] ?? '').toString();
          if (!terms.every(foldAccents(text).contains)) continue;
          return _json(r, 200, {
            'results': [
              {
                'profile': profile,
                'session_id': session['resolved_id'] ?? session['id'],
                'lineage_root': session['id'],
                'role': row['role'],
                'snippet': text,
              },
            ],
          });
        }
      }
      return _json(r, 200, {'results': []});
    }
    final timeline = RegExp(
      r'^/api/sessions/([^/]+)/(timeline|messages/around)$',
    ).firstMatch(path);
    if (timeline != null && r.method == 'GET') {
      final session = Uri.decodeComponent(timeline.group(1)!);
      final params = r.uri.queryParameters;
      final rows = restHistoryByProfile[profile] ?? history;
      final base = {'session_id': session, 'profile': profile};
      final limit = int.tryParse(params['limit'] ?? '') ?? 500;
      if (timeline.group(2) == 'timeline') {
        final after = int.tryParse(params['after_row_id'] ?? '') ?? 0;
        final entries = [
          for (final (i, row) in rows.indexed)
            if (i + 1 > after &&
                row['role'] == 'user' &&
                row['display_kind'] != 'hidden')
              {
                'row_id': i + 1,
                'preview': row['text'] ?? row['content'],
                'timestamp': row['timestamp'],
              },
        ];
        return _json(r, 200, {
          ...base,
          'entries': entries.take(limit).toList(),
          'pagination': {
            'has_more': entries.length > limit,
            if (entries.length > limit)
              'next_cursor': entries[limit - 1]['row_id'],
          },
        });
      }
      final id = int.tryParse(params['row_id'] ?? '') ?? 0;
      if (id < 1 || id > rows.length || rows[id - 1]['role'] != 'user') {
        return _json(r, 404, {});
      }
      return _json(r, 200, {
        ...base,
        'messages': [
          for (final (i, row) in rows.indexed.skip(id - 1).take(limit))
            {...row, 'id': i + 1},
        ],
        'pagination': {'row_id': id, 'has_newer': id - 1 + limit < rows.length},
      });
    }
    final messages = RegExp(r'^/api/sessions/([^/]+)/messages$')
        .firstMatch(path);
    if (messages != null && r.method == 'GET') {
      final transcript = restHistoryByProfile[profile] ?? history;
      final limit = int.tryParse(r.uri.queryParameters['limit'] ?? '') ?? 50;
      final offset = int.tryParse(r.uri.queryParameters['offset'] ?? '') ?? 0;
      final end = (transcript.length - offset).clamp(0, transcript.length);
      final start = (end - limit).clamp(0, end);
      final rows = transcript.sublist(start, end);
      return _json(r, 200, {
        'session_id': Uri.decodeComponent(messages.group(1)!),
        'profile': profile,
        'messages': [
          for (final row in rows)
            {
              'role': row['role'],
              'content': row['text'] ?? row['content'] ?? '',
              'display_kind': row['display_kind'],
              'timestamp': row['timestamp'],
            },
        ],
        'pagination': {'has_more': start > 0},
      });
    }
    if (path == '/api/fs/download' && r.method == 'GET') {
      final p = r.uri.queryParameters['path'] ?? '';
      downloads.add(p);
      final bytes = images[p];
      if (bytes == null) return _json(r, 404, {'detail': 'not found'});
      r.response.headers.contentType = ContentType('image', 'png');
      r.response.add(bytes);
      return r.response.close();
    }
    switch (path) {
      case '/api/auth/me':
        return _json(r, 200, {'user_id': 'u', 'provider': 'basic'});
      case '/api/hobcrew/vibee':
        vibeeStatusRequests++;
        return _json(r, 200, {'status': 'connected'});
      case '/api/auth/ws-ticket':
        if (vibeeProfile case final profile?) {
          r.response.headers.set('x-hobcrew-vibee-profile', profile);
        }
        final t =
            'T${_tickets.length + 1}${DateTime.now().microsecondsSinceEpoch}';
        _tickets.add(t);
        return _json(r, 200, {'ticket': t, 'ttl_seconds': 30});
      case '/api/profiles':
        return _json(r, 200, {'profiles': roster});
    }
    return _json(r, 404, {'detail': 'not found'});
  }

  void _finishRun(Map<String, dynamic> job, {required bool cancelled}) {
    final id = job['id'] as String;
    final live = job['live_execution'] as Map;
    final now = DateTime.now();
    final status = cancelled ? 'cancelled' : 'completed';
    final profile = job['profile'];
    final delivered =
        !cancelled &&
        profile is String &&
        job['deliver'] == 'bot-chat:$profile';
    if (delivered) {
      final transcript = restHistoryByProfile.putIfAbsent(
        profile,
        () => [...history],
      );
      transcript.add({
        'role': 'assistant',
        'text': 'Demo · ${job["name"]} ✓',
        'timestamp': now.millisecondsSinceEpoch / 1000,
      });
    }
    final verdict = {
      'status': status,
      if (delivered) 'delivery_outcome': 'delivered',
    };
    job['latest_execution'] = {
      ...live,
      ...verdict,
      'claimed_at': live['started_at'],
    };
    job['live_execution'] = null;
    job['last_run_at'] = now.toIso8601String();
    job['last_status'] = cancelled ? 'cancelled' : 'ok';
    for (final row in cronRuns[id] ?? const <Map<String, dynamic>>[]) {
      if (row['cron_execution_id'] == live['id']) {
        row['execution_outcome'] = verdict;
        row['ended_at'] = now.millisecondsSinceEpoch / 1000;
        row['is_active'] = false;
      }
    }
    _cronTimers.remove(id)?.cancel();
  }

  /// The dashboard's cron routes: list, pause, resume, trigger, delete and
  /// a job's runs.
  Future<void> _cron(HttpRequest r, String path) async {
    if (path == '/api/cron/jobs' && r.method == 'GET') {
      final profile = r.uri.queryParameters['profile'];
      return _json(r, 200, [
        for (final j in cronJobs)
          if (profile == null || j['profile'] == profile) j,
      ]);
    }
    final rest = path.substring('/api/cron/jobs/'.length).split('/');
    final id = Uri.decodeComponent(rest.first);
    final action = rest.length > 1 ? rest[1] : '';
    final profile = r.uri.queryParameters['profile'];
    final job = cronJobs
        .where(
          (j) => j['id'] == id && (profile == null || profile == j['profile']),
        )
        .firstOrNull;
    if (job == null) return _json(r, 404, {'detail': 'Job not found'});
    switch ((r.method, action)) {
      case ('GET', 'runs'):
        return _json(r, 200, {'runs': cronRuns[id] ?? const []});
      case ('POST', 'pause'):
        job['enabled'] = false;
        job['state'] = 'paused';
      case ('POST', 'resume'):
        job['enabled'] = true;
        job['state'] = 'scheduled';
        job['next_run_at'] ??= DateTime.now()
            .add(const Duration(days: 1))
            .toIso8601String();
      case ('POST', 'cancel'):
        if (profile == null) {
          return _json(r, 400, {'detail': 'Missing profile'});
        }
        if (cancelError != null) return _json(r, cancelError!, {});
        final live = job['live_execution'] as Map?;
        cronActions.add('cancel $id');
        if (live != null) {
          _cronTimers.remove(id)?.cancel();
          if (cronDuration == Duration.zero) {
            _finishRun(job, cancelled: true);
          } else {
            _cronTimers[id] = Timer(
              const Duration(milliseconds: 1250),
              () => _finishRun(job, cancelled: true),
            );
          }
        }
        return _json(r, 200, {
          'job_id': id,
          'profile': profile,
          'success': true,
          'cancelled': live != null,
          'execution_id': live?['id'],
        });
      case ('POST', 'trigger'):
        final now = DateTime.now();
        if (cronDuration != Duration.zero) {
          if (job['live_execution'] != null) return _json(r, 409, {});
          final execution = 'run-${cronActions.length}';
          job['live_execution'] = {
            'id': execution,
            'job_id': id,
            'status': 'running',
            'started_at': now.toIso8601String(),
          };
          cronRuns[id] = [
            {
              'id': execution,
              'cron_execution_id': execution,
              'started_at': now.millisecondsSinceEpoch / 1000,
              'is_active': true,
            },
            ...?cronRuns[id],
          ];
          _cronTimers[id] = Timer(
            cronDuration,
            () => _finishRun(job, cancelled: false),
          );
          break;
        }
        job['last_run_at'] = now.toIso8601String();
        job['last_status'] = 'ok';
        final secs = now.millisecondsSinceEpoch / 1000;
        cronRuns[id] = [
          {
            'id': 'run-${cronActions.length}',
            'started_at': secs,
            'ended_at': secs + 42,
            'end_reason': 'cron_complete',
            'tool_call_count': 3,
            'is_active': false,
          },
          ...?cronRuns[id],
        ];
      case ('DELETE', ''):
        _cronTimers.remove(id)?.cancel();
        cronJobs.remove(job);
      default:
        return _json(r, 405, {'detail': 'Method not allowed'});
    }
    cronActions.add('${action.isEmpty ? 'delete' : action} $id');
    return _json(r, 200, {'ok': true, 'job': job});
  }

  void _serveWs(WebSocket ws) {
    _sockets.add(ws);
    void send(Map<String, dynamic> m) {
      // A dropped socket ([dropConnections]) may still have handlers in flight.
      if (ws.closeCode != null) return;
      try {
        ws.add(jsonEncode({'jsonrpc': '2.0', ...m}));
      } on StateError {
        // Closed meanwhile.
      }
    }

    _socketSenders.add(send);
    ws.done.whenComplete(() => _socketSenders.remove(send));

    void event(String type, String sid, [Map<String, dynamic>? payload]) =>
        send({
          'method': 'event',
          'params': {'type': type, 'session_id': sid, 'payload': ?payload},
        });

    void turnEvent(
      String type,
      String stored,
      Map<String, dynamic> payload, {
      String? admission,
      int? generation,
    }) {
      for (final entry in _storedOf.entries) {
        if (entry.value != stored) continue;
        _sessionSockets[entry.key]?.call({
          'method': 'event',
          'params': {
            'type': type,
            'session_id': entry.key,
            'admission_id': ?admission,
            'execution_generation': ?generation,
            'payload': payload,
          },
        });
      }
    }

    void publishQueue(String stored) => turnEvent('session.info', stored, {
      'pending': _turnQueues[stored] ?? const [],
      'running': _runningTurns.containsKey(stored),
    });

    Future<void> drainTurns(String stored) async {
      final queued = _turnQueues[stored]!;
      while (queued.isNotEmpty) {
        final next = queued.removeAt(0);
        final generation = _runningTurns[stored] = _nextTurnGeneration++;
        final admission = next['admission_id'] as String;
        _turnReceipts[(stored, next['input_id'] as String)] = {
          'admission_id': admission,
          'status': 'started',
        };
        turnEvent(
          'message.start',
          stored,
          {},
          admission: admission,
          generation: generation,
        );
        publishQueue(stored);
        await Future<void>.delayed(replyDelay);
        final interrupted = _runningTurns[stored] != generation;
        final profile = next['profile'] as String?;
        final answer = interrupted
            ? null
            : (profile == null
                      ? null
                      : demoReply?.call(profile, next['text'] as String)) ??
                  replyText;
        if (profile != null && demoReply != null) {
          final now = DateTime.now().millisecondsSinceEpoch / 1000;
          final transcript = restHistoryByProfile.putIfAbsent(
            profile,
            () => [...history],
          );
          transcript.add({
            'role': 'user',
            'text': next['text'],
            'timestamp': now,
          });
          if (answer != null) {
            transcript.add({
              'role': 'assistant',
              'text': answer,
              'timestamp': now,
            });
          }
        }
        turnEvent(
          'message.complete',
          stored,
          {
            'status': interrupted ? 'interrupted' : 'complete',
            if (!interrupted) 'text': answer,
          },
          admission: admission,
          generation: generation,
        );
        _turnReceipts[(stored, next['input_id'] as String)] = {
          'admission_id': admission,
          'status': 'terminal',
        };
      }
      _runningTurns.remove(stored);
      publishQueue(stored);
    }

    send({
      'method': 'event',
      'params': {
        'type': 'gateway.ready',
        'payload': {
          'heartbeat': true,
          'session_authority': ?(canonical ? true : null),
        },
      },
    });

    ws.listen((data) async {
      final msg = jsonDecode(data as String) as Map<String, dynamic>;
      received.add(msg);
      final id = msg['id'];
      final method = msg['method'] as String?;
      final params = (msg['params'] as Map?)?.cast<String, dynamic>() ?? {};
      if (method == null) {
        // Response to a server request.
        if (id == 'srq-approval' && !approvalAnswer.isCompleted) {
          approvalAnswer.complete(
            (msg['result'] as Map).cast<String, dynamic>(),
          );
        }
        return;
      }
      calls.add({'method': method, 'params': params});
      final allowed = canonical ? _canonicalParams[method] : null;
      if (allowed != null) {
        final bad = params.keys.where((k) => !allowed.contains(k)).toList();
        if (!supportsQuotes &&
            method == 'prompt.submit' &&
            params.containsKey('reply_to')) {
          bad.add('reply_to');
        }
        final missing = switch (method) {
          'prompt.submit' => params['submission_id'] == null,
          'session.interrupt' ||
          'session.steer' ||
          'clarify.respond' ||
          'approval.respond' => params['execution_generation'] == null,
          _ => false,
        };
        if (bad.isNotEmpty || missing) {
          send({
            'id': id,
            'error': {
              'code': 4001,
              'message': 'invalid_params',
              'data': {'reason': 'invalid_params', 'fields': bad},
            },
          });
          return;
        }
      }
      if (canonical && _sessionVerbs.contains(method)) {
        // Frames route by `profile` (absent = the launch profile's owner).
        final owner = params['profile'] ?? 'default';
        if (_subscriptions[params['session_id']] != owner) {
          send({
            'id': id,
            'error': {
              'code': 4001,
              'message': 'permission_denied',
              'data': {'reason': 'permission_denied'},
            },
          });
          return;
        }
      }
      switch (method) {
        case 'prompt.history.list' || 'prompt.history.add'
            when promptHistory != null:
          final entries = promptHistory![params['profile']];
          if (entries == null) {
            send({
              'id': id,
              'error': {'code': 4001, 'message': 'permission_denied'},
            });
          } else if (method == 'prompt.history.list') {
            send({
              'id': id,
              'result': {'entries': entries},
            });
          } else {
            entries.insert(0, params['text'] as String);
            send({
              'id': id,
              'result': {'ok': true},
            });
          }
        case 'approval.respond' || 'clarify.respond':
          if (method == 'approval.respond' && !approvalAnswer.isCompleted) {
            approvalAnswer.complete({'choice': params['choice']});
          }
          send({
            'id': id,
            'result': {
              'status': alreadyResolved ? 'already_resolved' : 'resolved',
              'prompt_id': params['prompt_id'],
            },
          });
        case 'session.interrupt':
          if (simulateBusyInput) {
            _runningTurns[_storedOf[params['session_id']]!] = -1;
          }
          send({
            'id': id,
            'result': {'status': 'interrupted'},
          });
        case 'session.mutate' when params['operation'] == 'model':
          final payload = (params['payload'] as Map).cast<String, dynamic>();
          final ask =
              payload['model'] == expensiveModel &&
              payload['confirm'] != _modelConfirmToken;
          if (!ask) {
            sessionModels[_storedOf[params['session_id']]!] = {
              'provider': payload['provider'] as String,
              'model': payload['model'] as String,
            };
          }
          send({
            'id': id,
            'result': {
              'session_id': params['session_id'],
              'operation': 'model',
              'revision': 2,
              'status': ask ? 'confirmation_required' : 'applied',
              if (ask) 'confirm': _modelConfirmToken,
              if (ask) 'confirm_message': 'Pricey.',
            },
          });
        case 'session.mutate':
          send({
            'id': id,
            'result': {
              'session_id': params['session_id'],
              'operation': params['operation'],
              'revision': 2,
            },
          });
        case 'client.capabilities':
          capabilitiesAnnounced = params['server_requests'] == true;
          send({
            'id': id,
            'result': {
              'server_requests': ['approval', 'clarify'],
            },
          });
        case 'gateway.ping':
          send({
            'id': id,
            'result': {'ok': true},
          });
        case 'profiles.configure':
          configures.add(params);
          final row = roster.firstWhere((r) => r['name'] == params['name']);
          final revisions = Map<String, dynamic>.from(
            (row['ui_meta_revisions'] ?? const {}) as Map,
          );
          if (params['soul'] != null) {
            profileSoul = params['soul'] as String;
            send({
              'id': id,
              'result': {
                'ok': true,
                'applied': {'soul': true},
              },
            });
            return;
          }
          if (params['ui_meta'] == null) {
            // A model switch; an expensive model wants a confirmation first.
            final ask =
                params['model'] == expensiveModel &&
                params['confirm_expensive_model'] != true;
            if (!ask) {
              profileModel = {
                'provider': params['provider'],
                'default': params['model'],
              };
            }
            send({
              'id': id,
              'result': ask
                  ? {'confirm_required': true, 'confirm_message': 'Pricey.'}
                  : {
                      'ok': true,
                      'applied': {'model': true},
                    },
            });
            return;
          }
          final expected = params['ui_meta_expected_revisions'] as Map?;
          final incoming = params['ui_meta'] as Map;
          final stale =
              refuseMeta.contains(params['name']) ||
              incoming.keys.any(
                (k) => expected != null && expected[k] != (revisions[k] ?? 0),
              );
          if (!stale) {
            final meta = Map<String, dynamic>.from(
              (row['ui_meta'] ?? const {}) as Map,
            );
            for (final e in incoming.entries) {
              meta[e.key as String] = e.value;
              revisions[e.key as String] = ((revisions[e.key] ?? 0) as int) + 1;
            }
            row['ui_meta'] = meta;
            row['ui_meta_revisions'] = revisions;
          }
          send({
            'id': id,
            'result': {
              'ok': !stale,
              'applied': {'ui_meta': !stale},
            },
          });
        case 'profiles.create':
          profileCreates.add(params);
          final name = params['name'] as String;
          if (refuseCreate.remove(name)) {
            send({
              'id': id,
              'error': {'code': 5062, 'message': 'Disk full.'},
            });
            return;
          }
          if (roster.any((r) => r['name'] == name)) {
            send({
              'id': id,
              'error': {
                'code': 4062,
                'message': "A profile named '$name' already exists.",
              },
            });
            return;
          }
          if (params['soul'] case final String soul) _createdSouls[name] = soul;
          roster.add({
            'name': name,
            'display_name': '',
            'description': params['description'] ?? '',
          });
          send({
            'id': id,
            'result': {'ok': true, 'name': name, 'path': '/p/$name'},
          });
        case 'profiles.describe':
          send({
            'id': id,
            'result': {
              'name': params['name'],
              'model': profileModel,
              'soul': _createdSouls[params['name']] ?? profileSoul,
            },
          });
        case 'model.options':
          final stored = _storedOf[params['session_id']];
          final current =
              (stored == null ? null : sessionModels[stored]) ??
              _profileDefault();
          send({
            'id': id,
            'result': {
              ...current,
              'providers': [
                {
                  'slug': 'nous',
                  'name': 'Nous',
                  'models': ['hermes-4', 'hermes-4-pro'],
                },
                {
                  'slug': 'openai-codex',
                  'name': 'Codex',
                  'models': [
                    {'id': 'gpt-6.2-sol'},
                  ],
                },
              ],
            },
          });
        case 'cli.exec':
          cliCalls.add(List<String>.from(params['argv'] as List));
          final argv = cliCalls.last;
          if (argv.length == 5 && argv[1] == 'describe') {
            roster.firstWhere((r) => r['name'] == argv[2])['description'] =
                argv[4];
          }
          if (argv.contains('unset')) {
            profileModel = {'provider': '', 'default': ''};
          }
          send({
            'id': id,
            'result': {'code': 0, 'stdout': ''},
          });
        case 'profiles.list':
          send({
            'id': id,
            'result': {'profiles': roster, 'bot_mode_protocol': true},
          });
        case 'session.create':
          sessionCounter++;
          createParams.add(params);
          _subscriptions['rt$sessionCounter'] =
              (params['profile'] ?? 'default') as String;
          _storedOf['rt$sessionCounter'] = 'st$sessionCounter';
          if (demoReply != null) {
            final name = _subscriptions['rt$sessionCounter']!;
            restHistoryByProfile.putIfAbsent(name, () => []);
            final hob = roster.where((row) => row['name'] == name).firstOrNull;
            hob?['canonical_session'] = {
              'id': 'st$sessionCounter',
              'title': 'Bot Chat',
            };
          }
          _sessionSockets['rt$sessionCounter'] = send;
          send({
            'id': id,
            'result': {
              'session_id': 'rt$sessionCounter',
              'stored_session_id': 'st$sessionCounter',
              'message_count': 0,
              'messages': [],
              'execution_generation': ?(canonical ? 1 : null),
              'revision': ?(canonical ? 1 : null),
              'info': {
                'model': 'hermes-4',
                'reasoning_effort': 'medium',
                'profile_name': params['profile'],
              },
            },
          });
        case 'session.title':
          titled.add(params['title'] as String);
          send({
            'id': id,
            'result': {'title': params['title']},
          });
        case 'session.resume':
          resumed.add(params['session_id'] as String);
          resumeParams.add(params);
          final transcript = restHistoryByProfile[params['profile']] ?? history;
          final omit = params['omit_messages'] == true;
          final hold = holdHistory;
          if (!omit && hold != null) await hold.future;
          sessionCounter++;
          _subscriptions['rt$sessionCounter'] =
              (params['profile'] ?? 'default') as String;
          _storedOf['rt$sessionCounter'] = params['session_id'] as String;
          _sessionSockets['rt$sessionCounter'] = send;
          send({
            'id': id,
            'result': {
              'session_id': 'rt$sessionCounter',
              'stored_session_id': params['session_id'],
              // A prompt waiting for an answer means the turn is not over.
              'running':
                  canonical &&
                  (pendingPrompts.isNotEmpty ||
                      (simulateBusyInput &&
                          _runningTurns.containsKey(params['session_id']))),
              if (simulateBusyInput)
                'pending': _turnQueues[params['session_id']] ?? const [],
              'messages': omit ? <Object>[] : transcript,
              'messages_omitted': ?(omit ? true : null),
              'display_messages':
                  ?(canonical && params['display_projection'] == true
                  ? (omit ? <Object>[] : transcript)
                  : null),
              'execution_generation': ?(canonical
                  ? (_runningTurns[params['session_id']] ?? 3)
                  : null),
              'revision': ?(canonical ? 1 : null),
              'prompts': ?(canonical ? pendingPrompts : null),
              'info': {'model': 'hermes-4', 'reasoning_effort': 'high'},
            },
          });
          if (replayCompleteOnResume) {
            event('message.complete', 'rt$sessionCounter', {
              'text': 'Monitoring sverim Analytikovi.',
              'status': 'complete',
            });
          }
        case 'config.get':
          send({
            'id': id,
            'result': {
              'value': params['key'] == 'approvals.mode' ? approvalMode : null,
            },
          });
        case 'config.set':
          configSets.add(params);
          if (params['key'] == 'approvals.mode') {
            approvalMode = params['value'] as String;
          }
          if (params['key'] == 'model') {
            // The dashboard's `<model> --provider <slug> --session`.
            final words = (params['value'] as String).split(' ');
            final scoped = words.contains('--session');
            final provider = words[words.indexOf('--provider') + 1];
            if (words.first == expensiveModel &&
                params['confirm_expensive_model'] != true) {
              send({
                'id': id,
                'result': {
                  'confirm_required': true,
                  'confirm_message': 'Pricey.',
                },
              });
              return;
            }
            if (scoped) {
              sessionModels[_storedOf[params['session_id']]!] = {
                'provider': provider,
                'model': words.first,
              };
            } else {
              profileModel = {'provider': provider, 'default': words.first};
            }
          }
          send({
            'id': id,
            'result': {'key': params['key'], 'value': params['value']},
          });
        case 'cron.manage':
          final profile = params['profile']?.toString();
          if (params['action'] == 'add') {
            cronAdds.add(Map<String, dynamic>.from(params));
            final jobId = 'j${cronJobs.length + cronAdds.length + 1}';
            final schedule = params['schedule'].toString();
            cronJobs.add({
              'id': jobId,
              'name': params['name'],
              'prompt': params['prompt'],
              'schedule': {
                'kind': 'cron',
                'expr': schedule,
                'display': schedule,
              },
              'schedule_display': schedule,
              'repeat': {'times': params['repeat'], 'completed': 0},
              'enabled': true,
              'state': 'scheduled',
              'next_run_at': null,
              'deliver': params['deliver'] == 'bot-chat'
                  ? 'bot-chat:$profile'
                  : 'local',
              'live_execution': null,
              'profile': profile,
            });
            send({
              'id': id,
              'result': {'success': true, 'job_id': jobId},
            });
            return;
          }
          if (params['action'] == 'pause' || params['action'] == 'resume') {
            final job = cronJobs.where((j) => j['id'] == params['name']);
            for (final j in job) {
              j['enabled'] = params['action'] == 'resume';
              j['state'] = params['action'] == 'pause' ? 'paused' : 'scheduled';
            }
            cronActions.add('${params['action']} ${params['name']}');
            send({
              'id': id,
              'result': job.isEmpty
                  ? {'success': false, 'error': 'Job not found'}
                  : {'success': true},
            });
            return;
          }
          send({
            'id': id,
            'result': {
              'success': true,
              'jobs': [
                for (final j in cronJobs)
                  if (profile == null || j['profile'] == profile)
                    {
                      'job_id': j['id'],
                      'name': j['name'],
                      'schedule': j['schedule_display'],
                      'prompt_preview': j['prompt'],
                      'enabled': j['enabled'],
                      'state': j['state'],
                      'next_run_at': j['next_run_at'],
                    },
              ],
            },
          });
        case 'file.attach':
          final staged = params['staged_upload'] as Map?;
          final name = params['name'] as String;
          final stored = '/srv/work/attachments/$name';
          send({
            'id': id,
            'result': staged == null
                ? {'attached': false, 'message': 'no upload'}
                : {
                    'attached': true,
                    'name': name,
                    'path': stored,
                    'ref_path': 'attachments/$name',
                    'ref_text': '@file:${formatRef('attachments/$name')}',
                    'uploaded': true,
                  },
          });
        case 'image.attach':
          send({
            'id': id,
            'result': {'attached': true, 'path': params['path'], 'count': 1},
          });
        case 'groups.capabilities' when groupsEnabled:
          send({
            'id': id,
            'result': {
              'protocol_version': 2,
              'driver': true,
              'methods': [
                'groups.list',
                'groups.state',
                'groups.log',
                'groups.create',
                'groups.send',
                if (groupAttachmentsEnabled) ...[
                  'groups.attachment.upload',
                  'groups.attachment.download',
                ],
                'groups.stop',
                'groups.rename',
                if (groupMembershipUpdatesEnabled) 'groups.members.update',
                'groups.disband',
              ],
              'seatable_profiles': [for (final r in roster) r['name']],
            },
          });
        case 'groups.list' when groupsEnabled:
          send({
            'id': id,
            'result': {
              'rooms': [for (final rid in rooms.keys) _roomState(rid)],
              'next_offset': null,
            },
          });
        case 'groups.create' when groupsEnabled:
          final rid = params['room_id'] as String;
          rooms[rid] = {
            'room_id': rid,
            'name': params['name'],
            'members': params['members'],
            'authority_epoch': 1,
            'created_at': 1795205794,
            'updated_at': 1795205794,
          };
          roomLogs[rid] = [];
          send({
            'id': id,
            'result': {'room': _roomState(rid)},
          });
        case 'groups.state' when groupsEnabled:
          final rid = params['room_id'] as String;
          groupStateCalls.add(rid);
          send({
            'id': id,
            'result': {
              'room': _roomState(rid),
              'change_events': true,
              'context': {'routing': 'everyone'},
              'driver_status': {
                'running': true,
                'working': groupActivity.isNotEmpty,
                'member_activity': groupActivity,
                'pending_actions': groupPendingActions,
                'max_rounds': 3,
              },
            },
          });
        case 'groups.log' when groupsEnabled:
          final rid = params['room_id'] as String;
          final since = params['since_seq'] as int;
          final limit = params['limit'] as int;
          final rest = roomLogs[rid]!.skip(since).toList();
          send({
            'id': id,
            'result': {
              'events': rest.take(limit).toList(),
              'latest_seq': roomLogs[rid]!.length,
              'has_more': rest.length > limit,
            },
          });
        case 'groups.rename' when groupsEnabled:
          final rid = params['room_id'] as String;
          rooms[rid]!['name'] = params['name'];
          send({
            'id': id,
            'result': {'room': _roomState(rid)},
          });
        case 'groups.members.update'
            when groupsEnabled && groupMembershipUpdatesEnabled:
          final rid = params['room_id'] as String;
          final room = rooms[rid]!;
          final revision = room['revision'] as int? ?? 0;
          if (params['expected_revision'] != revision) {
            send({
              'id': id,
              'error': {'code': 5127, 'message': 'Group membership changed'},
            });
          } else {
            room['members'] = params['members'];
            room['revision'] = revision + 1;
            _appendRoom(
              rid,
              'room.members_changed',
              {'kind': 'user', 'id': 'user'},
              {'members': room['members']},
              eventId: 'members:${params['event_id']}',
            );
            send({
              'id': id,
              'result': {'room': _roomState(rid)},
            });
          }
        case 'groups.disband' when groupsEnabled:
          final rid = params['room_id'] as String;
          rooms.remove(rid);
          send({
            'id': id,
            'result': {
              'tombstone': {'room_id': rid, 'disbanded_at': 1795206000.5},
            },
          });
        case 'groups.attachment.upload'
            when groupsEnabled && groupAttachmentsEnabled:
          final rid = params['room_id'] as String;
          final data = params['data_base64'] as String;
          final bytes = base64Decode(data);
          if (!rooms.containsKey(rid) ||
              bytes.isEmpty ||
              bytes.length > 15000000) {
            send({
              'id': id,
              'error': {'code': -32602, 'message': 'invalid_params'},
            });
            break;
          }
          final attachmentId =
              'att_${_groupUploads.length.toRadixString(16).padLeft(32, '0')}';
          final manifest = {
            'attachment_id': attachmentId,
            'kind': params['kind'] as String,
            'name': params['name'] as String,
            'mime': params['mime'] as String,
            'size': bytes.length,
          };
          _groupUploads[(rid, attachmentId)] = {
            ...manifest,
            'data_base64': data,
          };
          send({'id': id, 'result': manifest});
        case 'groups.attachment.download'
            when groupsEnabled && groupAttachmentsEnabled:
          final rid = params['room_id'] as String;
          final attachmentId = params['attachment_id'] as String;
          final allowed =
              roomLogs[rid]?.any(
                (event) =>
                    event['event_id'] == params['event_id'] &&
                    ((event['payload'] as Map)['attachments'] as List? ?? [])
                        .any(
                          (file) =>
                              file is Map &&
                              file['attachment_id'] == attachmentId,
                        ),
              ) ??
              false;
          final attachment = allowed
              ? _groupUploads[(rid, attachmentId)]
              : null;
          if (attachment == null) {
            send({
              'id': id,
              'error': {'code': -32602, 'message': 'invalid_params'},
            });
          } else {
            send({'id': id, 'result': attachment});
          }
        case 'groups.send' when groupsEnabled:
          final rid = params['room_id'] as String;
          final eventId = params['event_id'] as String;
          final payload = (params['payload'] as Map).cast<String, dynamic>();
          final attachments = payload['attachments'] as List? ?? const [];
          if (rejectNextGroupSend ||
              attachments.any(
                (file) =>
                    file is! Map ||
                    !_groupUploads.containsKey((rid, file['attachment_id'])),
              )) {
            rejectNextGroupSend = false;
            send({
              'id': id,
              'error': {'code': -32602, 'message': 'invalid_params'},
            });
            break;
          }
          _appendRoom(
            rid,
            'message.user',
            {'id': 'desktop', 'kind': 'user'},
            payload,
            eventId: eventId,
          );
          final discussion = roomLogs[rid]!.last['event_id'];
          send({
            'id': id,
            'result': {'accepted': true, 'client_event_id': eventId},
          });
          void changed() => send({
            'method': 'event',
            'params': {
              'type': 'groups.changed',
              'session_id': '',
              'payload': {
                'room_ids': [rid],
                'broadcast_id': 'b:${++_broadcast}',
              },
            },
          });
          changed();
          final members = (rooms[rid]!['members'] as List).cast<Map>();
          final hold = groupHold;
          if (hold != null || simulateBusyInput) {
            final activity = {
              'member_id': members.first['member_id'],
              'thread_id': payload['thread_id'],
              'status': groupActivity.isEmpty ? 'running' : 'queued',
              'started_at': 1795205957,
              'tool': 'web_search',
            };
            groupActivity.add(activity);
            changed();
            if (hold != null) {
              await hold.future;
            } else {
              await Future<void>.delayed(replyDelay);
            }
            groupActivity.remove(activity);
          }
          for (final m in members) {
            final mid = m['member_id'] as String;
            _appendRoom(
              rid,
              'message.member',
              {'id': mid, 'kind': 'member', 'profile': m['profile']},
              {
                'discussion_event_id': discussion,
                'member_id': mid,
                'text': memberReply(mid),
                'thread_id': payload['thread_id'],
              },
            );
            _appendRoom(
              rid,
              'turn.settled',
              {'id': 'install:fake', 'kind': 'gateway'},
              {
                'discussion_event_id': discussion,
                'member_id': mid,
                'passed': false,
              },
            );
          }
          _appendRoom(
            rid,
            'room.activity',
            {'id': 'install:fake', 'kind': 'gateway'},
            {'status': 'settled', 'reason_code': 'silent_round'},
          );
          changed();
        case 'session.close':
          send({
            'id': id,
            'result': {'closed': true},
          });
        case 'session.steer' when simulateBusyInput:
          final stored = _storedOf[params['session_id']];
          final generation = _runningTurns[stored];
          send({
            'id': id,
            'result': {
              'status':
                  generation != null &&
                      generation == params['execution_generation']
                  ? 'queued'
                  : 'rejected',
            },
          });
        case 'prompt.submit' when simulateBusyInput && canonical:
          final stored = _storedOf[params['session_id']]!;
          final input = params['submission_id'] as String;
          if (_turnReceipts[(stored, input)] case final receipt?) {
            send({'id': id, 'result': receipt});
            break;
          }
          final queue = _turnQueues.putIfAbsent(stored, () => []);
          final admission = 'admission:$input';
          final receipt = {'admission_id': admission, 'status': 'queued'};
          _turnReceipts[(stored, input)] = receipt;
          queue.add({
            ...receipt,
            'input_id': input,
            'text': params['text'] ?? '',
            if (demoReply != null)
              'profile': _subscriptions[params['session_id']] ?? 'default',
          });
          publishQueue(stored);
          send({'id': id, 'result': receipt});
          if (!_runningTurns.containsKey(stored)) unawaited(drainTurns(stored));
        case 'prompt.submit':
          await submitHold?.future;
          final sid = params['session_id'] as String;
          send({
            'id': id,
            'result': {'status': 'streaming'},
          });
          event('message.start', sid);
          await replyStartHold?.future;
          if (replyDelay > Duration.zero) await Future.delayed(replyDelay);
          if (askApproval && canonical) {
            send({
              'method': 'event',
              'params': {
                'type': 'approval.request',
                'session_id': sid,
                'execution_generation': 4,
                'payload': {
                  'prompt_id': 'p-approval',
                  'kind': 'approval',
                  'command': 'ls /',
                  'description': 'list root',
                  'choices': ['once', 'deny'],
                },
              },
            });
            await approvalAnswer.future;
            event('approval.settled', sid, {'prompt_id': 'p-approval'});
          } else if (askApproval) {
            send({
              'id': 'srq-approval',
              'method': 'approval',
              'params': {
                'session_id': sid,
                'command': 'ls /',
                'description': 'list root',
                'choices': ['once', 'deny'],
              },
            });
            await approvalAnswer.future;
          }
          event('message.delta', sid, {'text': replyParts.first});
          if (replyStreamHold case final hold?) await hold.future;
          event('tool.start', sid, {
            'tool_id': 't1',
            'name': 'web_search',
            'preview': 'q',
          });
          event('tool.complete', sid, {
            'tool_id': 't1',
            'name': 'web_search',
            'duration_s': 0.4,
          });
          event('message.delta', sid, {'text': null});
          for (final part in replyParts.skip(1)) {
            event('message.delta', sid, {'text': part});
          }
          event('message.complete', sid, {
            'text': replyText,
            'status': 'complete',
          });
        default:
          send({
            'id': id,
            'error': {'code': 4000, 'message': 'unknown method $method'},
          });
      }
    });
  }
}

/// The server's reference quoting (`format_reference_value`).
String formatRef(String v) =>
    RegExp(r'''[\s()\[\]{}<>"'`]''').hasMatch(v) ? '`$v`' : v;
