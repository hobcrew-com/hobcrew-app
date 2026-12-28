import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/models.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/ui/chat_screen.dart';
import 'package:hobs/ui/flow_layout.dart';
import 'package:hobs/ui/hob_detail_screen.dart';
import 'package:hobs/ui/keyboard.dart';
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
  test('only known Hermes labels change in Czech', () {
    final cs = Strings.forLocale(const Locale('cs'));
    final en = Strings.forLocale(const Locale('en'));
    const choice = 'Vlnka (Recommended)';
    const risk = 'world/other-writable permissions';
    expect(cs.questionChoice(choice), 'Vlnka (doporučeno)');
    expect(cs.questionChoice('U Břehu (recommended)'), 'U Břehu (doporučeno)');
    expect(cs.questionChoice('Recommended (A)'), 'Recommended (A)');
    expect(cs.approvalRisk(risk), 'Příkaz může povolit zápis všem uživatelům.');
    expect(cs.approvalRisk('$risk + extra'), '$risk + extra');
    expect(en.questionChoice(choice), choice);
    expect(en.approvalRisk(risk), risk);
  });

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

  testWidgets('a mouse drag selects message text, a touch drag quotes it', (
    tester,
  ) async {
    var quotes = 0;
    SelectedContent? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SelectionArea(
            onSelectionChanged: (content) => selected = content,
            child: Center(
              child: SwipeToQuote(
                onQuote: () => quotes++,
                child: const Text('Alpha beta gamma delta'),
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> drag(PointerDeviceKind kind) async {
      final gesture = await tester.startGesture(
        tester.getRect(find.byType(Text)).centerLeft + const Offset(2, 0),
        kind: kind,
      );
      for (var i = 0; i < 15; i++) {
        await gesture.moveBy(const Offset(8, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await drag(PointerDeviceKind.mouse);
    expect(quotes, 0);
    expect(selected?.plainText, startsWith('Alpha'));
    await drag(PointerDeviceKind.touch);
    expect(quotes, 1);
  });

  for (final size in const [Size(390, 844), Size(1280, 800)]) {
    for (final empty in [true, false]) {
      testWidgets(
        'profile returns to full chat without reopening input at ${size.width} (empty: $empty)',
        (tester) async {
          HttpOverrides.global = null;
          SharedPreferences.setMockInitialValues({});
          FlutterSecureStorage.setMockInitialValues({});
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final server = FakeHermesServer()..canonical = true;
          if (empty) server.history = [];
          final app = AppState(notifier: FakeNotifier());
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
          try {
            final hob = app.hobNamed('cto')!;
            final s = Strings.current;
            await tester.pumpWidget(
              ChangeNotifierProvider.value(
                value: app,
                child: MaterialApp(
                  theme: HobsTheme.lightTheme(),
                  navigatorObservers: [KeyboardNavigationObserver()],
                home: ChatScreen(hob: hob),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final composer = find.descendant(
              of: find.byType(ChatView),
              matching: find.byType(TextField),
            );
            final bottom = tester.getBottomLeft(composer).dy;
            await tester.enterText(composer, 'Draft');
            await tester.pumpAndSettle();
            tester.view.viewInsets = const FakeViewPadding(bottom: 300);
            await tester.pumpAndSettle();
            expect(tester.getBottomLeft(composer).dy, lessThan(bottom - 250));
            await tester.tap(find.byTooltip(s.editHob(hob.displayName)));
            tester.view.resetViewInsets();
            await tester.pumpAndSettle();
            final field = find.widgetWithText(TextField, 'CTO');
            await tester.ensureVisible(field);
            await tester.enterText(field, 'Edited');
            tester.view.viewInsets = const FakeViewPadding(bottom: 300);
            await tester.pumpAndSettle();
            expect(tester.getBottomLeft(composer).dy, bottom);
            final form = find.descendant(
              of: find.byType(HobDetailScreen),
              matching: find.byType(ListView),
            );
            expect(
              tester.getBottomLeft(form).dy,
              closeTo(tester.getTopLeft(find.byType(FlowFooter)).dy, 1),
            );
            if (empty) {
              tester.view.resetViewInsets();
              await tester.pumpAndSettle();
              await tester.tap(find.byType(CloseButton));
            } else {
              // The platform may report the old inset until after both pops.
              await tester.binding.handlePopRoute();
            }
            await tester.pumpAndSettle();
            await tester.tap(find.text(s.discardChanges));
            await tester.pumpAndSettle();
            expect(find.text('Draft'), findsOneWidget);
            expect(tester.getBottomLeft(composer).dy, bottom);
            expect(tester.testTextInput.isVisible, isFalse);
            tester.view.resetViewInsets();
            await tester.pumpAndSettle();
            expect(tester.getBottomLeft(composer).dy, bottom);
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

  for (final size in const [Size(320, 640), Size(375, 812), Size(1280, 800)]) {
    testWidgets(
      'quote, jump, cancel, empty chat, wide blocks and restored request at ${size.width}',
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
          // Exercise wrapping with the same glyph widths as the installed app.
          for (final (family, path) in [
            ('Geist', 'assets/fonts/Geist-Variable.ttf'),
            ('GeistMono', 'assets/fonts/GeistMono-Variable.ttf'),
            ('Instrument Sans', 'assets/fonts/InstrumentSans-Variable.ttf'),
            ('Fraunces', 'assets/fonts/Fraunces-Variable.ttf'),
            ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
          ]) {
            await (FontLoader(family)..addFont(rootBundle.load(path))).load();
          }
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
          server.history = [
            {
              'role': 'assistant',
              'row_id': 10,
              'text':
                  'Přehled\n\n'
                  '| Projekt | Popis | Poznámka | Stav |\n'
                  '|---|---|---|---|\n'
                  '| Mobilní aplikace | ${'Dlouhý popis projektu. ' * 3} | ${'Další informace. ' * 4} | Hotovo |\n\n'
                  '```dart\n  print("${'HobCrew ' * 25}");\n```',
            },
          ];
          await tester.runAsync(chat.reload);
          await tester.pumpAndSettle();
          final blocks = find.descendant(
            of: find.byType(SwipeToQuote),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is SingleChildScrollView &&
                  w.scrollDirection == Axis.horizontal,
            ),
          );
          expect(blocks, findsNWidgets(2));
          final heading = find.text('Přehled', findRichText: true);
          final origin = tester.getTopLeft(heading);
          for (final block in [blocks.first, blocks.last]) {
            final position = tester
                .widget<SingleChildScrollView>(block)
                .controller!
                .position;
            expect(position.maxScrollExtent, greaterThan(0));
            await tester.drag(block, const Offset(-120, 0));
            await tester.pumpAndSettle();
            expect(position.pixels, greaterThan(0));
            await tester.drag(block, const Offset(120, 0));
            await tester.pumpAndSettle();
            expect(find.byType(QuoteStrip), findsNothing);
            expect(tester.getTopLeft(heading), origin);
          }
          server.history = [];
          server.pendingPrompts = [
            {
              'prompt_id': 'r',
              'kind': 'clarify',
              // The owner stayed online while the client restarted.
              'question': 'Jaký styl má mít logo kavárny Vlnka?',
              'choices': ['Minimalistický (Recommended)', 'Retro'],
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
          expect(find.text(s.restoredQuestion), findsOneWidget);
          expect(find.text(s.hobAsks), findsNothing);
          expect(app.attentionRequests.single.restored, isTrue);
          await tester.tap(find.text('Minimalistický (doporučeno)'));
          await tester.pumpAndSettle();
          expect(find.text(s.answer).hitTestable(), findsOneWidget);
          await tester.tap(answer);
          await tester.runAsync(
            () => waitFor(
              () => server.calls.any((c) => c['method'] == 'clarify.respond'),
            ),
          );
          final response =
              server.calls.singleWhere(
                    (call) => call['method'] == 'clarify.respond',
                  )['params']
                  as Map;
          expect(response['answer'], 'Minimalistický (Recommended)');
          expect(response['execution_generation'], 2);
          await tester.pumpAndSettle();
          expect(find.byType(PromptTime), findsNothing);
          server.pendingPrompts = [
            {
              'prompt_id': 'a',
              'kind': 'approval',
              'command': 'chmod --help 777',
              'description': 'world/other-writable permissions',
              'choices': ['once', 'deny'],
              'remaining_s': 120,
            },
          ];
          await tester.runAsync(chat.reload);
          await tester.pumpAndSettle();
          const risk = 'Příkaz může povolit zápis všem uživatelům.';
          expect(find.text(risk), findsOneWidget);
          expect(find.text('chmod --help 777'), findsWidgets);
          await show(AttentionScreen(onOpenHob: (_) {}, onOpenGroup: (_) {}));
          expect(find.text(risk), findsOneWidget);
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
