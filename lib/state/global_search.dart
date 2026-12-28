import 'dart:async';

import '../api/hermes_http.dart';
import '../api/models.dart';
import 'hob_names.dart';

/// The search API returns one snippet per conversation, not a row ID.
/// Only the Bot Chat visible in the roster is eligible for a preview.
class ConversationHit {
  const ConversationHit(this.hob, this.query, this.snippet, this.own);
  final Hob hob;
  final String query;
  final String snippet;
  final bool own;

  String get session => hob.canonical!.resumeId;

  bool stillVisible(List<Hob> roster) => roster.any(
    (b) => !b.hidden && b.name == hob.name && b.canonical?.resumeId == session,
  );

  /// A snippet can omit both ends of a message. Do not select a more recent
  /// reply just because it repeats the question's search terms.
  bool describes(ChatMessage message) {
    final user =
        message.role == ChatRole.user &&
        message.scheduledJob == null &&
        message.system == null;
    if (user != own) return false;
    String clean(String value) =>
        foldAccents(value.replaceAll(RegExp(r'\s+'), ' ').trim());
    final body = clean(message.displayedText);
    final excerpt = clean(snippet);
    if (body.contains(excerpt)) return true;
    final fragments = excerpt
        .split(RegExp(r'…|\.{3}'))
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty);
    return fragments.isNotEmpty && fragments.every(body.contains);
  }

  static ConversationHit? fromResponse(Hob hob, String query, Object? data) {
    if (data is! Map || data['results'] is! List) {
      throw const FormatException('Invalid search response');
    }
    final session = hob.canonical;
    if (hob.hidden || session == null) return null;
    for (final row in (data['results'] as List).whereType<Map>()) {
      if (row['profile'] != hob.name ||
          row['archived'] == true ||
          row['display_kind'] == 'hidden' ||
          (row['role'] != 'user' && row['role'] != 'assistant')) {
        continue;
      }
      final id = row['session_id'];
      if (id != session.resumeId &&
          id != session.id &&
          row['lineage_root'] != session.id) {
        continue;
      }
      final snippet = row['snippet'];
      if (snippet is! String || snippet.trim().isEmpty) continue;
      final text = snippet
          .replaceAllMapped(RegExp(r'>>>(.*?)<<<', dotAll: true), (m) => m[1]!)
          .trim();
      if (text.isEmpty || text == '[SILENT]') continue;
      if (row['role'] == 'user') {
        final notice = GatewayNotice.parse(text, row);
        if (notice != null) {
          if (notice.job == null || notice.body.isEmpty) continue;
          return ConversationHit(hob, query, notice.body, false);
        }
      }
      return ConversationHit(hob, query, text, row['role'] == 'user');
    }
    return null;
  }
}

/// Keep complete words in the context before the first highlighted match.
/// If the match is inside a long token, keep the start of that token too.
int searchExcerptStart(String text, int matchStart) {
  if (matchStart <= 30) return 0;
  final boundary = RegExp(r'\s+');
  final gap = boundary.allMatches(text, matchStart - 21).firstOrNull;
  if (gap != null && gap.end <= matchStart) return gap.end;
  return text.lastIndexOf(RegExp(r'\s'), matchStart - 1) + 1;
}

/// Compare complete words or prefixes returned by Hermes, tolerating accents.
List<String> searchTerms(String query) =>
    foldAccents(query)
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toSet()
        .toList()
      ..sort((a, b) => b.length.compareTo(a.length));

bool matchesSearch(String text, List<String> terms) {
  final folded = foldAccents(text);
  return terms.isNotEmpty && terms.every(folded.contains);
}

class ConversationSearch {
  ConversationSearch(this.http);
  final HermesHttp http;
  int _revision = 0;
  void cancel() => _revision++;

  Future<void> run(
    String query,
    List<Hob> roster, {
    required void Function(ConversationHit hit) onHit,
    required void Function(Hob hob) onFailure,
  }) async {
    final revision = ++_revision;
    final targets = roster
        .where((h) => !h.hidden && h.canonical != null)
        .iterator;
    if (query.trim().isEmpty) return;
    Future<void> worker() async {
      while (revision == _revision && targets.moveNext()) {
        final hob = targets.current;
        try {
          final result = await http
              .getJson(
                '/api/sessions/search',
                query: {'profile': hob.name, 'q': query.trim(), 'limit': '100'},
              )
              .timeout(const Duration(seconds: 12));
          if (revision != _revision) return;
          final hit = ConversationHit.fromResponse(hob, query, result);
          if (hit != null) onHit(hit);
        } catch (_) {
          if (revision == _revision) onFailure(hob);
        }
      }
    }

    await Future.wait(List.generate(3, (_) => worker()));
  }
}

class HistoryPage {
  const HistoryPage(this.rows, this.more, this.cursor);
  final List<Map> rows;
  final bool more;
  final String? cursor;

  static Future<HistoryPage> load(
    HermesHttp http,
    ConversationHit hit, {
    required int offset,
    String? cursor,
  }) async {
    final data = await http
        .getJson(
          '/api/sessions/${Uri.encodeComponent(hit.session)}/messages',
          query: {
            'profile': hit.hob.name,
            'order': 'latest',
            'limit': '100',
            'inline_images': 'false',
            'include_compacted': 'true',
            if (cursor != null)
              'before_cursor': cursor
            else
              'offset': '$offset',
          },
        )
        .timeout(const Duration(seconds: 15));
    if (data is! Map ||
        data['profile'] != hit.hob.name ||
        data['session_id'] != hit.session ||
        data['messages'] is! List) {
      throw const FormatException('Invalid history response');
    }
    final rows = (data['messages'] as List).whereType<Map>().toList();
    final page = data['pagination'];
    final next = page is Map ? page['next_cursor'] as String? : null;
    final more =
        rows.isNotEmpty &&
        page is Map &&
        page['has_more'] == true &&
        (next == null || next != cursor);
    return HistoryPage(rows, more, next);
  }
}
