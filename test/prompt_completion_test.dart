import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/hermes_rpc.dart';
import 'package:hobs/state/prompt_history.dart';
import 'package:hobs/ui/prompt_completion.dart';
import 'package:hobs/ui/chat_composer_frame.dart';
import 'package:hobs/ui/chat_detail_style.dart';

class _Rpc extends Fake implements HermesRpc {
  @override
  bool get canonical => true;
  @override
  ConnectionStatus get status => ConnectionStatus.connected;
  @override
  Future<dynamic> requestWith(
    String method,
    Map<String, dynamic>? params, {
    Duration timeout = const Duration(seconds: 60),
  }) async => {
    'entries': ['Find bugs', 'Jaké jsou akt. vánoční dárky?'],
  };
}

void main() {
  test('highlights the matching occurrence in the original spelling', () {
    const text = 'Porada a ra\u0301da';
    expect(promptHighlight(text, 'rad').textInside(text), 'ra\u0301d');
    expect(
      promptHighlight('Vánoční dárky', 'darky').textInside('Vánoční dárky'),
      'dárky',
    );
  });

  test('inline previews preserve spaces and complete grapheme clusters', () {
    expect(inlineSuffix('jake ', 'Jaké jsou'), 'jsou');
    expect(inlineSuffix('jake\u0301', 'Jaké jsou'), ' jsou');
    expect(inlineSuffix('🧑‍🎨', '🧑‍🎨 kreslí'), ' kreslí');
    expect(inlineSuffix('arky', 'Vánoční dárky'), isNull);
    expect(inlineSuffix('jake', 'Jaké'), isNull);
  });

  test('matches Czech prompts with all three minimum lengths', () {
    const original = 'Jaké jsou akt. vánoční dárky?';
    final index = PromptIndex([original]);
    for (final query in [
      'j',
      'J',
      'jake',
      'JáKÉ',
      'va',
      'vanoc',
      'noční',
      'NOC',
      'arky',
      'da\u0301rky',
    ]) {
      expect(index.suggest(query), original, reason: query);
    }
    for (final query in ['', ' \n ', 'v', 'no', 'ar', original]) {
      expect(index.suggest(query), isNull, reason: query);
    }
  });

  test(
    'rank beats recency and ties prefer newest, even with repeated matches',
    () {
      final index = PromptIndex([
        'Pravidlo',
        'Zdraví ráno',
        'Nová rada',
        'Rada dne',
        'Rada týdne',
      ]);
      expect(index.suggest('rad'), 'Rada dne');
      expect(
        PromptIndex(['Porada', 'Porada a rada', 'Nová rada']).suggest('rad'),
        'Porada a rada',
      );
      expect(PromptIndex(['Porada', 'Zahrada']).suggest('rad'), 'Porada');
      expect(
        PromptIndex(['První\nDruhá věta']).suggest('dru'),
        'První\nDruhá věta',
      );
    },
  );

  test(
    'disconnected profile ignores late history and pending writes',
    () async {
      final history = PromptHistory(_Rpc(), 'cto');
      addTearDown(history.dispose);
      final loading = history.refresh();
      final writing = history.remember('Find files');
      history.reset();
      await Future.wait([loading, writing]);
      expect(history.suggest('Find'), isNull);
      await history.refresh();
      expect(history.suggest('Find'), 'Find bugs');
    },
  );

  testWidgets('desktop Tab accepts either preview and otherwise moves focus', (
    tester,
  ) async {
    final history = PromptHistory(_Rpc(), 'cto');
    final input = TextEditingController();
    final focus = FocusNode();
    final next = FocusNode();
    addTearDown(history.dispose);
    addTearDown(input.dispose);
    addTearDown(focus.dispose);
    addTearDown(next.dispose);
    await history.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              PromptCompletion(
                history: history,
                input: input,
                focus: focus,
                enabled: true,
                child: PromptField(
                  field: TextField(controller: input, focusNode: focus),
                ),
              ),
              TextButton(
                focusNode: next,
                onPressed: () {},
                child: const Text('Next'),
              ),
            ],
          ),
        ),
      ),
    );
    final field = find.byType(TextField);
    await tester.enterText(field, 'darky');
    await tester.pumpAndSettle();
    expect(find.text('Tab'), findsOneWidget);
    expect(find.byIcon(Icons.history_rounded), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.history_rounded), findsNothing);
    expect(input.text, 'darky');
    expect(focus.hasFocus, isTrue);
    for (final query in ['jake', 'arky']) {
      await tester.enterText(find.byType(TextField), query);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(input.text, 'Jaké jsou akt. vánoční dárky?');
      expect(
        input.selection,
        TextSelection.collapsed(offset: input.text.length),
      );
      expect(focus.hasFocus, isTrue);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(next.hasFocus, isTrue);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets(
    'tap, Right or End inserts a completion',
    (tester) async {
      final history = PromptHistory(_Rpc(), 'cto');
      final input = TextEditingController();
      final focus = FocusNode();
      addTearDown(history.dispose);
      addTearDown(input.dispose);
      addTearDown(focus.dispose);
      await history.refresh();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PromptCompletion(
              history: history,
              input: input,
              focus: focus,
              enabled: true,
              child: PromptField(
                field: TextField(
                  controller: input,
                  minLines: 1,
                  textAlignVertical: TextAlignVertical.center,
                  style: chatMessageStyle(ThemeData()),
                  decoration: chatMessageDecoration(ThemeData(), 'Write'),
                  focusNode: focus,
                  maxLines: 6,
                ),
              ),
            ),
          ),
        ),
      );
      final field = find.byType(TextField);
      final pick = find.byKey(const ValueKey('prompt-inline'));
      final row = find.byKey(const ValueKey('prompt-completion'));
      for (final key in [
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.end,
        null,
      ]) {
        await tester.enterText(field, 'Find');
        await tester.pump();
        expect(pick, findsOneWidget);
        expect(row, findsNothing);
        expect(find.text(' bugs'), findsOneWidget);
        expect(input.text, 'Find');
        if (key == null) {
          await tester.tap(pick);
        } else {
          await tester.sendKeyEvent(key);
        }
        await tester.pump();
        expect(input.text, 'Find bugs');
        expect(input.selection.extentOffset, 9);
        expect(pick, findsNothing);
      }
      await tester.binding.setSurfaceSize(const Size(180, 400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.enterText(field, 'jake jsou akt.');
      await tester.pumpAndSettle();
      final editor = tester
          .state<EditableTextState>(find.byType(EditableText))
          .renderEditable;
      final caret = editor.getLocalRectForCaret(input.selection.extent);
      final center = editor.localToGlobal(caret.center);
      final preview = tester.getRect(find.text(' vánoční dárky?'));
      expect(center.dy, greaterThan(tester.getRect(field).top + 35));
      expect(preview.left - center.dx, inInclusiveRange(0, 6));
      expect(preview.center.dy, closeTo(center.dy, 3));
      await tester.enterText(field, 'jake jsou');
      await tester.pumpAndSettle();
      expect(pick, findsNothing);
      await tester.tap(find.byKey(const ValueKey('prompt-accept')));
      await tester.pump();
      expect(input.text, 'Jaké jsou akt. vánoční dárky?');
      await tester.enterText(field, 'jake');
      await tester.pump();
      expect(find.text(' jsou akt. vánoční dárky?'), findsOneWidget);
      await tester.tap(pick);
      await tester.pump();
      expect(input.text, 'Jaké jsou akt. vánoční dárky?');
      await tester.enterText(field, 'Úvod\narky');
      await tester.pumpAndSettle();
      expect(find.text('Jaké jsou akt. vánoční dárky?'), findsOneWidget);
      expect(pick, findsNothing);
      await tester.tap(row);
      await tester.pump();
      expect(input.text, 'Úvod\nJaké jsou akt. vánoční dárky?');
      expect(pick, findsNothing);
      await tester.enterText(field, 'Find');
      input.selection = const TextSelection.collapsed(offset: 2);
      await tester.pump();
      expect(pick, findsNothing);
      input.value = const TextEditingValue(
        text: 'Find',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 0, end: 4),
      );
      await tester.pump();
      expect(pick, findsNothing);
    },
    variant: TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.macOS,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
