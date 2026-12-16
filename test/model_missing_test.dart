import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/models.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/ui/model_picker.dart';

void main() {
  for (final size in [const Size(360, 780), const Size(1366, 900)]) {
    testWidgets('No model yet, then providers, then unlisted model $size', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Future<void> render(
        List<ModelProvider> providers,
        ModelChoice? current,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            supportedLocales: Strings.supportedLocales,
            localizationsDelegates: const [Strings.delegate],
            home: Scaffold(
              body: ModelSearchSheet(
                title: 'Pick',
                providers: providers,
                current: current,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      final providers = [
        ModelProvider(slug: 'openai-codex', models: ['one', 'two']),
      ];
      await render([], null);
      expect(find.text("Couldn't load the list of models."), findsOneWidget);
      await render(providers, null);
      expect(find.text('two'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsNothing);
      await tester.enterText(find.byType(TextField), 'TWO');
      await tester.pumpAndSettle();
      expect(find.text('one'), findsNothing);
      expect(find.text('two'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '');
      await render(
        providers,
        const ModelChoice(provider: 'openai-codex', model: 'other'),
      );
      expect(find.text('other'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget);
      await render(
        providers,
        const ModelChoice(provider: 'openai-codex', model: 'two'),
      );
      expect(find.text('two'), findsOneWidget);
      expect(find.text('other'), findsNothing);
      expect(find.byIcon(Icons.check), findsOneWidget);
    });
  }
}
