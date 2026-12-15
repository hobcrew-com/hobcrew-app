import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/hermes_http.dart';

/// One instance per authenticated connection. Only explicit reads are sent,
/// never the initial local baseline of a newly installed device.
class ReadSync {
  ReadSync(this.http, this.storageKey, this.onChange);

  final HermesHttp http;
  final String storageKey;
  final void Function() onChange;
  final _pending = <String, int>{};
  final _remote = <String, int>{};
  bool _scheduled = false;
  bool _running = false;
  bool _closed = false;
  bool _loaded = false;
  DateTime? _retryAfter;

  static String key(String kind, String id, Object? generation) => sha256
      .convert(utf8.encode(jsonEncode([kind, id, generation])))
      .toString();

  int cursor(String key) => _remote[key] ?? 0;

  void close() => _closed = true;

  void mark(String key, int value) {
    if (_closed || value <= cursor(key) || value <= (_pending[key] ?? 0)) {
      return;
    }
    _pending[key] = value;
    if (!_scheduled) {
      _scheduled = true;
      scheduleMicrotask(() {
        _scheduled = false;
        unawaited(sync());
      });
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_closed) await prefs.setString(storageKey, jsonEncode(_pending));
    } catch (_) {
      // Keep the in-memory queue even if local storage is unavailable.
    }
  }

  Future<void> sync() async {
    if (_closed) return;
    if (_running) {
      if (_loaded && _pending.isNotEmpty) await _save();
      return;
    }
    _running = true;
    try {
      if (!_loaded) {
        try {
          final prefs = await SharedPreferences.getInstance();
          final saved = jsonDecode(prefs.getString(storageKey) ?? '{}') as Map;
          saved.forEach((k, v) {
            if (k is String && v is int && v > (_pending[k] ?? 0)) {
              _pending[k] = v;
            }
          });
        } catch (_) {
          // A missing or unreadable cache does not block server reads.
        }
        _loaded = true;
      }
      if (_pending.isNotEmpty) await _save();
      if (_retryAfter?.isAfter(DateTime.now()) == true) return;
      do {
        if (_closed) return;
        final batch = Map.fromEntries(_pending.entries.take(512));
        final result = await http.postJson('/api/hobcrew/read-markers', {
          'markers': batch,
        }, timeout: const Duration(seconds: 8));
        if (_closed || result is! Map || result['markers'] is! Map) return;
        final markers = Map<String, int>.from(result['markers'] as Map);
        _remote.addAll(markers);
        onChange();
        if (batch.isNotEmpty) {
          _pending.removeWhere((k, v) => (markers[k] ?? 0) >= v);
          await _save();
          if (batch.entries.any((e) => (markers[e.key] ?? 0) < e.value)) return;
        }
      } while (_pending.isNotEmpty);
    } on HermesHttpException catch (e) {
      if (e.statusCode == 404 || e.statusCode == 405) {
        _retryAfter = DateTime.now().add(const Duration(minutes: 15));
      }
    } catch (_) {
      // Retry on the next roster refresh or reconnect.
    } finally {
      _running = false;
    }
  }
}
