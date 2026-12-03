import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/l10n/strings_cs.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/state/credentials_store.dart';
import 'package:hobs/state/pairing.dart';
import 'package:hobs/ui/accounts_ui.dart';
import 'package:hobs/ui/login_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'biometric_lock_test.dart' show FakeBiometrics;
import 'notifications_test.dart' show FakeNotifier, FakeBackgroundTime;

class _ScannedPairingApp extends AppState {
  bool? loginRetry;
  bool? addAccountRetry;

  @override
  Future<void> login({
    required String serverUrl,
    required String username,
    required String password,
    String crewName = '',
    bool rememberPassword = true,
    bool retryTransient = false,
  }) async {
    loginRetry = retryTransient;
  }

  @override
  Future<void> addAccount({
    required String name,
    required String color,
    required String serverUrl,
    required String username,
    required String password,
    String crewName = '',
    bool rememberPassword = true,
    bool retryTransient = false,
  }) async {
    addAccountRetry = retryTransient;
  }
}

/// Pairing: a server's QR code carries its address and the sign-in.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  String code(Map<String, Object?> fields) => jsonEncode(fields);

  PairingFailure failureOf(String raw) {
    try {
      PairingCode.parse(raw);
    } on PairingException catch (e) {
      return e.failure;
    }
    fail('accepted: $raw');
  }

  test('reads the code pair.sh draws', () {
    final c = PairingCode.parse(
      '{"v":1,"url":"https://agent.example.com","user":"admin","password":"p w/+=\\"x"}',
    );
    expect(c.serverUrl, 'https://agent.example.com');
    expect(c.username, 'admin');
    expect(c.password, 'p w/+="x');
    expect(c.fromHobCrewLink, isFalse);
    expect(c.crewName, isEmpty);
  });

  test('reads the optional crew name without requiring it for sign-in', () {
    const fields = {
      'v': 1,
      'url': 'https://agent.example.com',
      'user': 'admin',
      'password': 'p',
    };
    expect(
      PairingCode.parse(code({...fields, 'crewName': '  Žlutá ponorka  '}))
          .crewName,
      'Žlutá ponorka',
    );
    expect(
      PairingCode.parse(code({...fields, 'crewName': 7})).crewName,
      isEmpty,
    );
  });

  for (final addingServer in [false, true]) {
    testWidgets(
      'Android scanner waits for a HobCrew server (adding server: $addingServer)',
      (tester) async {
        final app = _ScannedPairingApp()
          ..phase = addingServer ? AuthPhase.signedIn : AuthPhase.signedOut;
        addTearDown(app.dispose);
        Future<PairingCode> scan(BuildContext _) async => const PairingCode(
          serverUrl: 'https://example.apps.hobcrew.com',
          username: 'admin',
          password: 'from the code',
          fromHobCrewLink: true,
        );
        await tester.pumpWidget(
          ChangeNotifierProvider<AppState>.value(
            value: app,
            child: MaterialApp(
              home: addingServer
                  ? AddServerScreen(scanPairingCode: scan)
                  : LoginScreen(scanPairingCode: scan),
            ),
          ),
        );
        final scanner = find.byIcon(Icons.qr_code_scanner);
        await tester.ensureVisible(scanner);
        await tester.tap(scanner);
        await tester.pumpAndSettle();
        final dialog = find.byType(AlertDialog);
        expect(find.text('https://example.apps.hobcrew.com'), findsOneWidget);
        expect(app.loginRetry, isNull);
        expect(app.addAccountRetry, isNull);
        await tester.tap(
          find.descendant(of: dialog, matching: find.byType(TextButton)),
        );
        await tester.pumpAndSettle();
        expect(app.loginRetry, isNull);
        expect(app.addAccountRetry, isNull);
        await tester.tap(scanner);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: dialog, matching: find.byType(FilledButton)),
        );
        await tester.pumpAndSettle();
        expect(app.loginRetry, addingServer ? isNull : isTrue);
        expect(app.addAccountRetry, addingServer ? isTrue : isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  test('refuses what is not a pairing code', () {
    for (final raw in [
      '',
      'https://example.com',
      '[1]',
      '"text"',
      code({'url': 'https://a.example', 'user': 'u', 'password': 'p'}),
      code({
        'v': '1',
        'url': 'https://a.example',
        'user': 'u',
        'password': 'p',
      }),
      code({'v': 0, 'url': 'https://a.example', 'user': 'u', 'password': 'p'}),
      code({'v': 1, 'url': 'a.example', 'user': 'u', 'password': 'p'}),
      code({'v': 1, 'url': 'ftp://a.example', 'user': 'u', 'password': 'p'}),
      code({'v': 1, 'url': 'https://a.example', 'user': ' ', 'password': 'p'}),
      code({'v': 1, 'url': 'https://a.example', 'user': 'u', 'password': ''}),
      code({'v': 1, 'url': 'https://a.example', 'user': 'u'}),
      code({'v': 1, 'url': 'https://a.example', 'user': 'u', 'password': 7}),
    ]) {
      expect(failureOf(raw), PairingFailure.notPairing, reason: raw);
    }
  });

  test('rejects a QR code with a remote HTTP server', () {
    expect(
      failureOf(
        code({
          'v': 1,
          'url': 'http://crew.example.com',
          'user': 'u',
          'password': 'p',
        }),
      ),
      PairingFailure.insecureServer,
    );
    expect(
      validateServerUrl('http://crew.example.com', const StringsCs()),
      const StringsCs().serverRequiresHttps,
    );
  });

  test('a newer format asks for an update, whatever else it holds', () {
    expect(
      failureOf(code({'v': 2, 'url': 'https://a.example', 'token': 't'})),
      PairingFailure.newerVersion,
    );
  });

  group('login screen', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      Strings.current = const StringsCs();
    });

    AppState newApp() => AppState(
      store: CredentialsStore(),
      biometrics: FakeBiometrics(kind: null),
      notifier: FakeNotifier(),
      backgroundTime: FakeBackgroundTime(),
    );

    Widget screen(AppState app, Future<PairingCode?> Function() scan) =>
        ChangeNotifierProvider.value(
          value: app,
          child: MaterialApp(home: LoginScreen(scanPairingCode: (_) => scan())),
        );

    testWidgets('a scanned code fills the form and signs in with it', (
      tester,
    ) async {
      final app = newApp();
      await tester.runAsync(app.init);
      // Nothing listens there: the sign-in is tried and refused at once,
      // which leaves the filled form on screen.
      const code = PairingCode(
        serverUrl: 'http://127.0.0.1:1/work%20space',
        username: 'admin',
        password: 'from the code',
      );
      await tester.pumpWidget(screen(app, () async => code));
      await tester.ensureVisible(find.byIcon(Icons.qr_code_scanner));
      await tester.tap(find.byIcon(Icons.qr_code_scanner));
      await tester.pumpAndSettle();
      expect(find.text(code.serverUrl), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(FilledButton),
        ),
      );
      // The attempt is real I/O: let it run between frames.
      for (
        var i = 0;
        i < 100 && find.byType(FormErrorBox).evaluate().isEmpty;
        i++
      ) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      expect(find.byType(FormErrorBox), findsOneWidget);
      final fields = tester
          .widgetList<TextFormField>(find.byType(TextFormField))
          .map((f) => f.controller!.text)
          .toList();
      expect(fields, [code.serverUrl, 'admin', 'from the code']);
      expect(app.phase, AuthPhase.signedOut);
      app.dispose();
    });

    testWidgets('backing out of the scanner changes nothing', (tester) async {
      final app = newApp();
      await tester.runAsync(app.init);
      await tester.pumpWidget(screen(app, () async => null));
      await tester.ensureVisible(find.byIcon(Icons.qr_code_scanner));
      await tester.tap(find.byIcon(Icons.qr_code_scanner));
      await tester.pump();
      expect(app.phase, AuthPhase.signedOut);
      expect(find.byType(FormErrorBox), findsNothing);
      // Still the choice, with no form filled behind it.
      expect(find.byIcon(Icons.qr_code_scanner), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      app.dispose();
    });

    testWidgets('a new server is scanned or typed, and back again', (
      tester,
    ) async {
      final app = newApp();
      await tester.runAsync(app.init);
      await tester.pumpWidget(screen(app, () async => null));
      expect(find.byType(TextFormField), findsNothing);
      expect(find.byIcon(Icons.play_circle_outline), findsOneWidget);

      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pump();
      expect(find.byType(TextFormField), findsNWidgets(3));
      expect(find.byIcon(Icons.qr_code_scanner), findsNothing);
      expect(find.byIcon(Icons.play_circle_outline), findsNothing);

      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pump();
      expect(find.byType(TextFormField), findsNothing);
      expect(find.byIcon(Icons.qr_code_scanner), findsOneWidget);
      app.dispose();
    });
  });

  group('add server screen', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      Strings.current = const StringsCs();
    });

    AppState newApp() => AppState(
      store: CredentialsStore(),
      biometrics: FakeBiometrics(kind: null),
      notifier: FakeNotifier(),
      backgroundTime: FakeBackgroundTime(),
    );

    Widget screen(AppState app, Future<PairingCode?> Function() scan) =>
        ChangeNotifierProvider.value(
          value: app,
          child: MaterialApp(
            home: AddServerScreen(scanPairingCode: (_) => scan()),
          ),
        );

    testWidgets('a scanned code fills the form and signs in with it', (
      tester,
    ) async {
      // Tall enough for the whole form: a list builds only what shows.
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = newApp();
      await tester.runAsync(app.init);
      const code = PairingCode(
        serverUrl: 'http://127.0.0.1:1',
        username: 'admin',
        password: 'from the code',
      );
      await tester.pumpWidget(screen(app, () async => code));
      await tester.enterText(find.byType(TextFormField), 'Práce');
      await tester.ensureVisible(find.byIcon(Icons.qr_code_scanner));
      await tester.tap(find.byIcon(Icons.qr_code_scanner));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(FilledButton),
        ),
      );
      for (
        var i = 0;
        i < 100 && find.byType(FormErrorBox).evaluate().isEmpty;
        i++
      ) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      expect(find.byType(FormErrorBox), findsOneWidget);
      final fields = tester
          .widgetList<TextFormField>(find.byType(TextFormField))
          .map((f) => f.controller!.text)
          .toList();
      // The chosen name stays; the rest comes from the code.
      expect(fields, ['Práce', 'http://127.0.0.1:1', 'admin', 'from the code']);
      expect(app.accounts, isEmpty);
      app.dispose();
    });

    testWidgets('a new server is scanned or typed', (tester) async {
      // Tall enough for the whole form: a list builds only what shows.
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = newApp();
      await tester.runAsync(app.init);
      await tester.pumpWidget(screen(app, () async => null));
      // Only the name until the choice is made.
      expect(find.byType(TextFormField), findsOneWidget);
      await tester.ensureVisible(find.byIcon(Icons.qr_code_scanner));
      await tester.tap(find.byIcon(Icons.qr_code_scanner));
      await tester.pump();
      // Backing out of the scanner leaves the choice.
      expect(find.byType(TextFormField), findsOneWidget);

      await tester.ensureVisible(find.byIcon(Icons.keyboard_outlined));
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pump();
      expect(find.byType(TextFormField), findsNWidgets(4));
      // The scan stays on offer under the typed details.
      expect(find.byIcon(Icons.qr_code_scanner), findsOneWidget);
      app.dispose();
    });
  });
}
