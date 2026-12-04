import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/hobcrew_ai.dart';
import 'package:hobs/api/models.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/ui/model_picker.dart';

void main() {
  final providers = [
    ModelProvider(slug: 'openrouter', models: ['some/other-model']),
    ModelProvider(slug: 'hobcrew-nejchytrejsi', models: ['managed/large']),
    ModelProvider(slug: 'custom:hobcrew-rychly', models: ['managed/medium']),
    ModelProvider(slug: 'hobcrew-vyvazeny', models: ['managed/large']),
  ];

  test(
    'matches only available Hobcrew tiers and requires one model per tier',
    () {
      expect(HobcrewAiTier.isAvailable(providers), isTrue);
      expect(HobcrewAiTier.isAvailable([providers.first]), isFalse);
      expect(HobcrewAiTier.fast.choice(providers)?.model, 'managed/medium');
      expect(
        HobcrewAiTier.fast.choice([
          ModelProvider(slug: 'hobcrew-rychly', models: ['old', 'new']),
        ]),
        isNull,
      );
    },
  );

  testWidgets('shows only three localized choices and picks by tier', (
    tester,
  ) async {
    ModelChoice? selected;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('cs'),
        supportedLocales: Strings.supportedLocales,
        localizationsDelegates: const [
          Strings.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: Scaffold(
          body: HobcrewAiChoices(
            providers: providers,
            currentProvider: 'hobcrew-vyvazeny',
            onPick: (choice) => selected = choice,
          ),
        ),
      ),
    );
    expect(find.text('Rychlý'), findsOneWidget);
    expect(find.text('Vyvážený'), findsOneWidget);
    expect(find.text('Nejchytřejší'), findsOneWidget);
    expect(find.text('some/other-model'), findsNothing);
    expect(find.text('managed/large'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Nejchytřejší'));
    expect(
      selected,
      const ModelChoice(
        provider: 'hobcrew-nejchytrejsi',
        model: 'managed/large',
      ),
    );
  });
}
