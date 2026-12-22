import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/hermes_http.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/state/chat_timeline.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/ui/chat_screen.dart';
import 'package:hobs/ui/chat_timeline.dart';
import 'package:hobs/ui/chat_detail_style.dart';
import 'package:hobs/ui/theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_flow_test.dart' show waitFor;
import 'fake_hermes_server.dart';
import 'notifications_test.dart' show FakeNotifier;

class _Client extends Fake implements HermesHttp {
  _Client(this.handler);
  final Object Function(String path, Map<String, String> params) handler;
  @override
  Future<dynamic> getJson(String path, {Map<String, String>? query}) async =>
      handler(path, query!);
}

void main() {
  test('forward cursor is not a row ID, merge duplicates, jump by ID, reject a stale chat', () async {
    bool active = true;
    const base = {'profile': 'one', 'session_id': 'a/b'};
    final api = _Client((path, params) {
      expect(params['profile'], 'one');
      if (path.endsWith('/around')) {
        expect(params['row_id'], '45');
        return {
          ...base,
          'messages': [
            {'role': 'user', 'id': 45, 'content': 'Again', 'timestamp': 1000},
            {
              'role': 'assistant',
              'id': 46,
              'content': 'Answer',
              'timestamp': 1001,
            },
          ],
          'pagination': {'row_id': 45, 'has_newer': false},
        };
      }
      expect(path, '/api/sessions/a%2Fb/timeline');
      final first = params['after_row_id'] == null;
      if (!first) expect(params['after_row_id'], '4');
      return {
        ...base,
        'entries': [
          for (final n in first ? [6, 45] : [45, 77])
            {'row_id': n, 'preview': 'Again', 'timestamp': 1000},
        ],
        'pagination': {'has_more': first, 'next_cursor': first ? 4 : null},
      };
    });
    final source = ChatTimeline((
      session: 'a/b',
      profile: 'one',
      http: api,
    ), active: () => active);
    expect((await source.entries()).map((e) => e.id), [77, 45, 6]);
    final page = await source.select(45, 34);
    expect(page.messages.first.rowId, 45);
    expect(page.messages.last.text, 'Answer');
    expect(page.listOffset, 34);
    active = false;
    await expectLater(source.entries(), throwsStateError);
  });
  test('reject mixed profiles, wrong anchors and repeated cursors', () async {
    for (final bad in ['profile', 'session', 'cursor', 'anchor']) {
      final api = _Client(
        (path, params) => {
          'profile': bad == 'profile' ? 'other' : 'one',
          'session_id': bad == 'session' ? 'other' : 's',
          'entries': [
            {'row_id': 7, 'preview': 'Again', 'timestamp': 1000},
          ],
          'messages': [
            {'role': 'user', 'id': 999, 'content': 'Again'},
          ],
          'pagination': {'row_id': 7, 'has_more': true, 'next_cursor': 4},
        },
      );
      final source = ChatTimeline((
        session: 's',
        profile: 'one',
        http: api,
      ), active: () => true);
      await expectLater(
        bad == 'anchor' ? source.select(7, 0) : source.entries(),
        throwsFormatException,
      );
    }
  });
  testWidgets('a failed jump keeps the sheet open and permits a refresh', (
    tester,
  ) async {
    final s = Strings.current;
    var request = 0;
    final http = _Client((path, query) {
      request++;
      if (request == 1) throw HermesHttpException(503, 'offline');
      if (path.endsWith('/around')) throw HermesHttpException(404, 'gone');
      return {
        'profile': 'one',
        'session_id': 's',
        'entries': [
          if (request == 2)
            {'preview': 'Vanished', 'row_id': 5, 'timestamp': 100},
        ],
        'pagination': {'has_more': false},
      };
    });
    final changes = ChangeNotifier();
    addTearDown(changes.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimelineSheet(
            scope: (http: http, profile: 'one', session: 's'),
            active: () => true,
            changes: changes,
            previous: null,
            onUnsupported: () => fail('A missing row is not a missing API'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(s.timelineFailed), findsOneWidget);
    await tester.tap(find.text(s.tryAgain));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vanished'));
    await tester.pumpAndSettle();
    expect(find.text(s.timelineMissing), findsOneWidget);
    await tester.tap(find.text(s.timelineRefresh));
    await tester.pumpAndSettle();
    expect(find.text(s.timelineEmpty), findsOneWidget);
  });

  for (final size in const [Size(320, 640), Size(390, 844), Size(1280, 800)]) {
    testWidgets(
      'open timeline, jump, preserve draft, back and empty at ${size.width}',
      (tester) async {
        HttpOverrides.global = null;
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final server = FakeHermesServer()..canonical = true;
        final app = AppState(notifier: FakeNotifier());
        server.history = [
          {'role': 'user', 'text': 'Earlier question', 'timestamp': 100000},
          {'role': 'assistant', 'text': 'First answer', 'timestamp': 100001},
          {'role': 'user', 'text': 'Another question', 'timestamp': 200000},
          {'role': 'assistant', 'text': 'Latest answer', 'timestamp': 200001},
        ];
        await tester.runAsync(() async {
          await server.start();
          await app.login(
            serverUrl: server.baseUrl.toString(),
            username: 'u',
            password: 'p',
          );
          await waitFor(() => app.hobNamed('cto') != null);
          final chat = app.chatFor(app.hobNamed('cto')!);
          await waitFor(() => chat.ready);
        });
        final s = Strings.current;
        Future<void> tap(Finder f) async {
          await tester.tap(f);
          // Allow each network round trip to progress on the real event
          // loop before advancing the widget clock past the HTTP timeout.
          for (var i = 0; i < 60; i++) {
            await tester.pump(const Duration(milliseconds: 35));
            if (i >= 11 &&
                find.byType(CircularProgressIndicator).evaluate().isEmpty) {
              break;
            }
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
          }
          await tester.pumpAndSettle();
        }

        try {
          await tester.pumpWidget(
            ChangeNotifierProvider.value(
              value: app,
              child: MaterialApp(
                theme: size.width == 320
                    ? HobsTheme.darkTheme()
                    : HobsTheme.lightTheme(),
                home: ChatScreen(hob: app.hobNamed('cto')!),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(TextField), 'Keep draft');
          await tap(find.byTooltip(s.chatMenu));
          await tap(find.text(s.timeline));
          expect(find.byType(TimelineSheet), findsOneWidget);
          Finder entry(String text) => find.descendant(
            of: find.byType(TimelineSheet),
            matching: find.text(text),
          );
          expect(
            tester.getTopLeft(entry('Another question')).dy,
            lessThan(tester.getTopLeft(entry('Earlier question')).dy),
          );
          await tap(entry('Earlier question'));
          expect(
            find.byWidgetPredicate(
              (w) => w is ChatOutgoingBubble && w.selected,
            ),
            findsOneWidget,
          );
          expect(find.text('Keep draft'), findsOneWidget);
          await tap(find.text(s.timeline));
          await tap(find.byType(CloseButton));
          await tap(find.text(s.jumpToEnd));
          expect(find.text('Keep draft'), findsOneWidget);
          server.history = [];
          await tap(find.byTooltip(s.chatMenu));
          await tap(find.text(s.timeline));
          expect(find.text(s.timelineEmpty), findsOneWidget);
          await tap(find.text(s.timelineBack));
          expect(find.byType(TimelineSheet), findsNothing);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() async {
            app.dispose();
            await server.stop();
          });
        }
      },
    );
  }
}
