import 'dart:convert';

import 'package:hobs/api/marketplace_hobs.dart';
import 'package:hobs/api/team_catalog.dart';

Map<String, Object> marketplaceFixtureJson(
  String id, {
  bool needsWeb = false,
  String? cover,
}) => {
  'id': id,
  'name': {'cs': 'Česky $id', 'en': 'English $id'},
  'needsWeb': needsWeb,
  'shape': 'circle',
  'color': '#DDAABB',
  'cover': ?cover,
  'copy': {
    for (final (lang, prefix) in [('cs', 'Česky'), ('en', 'English')])
      lang: {
        'role': '$prefix $id role',
        'title': '$prefix $id title',
        'summary': '$prefix $id summary',
        'description': '$prefix $id description',
        'instructions': '$prefix $id instructions',
        'exampleInput': '$prefix $id example input',
        'exampleOutput': '$prefix $id example output',
        'greeting': '$prefix $id greeting',
      },
  },
};

MarketplaceHob marketplaceFixture(String id, {bool needsWeb = false}) =>
    MarketplaceHob.fromJson(marketplaceFixtureJson(id, needsWeb: needsWeb));

TeamCatalogClient marketplaceTestClient({
  Iterable<String> listed = const ['sample-template'],
  Iterable<String> archived = const [],
  Iterable<String> illustrated = const [],
  void Function(Uri)? onFetch,
}) => TeamCatalogClient(
  fetch: (uri) async {
    onFetch?.call(uri);
    if (uri.path.endsWith('/hobs.json')) {
      return jsonEncode({
        'schema': 1,
        'hobs': [
          for (final id in listed)
            marketplaceFixtureJson(
              id,
              cover: illustrated.contains(id) ? 'hobs/$id/cover.webp' : null,
            ),
        ],
      });
    }
    final id = uri.pathSegments.last.replaceFirst('.json', '');
    if (listed.contains(id) || archived.contains(id)) {
      return jsonEncode({
        'schema': 1,
        'hob': marketplaceFixtureJson(
          id,
          cover: illustrated.contains(id) ? 'hobs/$id/cover.webp' : null,
        ),
      });
    }
    throw const TeamCatalogException('Not found');
  },
);
