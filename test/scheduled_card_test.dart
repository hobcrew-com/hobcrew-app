import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/hermes_http.dart';
import 'package:hobs/api/hermes_rpc.dart';
import 'package:hobs/api/models.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/l10n/strings_cs.dart';
import 'package:hobs/state/chat_controller.dart';
import 'package:hobs/state/chat_voice.dart';
import 'package:hobs/state/composer_draft.dart';
import 'package:hobs/ui/chat_screen.dart';
import 'package:hobs/ui/chat_search_bar.dart';
import 'package:hobs/ui/chat_voice_controls.dart';
import 'package:hobs/ui/format.dart';
import 'package:hobs/ui/message_links.dart';
import 'package:hobs/ui/theme.dart';
import 'package:provider/provider.dart';

import 'fake_voice_engine.dart';
import 'gateway_notice_cases.dart';

void main() {
  const title = 'Hodinová kontrola e-mailů (Gmail)';
  const output = 'Původní přehled z pondělí';
  const defaultReply = 'Dnes přišel jeden e-mail.';
  const s = StringsCs();

  Future<void> pumpCard(
    WidgetTester tester, {
    bool answered = true,
    List<Map<String, Object>>? rows,
    String reply = defaultReply,
    double scale = 1,
  }) async {
    final http = HermesHttp(baseUrl: Uri.parse('https://localhost'));
    final rpc = HermesRpc(http);
    final chat =
        ChatController(
            rpc: rpc,
            hob: Hob(name: 'posta', displayName: 'Pošta'),
          )
          ..phase = ChatPhase.idle
          ..messages.addAll(
            ChatController.historyToMessages(
              rows ??
                  [
                    {
                      'role': 'user',
                      'text':
                          '[ASYNC DELEGATION COMPLETE — deleg_abcd]\n'
                          "Original goal: Manual run of cron job '[bot:posta] $title' (abc123)\n"
                          'Role: cron_run  Model: example\n--- RESULT ---\nResult: ok',
                    },
                    {
                      'role': 'user',
                      'text':
                          '[Cronjob "[bot:posta] $title" output — scheduled job, not the user.]\n\n$output',
                    },
                    if (answered) {'role': 'assistant', 'text': reply},
                  ],
            ),
          );
    final draft = ComposerDraft(null);
    final voice = ChatVoice(FakeVoiceEngine());
    addTearDown(() async {
      chat.dispose();
      draft.dispose();
      voice.dispose();
      await rpc.dispose();
      http.close();
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: chat),
          ChangeNotifierProvider.value(value: draft),
          ChangeNotifierProvider.value(value: voice),
        ],
        child: MaterialApp(
          theme: HobsTheme.darkTheme(),
          localizationsDelegates: const [
            Strings.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          locale: const Locale('cs'),
          supportedLocales: Strings.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const ChatView(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (rows != null) return;
    expect(find.text(clockTime(chat.messages.single.time)), findsOneWidget);
    expect(find.text(title), findsOneWidget);
    expect(find.byType(MessageActionBar), findsOneWidget);
    expect(
      tester.widget<MessageActionBar>(find.byType(MessageActionBar)).text,
      answered ? reply : output,
    );
  }

  testWidgets('copy unwrapped code with explicit newlines and indentation', (
    tester,
  ) async {
    const body =
        'A long line of text that should scroll inside the card '
        'and still copy as a single line.\n  Indented text.';
    await pumpCard(tester, reply: 'Intro\n\n```text\n$body\n```\n\nEnd');
    final paragraph = tester.renderObject<RenderParagraph>(
      find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText() == body,
      ),
    );
    Offset character(int index) {
      final box = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: index, extentOffset: index + 1),
          )
          .single
          .toRect();
      return paragraph.localToGlobal(box.centerLeft + const Offset(0.1, 0));
    }

    final start = character(2);
    expect(character(body.indexOf('.')).dy, start.dy);
    final end = character(body.lastIndexOf('.'));
    expect(end.dy, greaterThan(start.dy));
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.dragFrom(start, end - start, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.metaLeft,
      platform: 'macos',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC, platform: 'macos');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft, platform: 'macos');
    expect(copied, body.substring(2, body.lastIndexOf('.')));
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  testWidgets('one action bar, original opens on demand and on a search hit', (
    tester,
  ) async {
    await pumpCard(tester);
    expect(find.byTooltip(s.voiceReadMessage), findsOneWidget);
    expect(find.byType(MessageMarkdown), findsOneWidget);
    final toggle = find.text(s.originalJobOutput);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.byType(MessageMarkdown), findsNWidgets(2));
    expect(find.byType(MessageActionBar), findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.byType(MessageMarkdown), findsOneWidget);
    await tester.tap(find.byTooltip(s.chatMenu));
    await tester.pumpAndSettle();
    await tester.tap(find.text(s.searchInChat));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(ChatSearchBar),
        matching: find.byType(TextField),
      ),
      'pondělí',
    );
    await tester.pumpAndSettle();
    expect(find.text(s.searchCount(1, 1)), findsOneWidget);
    expect(find.byType(MessageMarkdown), findsNWidgets(2));
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  for (final size in const [Size(390, 844), Size(1280, 800)]) {
    for (final body in [output, '']) {
      testWidgets('projected job at ${size.width}, empty: ${body.isEmpty}', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await pumpCard(
          tester,
          rows: [
            {
              'role': 'user',
              'text': body,
              'display_kind': 'internal_notification',
              'display_metadata': {
                'presentation': 'notice',
                'display_text': 'Cronjob "[bot:posta] $title" output',
              },
            },
            if (body.isNotEmpty) {'role': 'assistant', 'text': defaultReply},
          ],
        );
        final count = body.isEmpty ? findsNothing : findsOneWidget;
        expect(find.text(title), count);
        expect(find.byType(MessageMarkdown), count);
        if (body.isNotEmpty) {
          expect(
            tester.widget<MessageMarkdown>(find.byType(MessageMarkdown)).data,
            defaultReply,
          );
        }
        expect(find.textContaining('Cronjob'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'gateway notices stay folded in the full chat at ${size.width}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await pumpCard(
          tester,
          rows: [
            for (final e in gatewayCases)
              {'role': 'user', 'text': e.raw.replaceFirst(' (@analytik)', '')},
          ],
        );
        for (final title in [
          s.delegationDone,
          s.delegationBatch,
          s.delegationFailed,
          s.processDone,
          s.messageFromHob('Analytik'),
        ]) {
          expect(find.textContaining(title), findsOneWidget);
        }
        expect(find.textContaining('ASYNC DELEGATION'), findsNothing);
        expect(find.textContaining('[IMPORTANT:'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('expanded job hides internal instructions at ${size.width}', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await pumpCard(tester);
      await tester.tap(find.text(s.originalJobOutput));
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<MessageMarkdown>(find.byType(MessageMarkdown))
            .map((widget) => widget.data),
        unorderedEquals([defaultReply, output]),
      );
      expect(
        find.textContaining('ASYNC DELEGATION', findRichText: true),
        findsNothing,
      );
      expect(find.text(s.delegationDone), findsNothing);
      expect(find.textContaining('[Cronjob', findRichText: true), findsNothing);
      expect(find.textContaining('[bot:', findRichText: true), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('without a reply the source is the primary message', (
    tester,
  ) async {
    await pumpCard(tester, answered: false);
    expect(find.text(s.originalJobOutput), findsNothing);
    expect(
      tester.widget<MessageMarkdown>(find.byType(MessageMarkdown)).data,
      output,
    );
  });

  testWidgets('narrow card wraps a long title at double text size', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 1800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await pumpCard(tester, scale: 2);
    expect(tester.widget<Text>(find.text(title)).maxLines, isNull);
    expect(tester.takeException(), isNull);
  });
}
