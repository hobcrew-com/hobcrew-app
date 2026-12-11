import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hobs/api/marketplace_hobs.dart';
import 'package:hobs/api/models.dart';
import 'package:hobs/api/team_catalog.dart';
import 'package:hobs/l10n/strings_cs.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/ui/chat_screen.dart';
import 'package:hobs/ui/hob_avatar.dart';
import 'package:hobs/ui/hobs_screen.dart';
import 'package:hobs/ui/marketplace_hob_view.dart';
import 'package:hobs/ui/team_catalog_screen.dart';

import 'credentials_test.dart' show settle;

import 'fake_hermes_server.dart';
import 'marketplace_fixture.dart';

void main() {
  const s = StringsCs();
  final template = marketplaceFixture('sample-template');

  Future<void> connect(FakeHermesServer server, AppState app) async {
    await server.start();
    await app.login(
      serverUrl: server.baseUrl.toString(),
      username: 'u',
      password: 'p',
    );
    await settle(app);
  }

  setUp(() {
    HttpOverrides.global = null;
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({'welcomeSeen': true});
  });

  test('reads additions from the server and resolves an archived ID', () async {
    final requests = <Uri>[];
    final listed = [template.id];
    final client = marketplaceTestClient(
      listed: listed,
      archived: const ['archived-template'],
      onFetch: requests.add,
    );
    final initial = await client.fetchHobs();
    expect(initial.single.id, template.id);
    expect(initial.single.soulFor('cs'), contains('Česky'));
    expect(initial.single.soulFor('fr'), initial.single.soulFor('en'));
    expect(await client.fetchHob(template.id), same(initial.single));

    listed.add('new-server-template');
    final updated = await client.fetchHobs();
    expect(updated.map((hob) => hob.id), listed);
    expect(await client.fetchHob(listed.last), same(updated.last));

    final archived = await client.fetchHob('archived-template');
    expect(archived.id, 'archived-template');
    await expectLater(
      client.fetchHob('../template'),
      throwsA(isA<TeamCatalogException>()),
    );
    expect(requests.map((uri) => uri.pathSegments.last), [
      'hobs.json',
      'hobs.json',
      'archived-template.json',
    ]);
  });

  test('long catalog IDs produce distinct valid Hermes profile names', () {
    final prefix = 'a' * 63;
    final one = marketplaceFixture('${prefix}b');
    final two = marketplaceFixture('${prefix}c');
    for (final hob in [one, two]) {
      expect(hob.profileName.length, 64);
      expect(AppState.hobNamePattern.hasMatch(hob.profileName), isTrue);
    }
    expect(one.profileName, isNot(two.profileName));
    expect(template.profileName, 'marketplace-sample-template');
  });

  test('rejects an unsupported template response', () async {
    final client = TeamCatalogClient(
      fetch: (_) async => '{"schema":2,"hobs":[]}',
    );
    await expectLater(client.fetchHobs(), throwsA(isA<TeamCatalogException>()));
  });

  testWidgets('Discover and the Hob detail use the original catalog avatar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppState()
      ..teamCatalog = marketplaceTestClient(listed: const ['chef']);
    addTearDown(app.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(home: TeamCatalogScreen(onAdded: (_) {})),
      ),
    );
    await tester.pumpAndSettle();

    final tile = find.byType(MarketplaceHobTile);
    Hob iconProfile(Finder parent) => tester
        .widget<HobAvatar>(
          find.descendant(of: parent, matching: find.byType(HobAvatar)),
        )
        .hob;

    final listProfile = iconProfile(tile);
    expect(listProfile.name, 'marketplace-chef');
    expect(
      find.descendant(of: tile, matching: find.byType(Image)),
      findsNothing,
    );
    final heading = tester.widget<Text>(find.text(s.marketplaceTaskHeading));
    expect(heading.style?.fontFamily, 'Fraunces');

    await tester.tap(tile);
    await tester.pumpAndSettle();
    final detail = find.byType(MarketplaceHobView);
    expect(
      find.descendant(of: detail, matching: find.byType(Image)),
      findsNothing,
    );
    final detailProfile = iconProfile(detail);
    expect(detailProfile.name, listProfile.name);
    expect(detailProfile.shape, listProfile.shape);
    expect(detailProfile.color, listProfile.color);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a template that uses the web shows the usual AI note', (
    tester,
  ) async {
    final app = AppState();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(
          home: MarketplaceHobView(
            template: marketplaceFixture('web-template', needsWeb: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(s.marketplaceAccessNote), findsOneWidget);
    expect(find.text(s.marketplaceAddHob), findsOneWidget);
  });

  test('only accepts the cover belonging to the Hob in this catalog', () {
    final catalog = marketplaceTestClient();
    for (final path in [
      'hobs/chef/cover.webp',
      'hobs/weather/cover.webp',
      'https://other.example/cover.webp',
      '../chef/cover.webp',
    ]) {
      final hob = MarketplaceHob.fromJson(
        marketplaceFixtureJson('chef', cover: path),
      );
      final valid = path == 'hobs/chef/cover.webp';
      expect(
        catalog.hobCoverOf(hob),
        valid ? catalog.root.resolve(path) : isNull,
      );
    }
  });

  testWidgets(
    'Discover shows a Hob thumbnail and a full-width cover on its detail',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: 48);
      addTearDown(tester.view.reset);
      final app = AppState()
        ..teamCatalog = marketplaceTestClient(
          listed: const ['chef'],
          illustrated: const ['chef'],
        );
      addTearDown(app.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: MaterialApp(home: TeamCatalogScreen(onAdded: (_) {})),
        ),
      );
      await tester.pumpAndSettle();
      final tile = find.byType(MarketplaceHobTile);
      final thumbnail = find.descendant(of: tile, matching: find.byType(Image));
      expect(tester.getSize(thumbnail), const Size(96, 72));
      final thumbImage = tester.widget<Image>(thumbnail).image as NetworkImage;
      expect(
        thumbImage.url,
        app.teamCatalog.root.resolve('hobs/chef/cover-480.webp').toString(),
      );

      await tester.tap(tile);
      await tester.pumpAndSettle();
      final detail = find.byType(MarketplaceHobView);
      final cover = find.descendant(of: detail, matching: find.byType(Image));
      final coverImage = tester.widget<Image>(cover).image as NetworkImage;
      expect(
        coverImage.url,
        app.teamCatalog.root.resolve('hobs/chef/cover.webp').toString(),
      );
      final coverBounds = tester.getRect(cover);
      expect(coverBounds.topLeft, Offset.zero);
      expect(coverBounds.width, 390);
      final back = tester.getRect(find.byType(BackButton));
      expect(back.top, greaterThanOrEqualTo(48));
      expect(coverBounds.contains(back.center), isTrue);
      expect(find.text(s.marketplaceAddHob), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(tile, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'provisions localized web template instructions without a schedule',
    () async {
      final server = FakeHermesServer();
      final app = AppState();
      addTearDown(server.stop);
      addTearDown(app.dispose);
      await connect(server, app);

      final webHob = marketplaceFixture('web-template', needsWeb: true);
      final hob = await app.addMarketplaceHob(webHob, 'en');
      expect(hob.displayName, webHob.nameFor('en'));
      expect(server.profileCreates.single['soul'], webHob.soulFor('en'));
      expect(server.cronAdds, isEmpty);
    },
  );

  test('an existing profile is reused without copying credentials', () async {
    final server = FakeHermesServer();
    final app = AppState();
    addTearDown(server.stop);
    addTearDown(app.dispose);
    await connect(server, app);

    final hob = await app.addMarketplaceHob(template, 'cs');
    expect(hob.displayName, template.name);
    expect(hob.meta['marketplaceHob'], template.id);
    expect(await app.addMarketplaceHob(template, 'en'), same(hob));
    final request = server.profileCreates.single;
    expect(request['clone_from'], isNull);
    expect(request['mirror_credentials'], isFalse);
    expect(request['share_auth'], isFalse);
    expect(request['no_skills'], isTrue);
    expect(request['soul'], template.soulFor('cs'));
    expect(server.cronAdds, isEmpty);
    expect(server.rooms, isEmpty);
  });

  test('retries a profile whose appearance was not saved', () async {
    final server = FakeHermesServer();
    final app = AppState();
    addTearDown(server.stop);
    addTearDown(app.dispose);
    await connect(server, app);
    final rpc = app.rpc!;
    await rpc.request('profiles.create', {
      'name': template.profileName,
      'soul': template.soulFor('cs'),
    });
    await app.refreshHobs();
    final hob = await app.addMarketplaceHob(template, 'en');
    expect(hob.displayName, template.nameFor('en'));
    expect(server.profileCreates, hasLength(1));
  });

  test('a name collision cannot overwrite an unrelated profile', () async {
    final server = FakeHermesServer();
    server.roster.add({'name': template.profileName, 'description': 'Mine'});
    final app = AppState();
    addTearDown(server.stop);
    addTearDown(app.dispose);
    await connect(server, app);

    await expectLater(app.addMarketplaceHob(template, 'cs'), throwsStateError);
    expect(server.configures, isEmpty);
    expect(server.profileCreates, isEmpty);
  });

  testWidgets('the standalone catalog can retry a failed request', (
    tester,
  ) async {
    var attempts = 0;
    final app = AppState()
      ..teamCatalog = marketplaceTestClient(
        onFetch: (_) {
          if (++attempts == 1) throw const TeamCatalogException('Unavailable');
        },
      );
    addTearDown(app.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: const MaterialApp(home: TeamCatalogScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(s.marketplaceLoadFailed), findsOneWidget);
    await tester.tap(find.text(s.retry));
    await tester.pumpAndSettle();
    expect(find.text(template.cs.title), findsOneWidget);
    expect(attempts, 2);
    await tester.pumpWidget(const SizedBox());
  });

  for (final embedded in [false, true]) {
    testWidgets('empty catalogs offer a next step (embedded: $embedded)', (
      tester,
    ) async {
      final app = AppState()
        ..teamCatalog = TeamCatalogClient(
          fetch: (_) async => '{"schema":1,"hobs":[],"teams":[]}',
        );
      addTearDown(app.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: MaterialApp(
            home: TeamCatalogScreen(onAdded: embedded ? (_) {} : null),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(s.marketplaceHobsEmpty), findsOneWidget);

      await tester.tap(find.widgetWithText(ChoiceChip, s.teamsSection));
      await tester.pumpAndSettle();
      expect(find.text(s.teamsEmpty), findsOneWidget);

      await tester.tap(
        find.widgetWithText(FilledButton, s.marketplaceBrowseHobs),
      );
      await tester.pumpAndSettle();
      expect(find.text(s.marketplaceHobsEmpty), findsOneWidget);

      await tester.tap(
        find.widgetWithText(FilledButton, s.marketplaceCreateCustomHob),
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, s.newHobNameLabel), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final reducedMotion in [false, true]) {
    testWidgets('catalog avatar follows reduced motion ($reducedMotion)', (
      tester,
    ) async {
      final app = AppState()..teamCatalog = marketplaceTestClient();
      addTearDown(app.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(disableAnimations: reducedMotion),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => TeamCatalogScreen.open(context),
                  child: Text(s.addHobTitle),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text(s.addHobTitle));
      await tester.pumpAndSettle();
      final avatar = find.byType(HobAvatar);
      final heroes = find.byType(Hero);
      final listBounds = tester.getRect(avatar);
      final listTag = reducedMotion ? null : tester.widget<Hero>(heroes).tag;
      expect(heroes, reducedMotion ? findsNothing : findsOneWidget);

      await tester.tap(find.text(template.cs.title));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      if (!reducedMotion) {
        expect(avatar, findsOneWidget);
        final flightBounds = tester.getRect(avatar);
        await tester.pumpAndSettle();
        final detailBounds = tester.getRect(avatar);
        expect(flightBounds, isNot(listBounds));
        expect(flightBounds, isNot(detailBounds));
        expect(tester.widget<Hero>(heroes).tag, listTag);
      } else {
        await tester.pumpAndSettle();
        expect(heroes, findsNothing);
        expect(avatar, findsOneWidget);
      }

      final detail = find.byType(MarketplaceHobView);
      expect(detail, findsOneWidget);
      Navigator.of(tester.element(detail)).pop();
      await tester.pumpAndSettle();
      expect(tester.getRect(avatar), listBounds);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('an existing chat resolves a retired template directly', (
    tester,
  ) async {
    final retired = marketplaceFixture('archived-template');
    final server = FakeHermesServer();
    server.roster.add({
      'name': retired.profileName,
      'ui_meta': {
        'hermes-bots': {'title': retired.name, 'marketplaceHob': retired.id},
      },
    });
    final requests = <Uri>[];
    final app = AppState()
      ..teamCatalog = marketplaceTestClient(
        archived: [retired.id],
        onFetch: requests.add,
      );
    addTearDown(() => tester.runAsync(server.stop));
    await tester.runAsync(() => connect(server, app));
    final hob = app.hobNamed(retired.profileName)!;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(home: ChatScreen(hob: hob)),
      ),
    );
    for (var i = 0; i < 80; i++) {
      if (find.text(retired.cs.greeting).evaluate().isNotEmpty) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text(retired.cs.greeting), findsOneWidget);
    expect(find.text(s.marketplaceInsertSample), findsOneWidget);
    expect(requests.map((uri) => uri.pathSegments.last), [
      'archived-template.json',
    ]);
    expect(server.profileCreates, isEmpty);
    await tester.pumpWidget(const SizedBox());
    app.dispose();
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('a server-only template opens a chat with its sample', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final template = marketplaceFixture('server-only-template');
    final server = FakeHermesServer();
    final app = AppState()
      ..teamCatalog = marketplaceTestClient(listed: [template.id]);
    addTearDown(() => tester.runAsync(server.stop));
    await tester.runAsync(() => connect(server, app));
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: const MaterialApp(home: HobsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(NavigationDestination, s.discover));
    await tester.pumpAndSettle();
    await tester.tap(find.text(template.cs.title));
    await tester.pumpAndSettle();
    expect(find.text(template.cs.exampleOutput), findsOneWidget);
    expect(find.text(template.cs.exampleInput), findsNothing);
    final add = find.text(s.marketplaceAddHob);
    expect(add.hitTestable(), findsOneWidget);

    final sample = find.text(s.marketplaceTrySample);
    await tester.ensureVisible(sample);
    await tester.pumpAndSettle();
    await tester.tap(sample);
    await tester.pumpAndSettle();
    expect(find.text(template.cs.exampleInput), findsOneWidget);
    expect(server.profileCreates, isEmpty);
    expect(add.hitTestable(), findsOneWidget);

    await tester.ensureVisible(add);
    await tester.tap(add);
    for (var i = 0; i < 80; i++) {
      if (find.text(s.marketplaceInsertSample).evaluate().isNotEmpty) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(ChatView), findsOneWidget);
    expect(app.openHob, template.profileName);
    expect(server.profileCreates, hasLength(1));
    expect(find.text(template.cs.greeting), findsOneWidget);

    await tester.tap(find.text(s.marketplaceInsertSample));
    await tester.pump();
    final composer = find.byType(EditableText);
    String composerText() =>
        tester.widget<EditableText>(composer).controller.text;
    expect(composerText(), template.cs.exampleInput);
    await tester.enterText(composer, 'Moje vlastní zadání');
    await tester.tap(find.text(s.marketplaceInsertSample));
    await tester.pump();
    expect(composerText(), 'Moje vlastní zadání');

    await tester.pumpWidget(const SizedBox());
    app.dispose();
    await tester.pump(const Duration(minutes: 1));
  });
}
