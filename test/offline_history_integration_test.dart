import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/group_models.dart';
import 'package:hobs/api/hermes_rpc.dart';
import 'package:hobs/api/models.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/state/credentials_store.dart';
import 'package:hobs/state/offline_history.dart';
import 'package:hobs/ui/chat_screen.dart';
import 'package:hobs/ui/group_chat_screen.dart';
import 'package:hobs/ui/sheets.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'credentials_test.dart' show settle, waitFor;
import 'fake_hermes_server.dart';
import 'notifications_test.dart' show FakeNotifier;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('both chats survive a restart, stay isolated, and refresh without duplicates', () async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    final directory = await Directory.systemTemp.createTemp(
      'hobs-offline-flow-',
    );
    addTearDown(() => directory.delete(recursive: true));
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    OfflineHistory history() =>
        OfflineHistory(directory: () async => directory);
    final firstHistory = history();
    final first = AppState(
      notifier: FakeNotifier(),
      offlineHistory: firstHistory,
    );

    final backend = FakeHermesServer();
    await backend.start();
    var online = true;
    addTearDown(() async {
      if (online) {
        await backend.dropConnections();
        await backend.stop();
      }
    });
    final secondBackend = FakeHermesServer();
    await secondBackend.start();
    addTearDown(() async {
      await secondBackend.dropConnections();
      await secondBackend.stop();
    });

    final port = backend.baseUrl.port;
    await first.login(
      serverUrl: backend.baseUrl.toString(),
      username: 'u',
      password: 'p',
    );
    await settle(first);
    await waitFor(() => first.groupsSupported == true);
    final firstId = first.activeId;

    final hob = first.hobNamed('cto')!;
    final direct = first.chatFor(hob);
    await direct.start();
    await direct.send('Text z online chatu');
    await waitFor(
      () => direct.messages.any((m) => m.text == backend.replyText),
    );

    final room = await first.createGroup([
      hob,
      first.hobNamed('default')!,
    ], name: 'Offline porada');
    final group = first.groupChatFor(room);
    await group.start();
    expect(await group.send('Text z online skupiny'), isTrue);
    await waitFor(() => group.log.any((e) => e.isMemberMessage) && !group.busy);
    await first.refreshGroups();
    expect(
      (await firstHistory.chat(firstId, 'cto')).map((m) => m.text),
      containsAll([
        'nastav monitoring',
        'Text z online chatu',
        backend.replyText,
      ]),
    );
    final savedGroup = await firstHistory.group(firstId, room.roomId);
    expect(savedGroup.map((e) => e.text), contains('Text z online skupiny'));
    expect((await firstHistory.rooms(firstId)).single.name, 'Offline porada');

    await first.addAccount(
      name: 'Druhý server',
      color: 'blue',
      serverUrl: secondBackend.baseUrl.toString(),
      username: 'u',
      password: 'p',
    );
    final otherId = first.activeId;
    expect(otherId, isNot(firstId));
    await settle(first);
    await first.switchAccount(firstId);
    await settle(first);
    first.dispose();
    await backend.dropConnections();
    await backend.stop();
    online = false;

    final restartedHistory = history();
    final restarted = AppState(
      notifier: FakeNotifier(),
      offlineHistory: restartedHistory,
    );
    addTearDown(restarted.dispose);
    await restarted.init();
    expect(restarted.phase, AuthPhase.signedIn);
    final restoredDirect = restarted.chatFor(restarted.hobNamed('cto')!);
    final restoredGroup = restarted.groupChatFor(
      restarted.groupById(room.roomId)!,
    );
    await waitFor(
      () =>
          restoredDirect.showingSavedHistory &&
          restoredGroup.showingSavedHistory,
    );
    expect(
      restoredDirect.messages.map((m) => m.text),
      contains('Text z online chatu'),
    );
    expect(restoredDirect.ready, isFalse);
    expect(
      restoredGroup.displayLog.map((e) => e.text),
      contains('Text z online skupiny'),
    );
    expect(
      restoredGroup.lastSeq,
      0,
      reason: 'a filtered snapshot is not a gateway cursor',
    );
    expect(await restoredGroup.send('neodesílat'), isFalse);

    await restarted.switchAccount(otherId);
    await settle(restarted);
    expect(restarted.groupById(room.roomId), isNull);
    expect(await restartedHistory.chat(otherId, 'cto'), isEmpty);
    await restarted.switchAccount(firstId);
    final againDirect = restarted.chatFor(restarted.hobNamed('cto')!);
    final againGroup = restarted.groupChatFor(
      restarted.groupById(room.roomId)!,
    );
    await waitFor(
      () => againDirect.showingSavedHistory && againGroup.showingSavedHistory,
    );

    backend.history.add({'role': 'assistant', 'text': 'Novinka ze serveru'});
    await backend.start(port: port);
    online = true;
    restarted.reconnect();
    await waitFor(
      () =>
          restarted.connection == ConnectionStatus.connected &&
          againDirect.ready &&
          !againGroup.showingSavedHistory &&
          againGroup.lastSeq > 0,
    );
    expect(
      againDirect.messages.where((m) => m.text == 'nastav monitoring'),
      hasLength(1),
    );
    expect(
      againDirect.messages.where((m) => m.text == 'Novinka ze serveru'),
      hasLength(1),
    );
    expect(
      againGroup.displayLog.where((e) => e.text == 'Text z online skupiny'),
      hasLength(1),
    );
    expect(
      backend.calls
          .where((call) => call['method'] == 'groups.log')
          .last['params']['since_seq'],
      0,
    );

    await backend.dropConnections();
    await backend.stop();
    online = false;
    await restarted.logout();
    expect(restarted.phase, AuthPhase.signedOut);
    expect(await restartedHistory.hobs(firstId), isEmpty);
    expect(await restartedHistory.chat(firstId, 'cto'), isEmpty);
    expect(await restartedHistory.group(firstId, room.roomId), isEmpty);
    final signedOut = AppState(
      notifier: FakeNotifier(),
      offlineHistory: history(),
    );
    addTearDown(signedOut.dispose);
    await signedOut.init();
    expect(signedOut.phase, AuthPhase.signedOut);
  });

  test('a server that refuses access invalidates its stored history', () async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp(
      'hobs-history-denied-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final backend = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => backend.close(force: true));
    backend.listen((request) {
      request.response.statusCode = HttpStatus.forbidden;
      request.response.close();
    });
    final credentials = CredentialsStore();
    await credentials.saveLogin(
      serverUrl: 'http://127.0.0.1:${backend.port}',
      username: 'u',
    );
    await credentials.saveCookies({'hermes_session_at': 'revoked'});
    final history = OfflineHistory(directory: () async => directory);
    await history.saveHobs('', [Hob(name: 'cto', displayName: 'CTO')]);
    await history.saveChat('', 'cto', [
      ChatMessage(role: ChatRole.assistant, text: 'Formerly accessible'),
    ]);

    final app = AppState(notifier: FakeNotifier(), offlineHistory: history);
    addTearDown(app.dispose);
    await app.init();
    expect(app.phase, AuthPhase.signedOut);
    expect(app.hobs, isEmpty);
    expect(await history.chat('', 'cto'), isEmpty);
  });

  testWidgets(
    'a direct chat shows loading below saved messages until the server replies',
    (tester) async {
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = overrides);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      const saved = 'Uložený dotaz';
      const latest = 'Nová zpráva ze serveru';
      final hold = Completer<void>();
      final fixture = (await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp(
          'hobs-history-refresh-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final backend = FakeHermesServer()
          ..holdHistory = hold
          ..history = [
            {'role': 'user', 'text': saved},
            {'role': 'assistant', 'text': latest},
          ];
        await backend.start();
        addTearDown(() async {
          if (!hold.isCompleted) hold.complete();
          await backend.dropConnections();
          await backend.stop();
        });
        final history = OfflineHistory(directory: () async => directory);
        final app = AppState(notifier: FakeNotifier(), offlineHistory: history);
        addTearDown(app.dispose);
        await app.login(
          serverUrl: backend.baseUrl.toString(),
          username: 'u',
          password: 'p',
        );
        await settle(app);
        await history.saveChat(app.activeId, 'cto', [
          ChatMessage(role: ChatRole.user, text: saved),
        ]);
        final hob = app.hobNamed('cto')!;
        final chat = app.chatFor(hob);
        await waitFor(
          () =>
              chat.showingSavedHistory &&
              backend.resumeParams.any((p) => p['omit_messages'] != true),
        );
        return (app: app, hob: hob, chat: chat);
      }))!;

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: fixture.app,
          child: MaterialApp(home: ChatScreen(hob: fixture.hob)),
        ),
      );
      final savedMessage = find.text(saved);
      final loading = find.text(Strings.current.loadingNewMessages);
      final latestMessage = find.text(latest, findRichText: true);
      expect(savedMessage.hitTestable(), findsOneWidget);
      expect(loading.hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(loading).dy,
        greaterThan(tester.getBottomLeft(savedMessage).dy),
      );
      expect(latestMessage, findsNothing);

      await tester.runAsync(() async {
        hold.complete();
        await waitFor(() => fixture.chat.ready && !fixture.chat.loadingHistory);
      });
      await tester.pumpAndSettle();
      expect(savedMessage, findsOneWidget);
      expect(latestMessage, findsOneWidget);
      expect(loading, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    }),
  );

  testWidgets(
    'saved chats are readable and group messages are searchable offline',
    (tester) async {
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = overrides);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});

      final fixture = (await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp(
          'hobs-offline-ui-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final backend = FakeHermesServer();
        await backend.start();
        final url = backend.baseUrl.toString();
        await backend.stop();
        final credentials = CredentialsStore();
        await credentials.saveLogin(serverUrl: url, username: 'u');
        await credentials.saveCookies({'hermes_session_at': 'AT1'});

        final history = OfflineHistory(directory: () async => directory);
        await history.saveHobs('', [Hob(name: 'cto', displayName: 'CTO')]);
        await history.saveChat('', 'cto', [
          ChatMessage(role: ChatRole.user, text: 'Uložený dotaz'),
        ]);
        const room = GroupRoom(roomId: 'room', name: 'Porada', members: []);
        await history.saveRooms('', [room]);
        await history.saveGroup('', room.roomId, [
          const GroupEvent(
            seq: 7,
            eventId: 'event-7',
            kind: 'message.user',
            actorKind: 'user',
            actorId: 'u',
            payload: {'text': 'Uložená porada'},
          ),
          for (var seq = 8; seq < 44; seq++)
            GroupEvent(
              seq: seq,
              eventId: 'event-$seq',
              kind: 'message.user',
              actorKind: 'user',
              actorId: 'u',
              payload: {'text': 'Běžná poznámka $seq'},
            ),
          const GroupEvent(
            seq: 44,
            eventId: 'event-44',
            kind: 'message.member',
            actorKind: 'member',
            actorId: 'cto',
            payload: {'text': 'Porada skončila'},
          ),
        ]);

        final app = AppState(notifier: FakeNotifier(), offlineHistory: history);
        addTearDown(app.dispose);
        await app.init();
        final hob = app.hobNamed('cto')!;
        final direct = app.chatFor(hob);
        final group = app.groupChatFor(app.groupById(room.roomId)!);
        // Finish the attempted network reads before the widget test enters
        // fake time and eventually disposes the app's HTTP client.
        await waitFor(
          () =>
              direct.showingSavedHistory &&
              direct.error != null &&
              group.showingSavedHistory &&
              !group.loading &&
              !app.loadingHobs,
        );
        return (app: app, hob: hob, room: room);
      }))!;

      Future<void> show(Widget screen) => tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: fixture.app,
          child: MaterialApp(home: screen),
        ),
      );

      await show(ChatScreen(hob: fixture.hob));
      expect(find.text('Uložený dotaz'), findsOneWidget);
      expect(find.text(Strings.current.loadingNewMessages), findsNothing);
      expect(find.byType(InlineBanner), findsNothing);
      expect(find.byType(EditableText), findsNothing);

      await show(GroupChatScreen(room: fixture.room));
      final s = Strings.current;
      final older = find.text('Uložená porada');
      final newer = find.text('Porada skončila', findRichText: true);
      expect(newer.hitTestable(), findsOneWidget);
      expect(older.hitTestable(), findsNothing);
      expect(find.byType(InlineBanner), findsNothing);
      expect(find.byType(EditableText), findsNothing);

      await tester.tap(find.byTooltip(s.searchInChat));
      await tester.pumpAndSettle();
      final search = find.byType(TextField);
      await tester.enterText(search, '  PORADA  ');
      await tester.pumpAndSettle();
      expect(find.text(s.searchCount(1, 2)), findsOneWidget);
      expect(newer.hitTestable(), findsOneWidget);

      await tester.tap(find.byTooltip(s.searchOlder));
      await tester.pumpAndSettle();
      expect(find.text(s.searchCount(2, 2)), findsOneWidget);
      expect(older.hitTestable(), findsOneWidget);

      await tester.tap(find.byTooltip(s.searchNewer));
      await tester.pumpAndSettle();
      expect(find.text(s.searchCount(1, 2)), findsOneWidget);
      expect(newer.hitTestable(), findsOneWidget);

      await tester.enterText(search, 'nenalezeno');
      await tester.pumpAndSettle();
      expect(find.text(s.searchNone), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsNothing);
      expect(find.byType(InlineBanner), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
