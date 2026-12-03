import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/state/chat_controller.dart';
import 'package:hobs/ui/chat_screen.dart';
import 'package:hobs/ui/prompt_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_flow_test.dart' show waitFor;
import 'fake_hermes_server.dart';
import 'notifications_test.dart' show FakeNotifier;

void main() {
  test(
    'makes every bidirectional control visible without changing other text',
    () {
      const controls = {
        0x061c: '061C',
        0x200e: '200E',
        0x200f: '200F',
        0x202a: '202A',
        0x202b: '202B',
        0x202c: '202C',
        0x202d: '202D',
        0x202e: '202E',
        0x2066: '2066',
        0x2067: '2067',
        0x2068: '2068',
        0x2069: '2069',
      };
      for (final control in controls.entries) {
        expect(
          visiblePromptCommand('left${String.fromCharCode(control.key)}right'),
          'left⟦U+${control.value}⟧right',
        );
      }
      const ordinary = 'printf "%s\\n" "שלום"\n  ';
      expect(visiblePromptCommand(ordinary), ordinary);
    },
  );

  testWidgets(
    'preview, clipboard and scrollable full view show the same text',
    (tester) async {
      final clipboard =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? copied;
      clipboard.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => clipboard.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final lines = List.generate(55, (i) => 'review line $i').join('\n');
      final command = 'start\u202e here\n$lines\nend\u2069';
      final visible = 'start⟦U+202E⟧ here\n$lines\nend⟦U+2069⟧';
      var decisions = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PromptCard(
              tone: PromptTone.approval,
              icon: Icons.shield_outlined,
              title: 'Review',
              command: command,
              actions: [
                FilledButton(
                  onPressed: () => decisions++,
                  child: const Text('Approve'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final compact = tester.widget<SelectableText>(
        find.byType(SelectableText),
      );
      expect(compact.data, visible);
      expect(compact.textDirection, TextDirection.ltr);
      expect(compact.maxLines, 8);
      expect(
        find.text(Strings.current.approvalCommandHiddenCharacters),
        findsOneWidget,
      );

      await tester.tap(find.byIcon(Icons.copy_outlined));
      expect(copied, visible);

      final showFull = find.widgetWithText(
        TextButton,
        Strings.current.approvalShowFullCommand,
      );
      await tester.ensureVisible(showFull);
      await tester.tap(showFull);
      await tester.pumpAndSettle();

      final dialog = find.byType(AlertDialog);
      final fullText = find.descendant(
        of: dialog,
        matching: find.byType(SelectableText),
      );
      final full = tester.widget<SelectableText>(fullText);
      expect(full.data, visible);
      expect(full.maxLines, isNull);
      expect(full.textDirection, TextDirection.ltr);
      expect(
        find.descendant(of: dialog, matching: find.text('Approve')),
        findsNothing,
      );
      final scroll = find.descendant(
        of: dialog,
        matching: find.byType(SingleChildScrollView),
      );
      final viewport = find
          .descendant(of: scroll, matching: find.byType(Scrollable))
          .first;
      final position = tester.state<ScrollableState>(viewport).position;
      expect(position.maxScrollExtent, greaterThan(0));
      await tester.drag(scroll, const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      expect(decisions, 0);
    },
  );

  testWidgets('an in-app decision goes to the approval currently displayed', (
    tester,
  ) async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    late final FakeHermesServer server;
    final app = AppState(notifier: FakeNotifier());
    late ChatController chat;

    try {
      await tester.runAsync(() async {
        server = FakeHermesServer()
          ..canonical = true
          ..askApproval = true;
        await server.start();
        await app.login(
          serverUrl: server.baseUrl.toString(),
          username: 'u',
          password: 'p',
        );
        await waitFor(() => app.hobNamed('cto') != null);
        chat = app.chatFor(app.hobNamed('cto')!);
        await waitFor(() => chat.ready);
      });
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: MaterialApp(home: ChatScreen(hob: app.hobNamed('cto')!)),
        ),
      );

      Future<void> startReview(String message) async {
        await tester.runAsync(() async {
          unawaited(chat.send(message));
          await waitFor(() => chat.approval != null);
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      }

      await startReview('First review');
      final allow = find.widgetWithText(
        FilledButton,
        Strings.current.allowOnce,
      );
      final oldCallback = tester.widget<FilledButton>(allow).onPressed!;
      final ref = chat.approvalRef;
      await tester.runAsync(() async {
        chat.answerApproval('deny');
        await waitFor(() => server.approvalAnswer.isCompleted);
        expect(await server.approvalAnswer.future, {'choice': 'deny'});
        await waitFor(() => !chat.busy);
        server.approvalAnswer = Completer();
      });

      await startReview('Second review');
      final current = chat.approval;
      expect(chat.approvalRef, ref, reason: 'the fixture reuses a prompt id');
      expect(current?.command, 'ls /');
      oldCallback();
      expect(chat.approval, same(current));
      expect(server.approvalAnswer.isCompleted, isFalse);

      final currentCallback = tester.widget<FilledButton>(allow).onPressed!;
      await tester.runAsync(() async {
        currentCallback();
        await waitFor(() => server.approvalAnswer.isCompleted);
        expect(await server.approvalAnswer.future, {'choice': 'once'});
        await waitFor(() => !chat.busy);
      });
      final response = server.calls.lastWhere(
        (c) => c['method'] == 'approval.respond',
      );
      expect(response['params'], {
        'profile': 'cto',
        'session_id': isA<String>(),
        'execution_generation': isA<int>(),
        'prompt_id': 'p-approval',
        'choice': 'once',
      });
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        app.dispose();
        await server.stop();
      });
    }
  });
}
