import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/models.dart';
import 'package:hobs/l10n/strings_cs.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/state/chat_voice.dart';
import 'package:hobs/state/credentials_store.dart';
import 'package:hobs/state/hob_voice.dart';
import 'package:hobs/ui/hob_avatar.dart';
import 'package:hobs/ui/hob_detail_screen.dart';
import 'package:hobs/ui/hobs_screen.dart';
import 'package:hobs/ui/marketplace_display.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'credentials_test.dart' show settle;
import 'fake_hermes_server.dart';
import 'fake_voice_engine.dart';
import 'marketplace_fixture.dart';

class _VoiceProfileApp extends AppState {
  @override
  Future<HobSetup> hobSetup(Hob hob) async => const HobSetup();

  @override
  Future<List<ModelProvider>> modelProviders() async => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('screen', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    final cto = Hob(
      name: 'dev-cto',
      displayName: 'CTO',
      description: 'Vede vývoj',
      shape: 'circle',
      color: '#F0997B',
      meta: const {'title': 'CTO', 'shape': 'circle'},
    );

    /// Opens the profile on top of a page, the way the chat header does.
    Future<void> openProfile(WidgetTester tester, {Hob? hob}) async {
      final profile = hob ?? cto;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: AppState()..hobs = [profile],
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => HobDetailScreen.open(context, profile),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('the list opens the chat, never the profile', (tester) async {
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: AppState()..hobs = [cto],
          child: const MaterialApp(home: HobsScreen()),
        ),
      );
      expect(
        find.descendant(
          of: find.byKey(const PageStorageKey('hob-list')),
          matching: find.byType(HobAvatar),
        ),
        findsOneWidget,
      );
      expect(find.byTooltip('Upravit profil: CTO'), findsNothing);
    });

    testWidgets('the profile shows what the roster knows', (tester) async {
      await openProfile(tester);

      expect(find.byType(HobDetailScreen), findsOneWidget);
      expect(find.text('Profil Hobíka'), findsOneWidget);
      expect(find.text('@dev-cto'), findsOneWidget);
      await tester.dragUntilVisible(
        find.widgetWithText(TextField, 'Vede vývoj'),
        find.byType(ListView).last,
        const Offset(0, -150),
      );
      expect(find.widgetWithText(TextField, 'Vede vývoj'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'CTO'), findsOneWidget);
      // Offline: the model cannot be read, the rest stays editable.
      await tester.dragUntilVisible(
        find.textContaining('SOUL.md se nepodařilo'),
        find.byType(ListView).last,
        const Offset(0, -150),
      );
      expect(find.textContaining('SOUL.md se nepodařilo'), findsOneWidget);
    });

    testWidgets('an installed Hob uses the catalog cover of its template', (
      tester,
    ) async {
      final requests = <Uri>[];
      final catalog = marketplaceTestClient(
        archived: const ['chef'],
        illustrated: const ['chef'],
        onFetch: requests.add,
      );
      final chef = Hob(
        name: 'renamed-chef',
        displayName: 'Kuchařka',
        meta: const {'marketplaceHob': 'chef'},
      );
      final app = _VoiceProfileApp()..teamCatalog = catalog;
      addTearDown(app.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: app,
          child: MaterialApp(home: HobDetailScreen(hob: chef)),
        ),
      );
      await tester.pumpAndSettle();

      expect(requests.single, catalog.root.resolve('hobs/chef.json'));
      final cover = tester.widget<MarketplaceCover>(
        find.byType(MarketplaceCover),
      );
      expect(cover.uri, catalog.root.resolve('hobs/chef/cover.webp'));
      expect(find.text('Kuchařka'), findsOneWidget);
      expect(find.text('@renamed-chef'), findsOneWidget);
    });

    testWidgets(
      'profile voice settings preview and save an optional language',
      (tester) async {
        const s = StringsCs();
        const clara = SystemVoice(
          name: 'Clara',
          locale: 'en-US',
          identifier: 'clara',
        );
        final app = _VoiceProfileApp()
          ..accounts = const [
            ServerAccount(
              id: '',
              name: 'Crew',
              color: '#2F6B4A',
              serverUrl: 'https://crew.example',
              username: 'owner',
            ),
          ]
          ..hobs = [cto];
        final engine = FakeVoiceEngine()..voices = [clara];
        final voice = ChatVoice(engine);
        addTearDown(app.dispose);
        addTearDown(voice.dispose);
        const scope = (account: '', profile: 'dev-cto');
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(375, 700);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AppState>.value(value: app),
              ChangeNotifierProvider.value(value: voice),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (context) => TextButton(
                  onPressed: () => HobDetailScreen.open(context, cto),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        final heading = find.text(s.hobSpeechSettings);
        Future<void> openVoiceSection() async {
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();
          await tester.dragUntilVisible(
            heading,
            find.byType(ListView),
            const Offset(0, -180),
          );
          await tester.pumpAndSettle();
        }

        await openVoiceSection();
        final voiceTitle = tester.widget<Text>(heading);
        final theme = Theme.of(tester.element(heading));
        expect(voiceTitle.style?.color, theme.colorScheme.primary);
        expect(find.text(s.hobSpeechAppLanguage), findsOneWidget);
        expect(find.text(s.hobSpeechDefaultVoice), findsOneWidget);

        Future<void> select(int field, String label) async {
          final picker = find.byType(DropdownButton<String>).at(field);
          await tester.ensureVisible(picker);
          await tester.pumpAndSettle();
          await tester.tap(picker);
          await tester.pumpAndSettle();
          await tester.tap(find.text(label).last);
          await tester.pumpAndSettle();
        }

        await select(0, 'angličtina (Spojené státy)');
        await select(1, 'Clara');
        final preview = find.text(s.hobSpeechPreview);
        await tester.ensureVisible(preview);
        await tester.pumpAndSettle();
        await tester.tap(preview);
        await tester.pumpAndSettle();
        expect(engine.spoken, startsWith('Hi!'));
        expect(engine.selection?.locale, 'en-US');
        expect(engine.selection?.voiceId, clara.id);
        expect((await HobVoiceSettings.load(scope)).locale, isNull);

        await tester.tap(find.text(s.voiceStopReading));
        await tester.pumpAndSettle();
        final save = find.widgetWithText(FilledButton, s.save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect((await HobVoiceSettings.load(scope)).voiceId, clara.id);

        await openVoiceSection();
        expect(find.text('Clara'), findsOneWidget);
        await select(0, s.hobSpeechAppLanguage);
        await tester.tap(save);
        await tester.pumpAndSettle();
        final reset = await HobVoiceSettings.load(scope);
        expect(reset.locale, isNull);
        expect(reset.voiceId, isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('Kapitán shows each face option before an edit', (
      tester,
    ) async {
      final kapitan = Hob(
        name: 'default',
        displayName: 'Kapitán',
        isDefault: true,
        profileDisplayName: 'Kapitán',
      );
      await openProfile(tester, hob: kapitan);

      HobFace headerFace() =>
          tester.widget<HobAvatar>(find.byType(HobAvatar).first).face!;
      HobFace optionFace(String label) => tester
          .widget<HobAvatar>(
            find.descendant(
              of: find.byTooltip(label),
              matching: find.byType(HobAvatar),
            ),
          )
          .face!;

      expect(find.text('@kapitan'), findsOneWidget);
      expect(headerFace(), HobAvatar.faceOf(kapitan));
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Uložit'))
            .onPressed,
        isNull,
      );
      expect(optionFace('Obličej').blobSeed, 'default');
      expect(optionFace('Obličej').blobKind, isNull);
      for (final kind in HobAvatar.blobKinds.keys) {
        expect(optionFace('Obličej: $kind').blobKind, kind);
      }
      for (final shape in HobAvatar.pickableShapes) {
        expect(optionFace(shape).shape, shape);
      }

      final sun = optionFace('Obličej: sun');
      final sunOption = find.byTooltip('Obličej: sun');
      await tester.ensureVisible(sunOption);
      await tester.pumpAndSettle();
      await tester.tap(sunOption);
      await tester.pump();
      final preview = find.byKey(
        const ValueKey('hob-profile-appearance-preview'),
      );
      expect(tester.widget<HobAvatar>(preview).face, sun);
    });

    testWidgets('save wakes up on an edit, closing asks first', (tester) async {
      await openProfile(tester);
      FilledButton save() =>
          tester.widget(find.widgetWithText(FilledButton, 'Uložit'));
      expect(save().onPressed, isNull);

      final hexagon = find.byTooltip('hexagon');
      await tester.ensureVisible(hexagon);
      await tester.pumpAndSettle();
      await tester.tap(hexagon);
      await tester.pump();
      expect(save().onPressed, isNotNull);
      final preview = find.byKey(
        const ValueKey('hob-profile-appearance-preview'),
      );
      expect(tester.widget<HobAvatar>(preview).face!.shape, 'hexagon');

      // A generated face keeps its seed when the silhouette changes.
      final sun = find.byTooltip('Obličej: sun');
      await tester.ensureVisible(sun);
      await tester.pumpAndSettle();
      await tester.tap(sun);
      await tester.pump();
      final blob = tester.widget<HobAvatar>(preview);
      expect((blob.face!.blobSeed, blob.face!.blobKind), ('dev-cto', 'sun'));
      expect(find.text('Barva'), findsNothing);

      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(find.text('Zahodit neuložené změny?'), findsOneWidget);
      await tester.tap(find.text('Zahodit'));
      await tester.pumpAndSettle();
      expect(find.byType(HobDetailScreen), findsNothing);
    });
  });

  group('saving', () {
    late FakeHermesServer server;
    late AppState app;

    setUp(() async {
      HttpOverrides.global = null;
      server = FakeHermesServer();
      await server.start();
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      app = AppState();
      await app.login(
        serverUrl: server.baseUrl.toString(),
        username: 'u',
        password: 'p',
      );
      await settle(app);
    });

    tearDown(() async {
      app.dispose();
      await server.stop();
    });

    Map<String, dynamic> meta() =>
        (server.roster[0]['ui_meta'] as Map)['hermes-bots']
            as Map<String, dynamic>;

    test('appearance keeps the rest of the metadata', () async {
      await app.saveHobAppearance(
        app.hobNamed('cto')!,
        title: ' Šéf ',
        shape: 'hexagon',
        color: null,
      );
      expect(meta(), {
        'title': 'Šéf',
        'sectionId': 's1',
        'sectionName': 'Vibee.one',
        'pinned': true,
        'shape': 'hexagon',
        'custom': true,
      });

      await app.refreshHobs(silent: true);
      expect(app.hobNamed('cto')!.displayName, 'Šéf');
    });

    test('a stale revision is reread and retried', () async {
      await app.renameSection('section:s1', 'Klienti');
      final stale = app.hobNamed('cto')!;
      // Another client edits the hob: the app's copy is now one revision old.
      meta()['pinned'] = false;
      (server.roster[0]['ui_meta_revisions'] as Map)['hermes-bots'] = 7;
      server.configures.clear();

      await app.saveHobAppearance(
        stale,
        title: 'CTO',
        shape: stale.shape,
        color: '#000000',
      );
      expect(server.configures.length, 2);
      expect(meta()['pinned'], false);
      expect(meta()['color'], '#000000');
    });

    test('description goes through the profile command', () async {
      await app.saveHobDescription(app.hobNamed('cto')!, ' Vede vývoj ');
      expect(server.cliCalls, [
        ['profile', 'describe', 'cto', '--text', 'Vede vývoj'],
      ]);
      await app.refreshHobs(silent: true);
      expect(app.hobNamed('cto')!.description, 'Vede vývoj');
    });

    test('model is read, switched, confirmed and unset', () async {
      final hob = app.hobNamed('cto')!;
      final now = await app.hobSetup(hob);
      expect((now.provider, now.model), ('nous', 'hermes-4'));
      final providers = await app.modelProviders();
      expect(providers.map((p) => p.label), [
        'Nous (nous)',
        'Codex (openai-codex)',
      ]);
      expect(providers.last.models, ['gpt-6.2-sol']);

      expect(
        await app.saveHobModel(
          hob,
          provider: 'openai-codex',
          model: 'gpt-6.2-sol',
        ),
        isNull,
      );
      expect(server.profileModel['default'], 'gpt-6.2-sol');

      // An expensive model is not switched until the user confirms.
      expect(
        await app.saveHobModel(hob, provider: 'nous', model: 'hermes-4-pro'),
        'Pricey.',
      );
      expect(server.profileModel['default'], 'gpt-6.2-sol');
      await app.saveHobModel(
        hob,
        provider: 'nous',
        model: 'hermes-4-pro',
        confirmed: true,
      );
      expect(server.profileModel['default'], 'hermes-4-pro');

      await app.saveHobModel(hob, provider: '', model: '');
      expect(server.cliCalls.last, [
        '--profile',
        'cto',
        'config',
        'unset',
        'model',
      ]);
    });

    test('SOUL.md is read and replaced', () async {
      final hob = app.hobNamed('cto')!;
      expect((await app.hobSetup(hob)).soul, '# CTO\n\nVede vývoj.\n');

      await app.saveHobSoul(hob, '# CTO\n\nVede vývoj a testy.\n');
      expect(server.configures.last, {
        'name': 'cto',
        'soul': '# CTO\n\nVede vývoj a testy.',
      });
      expect((await app.hobSetup(hob)).soul, '# CTO\n\nVede vývoj a testy.');
    });
  });
}
