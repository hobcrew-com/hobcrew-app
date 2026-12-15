import 'dart:async';

import 'package:flutter/widgets.dart';

import '../api/hermes_rpc.dart';
import 'hob_names.dart';

final _marks = RegExp(r'[\u0300-\u036f]');
final _wordChar = RegExp(r'[\p{L}\p{N}_]', unicode: true);

String _foldPrompt(String text) => foldAccents(text.replaceAll(_marks, ''));

/// Map the winning match back to the original spelling, including combining
/// accents. Prefer a word boundary over an earlier match inside a word.
TextRange promptHighlight(String text, String query) {
  final folded = _foldPrompt(text);
  final key = _foldPrompt(query);
  if (key.isEmpty) return TextRange.empty;
  var start = folded.indexOf(key);
  if (start < 0) return TextRange.empty;
  for (var i = start; i >= 0; i = folded.indexOf(key, i + 1)) {
    if (i == 0 || !_wordChar.hasMatch(folded[i - 1])) {
      start = i;
      break;
    }
  }
  var original = 0;
  var offset = 0;
  var from = 0;
  for (final char in text.characters) {
    if (offset <= start) from = original;
    original += char.length;
    offset += _foldPrompt(char).length;
    if (offset >= start + key.length) {
      return TextRange(start: from, end: original);
    }
  }
  return TextRange.empty;
}

/// Match by grapheme so a decomposed accent or emoji is never split.
/// A correction with no remaining text needs the full preview instead.
String? inlineSuffix(String draft, String suggestion) {
  final line = draft.substring(draft.lastIndexOf('\n') + 1);
  if (line.isEmpty) return null;
  final prefix = suggestion.characters.take(line.characters.length).toString();
  if (prefix.length >= suggestion.length ||
      _foldPrompt(prefix) != _foldPrompt(line)) {
    return null;
  }
  return suggestion.substring(prefix.length);
}

/// Keep the original text for insertion. Fold the history once per RPC result.
class PromptIndex {
  PromptIndex(Iterable<String> entries)
    : _entries = [
        for (final text in entries) (text: text, folded: _foldPrompt(text)),
      ];

  final List<({String text, String folded})> _entries;

  void remember(String prompt) {
    _entries.removeWhere((entry) => entry.text == prompt);
    _entries.insert(0, (text: prompt, folded: _foldPrompt(prompt)));
    if (_entries.length > 1000) _entries.removeLast();
  }

  String? suggest(String draft) {
    final line = draft.substring(draft.lastIndexOf('\n') + 1);
    final query = _foldPrompt(line);
    if (query.trim().isEmpty) return null;
    final length = query.characters.length;
    String? word;
    String? inside;
    // Entries arrive newest first. Only a better rank can displace a match.
    for (final entry in _entries) {
      if (entry.text == line ||
          entry.text == draft ||
          (entry.text.contains('\n') && draft.endsWith('\n${entry.text}'))) {
        continue;
      }
      final candidate = entry.folded;
      if (candidate.startsWith(query)) return entry.text;
      if (length < 2 || word != null) continue;
      var at = candidate.indexOf(query);
      while (at > 0) {
        if (!_wordChar.hasMatch(candidate[at - 1])) {
          word = entry.text;
          break;
        }
        if (length >= 3) inside ??= entry.text;
        at = candidate.indexOf(query, at + 1);
      }
    }
    return word ?? inside;
  }
}

/// One direct chat, one authenticated socket and one profile. Never use
/// transcript rows as a fallback when the owner-only RPC isn't available.
class PromptHistory extends ChangeNotifier {
  PromptHistory(this.rpc, this.profile);

  final HermesRpc rpc;
  final String profile;
  static const _timeout = Duration(seconds: 5);
  PromptIndex? _index;
  DateTime? _checked;
  Future<void>? _pending;
  int _epoch = 0;
  bool _disposed = false;

  String? suggest(String draft) => _index?.suggest(draft);

  void reset() {
    _epoch++;
    _pending = null;
    _checked = null;
    _index = null;
    notifyListeners();
  }

  Future<void> refresh() {
    if (_disposed ||
        !rpc.canonical ||
        rpc.status != ConnectionStatus.connected) {
      return Future.value();
    }
    if (_pending != null) return _pending!;
    if (_checked != null &&
        DateTime.now().difference(_checked!) < const Duration(minutes: 1)) {
      return Future.value();
    }
    _checked = DateTime.now();
    return _pending = _load(_epoch);
  }

  Future<void> _load(int epoch) async {
    List<String>? entries;
    try {
      final result = await rpc.requestWith('prompt.history.list', {
        'profile': profile,
      }, timeout: _timeout);
      if (result case {'entries': List items}) {
        entries = items
            .whereType<String>()
            .where((s) => s.length <= 2000)
            .take(1000)
            .toList();
      }
    } catch (_) {
      // Older gateways, denied access and network failures disable suggestions.
    }
    if (_disposed || epoch != _epoch) return;
    _pending = null;
    _index = entries == null ? null : PromptIndex(entries);
    notifyListeners();
  }

  Future<void> remember(String text) async {
    final prompt = text.trim();
    if (prompt.isEmpty || prompt.length > 2000 || _disposed) return;
    final epoch = _epoch;
    await refresh();
    if (_disposed || epoch != _epoch || _index == null) return;
    try {
      final result = await rpc.requestWith('prompt.history.add', {
        'profile': profile,
        'text': prompt,
      }, timeout: _timeout);
      if (result is! Map || result['ok'] != true) throw const FormatException();
      if (_disposed || epoch != _epoch) return;
      _index?.remember(prompt);
    } catch (_) {
      if (_disposed || epoch != _epoch) return;
      _index = null;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _index = null;
    super.dispose();
  }
}
