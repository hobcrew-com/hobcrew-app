import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../api/group_models.dart';
import '../api/models.dart';

/// A disposable, encrypted cache. The server remains the source of truth.
class OfflineHistory {
  OfflineHistory({
    FlutterSecureStorage? secrets,
    Future<Directory> Function()? directory,
  }) : _secrets =
           secrets ??
           const FlutterSecureStorage(
             iOptions: IOSOptions(
               accessibility: KeychainAccessibility.unlocked_this_device,
             ),
             mOptions: MacOsOptions(usesDataProtectionKeychain: false),
           ),
       _directory = directory ?? getApplicationCacheDirectory;

  final FlutterSecureStorage _secrets;
  final Future<Directory> Function() _directory;
  Future<void> _tail = Future.value();

  static const messageLimit = 100;
  static const _snapshotBytes = 512 * 1024;
  static const _chatLimit = 24;
  static final _validKey = RegExp(r'^[0-9a-f]{64}$');

  Future<T?> _serialize<T>(Future<T?> Function() action) {
    final result = _tail.then((_) async {
      try {
        return await action();
      } catch (_) {
        // Storage can be unavailable (locked keychain, full disk, corrupt
        // cache). Online chat still works and the cache never falls back
        // to plaintext.
        return null;
      }
    });
    _tail = result.then((_) {});
    return result;
  }

  static String _token(String account) =>
      base64Url.encode(utf8.encode(account));
  static String _keyName(String account) =>
      'offline_history_v1:${_token(account)}';

  Future<String> _path(String account) async =>
      '${(await _directory()).path}/hobcrew-history-v1-${_token(account)}.sqlite';

  Future<void> erase(String account) => _serialize<void>(() async {
    // Attempt both even if the operating system denies one of them.
    try {
      await _secrets.delete(key: _keyName(account));
    } finally {
      await _deleteFiles(await _path(account));
    }
  });

  static Future<void> _deleteFiles(String path) async {
    for (final suffix in ['', '-journal', '-wal', '-shm']) {
      final file = File('$path$suffix');
      try {
        await file.delete();
      } on PathNotFoundException {
        // Cache eviction or a first-time account.
      }
    }
  }

  Future<T?> _database<T>(
    String account,
    T Function(Database) operation, {
    bool write = false,
  }) => _serialize(() async {
    final path = await _path(account);
    if (!write && !await File(path).exists()) return null;
    final keyName = _keyName(account);
    var key = await _secrets.read(key: keyName);
    if (key == null && write) {
      await _deleteFiles(path);
      final random = Random.secure();
      key = List.generate(
        32,
        (_) => random.nextInt(256),
      ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
      await _secrets.write(key: keyName, value: key);
    }
    if (key == null || !_validKey.hasMatch(key)) return null;
    return _inWorker(path, key, operation, write);
  });

  static Future<T> _inWorker<T>(
    String path,
    String key,
    T Function(Database) operation,
    bool write,
  ) => Isolate.run(() {
    final db = sqlite3.open(
      path,
      mode: write ? OpenMode.readWriteCreate : OpenMode.readOnly,
    );
    try {
      if (db.select('PRAGMA cipher').isEmpty) {
        throw StateError('Encrypted SQLite is unavailable');
      }
      db.execute("PRAGMA key = '$key'");
      db.execute('PRAGMA temp_store = MEMORY');
      if (write) {
        db.execute('PRAGMA secure_delete = ON');
        db.execute('''
          CREATE TABLE IF NOT EXISTS snapshots (
            kind TEXT NOT NULL,
            id TEXT NOT NULL,
            data TEXT NOT NULL,
            updated INTEGER NOT NULL,
            PRIMARY KEY (kind, id)
          )
        ''');
      }
      return operation(db);
    } finally {
      db.close();
    }
  });

  Future<List<dynamic>> _read(
    String account,
    String kind, [
    String id = '',
  ]) async =>
      await _database(account, (db) {
        final rows = db.select(
          'SELECT data FROM snapshots WHERE kind = ? AND id = ?',
          [kind, id],
        );
        return rows.isEmpty
            ? <dynamic>[]
            : jsonDecode(rows.single['data'] as String) as List<dynamic>;
      }) ??
      const [];

  Future<void> _write(String account, String kind, String id, String data) =>
      _database<void>(account, (db) {
        db.execute('BEGIN');
        try {
          db.execute(
            '''
            INSERT INTO snapshots VALUES (?, ?, ?, ?)
            ON CONFLICT (kind, id) DO UPDATE SET
              data = excluded.data, updated = excluded.updated
          ''',
            [kind, id, data, DateTime.now().microsecondsSinceEpoch],
          );
          db.execute(
            '''
            DELETE FROM snapshots WHERE kind = ? AND id IN (
              SELECT id FROM snapshots WHERE kind = ?
              ORDER BY updated DESC, id LIMIT -1 OFFSET ?
            )
          ''',
            [kind, kind, _chatLimit],
          );
          db.execute('COMMIT');
        } catch (_) {
          db.execute('ROLLBACK');
          rethrow;
        }
      }, write: true);

  Future<List<Hob>> hobs(String account) async => (await _read(
    account,
    'hobs',
  )).whereType<Map<String, dynamic>>().map(Hob.fromJson).toList();

  Future<void> saveHobs(String account, List<Hob> hobs) =>
      _write(account, 'hobs', '', jsonEncode(hobs.map(_hob).toList()));

  Future<List<GroupRoom>> rooms(String account) async =>
      (await _read(account, 'rooms')).map(GroupRoom.fromJson).nonNulls.toList();

  Future<void> saveRooms(String account, List<GroupRoom> rooms) =>
      _write(account, 'rooms', '', jsonEncode(rooms.map(_room).toList()));

  Future<List<ChatMessage>> chat(String account, String name) async {
    final rows = await _read(account, 'chat', name);
    final messages = <ChatMessage>[];
    // Older snapshots stored job and Hob replies separately. A saved reply
    // field (including null) is an explicit turn boundary on newer clients.
    ChatMessage? legacySource;
    bool previousWasRaw = false;
    for (final row in rows.whereType<Map<String, dynamic>>()) {
      final raw =
          row['role'] == 'user' &&
          row['job'] == null &&
          row['system'] == null &&
          row['authored'] != true;
      final message = _message(row);
      if (message == null) {
        legacySource = null;
        previousWasRaw = false;
        continue;
      }
      // Old clients sometimes saved both a queued process bubble and its
      // typed start card. Only collapse that adjacent raw/typed pair.
      if (previousWasRaw &&
          row['system'] != null &&
          message.system?.kind == SystemTurnKind.processDone &&
          messages.last.system?.kind == SystemTurnKind.processDone &&
          messages.last.text == message.text) {
        messages.removeLast();
      }
      previousWasRaw = raw;
      if (legacySource != null &&
          message.role == ChatRole.assistant &&
          !message.interrupted) {
        legacySource.appendReply(message.text);
        continue;
      }
      legacySource = message.foldsReply && !row.containsKey('reply')
          ? message
          : null;
      messages.add(message);
    }
    return messages;
  }

  Future<void> saveChat(
    String account,
    String name,
    Iterable<ChatMessage> messages,
  ) => _write(
    account,
    'chat',
    name,
    _recent(
      messages.toList().reversed.expand(
        (m) => [
          if ((m.role == ChatRole.user || m.role == ChatRole.assistant) &&
              !m.streaming &&
              (m.text.trim().isNotEmpty || m.reply?.isNotEmpty == true))
            {
              'role': m.role.name,
              'text': m.text,
              'time': m.time.millisecondsSinceEpoch,
              'message_id': m.messageId,
              'row_id': ?m.rowId,
              'reply_to': ?m.quote?.toJson(),
              'interrupted': m.interrupted,
              if (m.authored) 'authored': true,
              'job': ?m.scheduledJob,
              if (m.foldsReply || m.reply != null) 'reply': m.reply,
              if (m.system case final system?)
                'system': {
                  'kind': system.kind.name,
                  'sender': ?system.sender,
                  'handle': ?system.handle,
                  'summary': system.summary,
                },
            },
        ],
      ),
    ),
  );

  Future<List<GroupEvent>> group(String account, String roomId) async =>
      (await _read(
        account,
        'group',
        roomId,
      )).map(GroupEvent.fromJson).nonNulls.toList();

  Future<void> saveGroup(String account, String roomId, List<GroupEvent> log) =>
      _write(
        account,
        'group',
        roomId,
        _recent(
          log.reversed.expand(
            (e) => [
              if ((e.isUserMessage || e.isMemberMessage) &&
                  e.text.trim().isNotEmpty)
                {
                  'seq': e.seq,
                  'event_id': e.eventId,
                  'kind': e.kind,
                  'actor': {
                    'kind': e.actorKind,
                    'id': e.actorId,
                    if (e.actorProfile.isNotEmpty) 'profile': e.actorProfile,
                  },
                  'created_at': _seconds(e.createdAt),
                  'payload': {'text': e.text, 'member_id': e.memberId},
                },
            ],
          ),
        ),
      );

  static String _recent(Iterable<Map<String, Object?>> newestRows) {
    final newestFirst = <String>[];
    var bytes = 2;
    for (final row in newestRows) {
      if (newestFirst.length == messageLimit) break;
      final encoded = jsonEncode(row);
      final size = utf8.encode(encoded).length + 1;
      if (size + 2 > _snapshotBytes) continue;
      if (bytes + size > _snapshotBytes) break;
      bytes += size;
      newestFirst.add(encoded);
    }
    return '[${newestFirst.reversed.join(',')}]';
  }

  static ChatMessage? _message(Map<String, dynamic> row) {
    final message =
        ChatMessage(
            role: ChatRole.values.byName(row['role'] as String),
            text: row['text'] as String,
            messageId: row['message_id'] as String?,
            rowId: row['row_id'] as int?,
            quote: MessageQuote.fromJson(row['reply_to']),
            time: DateTime.fromMillisecondsSinceEpoch(row['time'] as int),
          )
          ..interrupted = row['interrupted'] == true
          ..scheduledJob = row['job'] is String
              ? CronJob.displayName(row['job'] as String)
              : null
          ..reply = row['reply'] as String?;
    message.authored = row['authored'] == true;
    final savedSystem = row['system'];
    final oldDelegation =
        savedSystem is Map &&
        savedSystem['kind'] == SystemTurnKind.delegationDone.name;
    if (message.role == ChatRole.user &&
        !message.authored &&
        message.scheduledJob == null &&
        (savedSystem == null || oldDelegation)) {
      final notice = GatewayNotice.parse(message.text);
      if (notice == GatewayNotice.hidden) return null;
      if (notice != null &&
          (savedSystem == null ||
              notice.job != null ||
              notice.system?.kind == SystemTurnKind.delegationBatch ||
              notice.system?.kind == SystemTurnKind.delegationFailed)) {
        message
          ..text = notice.body
          ..scheduledJob = notice.job
          ..system = notice.system;
        return message;
      }
    }
    if (row['system'] case final Map<String, dynamic> system) {
      // 1.0.42 stored projected cron reports as anonymous Hob messages.
      // Recover the job title without losing the saved report or its reply.
      if (message.role == ChatRole.user &&
          !message.authored &&
          system['kind'] == SystemTurnKind.agentMessage.name &&
          system['sender'] == null &&
          system['handle'] == null) {
        final job = ScheduledOutput.displayJob(system['summary']);
        if (job != null) {
          message.scheduledJob = job;
          if (message.reply?.trim() == '[SILENT]') message.reply = null;
          return message;
        }
      }
      message.system = SystemTurn(
        kind: SystemTurnKind.values.byName(system['kind'] as String),
        sender: system['sender'] as String?,
        handle: system['handle'] as String?,
        summary: system['summary'] as String,
      );
    }
    return message;
  }

  static double? _seconds(DateTime? time) =>
      time == null ? null : time.millisecondsSinceEpoch / 1000;

  static Map<String, Object?>? _summary(SessionSummary? s) => s == null
      ? null
      : {
          'id': s.id,
          'resolved_id': s.resolvedId,
          'preview': s.preview,
          'last_active': _seconds(s.lastActive),
          'message_count': s.messageCount,
        };

  static Map<String, Object?> _hob(Hob h) => {
    'name': h.name,
    'display_name': h.displayName,
    'description': h.description,
    'title': h.roleTitle,
    'is_default': h.isDefault,
    'canonical_session': _summary(h.canonical),
    'last_session': _summary(h.lastSession),
    'ui_meta': {
      Hob.metaKey: {
        'sectionId': h.sectionId,
        'sectionName': h.sectionName,
        'color': h.color,
        'shape': h.shape,
        'pinned': h.pinned,
        'hidden': h.hidden,
      },
    },
  };

  static Map<String, Object?> _room(GroupRoom r) => {
    'room_id': r.roomId,
    'name': r.name,
    'latest_seq': r.latestSeq,
    'authority_epoch': r.authorityEpoch,
    'created_at': _seconds(r.createdAt),
    'updated_at': _seconds(r.updatedAt),
    'members': [
      for (final m in r.members)
        {
          'member_id': m.memberId,
          'handle': m.handle,
          'profile': m.profile,
          'display_name': m.displayName,
        },
    ],
  };
}
