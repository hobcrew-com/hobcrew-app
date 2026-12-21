import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/models.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/ui/chat_screen.dart';
import 'package:hobs/ui/message_quote.dart';
import 'package:hobs/ui/attention_screen.dart';
import 'package:hobs/ui/prompt_time.dart';
import 'package:hobs/ui/theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_flow_test.dart' show waitFor;
import 'fake_hermes_server.dart';
import 'notifications_test.dart' show FakeNotifier;

void main() {
  test('only valid chat references can be rendered', () {
    for (final source in [
      null,
      1,
      {},
      {'author': 'system', 'excerpt': 'a', 'row_id': 42},
      {'author': 'user', 'excerpt': '', 'row_id': 1},
      {'author': 'assistant', 'excerpt': 'a', 'row_id': -1},
    ]) {
      expect(MessageQuote.fromJson(source), isNull);
    }
    final m = ChatMessage(role: ChatRole.user, text: '😀' * 300);
    expect(m.asQuote().excerpt.runes.length, 240);
    expect(m.asQuote().matches(m), true);
    expect(m.asQuote().matches(ChatMessage(role: m.role, text: m.text)), false);
  });

  test(
    'deadline is absolute for live prompts and server-relative on reconnect',
    () {
      final now = DateTime.fromMillisecondsSinceEpoch(100000);
      expect(
        promptDeadline({'deadline_at': 133.25}, now: now),
        now.add(const Duration(milliseconds: 33250)),
      );
      expect(
        promptDeadline({'deadline_at': 133, 'remaining_s': 7}, now: now),
        now.add(const Duration(seconds: 7)),
      );
      expect(promptDeadline({'timeout_s': 45}, now: now), isNull);
      expect(promptDeadline({'remaining_s': double.nan}, now: now), now);
    },
  );

  for (final size in [const Size(375, 812), const Size(1280, 800)]) {
    testWidgets(
      'quote, jump, cancel, empty chat and restored request at ${size.width}',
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
          {'role': 'assistant', 'row_id': 9, 'text': 'This is the original.'},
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
        final hob = app.hobNamed('cto')!;
        final chat = app.chatFor(hob);
        final s = Strings.current;
        Future<void> show(Widget home) async {
          await tester.pumpWidget(
            ChangeNotifierProvider.value(
              value: app,
              child: MaterialApp(theme: HobsTheme.lightTheme(), home: home),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        try {
          await show(ChatScreen(hob: hob));
          await tester.tap(find.byTooltip(s.quoteMessage));
          await tester.pumpAndSettle();
          expect(find.byType(QuoteStrip), findsOneWidget);
          await tester.enterText(find.byType(TextField), 'Keep this');
          await tester.tap(find.byTooltip(s.removeQuote));
          await tester.pumpAndSettle();
          expect(find.byType(QuoteStrip), findsNothing);
          expect(find.text('Keep this'), findsOneWidget);
          await tester.drag(find.byType(SwipeToQuote), const Offset(130, 0));
          await tester.pumpAndSettle();
          expect(find.byType(QuoteStrip), findsOneWidget);
          await tester.tap(find.byTooltip(s.send));
          await tester.runAsync(
            () => waitFor(() => !chat.busy && chat.messages.length > 1),
          );
          await tester.pumpAndSettle();
          expect(chat.messages[1].quote!.rowId, 9);
          await tester.tap(find.byTooltip(s.showQuoted));
          await tester.pumpAndSettle();
          await tester.pump(const Duration(seconds: 2));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          server.history = [];
          await tester.runAsync(chat.reload);
          await tester.pumpAndSettle();
          expect(find.byType(QuoteStrip), findsNothing);
          expect(find.byTooltip(s.quoteMessage), findsNothing);
          server.pendingPrompts = [
            {
              'prompt_id': 'r',
              'kind': 'clarify',
              'restored': true,
              'question': 'Which device?',
              'choices': ['Android', 'iPhone'],
              'remaining_s': 420,
              'execution_generation': 2,
            },
          ];
          await tester.runAsync(chat.reload);
          await tester.pumpAndSettle();
          expect(find.textContaining(s.restoredQuestion), findsOneWidget);
          expect(find.byType(PromptTime), findsOneWidget);
          final answer = find.widgetWithText(FilledButton, s.answer);
          expect(tester.widget<FilledButton>(answer).onPressed, isNull);
          await tester.tap(find.text('iPhone'));
          await tester.pumpAndSettle();
          await tester.tap(answer);
          await tester.runAsync(
            () => waitFor(
              () => server.calls.any((c) => c['method'] == 'clarify.respond'),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(PromptTime), findsNothing);
          server.pendingPrompts = [
            {
              'prompt_id': 'a',
              'kind': 'approval',
              'command': 'ls',
              'choices': ['once', 'deny'],
              'remaining_s': 120,
            },
          ];
          await tester.runAsync(chat.reload);
          await show(AttentionScreen(onOpenHob: (_) {}, onOpenGroup: (_) {}));
          expect(find.byType(PromptTime), findsOneWidget);
          server.pendingPrompts = [];
          await tester.runAsync(chat.reload);
          await tester.pumpAndSettle();
          expect(find.byType(PromptTime), findsNothing);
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
