import 'dart:convert';

import 'package:hobs/api/marketplace_hobs.dart';
import 'package:hobs/api/team_catalog.dart';

final marketplaceFixtures = {
  for (final (id, name, englishName, needsWeb) in [
    ('chef', 'Kuchař', 'Cook', false),
    ('weather', 'Předpověď', 'Forecast', true),
    ('day-tripper', 'Výletník', 'Day Trip Planner', true),
    ('gardener', 'Zahradník', 'Gardener', false),
    ('linguist', 'Jazykář', 'Language Buddy', false),
    ('bara', 'Zápis', 'Minutes', false),
  ])
    id: {
      'id': id,
      'name': {'cs': name, 'en': englishName},
      'needsWeb': needsWeb,
      'shape': 'circle',
      'color': '#DDAABB',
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
    },
};

MarketplaceHob marketplaceFixture(String id) =>
    MarketplaceHob.fromJson(marketplaceFixtures[id]);

TeamCatalogClient marketplaceTestClient({void Function(Uri)? onFetch}) =>
    TeamCatalogClient(
      fetch: (uri) async {
        onFetch?.call(uri);
        if (uri.path.endsWith('/hobs.json')) {
          return jsonEncode({
            'schema': 1,
            'hobs': [
              for (final entry in marketplaceFixtures.entries)
                if (entry.key != 'bara') entry.value,
            ],
          });
        }
        final id = uri.pathSegments.last.replaceFirst('.json', '');
        if (marketplaceFixtures.containsKey(id)) {
          return jsonEncode({'schema': 1, 'hob': marketplaceFixtures[id]});
        }
        throw const TeamCatalogException('Not found');
      },
    );
