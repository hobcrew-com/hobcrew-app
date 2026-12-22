import '../api/hermes_http.dart';
import '../api/models.dart';
import 'chat_controller.dart';

typedef TimelineEntry = ({int id, DateTime time, String preview});

/// Use the durable session, never the temporary websocket handle.
typedef TimelineScope = ({HermesHttp http, String profile, String session});

class TimelinePage {
  const TimelinePage(this.scope, this.messages, this.more, this.listOffset);
  final TimelineScope scope;
  final List<ChatMessage> messages;
  final bool more;
  final double listOffset;
}

/// Read-only. Never put a partial or compacted history into the live chat.
class ChatTimeline {
  ChatTimeline(this.scope, {required this.active});
  final TimelineScope scope;
  final bool Function() active;

  Future<Map> _get(String path, Map<String, String> params) async {
    if (!active()) throw StateError('Closed conversation');
    final json = await scope.http
        .getJson(
          '/api/sessions/${Uri.encodeComponent(scope.session)}/$path',
          query: {'profile': scope.profile, ...params},
        )
        .timeout(const Duration(seconds: 20));
    if (!active() ||
        json is! Map ||
        json['profile'] != scope.profile ||
        json['session_id'] != scope.session ||
        json['pagination'] is! Map) {
      throw const FormatException('Invalid timeline response');
    }
    return json;
  }

  /// Hermes walks forward by logical cursor. A cursor can differ from the
  /// displayed row id after compaction. Only reverse after the last page.
  Future<List<TimelineEntry>> entries() async {
    final items = <int, TimelineEntry>{};
    final cursors = <int>{};
    int? after;
    do {
      final result = await _get('timeline', {
        'limit': '500',
        if (after != null) 'after_row_id': '$after',
      });
      final rows = result['entries'] as List;
      for (final row in rows) {
        final id = row['row_id'];
        final time = epochToDate(row['timestamp']);
        final text = row['preview'];
        if (id is! int ||
            id <= 0 ||
            time == null ||
            text is! String ||
            text.trim().isEmpty) {
          continue;
        }
        items[id] = (id: id, time: time, preview: text.trim());
      }
      final page = result['pagination'] as Map;
      if (page['has_more'] == false) break;
      after = page['next_cursor'] as int?;
      if (after == null || after <= 0 || rows.isEmpty || !cursors.add(after)) {
        throw const FormatException('Invalid timeline cursor');
      }
    } while (true);
    return items.values.toList().reversed.toList();
  }

  Future<TimelinePage> select(int id, double offset) async {
    final result = await _get('messages/around', {
      'row_id': '$id',
      'limit': '120',
    });
    final rows = result['messages'] as List;
    final page = result['pagination'] as Map;
    if (page['row_id'] != id ||
        rows.isEmpty ||
        rows.first['id'] != id ||
        rows.first['role'] != 'user') {
      throw const FormatException('Missing timeline message');
    }
    final messages = ChatController.historyToMessages([
      for (final row in rows.whereType<Map>())
        {
          ...row,
          'row_id': row['id'],
          'message_id': row['message_uid'],
          'text': row['display_content'] ?? row['content'] ?? row['text'],
        },
    ]);
    if (messages.isEmpty || messages.first.rowId != id) {
      throw const FormatException('Hidden timeline message');
    }
    return TimelinePage(scope, messages, page['has_newer'] == true, offset);
  }
}
