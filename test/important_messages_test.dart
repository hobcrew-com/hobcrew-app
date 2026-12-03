import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/hermes_http.dart';
import 'package:hobs/api/hermes_rpc.dart';
import 'package:hobs/api/models.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/state/chat_controller.dart';
import 'package:hobs/state/credentials_store.dart';
import 'package:hobs/state/important_messages.dart';
import 'package:hobs/ui/chat_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'biometric_lock_test.dart' show FakeBiometrics;
import 'fake_hermes_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  final time = DateTime(2026, 12, 3, 18, 3);

  ChatMessage reply(int? id, {String text = 'Stejná odpověď.'}) =>
      ChatMessage(role: ChatRole.assistant, text: text, time: time, rowId: id);

  test('binds persisted IDs to live messages using the ordered transcript', () {
    final live = [reply(1), reply(null), reply(null, text: 'Nová odpověď.')];
    expect(
      ChatController.bindImportantMessageIds(live, [
        reply(1),
        reply(2),
        reply(3, text: 'Nová odpověď.'),
      ]),
      isTrue,
    );
    expect(live.map((message) => message.rowId), [1, 2, 3]);

    final notStoredYet = [reply(1), reply(null)];
    expect(
      ChatController.bindImportantMessageIds(notStoredYet, [reply(1)]),
      isFalse,
    );
    expect(notStoredYet.last.rowId, isNull);
  });

  test(
    'two devices sync and reject a stale offline add after a newer removal',
    () async {
      final server = FakeHermesServer();
      await server.start();
      addTearDown(server.stop);
      server.history = [
        {
          'role': 'assistant',
          'text': 'Stejná odpověď.',
          'timestamp': time.millisecondsSinceEpoch / 1000,
        },
      ];
      Future<HermesHttp> signedIn() async {
        final http = HermesHttp(baseUrl: server.baseUrl);
        addTearDown(http.close);
        await http.postJson('/auth/password-login', {
          'provider': 'basic',
          'username': 'u',
          'password': 'p',
        });
        return http;
      }

      final mobileHttp = await signedIn();
      final macHttp = await signedIn();
      String? cache;
      ImportantMessages mobileDevice() => ImportantMessages(
        http: mobileHttp,
        profile: 'cto',
        readCache: (_) async => cache,
        writeCache: (_, value) async => cache = value,
      );
      var mobile = mobileDevice();
      final mac = ImportantMessages(http: macHttp, profile: 'cto');
      addTearDown(() => mobile.dispose());
      addTearDown(mac.dispose);
      final history = [reply(1)];
      Future<void> start(ImportantMessages device) async {
        device.useSession('botchat');
        await device.load();
      }

      await start(mobile);
      await start(mac);
      expect(await mobile.toggle('botchat', history.single, history), isTrue);
      await mobile.load();
      await mac.load();
      expect(
        mac.resolve('botchat', history).values.single,
        same(history.single),
      );
      expect(await mac.remove(mac.entries.single), isTrue);
      await mac.load();
      await mobile.load();
      expect(mobile.entries, isEmpty);

      server.importantMessagesOffline = true;
      expect(await mobile.toggle('botchat', history.single, history), isTrue);
      await mobile.load();
      expect(mobile.pending, isTrue);
      mobile.dispose();
      mobile = mobileDevice();
      await start(mobile);
      expect(mobile.pending, isTrue);

      server.importantMessagesOffline = false;
      expect(await mac.toggle('botchat', history.single, history), isTrue);
      await mac.load();
      expect(await mac.remove(mac.entries.single), isTrue);
      await mac.load();
      await mobile.load();
      expect(mobile.entries, isEmpty);
      expect(mobile.pending, isFalse);
      expect(mobile.conflicted, isTrue);
    },
  );

  test(
    'secure writes keep accounts and chats apart and remove forgotten data',
    () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final store = CredentialsStore();
      await Future.wait([
        store.writeImportantMessages('one', 'chat-a', 'a'),
        store.writeImportantMessages('one', 'chat-b', 'b'),
        store.writeImportantMessages('two', 'chat-a', 'c'),
      ]);
      expect(await store.readImportantMessages('one', 'chat-a'), 'a');
      expect(await store.readImportantMessages('one', 'chat-b'), 'b');
      expect(await store.readImportantMessages('two', 'chat-a'), 'c');
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
      await store.forget('one');
      expect(await store.readImportantMessages('one', 'chat-a'), isNull);
      expect(await store.readImportantMessages('two', 'chat-a'), 'c');
    },
  );

  testWidgets('mark, reopen, jump to an older message and unmark it', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final server = FakeHermesServer();
    await tester.runAsync(server.start);
    addTearDown(server.stop);
    SharedPreferences.setMockInitialValues({
      'server_url': server.baseUrl.toString(),
      'username': 'u',
      'auto_login': true,
    });
    FlutterSecureStorage.setMockInitialValues({'password': 'p'});
    const answer = 'Piš je do Inboxu a přidej příjemce.';
    final timestamp = time.millisecondsSinceEpoch ~/ 1000;
    server.history = [
      {
        'role': 'user',
        'text': 'Kam psát vánoční nákupy?',
        'timestamp': timestamp - 1,
      },
      {'role': 'assistant', 'text': answer, 'timestamp': timestamp},
    ];

    Future<void> waitUntil(bool Function() condition) async {
      for (var i = 0; i < 250 && !condition(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 12)),
        );
        await tester.pump();
      }
      expect(condition(), isTrue);
    }

    AppState? currentApp;
    Future<ChatController> openChat() async {
      final app = currentApp = AppState(biometrics: FakeBiometrics());
      await tester.runAsync(app.init);
      await waitUntil(
        () =>
            app.hobNamed('cto') != null &&
            app.connection == ConnectionStatus.connected,
      );
      final hob = app.hobNamed('cto')!;
      final chat = (await tester.runAsync(() async => app.chatFor(hob)))!;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: MaterialApp(
            locale: const Locale('cs'),
            localizationsDelegates: const [
              Strings.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: Strings.supportedLocales,
            home: ChatScreen(hob: hob),
          ),
        ),
      );
      await waitUntil(
        () => chat.phase == ChatPhase.idle && chat.importantMessages.loaded,
      );
      await tester.pumpAndSettle();
      return chat;
    }

    Future<void> closeChat() async {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async => currentApp?.dispose());
      currentApp = null;
    }

    Future<void> openImportant() async {
      await tester.tap(find.byTooltip('Další možnosti'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Důležité zprávy'));
      await tester.pumpAndSettle();
    }

    try {
      final chat = await openChat();
      final copy = find.byTooltip('Kopírovat');
      final replyActions = find.ancestor(
        of: copy,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Row &&
              widget.children.any(
                (child) =>
                    child is IconButton &&
                    child.tooltip == 'Označit jako důležitou',
              ),
        ),
      );
      await tester.tap(
        find.descendant(
          of: replyActions,
          matching: find.byTooltip('Označit jako důležitou'),
        ),
      );
      await waitUntil(
        () =>
            chat.importantMessages.entries.isNotEmpty &&
            !chat.importantMessages.pending,
      );
      expect(chat.importantMessages.entries.single.preview, answer);
      await closeChat();

      server.history = [
        ...server.history,
        for (var i = 1; i <= 30; i++)
          {
            'role': 'assistant',
            'text': 'Další odpověď $i',
            'timestamp': timestamp + i,
          },
      ];
      final reopened = await openChat();
      expect(reopened.importantMessages.entries.single.preview, answer);
      expect(find.text(answer, findRichText: true).hitTestable(), findsNothing);
      await openImportant();
      await tester.tap(find.text(answer));
      await tester.pumpAndSettle();
      expect(
        find.byTooltip('Odebrat z důležitých').hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Odebrat z důležitých'));
      await waitUntil(
        () =>
            reopened.importantMessages.entries.isEmpty &&
            !reopened.importantMessages.pending,
      );
      await openImportant();
      expect(
        find.text('V tomhle chatu zatím nejsou žádné důležité zprávy.'),
        findsOneWidget,
      );
    } finally {
      try {
        if (currentApp != null) await closeChat();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }
  });
}
