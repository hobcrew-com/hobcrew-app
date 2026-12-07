typedef SpokenPhrase = ({String text, String? locale});

final _quotedPhrase = RegExp(r'''„[^“\n]+“|“[^”\n]+”|«[^»\n]+»|"[^"\n]+"''');
const _translationLanguages = {
  'anglicky': 'en',
  'česky': 'cs',
  'francouzsky': 'fr-FR',
  'italsky': 'it-IT',
  'německy': 'de-DE',
  'portugalsky': 'pt-PT',
  'slovensky': 'sk-SK',
  'španělsky': 'es',
};
final _languageNames = _translationLanguages.keys.join('|');
final _phraseBoundary = RegExp(
  r'(?<![\p{L}\p{M}])'
  '(?:(?:se )?(?<before>$_languageNames) (?:se )?(?:řekne|píše|vyslovuje)'
  '|se (?:řekne|píše|vyslovuje) (?<after>$_languageNames))'
  r'''(?=[: \t„“«"]|$)(?:[ \t]*:)?[ \t]*'''
  '|'
  r"\b(?:se (?:řekne|píše)|znamená|means|translates to|you (?:say|write))\s+"
  r'|[:;][ \t]+|[.!?…][ \t]+(?=[\p{Lu}¿¡])|[ \t][–—][ \t]|\n+',
  caseSensitive: false,
  unicode: true,
);
final _word = RegExp(r'[\p{L}\p{M}]+', unicode: true);
final _languageTag = RegExp(r'^[a-z]{2,3}(?:-[a-zA-Z0-9]{2,8})*$');

String? _speechLocale(String? language, String defaultLanguage) {
  if (language == null || !_languageTag.hasMatch(language)) return null;
  final primary = language.split('-').first;
  if (primary == 'und' || primary == defaultLanguage.split('-').first) {
    return null;
  }
  return switch (language) {
    'cs' => 'cs-CZ',
    'en' => 'en-US',
    'es' => 'es-ES',
    _ => language,
  };
}

/// Detect phrases separately so a translation can change voice mid-sentence.
/// Adjacent phrases using the same voice are spoken together.
Future<List<SpokenPhrase>> planSpokenPhrases(
  String text,
  String defaultLanguage,
  Future<List<String?>> Function(List<String>) identify,
) async {
  final parts = <({String text, String? language})>[];
  String? nextLanguage;

  void appendPart(String text) {
    if (text.isEmpty) return;
    final hasWords = _word.hasMatch(text);
    parts.add((text: text, language: hasWords ? nextLanguage : null));
    if (hasWords) nextLanguage = null;
  }

  void appendProse(String prose) {
    var start = 0;
    for (final boundary in _phraseBoundary.allMatches(prose)) {
      appendPart(prose.substring(start, boundary.end));
      final name =
          boundary.namedGroup('before') ?? boundary.namedGroup('after');
      if (name != null) {
        nextLanguage = _translationLanguages[name.toLowerCase()];
      }
      start = boundary.end;
    }
    appendPart(prose.substring(start));
  }

  var start = 0;
  for (final quote in _quotedPhrase.allMatches(text)) {
    appendProse(text.substring(start, quote.start));
    appendPart(quote[0]!);
    start = quote.end;
  }
  appendProse(text.substring(start));

  final candidates = [
    for (var index = 0; index < parts.length; index++)
      if (parts[index].language == null &&
          _word.allMatches(parts[index].text).take(2).length == 2)
        index,
  ];
  final detected = candidates.isEmpty
      ? const <String?>[]
      : await identify([
          for (final index in candidates) parts[index].text.trim(),
        ]);
  final byIndex = {
    if (detected.length == candidates.length)
      for (var index = 0; index < candidates.length; index++)
        candidates[index]: detected[index],
  };
  final plan = <SpokenPhrase>[];
  final phrase = StringBuffer();
  String? locale;
  for (var index = 0; index < parts.length; index++) {
    final part = parts[index];
    final next = _word.hasMatch(part.text)
        ? _speechLocale(part.language ?? byIndex[index], defaultLanguage)
        : locale;
    if (next != locale && phrase.isNotEmpty) {
      final words = phrase.toString().trim();
      if (words.isNotEmpty) plan.add((text: words, locale: locale));
      phrase.clear();
    }
    locale = next;
    phrase.write(part.text);
  }
  final remaining = phrase.toString().trim();
  if (remaining.isNotEmpty) plan.add((text: remaining, locale: locale));
  return plan;
}
