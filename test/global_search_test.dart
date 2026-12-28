import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/hermes_http.dart';
import 'package:hobs/api/models.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/l10n/strings_cs.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/state/global_search.dart';
import 'package:hobs/ui/global_search.dart';
import 'package:hobs/ui/chat_screen.dart';
import 'package:hobs/ui/hobs_screen.dart';
import 'package:hobs/ui/theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'credentials_test.dart' show settle, waitFor;
import 'fake_hermes_server.dart';
import 'notifications_test.dart' show FakeNotifier;
import 'gateway_notice_cases.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const s = StringsCs();
  setUp(() {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({'welcomeSeen': true});
    FlutterSecureStorage.setMockInitialValues({});
    Strings.current = s;
  });
  final hob = Hob(
    name: 'ucty',
    displayName: 'Účetní',
    canonical: SessionSummary(id: 'root', resolvedId: 'tip'),
  );
  test('search never credits a gateway notice to the user', () {
    for (final example in gatewayCases) {
      final hit = ConversationHit.fromResponse(hob, 'Review', {
        'results': [
          for (final fields in [
            {'snippet': example.raw},
            {'snippet': '…>>>Review<<<', 'display_kind': example.wire},
            {'snippet': 'My >>>Review<<<'},
          ])
            {'role': 'user', 'profile': 'ucty', 'session_id': 'tip', ...fields},
        ],
      });
      expect(hit?.snippet, 'My Review');
      expect(hit?.own, isTrue);
    }
  });

  test('only accepts message hits from the requested profile and canonical lineage', () {
    const row = {
      'role': 'assistant',
      'snippet': 'Tady je >>>faktura<<<.',
      'session_id': 'tip',
      'profile': 'ucty',
    };
    ConversationHit? parse(Map data) =>
        ConversationHit.fromResponse(hob, 'faktura', {
          'results': [data],
        });
    final question = ConversationHit(
      hob,
      'faktura',
      '…faktura za duben?',
      true,
    );
    expect(
      question.describes(
        ChatMessage(role: ChatRole.user, text: 'Kde je faktura za duben?'),
      ),
      isTrue,
    );
    expect(
      question.describes(
        ChatMessage(role: ChatRole.assistant, text: 'Kde je faktura za duben?'),
      ),
      isFalse,
    );
    expect(parse(row)?.snippet, 'Tady je faktura.');
    expect(
      parse({...row, 'session_id': 'segment', 'lineage_root': 'root'}),
      isNotNull,
    );
    for (final bad in [
      {'profile': 'another'},
      {'session_id': 'unrelated'},
      {'role': null},
      {'role': 'tool'},
      {'display_kind': 'hidden'},
      {'archived': true},
      {'snippet': ' '},
    ]) {
      expect(parse({...row, ...bad}), isNull);
    }
    expect(
      matchesSearch('Přišla faktura za účty', searchTerms('ucty fakt')),
      isTrue,
    );
    expect(matchesSearch('Jiná zpráva', searchTerms('faktura')), isFalse);
  });

  test(
    'a cancelled query cannot publish stale results or queue other profiles',
    () async {
      final server = FakeHermesServer()..holdSearch = Completer<void>();
      await server.start();
      final http = HermesHttp.demo(baseUrl: server.baseUrl);
      addTearDown(server.stop);
      addTearDown(http.close);
      await http.postJson('/auth/password-login', {
        'provider': 'basic',
        'username': 'u',
        'password': 'p',
      });
      final search = ConversationSearch(http);
      final out = <ConversationHit>[];
      final failures = <Hob>[];
      final list = server.roster
          .map(Hob.fromJson)
          .where((e) => e.name == 'cto')
          .toList();
      final old = search.run(
        'monitoring',
        List.filled(7, list.first),
        onHit: out.add,
        onFailure: failures.add,
      );
      await waitFor(() => server.searches.length == 3);
      search.cancel();
      server.holdSearch!.complete();
      await old;
      expect(server.searches, hasLength(3));
      expect(out, isEmpty);
      expect(failures, isEmpty);
      await search.run(
        'monitoring',
        list,
        onHit: out.add,
        onFailure: failures.add,
      );
      expect(out.single.hob.name, 'cto');
    },
  );

  test('excerpts retain whole words around the match', () {
    String excerpt(String text, String term) =>
        text.substring(searchExcerptStart(text, text.indexOf(term)));
    const message =
        'Use the audited **11.5 M EUR**. The preliminary figure missed two late invoices.';
    expect(excerpt(message, 'invoices'), 'missed two late invoices.');
    expect(excerpt('Krátká faktura', 'faktura'), 'Krátká faktura');
    const longWord = 'dlouhýnezkrácenýidentifikátor12345';
    expect(excerpt('Oznámení z aplikace $longWord', '12345'), longWord);
    expect(
      excerpt(
        'Připomínka k vyúčtování za minulý měsíc 🧾\n  nová faktura',
        'faktura',
      ),
      'měsíc 🧾\n  nová faktura',
    );
  });

  testWidgets('Command-K focuses idle search, after blur and from Account', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(notifier: FakeNotifier())..phase = AuthPhase.signedIn;
    addTearDown(app.dispose);
    await t.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(
          theme: HobsTheme.lightTheme(),
          home: const HobsScreen(),
        ),
      ),
    );
    await t.pumpAndSettle();
    Future<void> nativeSearch() async {
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        'hobcrew/search',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('focusSearch'),
        ),
        null,
      );
      await t.pumpAndSettle();
    }

    await nativeSearch();
    expect(find.text(s.welcomeTitle), findsOneWidget);
    await t.tap(find.text(s.welcomeStart));
    await t.pumpAndSettle();
    final field = find.byType(TextField).first;
    final focus = t.widget<TextField>(field).focusNode!;
    Future<void> jump() async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft, platform: 'macos');
      await t.sendKeyEvent(LogicalKeyboardKey.keyK, platform: 'macos');
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft, platform: 'macos');
      await t.pumpAndSettle();
      expect(focus.hasPrimaryFocus, isTrue);
    }

    expect(focus.hasFocus, isFalse);
    await jump();
    await t.enterText(field, 'invoices');
    focus.unfocus();
    await t.pumpAndSettle();
    await jump();
    await t.tap(find.byIcon(Icons.person_outline));
    await t.pumpAndSettle();
    expect(focus.hasFocus, isFalse);
    await jump();
    focus.unfocus();
    await t.pumpAndSettle();
    app.locked = true;
    await nativeSearch();
    expect(focus.hasFocus, isFalse);
    app.locked = false;
    await nativeSearch();
    expect(focus.hasPrimaryFocus, isTrue);
    final controller = t.widget<TextField>(field).controller!;
    expect(controller.selection.textInside(controller.text), 'invoices');
    await t.pumpWidget(const SizedBox());
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  for (final width in [320.0, 390.0, 800.0, 1280.0]) {
    testWidgets(
      'personal chat search at width $width, retry, preview, paging and return',
      (t) async {
        t.view.physicalSize = Size(width, width == 320 ? 670 : 820);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final app = AppState(notifier: FakeNotifier());
        final server = FakeHermesServer()..canonical = true;
        server.roster = [
          for (final (name, title) in [
            ('ucty', 'Účetní'),
            ('web', 'Správce webu'),
            ('hidden', 'Skrytý'),
          ])
            {
              'name': name,
              'ui_meta': {
                'hermes-bots': {'title': title, 'hidden': name == 'hidden'},
              },
              'canonical_session': {
                'id': 'chat-$name',
                'last_active': 1795186000,
                'message_count': 3,
              },
            },
        ];
        server.restHistoryByProfile['ucty'] = [
          {'role': 'user', 'text': 'První faktura', 'timestamp': 1795186101},
          for (var i = 0; i < 100; i++)
            {
              'role': 'assistant',
              'text': 'Další položka $i',
              'timestamp': 1795186102 + i,
            },
          {
            'role': 'assistant',
            'text': 'Faktura za kancelář',
            'timestamp': 1795186400,
          },
          {
            'role': 'user',
            'text':
                'Přišla po několika připomínkách konečně i faktura za energie?',
            'timestamp': 1795186500,
          },
        ];
        server.restHistoryByProfile['web'] = [
          {
            'role': 'user',
            'display_kind': 'internal_notification',
            'text': 'Message from 🤖 Analytik (@analytik): Co je to za platbu?',
            'timestamp': 1795186250,
          },
          {
            'role': 'assistant',
            'text': 'Faktura za doménu',
            'timestamp': 1795186300,
          },
        ];
        server.searchFailures.add('web');
        addTearDown(server.stop);
        await t.runAsync(() async {
          await server.start();
          await app.login(
            serverUrl: server.baseUrl.toString(),
            username: 'u',
            password: 'p',
          );
          await settle(app);
        });
        await t.pumpWidget(
          ChangeNotifierProvider.value(
            value: app,
            child: MaterialApp(
              theme: HobsTheme.lightTheme(),
              home: const HobsScreen(),
            ),
          ),
        );
        await t.pumpAndSettle();
        Future<void> until(Finder f) async {
          for (var i = 0; i < 80 && f.evaluate().isEmpty; i++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 15)),
            );
            await t.pump(const Duration(milliseconds: 50));
          }
          expect(f, findsWidgets);
        }

        Future<void> type(String text) async {
          await t.enterText(find.byType(TextField).first, text);
          await t.pump();
          await t.pump(const Duration(milliseconds: 360));
        }

        final first = find.byKey(const ValueKey('search-message-ucty'));
        final second = find.byKey(const ValueKey('search-message-web'));
        await type('faktura');
        await until(first);
        await until(find.text(s.retry));
        expect(
          find.descendant(
            of: first,
            matching: find.text(
              '… konečně i faktura za energie?',
              findRichText: true,
            ),
          ),
          findsOneWidget,
        );
        expect(
          server.searches.map((r) => r.profile),
          unorderedEquals(['ucty', 'web']),
        );
        server.searchFailures.clear();
        await t.tap(find.text(s.retry));
        await t.pump();
        await until(second);
        expect(server.searches.where((r) => r.profile == 'ucty'), hasLength(1));
        await t.tap(find.widgetWithText(TextButton, s.hobsTitle));
        await t.pumpAndSettle();
        expect(first, findsNothing);
        await t.tap(find.widgetWithText(TextButton, s.searchMessages));
        await t.pump(const Duration(milliseconds: 400));
        await until(first);
        await t.tap(first);
        await t.pump();
        await until(find.text(s.searchCount(1, 2)));
        await t.pumpAndSettle();
        expect(find.byType(ConversationPreview), findsOneWidget);
        expect(app.openHob, isNull);
        expect(
          server.received.where((r) => r['method'] == 'prompt.submit'),
          isEmpty,
        );
        await t.tap(find.byTooltip(s.searchOlder));
        await t.pump();
        expect(find.text(s.searchCount(2, 2)), findsOneWidget);
        await t.tap(find.text(s.searchOlderMessages));
        await t.pump();
        await until(find.text(s.searchCount(3, 3)));
        final modifier = width >= 800
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        await t.sendKeyDownEvent(modifier);
        await t.sendKeyEvent(LogicalKeyboardKey.keyK);
        await t.sendKeyUpEvent(modifier);
        await t.pumpAndSettle();
        expect(find.byType(ConversationPreview), findsNothing);
        final field = t.widget<TextField>(find.byType(TextField).first);
        expect(field.focusNode!.hasPrimaryFocus, isTrue);
        expect(
          field.controller!.selection.textInside(field.controller!.text),
          'faktura',
        );
        await t.tap(first);
        await t.pumpAndSettle();
        await t.tap(
          width < 840 ? find.byType(BackButton) : find.byType(CloseButton),
        );
        await t.pumpAndSettle();
        expect(first, findsOneWidget);
        expect(app.query, 'faktura');
        await type('text-bez-výsledku');
        await until(find.text(s.nothingFound));
        await t.tap(find.byTooltip(s.clearSearch));
        await t.pumpAndSettle();
        expect(app.query, isEmpty);
        await type('doménu');
        await until(second);
        await t.tap(second);
        await t.pump();
        await until(find.text(s.searchCount(1, 1)));
        await t.pumpAndSettle();
        await t.tap(find.text(s.searchChat));
        await t.pump();
        await t.pump(const Duration(milliseconds: 450));
        await t.pump();
        await until(find.byType(ChatScreen));
        expect(app.openHob, 'web');
        expect(
          server.received.where((row) => row['method'] == 'prompt.submit'),
          isEmpty,
        );
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        app.dispose();
        await t.pump(const Duration(minutes: 2));
      },
      variant: width >= 800
          ? const TargetPlatformVariant({TargetPlatform.macOS})
          : const TargetPlatformVariant({TargetPlatform.android}),
    );
  }
}
