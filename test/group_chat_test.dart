import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/group_attachments.dart';
import 'package:hobs/api/group_models.dart';
import 'package:hobs/api/hermes_http.dart';
import 'package:hobs/api/hermes_rpc.dart';
import 'package:hobs/api/models.dart';
import 'package:hobs/l10n/strings_cs.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/state/chat_voice.dart';
import 'package:hobs/state/hob_voice.dart';
import 'package:hobs/state/group_chat_controller.dart';
import 'package:hobs/ui/attachments_ui.dart';
import 'package:hobs/ui/chat_detail_style.dart';
import 'package:hobs/ui/hobs_screen.dart';
import 'package:hobs/ui/group_chat_screen.dart';
import 'package:hobs/ui/chat_voice_controls.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'credentials_test.dart' show settle, waitFor;
import 'fake_hermes_server.dart';
import 'read_sync_helper.dart';
import 'fake_voice_engine.dart';

class _GroupFilePicker extends AttachmentPickers {
  @override
  Future<List<XFile>> files() async => [
    XFile.fromData(Uint8List.fromList([65]), path: 'notes.txt'),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'group search matches message text newest first and skips notices',
    () async {
      final http = HermesHttp(baseUrl: Uri.parse('http://127.0.0.1'));
      final rpc = HermesRpc(http);
      final chat = GroupChatController(
        rpc: rpc,
        profile: 'default',
        room: const GroupRoom(roomId: 'room', name: 'Group', members: []),
      );
      addTearDown(() async {
        chat.dispose();
        await rpc.dispose();
        http.close();
      });

      chat.log.addAll([
        const GroupEvent(
          seq: 1,
          eventId: 'user',
          kind: 'message.user',
          actorKind: 'user',
          actorId: 'u',
          payload: {'text': 'Plán na pátek'},
        ),
        const GroupEvent(
          seq: 2,
          eventId: 'notice',
          kind: 'turn.failed',
          actorKind: 'gateway',
          actorId: '',
          payload: {'text': 'PLÁN selhal'},
        ),
        const GroupEvent(
          seq: 3,
          eventId: 'reply',
          kind: 'message.member',
          actorKind: 'member',
          actorId: 'cto',
          payload: {'content': 'Hotový plán'},
        ),
      ]);

      expect(chat.findMessages('  PLÁN  ').map((event) => event.eventId), [
        'reply',
        'user',
      ]);
      expect(chat.findMessages('  '), isEmpty);
      expect(chat.findMessages('selhal'), isEmpty);
    },
  );

  test('attachment manifests reject unsafe names and omit extra fields', () {
    final manifest = {
      'attachment_id': 'att_${'a' * 32}',
      'kind': 'file',
      'name': 'poznámky.txt',
      'mime': 'text/plain',
      'size': 12,
    };
    expect(
      GroupAttachment.fromJson({...manifest, 'extra': 'ignored'})?.toJson(),
      manifest,
    );
    expect(
      GroupAttachment.fromJson({...manifest, 'name': '../private.txt'}),
      isNull,
    );
    expect(
      GroupAttachment.fromJson({
        ...manifest,
        'size': maxGroupAttachmentBytes + 1,
      }),
      isNull,
    );
  });

  group('flow', () {
    late FakeHermesServer server;
    late AppState app;

    setUp(() async {
      HttpOverrides.global = null;
      server = FakeHermesServer();
      server.roster.add({
        'name': 'posta',
        'ui_meta': {
          'hermes-bots': {'title': 'Pošta'},
        },
      });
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
      await waitFor(() => app.groupsSupported != null);
    });

    tearDown(() async {
      app.dispose();
      await server.stop();
    });

    Map<String, dynamic> lastCall(String method) =>
        server.calls.lastWhere((c) => c['method'] == method)['params'];

    testWidgets('the roster counts unread replies across group log pages', (
      tester,
    ) async {
      final room = (await tester.runAsync(() async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('welcomeSeen', true);
        await app.setNotificationsEnabled(false);
        return app.createGroup([
          app.hobNamed('cto')!,
          app.hobNamed('posta')!,
        ], name: 'Porada');
      }))!;
      final id = room.roomId;
      final log = server.roomLogs[id]!;
      void addEvent(String kind, String actor, Map<String, dynamic> payload) {
        final seq = log.length + 1;
        log.add({
          'seq': seq,
          'event_id': 'event-$seq',
          'kind': kind,
          'actor': {'kind': actor, 'id': actor == 'member' ? 'cto' : actor},
          'payload': payload,
        });
      }

      Future<void> refreshCount(int expected) async {
        await tester.runAsync(() async {
          await app.refreshGroups();
          await waitFor(
            () => app.groupUnreadMessageCount(app.groupById(id)!) == expected,
          );
        });
        await tester.pumpAndSettle();
      }

      addEvent('message.user', 'user', {'text': 'Můj dotaz'});
      addEvent('turn.failed', 'gateway', {'text': 'Přerušení'});
      await refreshCount(0);
      expect(app.isGroupUnread(app.groupById(id)!), isFalse);

      addEvent('message.member', 'member', {'text': 'První odpověď'});
      for (var i = 0; i < 205; i++) {
        addEvent('room.activity', 'gateway', {});
      }
      addEvent('message.member', 'member', {'text': '  '});
      addEvent('message.member', 'member', {
        'attachments': [
          {
            'attachment_id': 'att_${'a' * 32}',
            'kind': 'file',
            'name': 'poznámky.txt',
            'mime': 'text/plain',
            'size': 12,
          },
        ],
      });
      await refreshCount(2);

      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: const MaterialApp(home: HobsScreen()),
        ),
      );

      final label = find.bySemanticsLabel(
        RegExp(r'^Porada, 2 nepřečtené zprávy'),
      );
      final row = find.bySemanticsLabel(RegExp(r'^Porada,'));
      final badge = find.descendant(of: row, matching: find.text('2'));
      expect(label, findsOneWidget);
      expect(badge, findsOneWidget);
      expect(tester.takeException(), isNull);

      app.setOpenGroup(id);
      await tester.pumpAndSettle();
      expect(label, findsNothing);
      expect(badge, findsNothing);
      app.setOpenGroup(null);
      await tester.pumpAndSettle();
      expect(app.groupUnreadMessageCount(app.groupById(id)!), 0);

      addEvent('message.member', 'member', {'text': 'Nová odpověď'});
      await refreshCount(1);
      expect(
        find.bySemanticsLabel(RegExp(r'^Porada, 1 nepřečtená zpráva')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Označit vše jako přečtené'));
      await tester.pumpAndSettle();
      await expectReadsSent(
        tester,
        app,
        () => server.readMarkers.containsValue(log.length),
      );
      expect(app.groupUnreadMessageCount(app.groupById(id)!), 0);
      expect(find.byTooltip('Označit vše jako přečtené'), findsNothing);
    });

    test('create, talk, rename and disband a group chat', () async {
      expect(app.groupsSupported, isTrue);
      expect(app.seatableProfiles, containsAll(['cto', 'posta']));
      expect(app.groups, isEmpty);

      final members = [app.hobNamed('cto')!, app.hobNamed('posta')!];
      final room = await app.createGroup(members);
      expect(room.name, 'CTO, Pošta');
      final create = lastCall('groups.create');
      expect(create['profile'], 'default');
      expect(create['members'], [
        {
          'member_id': 'cto',
          'profile': 'cto',
          'handle': 'cto',
          'target': {'kind': 'local', 'profile': 'cto'},
        },
        {
          'member_id': 'posta',
          'profile': 'posta',
          'handle': 'posta',
          'target': {'kind': 'local', 'profile': 'posta'},
        },
      ]);
      // A second group of the same Hobs gets its own name.
      expect(app.groupNameFor(members), 'CTO, Pošta (2)');

      final chat = app.groupChatFor(room);
      app.setOpenGroup(room.roomId);
      await waitFor(() => !chat.loading);
      expect(chat.log, isEmpty);

      server.groupHold = Completer();
      await chat.send('@cto ahoj');
      final sent = lastCall('groups.send');
      expect(sent['payload']['text'], '@cto ahoj');
      expect(sent['payload']['thread_id'], sent['event_id']);
      await waitFor(() => chat.stateOf('cto') == MemberState.working);
      expect(chat.toolOf('cto'), 'web_search');
      expect(chat.busy, isTrue);

      server.groupHold!.complete();
      await waitFor(() => chat.lastSeq == 6);
      await waitFor(() => !chat.busy);
      expect(chat.pendingText, isNull);
      expect(chat.stateOf('cto'), MemberState.replied);
      expect(chat.stateOf('posta'), MemberState.replied);
      expect(chat.log.where((e) => e.isMemberMessage).map((e) => e.text), [
        'Ahoj od cto',
        'Ahoj od posta',
      ]);
      expect(chat.preview, 'Ahoj od posta');
      // The open room counts as read.
      expect(app.isGroupUnread(app.groupById(room.roomId)!), isFalse);

      await chat.rename('Porada');
      expect(chat.room.name, 'Porada');
      await waitFor(() => app.groupById(room.roomId)?.name == 'Porada');

      await chat.disband();
      expect(chat.disbanded, isTrue);
      app.forgetGroup(room.roomId);
      expect(app.groups, isEmpty);
      expect(server.rooms, isEmpty);
    });

    testWidgets(
      'the roster creates a group even when searching hides the list',
      (tester) async {
        SharedPreferences.setMockInitialValues({'welcomeSeen': true});
        const s = StringsCs();
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: app,
            child: const MaterialApp(home: HobsScreen()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(NavigationBar), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'unmatched search');
        await tester.pump();
        expect(find.text(s.findingMessages), findsOneWidget);
        // Let the debounced search finish all profiles, including any
        // rescheduled by a roster refresh while the HTTP requests run.
        final empty = find.text(s.nothingFound);
        for (var i = 0; i < 100 && empty.evaluate().isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
        }
        expect(server.searches, isNotEmpty);
        expect(empty, findsOneWidget);
        await tester.tap(find.byTooltip(s.newGroupChat));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('pick-cto')));
        await tester.tap(find.byKey(const ValueKey('pick-posta')));
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await tester.tap(find.widgetWithText(FilledButton, s.create));
          await waitFor(() => app.groups.isNotEmpty);
        });
        await tester.pumpAndSettle();

        final members = lastCall('groups.create')['members'] as List;
        expect(members.map((member) => member['profile']), ['cto', 'posta']);
        expect(app.openGroup, app.groups.single.roomId);
        expect(find.byKey(const ValueKey('group-input')), findsOneWidget);
        final roomId = app.groups.single.roomId;
        expect(find.byType(NavigationBar), findsNothing);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byType(NavigationBar), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        app.forgetGroup(roomId);
      },
    );

    testWidgets('adds a Hob to the same group and keeps its history', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'welcomeSeen': true});
      server.groupMembershipUpdatesEnabled = true;
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const s = StringsCs();
      late GroupRoom room;
      late GroupChatController chat;
      const history = 'Plán z původního chatu';
      await tester.runAsync(() async {
        room = await app.createGroup([
          app.hobNamed('cto')!,
          app.hobNamed('posta')!,
        ]);
        chat = app.groupChatFor(room);
        await waitFor(() => !chat.loading);
        await chat.send(history);
        await waitFor(
          () => chat.log.any((event) => event.text == history) && !chat.busy,
        );
      });
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: const MaterialApp(home: HobsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(room.name));
      await tester.pumpAndSettle();
      expect(find.text(history), findsOneWidget);
      await tester.tap(find.byTooltip(s.groupOptions));
      await tester.pumpAndSettle();
      expect(find.text(s.newGroupFromChat), findsOneWidget);
      await tester.tap(find.text(s.groupAddMember));
      await tester.pumpAndSettle();
      expect(find.text('@cto'), findsNothing);
      expect(find.text('@posta'), findsNothing);
      final candidate = app.hobs.firstWhere(
        (hob) => room.members.every((member) => member.profile != hob.name),
      );
      await tester.tap(find.text('@${candidate.name}'));
      await tester.pumpAndSettle();
      expect(find.text(s.groupAddMemberHistory), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, s.groupAddMember));
      await tester.pumpAndSettle();
      for (var i = 0; i < 80 && chat.acting; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 30));
      }
      await tester.pumpAndSettle();
      expect(chat.acting, isFalse);

      final update = lastCall('groups.members.update');
      expect(update['room_id'], room.roomId);
      expect(update['expected_revision'], room.revision);
      expect(update['event_id'], isNotEmpty);
      expect(
        (update['members'] as List).take(2),
        room.members.map((member) => member.toSeat()),
      );
      expect(chat.room.members.last.profile, candidate.name);
      expect(app.groups.single.roomId, room.roomId);
      expect(app.groups.single.members.length, 3);
      expect(find.text(history), findsOneWidget);
      expect(app.openGroup, room.roomId);
      await tester.pumpWidget(const SizedBox());
      app.forgetGroup(room.roomId);
      await tester.pump(const Duration(minutes: 2));
    });

    test(
      'a stale revision refreshes the group without overwriting its roster',
      () async {
        server.groupMembershipUpdatesEnabled = true;
        final room = await app.createGroup([
          app.hobNamed('cto')!,
          app.hobNamed('posta')!,
        ]);
        final chat = app.groupChatFor(room);
        await waitFor(() => !chat.loading);
        final candidate = app.hobs.firstWhere(
          (hob) => room.members.every((member) => member.profile != hob.name),
        );
        server.rooms[room.roomId]!['revision'] = 1;

        await expectLater(
          chat.addMember(candidate.name),
          throwsA(isA<RpcException>()),
        );

        expect(chat.room.revision, 1);
        expect(chat.room.members.map((member) => member.profile), [
          'cto',
          'posta',
        ]);
        expect(server.rooms.keys, [room.roomId]);
      },
    );

    testWidgets('a new group starts with the original chat members', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'welcomeSeen': true});
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const s = StringsCs();
      late GroupRoom original;
      await tester.runAsync(() async {
        original = await app.createGroup([
          app.hobNamed('cto')!,
          app.hobNamed('posta')!,
        ]);
      });
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: const MaterialApp(home: HobsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(original.name));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(s.groupOptions));
      await tester.pumpAndSettle();
      await tester.tap(find.text(s.newGroupFromChat));
      await tester.pumpAndSettle();

      expect(find.text(s.newGroupFromChatHint), findsOneWidget);
      expect(find.text(s.groupPickCount(2, 6)), findsOneWidget);
      final additional = app.hobs.firstWhere(
        (hob) =>
            app.seatableProfiles!.contains(hob.name) &&
            !original.members.any((member) => member.profile == hob.name),
      );
      final pick = find.byKey(ValueKey('pick-${additional.name}'));
      await tester.ensureVisible(pick);
      await tester.tap(pick);
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, s.create));
        await waitFor(() => app.groups.length == 2);
      });
      await tester.pumpAndSettle();

      final created = app.groups.singleWhere(
        (room) => room.roomId != original.roomId,
      );
      expect(created.members.map((member) => member.profile), [
        'cto',
        'posta',
        additional.name,
      ]);
      expect(app.groupById(original.roomId)!.members.length, 2);
      expect(app.openGroup, created.roomId);
      expect(find.byType(NavigationBar), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      app.forgetGroup(original.roomId);
      app.forgetGroup(created.roomId);
      await tester.pump(const Duration(minutes: 2));
    });

    test('gateway preserves URLs in group messages', () async {
      const url = 'https://example.org/a%20b?next=%2Fdocs&lang=cs#intro';
      const question = 'Podívej se na ($url).';
      const answer = '[Návod]($url)';
      server.memberReply = (_) => answer;
      final room = await app.createGroup([
        app.hobNamed('cto')!,
        app.hobNamed('posta')!,
      ]);
      final chat = app.groupChatFor(room);
      app.setOpenGroup(room.roomId);
      await waitFor(() => !chat.loading);

      await chat.send(question);
      await waitFor(() => chat.lastSeq == 6);

      expect(lastCall('groups.send')['payload']['text'], question);
      expect(chat.log.map((event) => event.text), contains(question));
      expect(
        chat.log
            .where((event) => event.isMemberMessage)
            .map((event) => event.text),
        [answer, answer],
      );
    });

    test(
      'a room attachment round trips and is scoped to its own event',
      () async {
        final members = [app.hobNamed('cto')!, app.hobNamed('posta')!];
        final chat = app.groupChatFor(await app.createGroup(members));
        final other = app.groupChatFor(await app.createGroup(members));
        await waitFor(() => !chat.loading && !other.loading);
        expect(chat.canUploadAttachments, isTrue);
        expect(chat.canDownloadAttachments, isTrue);

        final bytes = Uint8List.fromList(utf8.encode('review notes'));
        chat.draft.addFile(bytes, 'notes.txt');
        await waitFor(() => chat.draft.ready);
        final file = chat.draft.items.single.uploaded!.groupAttachment!;
        final upload = lastCall(groupAttachmentUpload);
        expect(upload['profile'], 'default');
        expect(upload['room_id'], chat.roomId);
        expect(upload['kind'], 'file');
        expect(base64Decode(upload['data_base64']), bytes);

        await expectLater(
          chat.attachmentApi.download('not-committed', file),
          throwsA(isA<RpcException>()),
        );
        expect(await chat.send('', attachments: [file]), isTrue);
        await waitFor(() => chat.log.isNotEmpty);
        final event = chat.log.first;
        expect(event.text, isEmpty);
        expect(event.attachments.single.toJson(), file.toJson());
        expect(lastCall('groups.send')['payload']['attachments'], [
          file.toJson(),
        ]);
        expect(await chat.attachmentApi.download(event.eventId, file), bytes);
        await expectLater(
          other.attachmentApi.download(event.eventId, file),
          throwsA(isA<RpcException>()),
        );
      },
    );

    test('a rejected file message can retry with the same event ID', () async {
      final chat = app.groupChatFor(
        await app.createGroup([app.hobNamed('cto')!, app.hobNamed('posta')!]),
      );
      await waitFor(() => !chat.loading);
      final bytes = Uint8List.fromList(utf8.encode('%PDF-1.7'));
      chat.draft.addFile(bytes, 'brief.pdf');
      await waitFor(() => chat.draft.ready);
      final file = chat.draft.items.single.uploaded!.groupAttachment!;
      expect(file.kind, 'pdf');

      server.rejectNextGroupSend = true;
      expect(await chat.send('Read this', attachments: [file]), isFalse);
      expect(chat.sendError, isNotNull);
      expect(chat.log, isEmpty);
      final attempted = lastCall('groups.send');

      expect(await chat.send('Read this', attachments: [file]), isTrue);
      expect(lastCall('groups.send'), attempted);
      await waitFor(() => chat.log.isNotEmpty);
      expect(chat.log.where((event) => event.isUserMessage), hasLength(1));
    });

    test('text chat works when the gateway has no room file methods', () async {
      server.groupAttachmentsEnabled = false;
      final chat = app.groupChatFor(
        await app.createGroup([app.hobNamed('cto')!, app.hobNamed('posta')!]),
      );
      await waitFor(() => !chat.loading);
      expect(chat.canUploadAttachments, isFalse);
      expect(chat.canDownloadAttachments, isFalse);
      expect(await chat.send('Hello'), isTrue);
      await waitFor(() => chat.log.isNotEmpty);
      expect(chat.log.first.text, 'Hello');
    });

    testWidgets(
      'group chat supports the send button and desktop send shortcut',
      (tester) async {
        final chat = (await tester.runAsync(() async {
          final room = await app.createGroup([
            app.hobNamed('cto')!,
            app.hobNamed('posta')!,
          ]);
          final c = app.groupChatFor(room);
          await waitFor(() => !c.loading);
          return c;
        }))!;
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: app,
            child: MaterialApp(home: GroupChatScreen(room: chat.room)),
          ),
        );
        final input = find.byKey(const ValueKey('group-input'));
        expect(
          tester.widget<TextField>(input).textInputAction,
          TextInputAction.newline,
        );
        await tester.enterText(input, 'První řádek');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(chat.acting, isFalse);
        expect(
          server.calls.where((c) => c['method'] == 'groups.send'),
          isEmpty,
        );

        const message = 'První řádek\nDruhý řádek';
        await tester.enterText(input, message);
        await tester.runAsync(() async {
          final platform = defaultTargetPlatform;
          final modifier = platform == TargetPlatform.macOS
              ? LogicalKeyboardKey.metaLeft
              : LogicalKeyboardKey.controlLeft;
          await tester.sendKeyDownEvent(modifier);
          await tester.sendKeyEvent(
            platform == TargetPlatform.macOS
                ? LogicalKeyboardKey.numpadEnter
                : LogicalKeyboardKey.enter,
          );
          await tester.sendKeyUpEvent(modifier);
          if (platform == TargetPlatform.android) {
            expect(chat.acting, isFalse);
            await tester.tap(find.byTooltip(const StringsCs().send));
          }
          await waitFor(() => !chat.acting);
        });
        expect(lastCall('groups.send')['payload']['text'], message);
        await tester.pumpWidget(const SizedBox());
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }),
    );

    testWidgets('a working group accepts a queued message', (tester) async {
      final hold = server.groupHold = Completer<void>();
      addTearDown(() {
        if (!hold.isCompleted) hold.complete();
      });
      final chat = (await tester.runAsync(() async {
        final room = await app.createGroup([
          app.hobNamed('cto')!,
          app.hobNamed('posta')!,
        ]);
        final c = app.groupChatFor(room);
        await waitFor(() => !c.loading);
        expect(await c.send('První zpráva'), isTrue);
        await waitFor(() => c.busy);
        return c;
      }))!;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: MaterialApp(home: GroupChatScreen(room: chat.room)),
        ),
      );
      await tester.enterText(
        find.byKey(const ValueKey('group-input')),
        'Další zpráva',
      );
      await tester.runAsync(() async {
        await tester.tap(find.text(const StringsCs().queueSend));
        await waitFor(
          () => chat.log.any(
            (event) => event.text == 'Další zpráva' && chat.isQueued(event),
          ),
        );
      });
      await tester.pump();
      expect(
        find.textContaining(const StringsCs().queuedMessage),
        findsOneWidget,
      );
      expect(lastCall('groups.send')['payload']['text'], 'Další zpráva');
      expect(find.text(const StringsCs().stop), findsOneWidget);
      hold.complete();
      await tester.runAsync(() => waitFor(() => !chat.busy));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'group voice uses the normal message and reply flow',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final chat = (await tester.runAsync(() async {
          final room = await app.createGroup([
            app.hobNamed('cto')!,
            app.hobNamed('posta')!,
          ]);
          final c = app.groupChatFor(room);
          await waitFor(() => !c.loading);
          return c;
        }))!;
        final hold = server.groupHold = Completer<void>();
        addTearDown(() {
          if (!hold.isCompleted) hold.complete();
        });
        final engine = FakeVoiceEngine();
        final voice = ChatVoice(engine);
        const s = StringsCs();
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: app),
              ChangeNotifierProvider.value(value: voice),
            ],
            child: MaterialApp(home: GroupChatScreen(room: chat.room)),
          ),
        );
        expect(find.byIcon(Icons.mic_none_rounded), findsNothing);
        await tester.tap(find.byTooltip(s.voiceCallStart));
        await tester.pump();
        expect(find.text(s.voiceCallDialing), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 999));
        expect(engine.recording, isNull);
        await tester.pump(const Duration(milliseconds: 2001));
        expect(find.text(s.voiceCallDialing), findsNothing);
        final pending = find.descendant(
          of: find.byType(VoiceTranscriptRow),
          matching: find.text('Plán na pátek'),
        );
        Finder inDialog(Finder matching) => find.descendant(
          of: find.byKey(const ValueKey('voice-call-surface')),
          matching: matching,
        );
        final chatList = find.byWidgetPredicate(
          (widget) => widget is ListView && widget.reverse,
        );
        final history = tester.widget<ListView>(chatList).controller!;
        engine.words(List.filled(85, 'Plán a podklady na pátek.').join(' '));
        await tester.pump();
        expect(history.position.maxScrollExtent, greaterThan(200));
        history.jumpTo(history.position.maxScrollExtent);
        await tester.pump();
        expect(history.offset, greaterThan(200));
        engine.words('Plán na pátek');
        await tester.pump();
        await tester.pump();
        expect(find.bySemanticsLabel(s.voiceCallListening), findsOneWidget);
        expect(history.offset, 0);
        expect(pending, findsOneWidget);
        final draftBounds = tester.getRect(pending);
        expect(
          server.calls.where((c) => c['method'] == 'groups.send'),
          isEmpty,
        );
        engine.recording!.complete();
        for (
          var i = 0;
          i < 100 && !chat.log.any((event) => event.isUserMessage);
          i++
        ) {
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
        }
        expect(chat.log.any((event) => event.isUserMessage), isTrue);
        await tester.pump();
        expect(pending, findsNothing);
        final sent = find.text('Plán na pátek');
        expect(sent, findsOneWidget);
        expect(tester.getRect(sent), draftBounds);
        hold.complete();
        for (var i = 0; i < 100 && engine.playback == null; i++) {
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
        }
        await tester.pump();
        expect(lastCall('groups.send')['payload']['text'], 'Plán na pátek');
        expect(pending, findsNothing);
        expect(sent, findsOneWidget);
        expect(engine.spoken, startsWith('Ahoj od '));
        expect(find.bySemanticsLabel(s.voiceCallSpeaking), findsOneWidget);

        final replies = chat.log
            .where((event) => event.isMemberMessage)
            .toList();
        String speakerName(GroupEvent event) => app.memberName(
          chat.room.members.firstWhere(
            (member) => member.memberId == event.memberId,
          ),
        );
        expect(inDialog(find.text(speakerName(replies.first))), findsOneWidget);
        expect(inDialog(find.text(speakerName(replies[1]))), findsNothing);
        expect(inDialog(find.text(s.you)), findsNothing);
        final first = engine.playback;
        engine.playback!.complete();
        await tester.pump();
        expect(engine.playback, isNot(same(first)));
        expect(engine.spoken, startsWith('Ahoj od '));
        expect(find.bySemanticsLabel(s.voiceCallSpeaking), findsOneWidget);

        expect(inDialog(find.text(speakerName(replies[1]))), findsOneWidget);
        expect(inDialog(find.text(speakerName(replies.first))), findsNothing);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await tester.pump();
        expect(voice.busy, isFalse);
        expect(find.text('Přečíst nahlas'), findsNothing);
        final readButtons = find.byTooltip(s.voiceReadMessage).hitTestable();
        expect(readButtons, findsAtLeastNWidgets(2));
        expect(
          find.descendant(
            of: readButtons,
            matching: find.byIcon(Icons.volume_up_outlined),
          ),
          findsAtLeastNWidgets(2),
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox());
        app.forgetGroup(chat.roomId);
        voice.dispose();
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
      }),
    );

    testWidgets('manual playback selects the voice of each group author', (
      tester,
    ) async {
      final chat = (await tester.runAsync(() async {
        final room = await app.createGroup([
          app.hobNamed('cto')!,
          app.hobNamed('posta')!,
        ]);
        final c = app.groupChatFor(room);
        await waitFor(() => !c.loading);
        await c.send('Plán na pátek');
        await waitFor(() => c.log.where((e) => e.isMemberMessage).length == 2);
        return c;
      }))!;
      final engine = FakeVoiceEngine();
      final voice = ChatVoice(engine);
      const s = StringsCs();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: app),
            ChangeNotifierProvider.value(value: voice),
          ],
          child: MaterialApp(home: GroupChatScreen(room: chat.room)),
        ),
      );
      await tester.pumpAndSettle();
      final replies = chat.log.where((e) => e.isMemberMessage).toList();
      expect(find.byType(ChatHeading), findsOneWidget);
      expect(find.byType(ChatOutgoingBubble), findsOneWidget);
      for (final (index, reply) in replies.indexed) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey(reply.eventId)),
            matching: find.byType(ChatReplyCard),
          ),
          findsOneWidget,
        );
        final settings = HobVoiceSettings(
          locale: index == 0 ? 'en-US' : null,
          voiceId: 'voice-$index',
        );
        await settings.save((account: app.activeId, profile: reply.memberId));
        final read = find.descendant(
          of: find.byKey(ValueKey(reply.eventId)),
          matching: find.byTooltip(s.voiceReadMessage),
        );
        await tester.ensureVisible(read);
        await tester.pumpAndSettle();
        expect(read.hitTestable(), findsOneWidget);
        await tester.tap(read);
        await tester.pumpAndSettle();
        expect(engine.spoken, reply.text);
        expect(engine.selection?.voiceId, 'voice-$index');
        expect(engine.selection?.locale, settings.locale);
        await tester.tap(find.byTooltip(s.voiceStopReading));
        await tester.pumpAndSettle();
      }
      await tester.pumpWidget(const SizedBox());
      voice.dispose();
    });

    testWidgets('group composer shows a file before and after sending', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 780);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final chat = (await tester.runAsync(() async {
        final room = await app.createGroup([
          app.hobNamed('cto')!,
          app.hobNamed('posta')!,
        ]);
        final c = app.groupChatFor(room);
        await waitFor(() => !c.loading);
        return c;
      }))!;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: MaterialApp(home: GroupChatScreen(room: chat.room)),
        ),
      );
      final attach = find.byIcon(Icons.add_circle_outline);
      final send = find.byIcon(Icons.arrow_upward);
      final input = find.byKey(const ValueKey('group-input'));
      final hint = find.text(const StringsCs().groupMessageHint);
      expect(tester.getSize(hint).height, greaterThan(30));
      expect(
        tester.getCenter(attach).dy,
        closeTo(tester.getCenter(input).dy, 0.5),
      );
      expect(
        tester.getCenter(send).dy,
        closeTo(tester.getCenter(input).dy, 0.5),
      );
      expect(
        tester.getCenter(find.byIcon(Icons.call_outlined)).dy,
        closeTo(tester.getCenter(input).dy, 0.5),
      );
      final original = AttachmentPickers.current;
      AttachmentPickers.current = _GroupFilePicker();
      addTearDown(() => AttachmentPickers.current = original);
      await tester.tap(find.byKey(const ValueKey('attach')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(const StringsCs().chooseFiles));
      await tester.pump();
      for (
        var attempt = 0;
        attempt < 100 && (chat.draft.isEmpty || !chat.draft.ready);
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(chat.draft.ready, isTrue);
      await tester.pump();
      expect(find.text('notes.txt'), findsOneWidget);
      expect(find.text('Pošta'), findsOneWidget);

      await tester.showKeyboard(input);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      expect(find.text('Pošta'), findsNothing);
      expect(find.text('notes.txt'), findsOneWidget);
      expect(
        find.byTooltip(const StringsCs().send).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      tester.view.resetViewInsets();
      await tester.pump();
      expect(find.text('Pošta'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip(const StringsCs().send));
        await waitFor(
          () => chat.log.any((event) => event.attachments.isNotEmpty),
        );
      });
      await tester.pump();
      expect(chat.draft.isEmpty, isTrue);
      expect(find.widgetWithText(ActionChip, 'notes.txt'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    test('a gateway without group chats hides them', () async {
      final s2 = FakeHermesServer()..groupsEnabled = false;
      await s2.start();
      final other = AppState();
      await other.login(
        serverUrl: s2.baseUrl.toString(),
        username: 'u',
        password: 'p',
      );
      await settle(other);
      await waitFor(() => other.groupsSupported != null);
      expect(other.groupsSupported, isFalse);
      expect(other.groups, isEmpty);
      other.dispose();
      await s2.stop();
    });
  });

  group('screen', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('the list shows group chats in their own folder', (
      tester,
    ) async {
      final app = AppState()
        ..hobs = [
          Hob(name: 'cto', displayName: 'CTO'),
          Hob(name: 'posta', displayName: 'Pošta'),
        ]
        ..groupsSupported = true
        ..groups = [
          const GroupRoom(
            roomId: 'r1',
            name: 'Porada',
            members: [
              GroupMember(memberId: 'cto', handle: 'cto', profile: 'cto'),
              GroupMember(memberId: 'posta', handle: 'posta', profile: 'posta'),
            ],
          ),
        ];
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: const MaterialApp(home: HobsScreen()),
        ),
      );
      const s = StringsCs();
      expect(find.text(s.groupChats), findsOneWidget);
      expect(find.text('Porada'), findsOneWidget);
      expect(find.text('2 Hobíci · CTO, Pošta'), findsOneWidget);
      expect(find.byTooltip(s.create), findsNothing);
      expect(find.byTooltip(s.newGroupChat).hitTestable(), findsOneWidget);

      app.setQuery('nic');
      await tester.pump();
      expect(find.text('Porada'), findsNothing);
      app.setQuery('pošta');
      await tester.pump();
      expect(find.text('Porada'), findsOneWidget);
    });
  });
}
