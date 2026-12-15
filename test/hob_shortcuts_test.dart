import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/models.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/ui/chat_screen.dart';
import 'package:hobs/ui/hob_avatar.dart';
import 'package:hobs/ui/hobs_screen.dart';
import 'package:hobs/ui/theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'credentials_test.dart' show settle, waitFor;
import 'fake_hermes_server.dart';
import 'read_sync_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({'welcomeSeen': true});
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('shortcuts fill four slots by unread, pinned and chat recency', () {
    final app = AppState();
    addTearDown(app.dispose);
    final now = DateTime.now();
    Hob hob(String name, int minutes, {bool pinned = false}) => Hob(
      name: name,
      displayName: name,
      pinned: pinned,
      canonical: SessionSummary(
        id: '$name-chat',
        lastActive: now.subtract(Duration(minutes: minutes)),
      ),
    );

    expect(app.hobShortcuts, isEmpty);
    app.hobs = [
      hob('older', 30),
      hob('pinned', 60, pinned: true),
      hob('unread-old', 20, pinned: true),
      Hob(name: 'worker', displayName: 'Worker', workerActiveAt: now),
      hob('recent', 2),
      hob('unread-new', 5),
    ];
    for (final name in ['older', 'pinned', 'recent']) {
      app.markSeen(name);
    }
    app.hiddenHobsForTest = [hob('hidden-unread', 1)];

    expect(app.hobShortcuts.map((hob) => hob.name), [
      'unread-new',
      'unread-old',
      'pinned',
      'recent',
    ]);
    expect(app.hobs.first.name, 'older');

    app.markAllRead();
    expect(app.hobShortcuts.map((hob) => hob.name), [
      'unread-old',
      'pinned',
      'recent',
      'unread-new',
    ]);
    app.hobs = [hob('only', 1)];
    expect(app.hobShortcuts.single.name, 'only');
  });

  testWidgets('a shortcut counts incoming messages across history pages', (
    tester,
  ) async {
    final server = FakeHermesServer();
    final app = AppState();
    final oldActivity =
        DateTime.now()
            .subtract(const Duration(hours: 1))
            .millisecondsSinceEpoch ~/
        1000;
    server.roster = [
      for (final (name, title, offset, pinned, hidden) in [
        ('pinned', 'Pinned', 0, true, false),
        ('recent', 'Recent', 20, false, false),
        ('older', 'Older', 10, false, false),
        ('inbox', 'Inbox', 5, false, false),
        ('extra', 'Extra', 1, false, false),
        ('hidden', 'Hidden', 50, true, true),
      ])
        {
          'name': name,
          'ui_meta': {
            'hermes-bots': {'title': title, 'pinned': pinned, 'hidden': hidden},
          },
          'canonical_session': {
            'id': '$name-chat',
            'last_active': oldActivity + offset,
          },
        },
    ];

    HttpOverrides.global = null;
    await tester.runAsync(() async {
      await server.start();
      await app.login(
        serverUrl: server.baseUrl.toString(),
        username: 'u',
        password: 'p',
      );
      await settle(app);
    });
    addTearDown(server.stop);

    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(
          theme: HobsTheme.lightTheme(),
          home: const HobsScreen(),
        ),
      ),
    );
    final shortcuts = find.byKey(const ValueKey('hob-shortcuts'));
    final avatars = find.descendant(
      of: shortcuts,
      matching: find.byType(HobAvatar),
    );
    List<String> names() => tester
        .widgetList<HobAvatar>(avatars)
        .map((avatar) => avatar.hob.name)
        .toList();
    Finder shortcut(String name) =>
        find.descendant(of: shortcuts, matching: find.byKey(ValueKey(name)));

    expect(names(), ['pinned', 'recent', 'older', 'inbox']);
    expect(tester.getSize(shortcut('inbox')).width, greaterThanOrEqualTo(48));
    expect(
      tester.getBottomLeft(find.byType(TextField)).dy,
      lessThan(tester.getTopLeft(shortcuts).dy),
    );
    expect(find.byType(ChoiceChip), findsNothing);
    expect(tester.takeException(), isNull);

    final inbox = server.roster.singleWhere((row) => row['name'] == 'inbox');
    final session = inbox['canonical_session'] as Map;
    final earlier = {
      'role': 'assistant',
      'text': 'Earlier reply',
      'timestamp': oldActivity + 5,
    };
    final question = {
      'role': 'user',
      'text': 'A question',
      'timestamp': oldActivity + 6,
    };
    session['last_active'] = oldActivity + 6;
    server.history = [earlier, question];
    Future<void> refreshCount(int expected) async {
      await tester.runAsync(() async {
        await app.refreshHobs();
        await waitFor(
          () => app.unreadMessageCount(app.hobNamed('inbox')!) == expected,
        );
      });
      await tester.pumpAndSettle();
    }

    await refreshCount(0);
    expect(names(), ['pinned', 'recent', 'older', 'inbox']);
    expect(app.isUnread(app.hobNamed('inbox')!), isFalse);

    session['last_active'] = oldActivity + 40;
    server.history.addAll([
      {
        'role': 'assistant',
        'text': 'First reply',
        'timestamp': oldActivity + 7,
      },
      for (var i = 0; i < 105; i++)
        {'role': 'tool', 'text': 'Tool output', 'timestamp': oldActivity + 10},
      {'role': 'assistant', 'text': '[SILENT]', 'timestamp': oldActivity + 20},
      {
        'role': 'assistant',
        'text': 'Summary',
        'timestamp': oldActivity + 25,
        'display_kind': 'hidden',
      },
      {
        'role': 'assistant',
        'text': 'Second reply',
        'timestamp': oldActivity + 40,
      },
    ]);
    await refreshCount(2);
    expect(names(), ['inbox', 'pinned', 'recent', 'older']);
    final unread = find.bySemanticsLabel('Inbox, 2 nepřečtené zprávy');
    expect(unread, findsOneWidget);
    expect(
      find.descendant(of: shortcut('inbox'), matching: find.text('2')),
      findsOneWidget,
    );
    expect(
      tester
          .getSemantics(unread)
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isTrue,
    );

    await tester.enterText(find.byType(TextField), 'recent');
    await tester.pumpAndSettle();
    expect(shortcuts, findsNothing);
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();

    tester.platformDispatcher.clearTextScaleFactorTestValue();
    final face = find.descendant(
      of: shortcut('inbox'),
      matching: find.byType(HobAvatar),
    );
    final title = find.descendant(
      of: shortcut('inbox'),
      matching: find.text('Inbox'),
    );
    tester.view.physicalSize = const Size(800, 600);
    await tester.pumpAndSettle();
    expect(tester.getTopRight(face).dx, lessThan(tester.getTopLeft(title).dx));
    expect(find.byKey(const ValueKey('dashboard-attention')), findsNothing);
    tester.view.physicalSize = const Size(393, 852);
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(face).dy,
      lessThan(tester.getTopLeft(title).dy),
    );
    await tester.tap(
      find.descendant(of: shortcut('inbox'), matching: find.byType(HobAvatar)),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<ChatScreen>(find.byType(ChatScreen)).hob.name,
      'inbox',
    );
    expect(app.openHob, 'inbox');

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(names(), ['pinned', 'inbox', 'recent', 'older']);
    expect(unread, findsNothing);

    await tester.pumpWidget(const SizedBox());
    app.dispose();
    // Let the background refresh triggered by returning from chat settle.
    await tester.pump(const Duration(minutes: 2));
  });

  testWidgets('the roster counts unread messages beyond the four shortcuts', (
    tester,
  ) async {
    final server = FakeHermesServer();
    final app = AppState();
    addTearDown(app.dispose);
    final earlier = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 60;
    server.roster = [
      for (var i = 1; i <= 5; i++)
        {
          'name': 'hob-$i',
          'display_name': 'Hobík $i',
          'canonical_session': {'id': 'chat-$i', 'last_active': earlier},
        },
    ];

    HttpOverrides.global = null;
    await tester.runAsync(() async {
      await server.start();
      addTearDown(server.stop);
      await app.login(
        serverUrl: server.baseUrl.toString(),
        username: 'u',
        password: 'p',
      );
      await settle(app);
      for (var i = 1; i <= 5; i++) {
        final latest = earlier + 10 + i;
        (server.roster[i - 1]['canonical_session'] as Map)['last_active'] =
            latest;
        server.restHistoryByProfile['hob-$i'] = [
          if (i == 1)
            {'role': 'assistant', 'text': 'First', 'timestamp': earlier + 1},
          {'role': 'assistant', 'text': 'Latest', 'timestamp': latest},
        ];
      }
      await app.refreshHobs();
      await waitFor(() => app.unreadMessageCount(app.hobNamed('hob-1')!) == 2);
    });

    tester.view.physicalSize = const Size(320, 880);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(
          theme: HobsTheme.lightTheme(),
          home: const HobsScreen(),
        ),
      ),
    );

    final list = find.byKey(const PageStorageKey('hob-list'));
    final shortcuts = find.byKey(const ValueKey('hob-shortcuts'));
    final count = find.text('2');
    final row = find.bySemanticsLabel(RegExp(r'^Hobík 1, 2 nepřečtené zprávy'));
    expect(find.descendant(of: shortcuts, matching: count), findsNothing);
    await tester.scrollUntilVisible(
      row,
      100,
      scrollable: find.descendant(of: list, matching: find.byType(Scrollable)),
    );
    expect(find.descendant(of: list, matching: count), findsOneWidget);
    expect(row, findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('Označit vše jako přečtené'));
    await tester.pumpAndSettle();
    await expectReadsSent(tester, app, () => server.readMarkers.length == 5);
    expect(row, findsNothing);
    expect(find.descendant(of: list, matching: count), findsNothing);
    expect(app.hasUnread, isFalse);
  });
}
