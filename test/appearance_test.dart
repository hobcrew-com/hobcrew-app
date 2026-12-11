import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/main.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/ui/login_screen.dart';
import 'package:hobs/ui/settings_screen.dart';
import 'package:hobs/ui/theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notifications_test.dart' show FakeNotifier;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    final previousStrings = Strings.current;
    addTearDown(() => Strings.current = previousStrings);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('Stitch text and control colors meet contrast in both palettes', () {
    for (final (scheme, statuses) in [
      (HobsTheme.light, HobsColors.light),
      (HobsTheme.dark, HobsColors.dark),
    ]) {
      final pairs = [
        (scheme.onPrimary, scheme.primary, 4.5),
        (scheme.onPrimaryContainer, scheme.primaryContainer, 4.5),
        (scheme.onSecondary, scheme.secondary, 4.5),
        (scheme.onSecondaryContainer, scheme.secondaryContainer, 4.5),
        (scheme.onTertiaryContainer, scheme.tertiaryContainer, 4.5),
        (scheme.onError, scheme.error, 4.5),
        (scheme.onErrorContainer, scheme.errorContainer, 4.5),
        (scheme.onInverseSurface, scheme.inverseSurface, 4.5),
      ];
      for (final surface in [
        scheme.surface,
        scheme.surfaceContainerLowest,
        scheme.surfaceContainerLow,
        scheme.surfaceContainer,
        scheme.surfaceContainerHigh,
        scheme.surfaceContainerHighest,
      ]) {
        pairs.addAll([
          (scheme.onSurface, surface, 4.5),
          (scheme.onSurfaceVariant, surface, 4.5),
          (statuses.working, surface, 4.5),
          (statuses.attention, surface, 4.5),
          (scheme.outline, surface, 3.0),
        ]);
      }

      for (final (foreground, background, minimum) in pairs) {
        final fg = foreground.computeLuminance();
        final bg = background.computeLuminance();
        final ratio = (math.max(fg, bg) + 0.05) / (math.min(fg, bg) + 0.05);
        expect(
          ratio,
          greaterThanOrEqualTo(minimum),
          reason: '${scheme.brightness}: $foreground on $background',
        );
      }
    }
  });

  test(
    'appearance defaults to system and restores choices on startup',
    () async {
      Future<AppState> startApp() async {
        final app = AppState(notifier: FakeNotifier());
        addTearDown(app.dispose);
        await app.init();
        return app;
      }

      final app = await startApp();
      expect(app.themeMode, ThemeMode.system);

      final prefs = await SharedPreferences.getInstance();
      for (final mode in [ThemeMode.dark, ThemeMode.light, ThemeMode.system]) {
        await app.setThemeMode(mode);
        await prefs.reload();
        expect((await startApp()).themeMode, mode);
      }

      await prefs.setString('themeMode', 'unknown');
      expect((await startApp()).themeMode, ThemeMode.system);
    },
  );

  testWidgets('settings change the app theme immediately', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final platform = tester.platformDispatcher;
    platform.localesTestValue = const [Locale('cs', 'CZ')];
    platform.platformBrightnessTestValue = Brightness.light;
    addTearDown(platform.clearLocalesTestValue);
    addTearDown(platform.clearPlatformBrightnessTestValue);

    final app = AppState()..phase = AuthPhase.signedOut;
    addTearDown(app.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(value: app, child: const HobsApp()),
    );
    final login = tester.element(find.byType(LoginScreen));
    SettingsScreen.open(login);
    await tester.pumpAndSettle();

    final settings = find.byType(SettingsScreen);
    final scrollable = find.descendant(
      of: settings,
      matching: find.byType(Scrollable),
    );
    ThemeData theme() => Theme.of(tester.element(settings));

    void expectPalette(Brightness brightness, Color surface, Color primary) {
      expect(theme().brightness, brightness);
      expect(theme().scaffoldBackgroundColor, surface);
      expect(theme().colorScheme.primary, primary);
    }

    Future<void> tapMode(String title) async {
      final tile = find.widgetWithText(ListTile, title);
      await tester.scrollUntilVisible(
        tile.hitTestable(),
        100,
        scrollable: scrollable,
      );
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(tester.widget<ListTile>(tile).selected, isTrue);
    }

    final appearance = find.text('Vzhled');
    await tester.scrollUntilVisible(appearance, 100, scrollable: scrollable);
    expect(
      tester.getTopLeft(appearance).dy,
      greaterThan(tester.getTopLeft(find.text('Jazyk')).dy),
    );
    void expectLightPalette() => expectPalette(
      Brightness.light,
      const Color(0xFFFEF9F0),
      const Color(0xFF3A6945),
    );
    void expectDarkPalette() => expectPalette(
      Brightness.dark,
      const Color(0xFF0F0E0A),
      const Color(0xFFA9D0AD),
    );
    expectLightPalette();

    await tapMode('Tmavý');
    expectDarkPalette();

    platform.platformBrightnessTestValue = Brightness.dark;
    await tapMode('Světlý');
    expectLightPalette();

    await tapMode('Podle systému');
    expectDarkPalette();
    platform.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    expectLightPalette();
  });
}
