import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:hobs/l10n/strings.dart';
import 'package:hobs/ui/placeholders.dart';

void main() {
  testWidgets('announces loading through one stable chat history node', (
    tester,
  ) async {
    final history = ValueNotifier<Widget?>(null);
    addTearDown(history.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: history,
            builder: (_, child, _) => ChatHistory(child: child),
          ),
        ),
      ),
    );

    final loading = find.bySemanticsLabel(Strings.current.loadingMessages);
    expect(loading, findsOneWidget);
    expect(tester.widget<Semantics>(loading).properties.liveRegion, isTrue);
    final loadingNodeId = tester.getSemantics(loading).id;
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.getSemantics(loading).id, loadingNodeId);

    history.value = const Text('Ahoj!');
    await tester.pumpAndSettle();
    expect(loading, findsNothing);
    expect(find.bySemanticsLabel('Ahoj!'), findsOneWidget);
    final region = find.descendant(
      of: find.byType(ChatHistory),
      matching: find.byType(Semantics),
    );
    expect(tester.getSemantics(find.byType(ChatHistory)).id, loadingNodeId);
    expect(
      tester.widgetList<Semantics>(region).first.properties.liveRegion,
      isFalse,
    );
  });
}
