import 'dart:convert';

import 'package:crypto/crypto.dart';

/// A standalone Hob and its example from the shared marketplace catalog.
class MarketplaceHob {
  const MarketplaceHob({
    required this.id,
    required this.name,
    required this.englishName,
    required this.needsWeb,
    required this.shape,
    required this.color,
    required this.cs,
    required this.en,
    this.cover,
  });

  final String id;
  final String name;
  final String englishName;
  final bool needsWeb;
  final String shape;
  final String color;
  final MarketplaceHobCopy cs;
  final MarketplaceHobCopy en;
  final String? cover;

  String get profileName {
    const prefix = 'marketplace-';
    const maxLength = 64;
    if (prefix.length + id.length <= maxLength) return '$prefix$id';
    final suffix =
        '-${sha256.convert(utf8.encode(id)).toString().substring(0, 12)}';
    return '$prefix${id.substring(0, maxLength - prefix.length - suffix.length)}$suffix';
  }

  String nameFor(String language) => language == 'cs' ? name : englishName;

  MarketplaceHobCopy copyFor(String language) => language == 'cs' ? cs : en;

  String soulFor(String language) {
    final copy = copyFor(language);
    return '# ${nameFor(language)}\n\n${copy.instructions}';
  }

  static final _idPattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$');
  static bool supportsId(String id) =>
      _idPattern.firstMatch(id)?.end == id.length;

  factory MarketplaceHob.fromJson(Object? value) {
    final cover = value is Map ? value['cover'] : null;
    if (value
        case {
          'id': final String id,
          'name': {'cs': final String name, 'en': final String englishName},
          'needsWeb': final bool needsWeb,
          'shape': final String shape,
          'color': final String color,
          'copy': {'cs': final cs, 'en': final en},
        }
        when supportsId(id)) {
      return MarketplaceHob(
        id: id,
        name: name,
        englishName: englishName,
        needsWeb: needsWeb,
        shape: shape,
        color: color,
        cs: MarketplaceHobCopy.fromJson(cs),
        en: MarketplaceHobCopy.fromJson(en),
        cover: cover is String && cover == 'hobs/$id/cover.webp' ? cover : null,
      );
    }
    throw const FormatException('Unsupported Hob template');
  }
}

class MarketplaceHobCopy {
  const MarketplaceHobCopy({
    required this.role,
    required this.title,
    required this.summary,
    required this.description,
    required this.instructions,
    required this.exampleInput,
    required this.exampleOutput,
    required this.greeting,
  });

  final String role;
  final String title;
  final String summary;
  final String description;
  final String instructions;
  final String exampleInput;
  final String exampleOutput;
  final String greeting;

  factory MarketplaceHobCopy.fromJson(Object? value) {
    if (value case {
      'role': final String role,
      'title': final String title,
      'summary': final String summary,
      'description': final String description,
      'instructions': final String instructions,
      'exampleInput': final String exampleInput,
      'exampleOutput': final String exampleOutput,
      'greeting': final String greeting,
    }) {
      return MarketplaceHobCopy(
        role: role,
        title: title,
        summary: summary,
        description: description,
        instructions: instructions,
        exampleInput: exampleInput,
        exampleOutput: exampleOutput,
        greeting: greeting,
      );
    }
    throw const FormatException('Unsupported Hob template copy');
  }
}
