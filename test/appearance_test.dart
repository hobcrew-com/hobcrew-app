import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/main.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/ui/login_screen.dart';
import 'package:hobs/ui/settings_screen.dart';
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
    Brightness brightness() => Theme.of(tester.element(settings)).brightness;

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
    expect(brightness(), Brightness.light);

    await tapMode('Tmavý');
    expect(brightness(), Brightness.dark);

    platform.platformBrightnessTestValue = Brightness.dark;
    await tapMode('Světlý');
    expect(brightness(), Brightness.light);

    await tapMode('Podle systému');
    expect(brightness(), Brightness.dark);
    platform.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.light);
  });
}
