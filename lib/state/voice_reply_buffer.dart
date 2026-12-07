import 'chat_voice.dart';

/// Queues complete sentences and any final remainder. Stream snapshots can
/// revise text already queued for speech, so a sentence is emitted only once.
class VoiceReplyBuffer {
  int _queuedSentences = 0;
  bool _finished = false;

  static final _whitespace = RegExp(r'\s+');
  static final _unfinishedLink = RegExp(
    r'!?\[[^\[\]\n]*$|!?\[[^\[\]\n]*\]\([^)\n]*$',
  );
  static final _boundary = RegExp(r'''[.!?…]+["“”’»)]*(?=\s|$)|\n+''');
  static final _wordBeforePeriod = RegExp(r'[\p{L}\d]+$', unicode: true);
  static const _abbreviations = {
    'aj',
    'apod',
    'atd',
    'cca',
    'dr',
    'etc',
    'ing',
    'mgr',
    'např',
    'prof',
    'resp',
    'str',
    'tj',
    'tzn',
    'tzv',
    'ul',
  };

  List<String> update(Iterable<String> parts, {required bool complete}) {
    if (_finished) return const [];
    _finished = complete;

    var text = '';
    for (final markdown in parts) {
      // Wait for Markdown link targets so a partial URL is never spoken.
      final link = complete ? null : _unfinishedLink.firstMatch(markdown);
      final part = spokenReply(
        link == null ? markdown : markdown.substring(0, link.start),
      );
      if (part.isEmpty) continue;
      final earlier = text.replaceAll(_whitespace, ' ');
      final current = part.replaceAll(_whitespace, ' ');
      // After tool activity the gateway can deliver the whole reply in its
      // last message, including the text displayed above the tool calls.
      text =
          text.isEmpty || current == earlier || current.startsWith('$earlier ')
          ? part
          : '$text\n$part';
    }

    final sentences = <String>[];
    var start = 0;
    for (final boundary in _boundary.allMatches(text)) {
      if (_isAbbreviation(text, start, boundary)) continue;
      final sentence = text.substring(start, boundary.end).trim();
      if (sentence.isNotEmpty) sentences.add(sentence);
      start = boundary.end;
    }
    if (complete) {
      final tail = text.substring(start).trim();
      if (tail.isNotEmpty) sentences.add(tail);
    }

    final fresh = sentences.skip(_queuedSentences).toList();
    _queuedSentences += fresh.length;
    return fresh;
  }

  static bool _isAbbreviation(String text, int start, Match boundary) {
    final punctuation = boundary[0]!;
    if (punctuation != '.') return false;
    final word = _wordBeforePeriod
        .firstMatch(text.substring(start, boundary.start))?[0]
        ?.toLowerCase();
    return word != null &&
        (word.length == 1 ||
            _abbreviations.contains(word) ||
            int.tryParse(word) != null);
  }
}
