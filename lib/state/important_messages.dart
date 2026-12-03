import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../api/hermes_http.dart';
import '../api/models.dart';

class ImportantMessage {
  const ImportantMessage({
    required this.rowId,
    required this.targetId,
    required this.version,
    required this.marked,
    required this.time,
    required this.role,
    required this.preview,
    this.messageUid,
  });

  final int rowId;
  final int? targetId;
  final int version;
  final bool marked;
  final DateTime time;
  final ChatRole? role;
  final String preview;
  final String? messageUid;

  Map<String, Object?> toJson() => {
    'row_id': rowId,
    'target_id': targetId,
    'version': version,
    'marked': marked,
    'time': time.millisecondsSinceEpoch,
    'role': role?.name,
    'preview': preview,
    'message_uid': messageUid,
  };

  static ImportantMessage fromJson(Map<String, dynamic> json) =>
      ImportantMessage(
        rowId: json['row_id'] as int,
        targetId: json['target_id'] as int?,
        version: json['version'] as int,
        marked: json['marked'] as bool,
        time: DateTime.fromMillisecondsSinceEpoch(json['time'] as int? ?? 0),
        role: ChatRole.values.asNameMap()[json['role']],
        preview: json['preview'] as String? ?? '',
        messageUid: json['message_uid'] as String?,
      );

  ImportantMessage withMark(bool value, {int? target}) => ImportantMessage(
    rowId: rowId,
    targetId: target ?? targetId,
    version: version,
    marked: value,
    time: time,
    role: role,
    preview: preview,
    messageUid: messageUid,
  );

  bool identifies(ChatMessage message) =>
      (targetId != null && targetId == message.rowId) ||
      (messageUid != null && messageUid == message.messageUid);
}

class ImportantMessages extends ChangeNotifier {
  ImportantMessages({
    this.http,
    this.profile,
    this.readCache,
    this.writeCache,
    this.canSync,
  });

  final HermesHttp? http;
  final String? profile;
  final Future<String?> Function(String session)? readCache;
  final Future<void> Function(String session, String value)? writeCache;
  final bool Function()? canSync;

  final _confirmed = <int, ImportantMessage>{};
  final _pending = <int, ImportantMessage>{};
  String? _wantedSession;
  String? _session;
  bool _cacheRead = false;
  String? _lastCache;
  Future<void> _tail = Future.value();
  Future<void>? _refreshing;
  bool _disposed = false;
  bool loaded = false;
  bool loadFailed = false;
  bool unavailable = false;
  bool conflicted = false;

  bool get pending => _pending.isNotEmpty;
  bool pendingFor(ChatMessage message) =>
      _pending.values.any((entry) => entry.identifies(message));

  Iterable<ImportantMessage> get _display =>
      {..._confirmed, ..._pending}.values;
  List<ImportantMessage> get entries =>
      _display.where((entry) => entry.marked).toList()
        ..sort((a, b) => b.rowId.compareTo(a.rowId));

  static bool canMark(ChatMessage message) =>
      !message.streaming &&
      !message.interrupted &&
      (message.role == ChatRole.assistant || message.role == ChatRole.user) &&
      message.system == null &&
      message.scheduledJob == null &&
      (message.text.trim().isNotEmpty || message.attachments.isNotEmpty);

  Map<ImportantMessage, ChatMessage> resolve(
    String? session,
    Iterable<ChatMessage> transcript,
  ) {
    if (session != _session) return {};
    final originals = <int, ChatMessage>{};
    final byUid = <String, ChatMessage>{};
    for (final message in transcript) {
      if (message.rowId case final id?) originals[id] = message;
      if (message.messageUid case final uid?) byUid[uid] = message;
    }
    return {
      for (final mark in entries)
        mark: ?(byUid[mark.messageUid] ?? originals[mark.targetId]),
    };
  }

  void useSession(String? session) {
    if (_wantedSession == session) return;
    _wantedSession = session;
    if (session == null) return;
    unawaited(load());
  }

  Future<T> _queue<T>(Future<T> Function() work) {
    final result = _tail.then((_) => work());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> load() {
    if (_disposed || _wantedSession == null || http == null) {
      return Future.value();
    }
    return _refreshing ??= _queue(_refresh).whenComplete(() {
      _refreshing = null;
      if (!_disposed && _wantedSession != _session) unawaited(load());
    });
  }

  static const _path = '/api/hobs/important-messages';

  Map<String, String> _query(String session) => {
    'profile': profile!,
    'session_id': session,
  };

  Iterable<ImportantMessage> _decode(Object? data) => (data as List).map(
    (value) => ImportantMessage.fromJson(value as Map<String, dynamic>),
  );

  void _adopt(Object? data) {
    final entries = _decode(data).toList();
    _confirmed
      ..clear()
      ..addEntries(entries.map((entry) => MapEntry(entry.rowId, entry)));
  }

  Future<void> _cache(
    String session, {
    Map<int, ImportantMessage>? pending,
  }) async {
    final value = jsonEncode({
      'confirmed': _confirmed.values.map((entry) => entry.toJson()).toList(),
      'pending': (pending ?? _pending).values
          .map((entry) => entry.toJson())
          .toList(),
    });
    if (value == _lastCache) return;
    await writeCache?.call(session, value);
    _lastCache = value;
  }

  Future<void> _refresh() async {
    final session = _wantedSession;
    if (_disposed || session == null) return;
    if (_session != session) {
      _session = session;
      _confirmed.clear();
      _pending.clear();
      loaded = false;
      loadFailed = false;
      unavailable = false;
      conflicted = false;
      _cacheRead = false;
      _lastCache = null;
      _notify();
    }
    if (!_cacheRead) {
      _cacheRead = true;
      try {
        final raw = await readCache?.call(session);
        if (raw != null) {
          final cache = jsonDecode(raw) as Map;
          final pending = _decode(cache['pending']).toList();
          _adopt(cache['confirmed']);
          _pending.addEntries(
            pending.map((entry) => MapEntry(entry.rowId, entry)),
          );
          _lastCache = raw;
          loaded = true;
          _notify();
        }
      } catch (_) {
        // A cache error must not prevent server reads.
      }
    }
    if (canSync?.call() == false) {
      loadFailed = !loaded;
      _notify();
      return;
    }

    try {
      final result =
          await http!
                  .getJson(_path, query: _query(session))
                  .timeout(const Duration(seconds: 5))
              as Map;
      if (_disposed || _wantedSession != session) return;
      _adopt(result['entries']);
      loaded = true;
      loadFailed = false;
      unavailable = false;
      _notify();
      for (final entry in _pending.values.toList()) {
        if (_disposed || _wantedSession != session) return;
        try {
          final update = await http!.postJson(
            _path,
            {
              'row_id': entry.targetId ?? entry.rowId,
              'marked': entry.marked,
              'expected_version': entry.version,
            },
            query: _query(session),
            timeout: const Duration(seconds: 5),
          ) as Map;
          if (_disposed || _wantedSession != session) return;
          _adopt(update['entries']);
          if (update['accepted'] != true) conflicted = true;
        } on HermesHttpException catch (error) {
          if (error.statusCode != 404 && error.statusCode != 422) rethrow;
          conflicted = true;
        }
        _pending.remove(entry.rowId);
        await _saveConfirmed(session);
        _notify();
      }
      await _saveConfirmed(session);
    } catch (error) {
      if (_disposed || _wantedSession != session) return;
      loadFailed = !loaded;
      if (error is HermesHttpException &&
          error.statusCode == 404 &&
          error.body is Map &&
          (error.body as Map)['detail'] == 'Not Found') {
        unavailable = true;
      }
    } finally {
      _notify();
    }
  }

  Future<void> _saveConfirmed(String session) async {
    try {
      await _cache(session);
    } catch (_) {
      // The server already confirmed the result. Retrying a cached action
      // remains safe because the server compares the desired state and version.
    }
  }

  Future<bool> toggle(
    String session,
    ChatMessage message,
    List<ChatMessage> transcript,
  ) {
    final rowId = message.rowId;
    if (rowId == null || !canMark(message) || !transcript.contains(message)) {
      return Future.value(false);
    }
    return _queue(() async {
      if (_disposed ||
          unavailable ||
          !loaded ||
          session != _session ||
          session != _wantedSession) {
        return false;
      }
      final existing = _display
          .where((entry) => entry.identifies(message))
          .firstOrNull;
      final text = message.text.trim();
      final preview =
          (text.isEmpty
                  ? message.attachments.map((a) => a.name).join(', ')
                  : text)
              .replaceAll(RegExp(r'\s+'), ' ');
      final chars = preview.runes.take(161).toList();
      final entry =
          existing ??
          ImportantMessage(
            rowId: rowId,
            targetId: rowId,
            version: 0,
            marked: false,
            time: message.time,
            role: message.role,
            messageUid: message.messageUid,
            preview: chars.length > 160
                ? '${String.fromCharCodes(chars.take(160))}…'
                : preview,
          );
      return _change(
        session,
        entry.withMark(entry.marked, target: rowId),
        !entry.marked,
      );
    }).whenComplete(() => unawaited(load()));
  }

  Future<bool> remove(ImportantMessage mark) => _queue(() async {
    final session = _session;
    if (_disposed ||
        unavailable ||
        !loaded ||
        session == null ||
        session != _wantedSession) {
      return false;
    }
    return _change(
      session,
      _pending[mark.rowId] ?? _confirmed[mark.rowId] ?? mark,
      false,
    );
  }).whenComplete(() => unawaited(load()));

  Future<bool> _change(
    String session,
    ImportantMessage entry,
    bool marked,
  ) async {
    final next = {..._pending};
    final confirmed = _confirmed[entry.rowId];
    final previous = _pending[entry.rowId];
    // An offline user can undo a pending change. Keep the original version
    // for retries, even if a refresh subsequently observes a newer version.
    if (previous != null) {
      if (marked != previous.marked) next.remove(entry.rowId);
    } else {
      next[entry.rowId] = (confirmed ?? entry).withMark(
        marked,
        target: entry.targetId,
      );
    }
    try {
      await _cache(session, pending: next);
    } catch (_) {
      return false;
    }
    if (_disposed || session != _wantedSession) return false;
    _pending
      ..clear()
      ..addAll(next);
    conflicted = false;
    _notify();
    return true;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
