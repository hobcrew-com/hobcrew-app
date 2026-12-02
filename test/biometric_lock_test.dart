import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/main.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/state/biometrics.dart';
import 'package:hobs/state/credentials_store.dart';
import 'package:hobs/state/pairing.dart';
import 'package:hobs/ui/chat_screen.dart';
import 'package:hobs/ui/lock_screen.dart';
import 'package:hobs/ui/login_screen.dart';
import 'package:hobs/ui/splash_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'credentials_test.dart' show settle, waitFor;
import 'fake_hermes_server.dart';
import 'notifications_test.dart' show FakeBackgroundTime, FakeNotifier;

/// A device with Face ID whose answer the test decides.
class FakeBiometrics extends Biometrics {
  FakeBiometrics({this.kind = BiometricKind.faceId});

  BiometricKind? kind;
  BiometricFailure? nextFailure;
  int prompts = 0;

  @override
  Future<BiometricKind?> available() async => kind;

  @override
  Future<void> authenticate(String reason) async {
    prompts++;
    final failure = nextFailure;
    nextFailure = null;
    if (failure != null) throw BiometricException(failure);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late FakeHermesServer server;

  setUp(() async {
    server = FakeHermesServer();
    await server.start();
  });

  tearDown(() => server.stop());

  void seed({bool lock = false, bool autoLogin = true}) {
    SharedPreferences.setMockInitialValues({
      'server_url': server.baseUrl.toString(),
      'username': 'u',
      'biometric_lock': lock,
      'auto_login': autoLogin,
      'welcomeSeen': true,
    });
    FlutterSecureStorage.setMockInitialValues({'password': 'p'});
  }

  test('the lock is off until turned on', () async {
    seed();
    final app = AppState(biometrics: FakeBiometrics());
    await app.init();
    expect(app.phase, AuthPhase.signedIn);
    expect(app.locked, isFalse);
    expect(app.biometricKind, BiometricKind.faceId);
    await settle(app);
    app.dispose();
  });

  test('turning the lock on needs a successful prompt', () async {
    seed();
    final bio = FakeBiometrics();
    final store = CredentialsStore();
    final app = AppState(store: store, biometrics: bio);
    await app.init();
    await settle(app);

    bio.nextFailure = BiometricFailure.failed;
    await expectLater(
      app.setBiometricLock(true),
      throwsA(isA<BiometricException>()),
    );
    expect(app.biometricLock, isFalse);
    expect(await store.biometricLock(), isFalse);

    await app.setBiometricLock(true);
    expect(app.biometricLock, isTrue);
    expect(await store.biometricLock(), isTrue);
    expect(app.locked, isFalse, reason: 'the user just proved who they are');

    final prompts = bio.prompts;
    await app.setBiometricLock(false);
    expect(bio.prompts, prompts, reason: 'turning it off asks nothing');
    expect(await store.biometricLock(), isFalse);
    app.dispose();
  });

  test('with the lock on, startup stays locked until verified', () async {
    seed(lock: true);
    final bio = FakeBiometrics();
    final app = AppState(biometrics: bio);
    await app.init();
    expect(app.phase, AuthPhase.signedIn);
    expect(app.locked, isTrue);

    bio.nextFailure = BiometricFailure.cancelled;
    await expectLater(app.unlock(), throwsA(isA<BiometricException>()));
    expect(app.locked, isTrue);

    await app.unlock();
    expect(app.locked, isFalse);
    await settle(app);
    app.dispose();
  });

  test(
    'coming back after a while locks again, a quick switch does not',
    () async {
      seed(lock: true);
      final app = AppState(biometrics: FakeBiometrics());
      await app.init();
      await app.unlock();
      await settle(app);

      app.onAppHidden();
      app.onAppResumed();
      expect(app.locked, isFalse);

      app.relockAfter = Duration.zero;
      app.onAppHidden();
      app.onAppResumed();
      expect(app.locked, isTrue);
      // Resuming refreshes the roster; let it land before disposing.
      await waitFor(() => !app.loadingHobs);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await settle(app);
      app.dispose();
    },
  );

  test('signed out with the lock on, the biometric signs back in', () async {
    seed(lock: true, autoLogin: false);
    final bio = FakeBiometrics();
    final app = AppState(biometrics: bio);
    await app.init();
    expect(app.phase, AuthPhase.signedOut);
    expect(app.canBiometricSignIn, isTrue);

    bio.nextFailure = BiometricFailure.failed;
    await expectLater(
      app.biometricSignIn(),
      throwsA(isA<BiometricException>()),
    );
    expect(app.phase, AuthPhase.signedOut);

    await app.biometricSignIn();
    expect(app.phase, AuthPhase.signedIn);
    expect(app.locked, isFalse);
    await settle(app);
    app.dispose();
  });

  test('no biometric sign-in without a face or finger enrolled', () async {
    seed(lock: true, autoLogin: false);
    final app = AppState(biometrics: FakeBiometrics(kind: null));
    await app.init();
    expect(app.canBiometricSignIn, isFalse);
    app.dispose();
  });

  testWidgets(
    'signing out from the lock discards the chat and dialog before the server replies',
    (tester) async {
      seed(lock: true);
      final biometrics = FakeBiometrics();
      final app = AppState(
        biometrics: biometrics,
        notifier: FakeNotifier(),
        backgroundTime: FakeBackgroundTime(),
      );
      addTearDown(app.dispose);
      final links = StreamController<Uri>(sync: true);
      addTearDown(links.close);
      final gate = server.holdLogout = Completer<void>();
      final oldToken = List.filled(43, 'a').join();
      final nextToken = List.filled(43, 'b').join();
      final pendingRedemptions = <String>[];
      const message = 'Private chat before sign-out';
      server.history = [
        {'role': 'user', 'text': message, 'timestamp': 1795186000},
      ];
      await tester.runAsync(() async {
        await app.init();
        await app.unlock();
        await settle(app);
        final chat = app.chatFor(app.hobNamed('cto')!);
        await waitFor(() => chat.messages.any((row) => row.text == message));
      });

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: HobsApp(
            pairingLinks: links.stream,
            redeemPairingLink: (link) async {
              if (link.token == oldToken) {
                return const PairingCode(
                  serverUrl: 'https://crew.apps.hobcrew.com',
                  username: 'admin',
                  password: 'fixture',
                );
              }
              pendingRedemptions.add(link.token);
              throw const PairingException(PairingFailure.unavailable);
            },
          ),
        ),
      );
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      app.setOpenHob('cto');
      var chatClosed = false;
      unawaited(
        navigator
            .push<void>(
              MaterialPageRoute(
                builder: (_) => ChatScreen(hob: app.hobNamed('cto')!),
              ),
            )
            .then((_) => chatClosed = true),
      );
      await tester.pumpAndSettle();
      expect(find.text(message, findRichText: true), findsOneWidget);

      Future<void> lock() async {
        biometrics.nextFailure = BiometricFailure.cancelled;
        app.relockAfter = Duration.zero;
        app.onAppHidden();
        app.onAppResumed();
        await tester.pumpAndSettle();
        expect(find.byType(LockScreen), findsOneWidget);
      }

      await lock();
      await tester.tap(
        find.text(Strings.current.unlockWith(BiometricKind.faceId)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LockScreen), findsNothing);
      expect(find.text(message, findRichText: true), findsOneWidget);
      expect(chatClosed, isFalse);
      expect(app.openHob, 'cto');

      links.add(Uri.parse('https://hobcrew.com/pair#$oldToken'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await lock();
      await tester.runAsync(() async {
        await tester.tap(find.text(Strings.current.signInWithPassword));
        await waitFor(() => server.logoutRequests == 1);
      });
      // Queue a new link while the route reset still waits for its first frame.
      links.add(Uri.parse('https://hobcrew.com/pair#$nextToken'));

      final semantics = tester.ensureSemantics();
      try {
        await tester.pump();
        expect(app.phase, AuthPhase.loading);
        expect(find.byType(SplashScreen), findsWidgets);
        expect(find.bySemanticsLabel(message), findsNothing);
        expect(find.byType(ChatScreen), findsNothing);
        expect(find.byType(AlertDialog), findsNothing);
      } finally {
        semantics.dispose();
      }
      await tester.pumpAndSettle();
      expect(chatClosed, isTrue);
      expect(navigator.canPop(), isFalse);

      expect(pendingRedemptions, isEmpty);
      expect(find.byType(LoginScreen), findsNothing);

      await tester.runAsync(() async {
        gate.complete();
        await waitFor(() => app.phase == AuthPhase.signedOut);
      });
      await tester.pumpAndSettle();
      expect(pendingRedemptions, [nextToken]);
      expect(app.openHob, isNull);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(ChatScreen), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(navigator.canPop(), isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'the previous route closes when the auth phase changes in one frame',
    (tester) async {
      SharedPreferences.setMockInitialValues({'welcomeSeen': true});
      final app = AppState()..phase = AuthPhase.signedIn;
      addTearDown(app.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(value: app, child: const HobsApp()),
      );
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      final result = navigator.push<void>(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('Previous account screen')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Previous account screen'), findsOneWidget);

      app.phase = AuthPhase.loading;
      app.notifyListeners();
      app.phase = AuthPhase.signedIn;
      app.notifyListeners();
      await tester.pump();
      expect(find.text('Previous account screen'), findsNothing);
      await tester.pumpAndSettle();

      expect(navigator.canPop(), isFalse);
      await result;
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('login form hides the saved password behind Face ID', (
    tester,
  ) async {
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    seed(lock: true, autoLogin: false);
    final biometrics = FakeBiometrics();
    final app = AppState(biometrics: biometrics);
    await tester.runAsync(app.init);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: const MaterialApp(
          localizationsDelegates: [
            Strings.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: Strings.supportedLocales,
          home: LoginScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The saved account comes first, signed in through Face ID; backing
    // out of the prompt opens its form.
    expect(find.text('Saved accounts'), findsOneWidget);
    expect(find.byIcon(Icons.face_outlined), findsOneWidget);
    biometrics.nextFailure = BiometricFailure.cancelled;
    await tester.tap(find.text(server.baseUrl.host));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(biometrics.prompts, 1);
    expect(find.text('Sign in with Face ID'), findsOneWidget);
    final password = tester.widget<EditableText>(
      find.descendant(
        of: find.widgetWithText(TextFormField, 'Password'),
        matching: find.byType(EditableText),
      ),
    );
    expect(password.controller.text, isEmpty);
    app.dispose();
  });
}
