import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/hermes_http.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/main.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/state/pairing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notifications_test.dart' show FakeNotifier, FakeBackgroundTime;

class _PairingApp extends AppState {
  bool loginStarted = false;
  final finishLogin = Completer<void>();

  void changeActiveAccount(String id) {
    activeId = id;
    notifyListeners();
  }

  @override
  Future<void> login({
    required String serverUrl,
    required String username,
    required String password,
    String crewName = '',
    bool rememberPassword = true,
    bool retryTransient = false,
  }) async {
    expect(retryTransient, isTrue);
    expect(crewName, 'Žlutá ponorka');
    loginStarted = true;
    await finishLogin.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  const origin = String.fromEnvironment(
    'HOBCREW_PAIRING_ORIGIN',
    defaultValue: 'https://hobcrew.com',
  );
  const crew = PairingCode(
    serverUrl: 'https://example.apps.hobcrew.com',
    username: 'admin',
    password: 'test-only',
    crewName: 'Žlutá ponorka',
  );

  // Run with --dart-define=HOBCREW_PAIRING_ORIGIN=http://127.0.0.1:38192.
  const configured = String.fromEnvironment('HOBCREW_PAIRING_ORIGIN');
  const fixture = 'http://127.0.0.1:38192';
  test(
    'a scanned HobCrew QR exchanges the code and retains its origin',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 38192);
      addTearDown(() => server.close(force: true));
      final requests = <(String, String, String?, String)>[];
      final token = List.filled(43, 'a').join();
      var count = 0;

      server.listen((request) async {
        final body = (jsonDecode(
          await utf8.decoder.bind(request).join(),
        ) as Map)['token'];
        requests.add((
          request.method,
          request.uri.path,
          request.headers.value('origin'),
          body as String,
        ));
        final response = request.response;
        response.headers.contentType = ContentType.json;
        count++;
        if (count == 2) {
          response.statusCode = 410;
          response.write(jsonEncode({'error': 'pairing_expired'}));
        } else {
          response.write(
            jsonEncode({
              'v': 1,
              'url': count == 1
                  ? 'https://example.apps.hobcrew.com'
                  : 'https://foreign.example',
              'user': 'admin',
              'password': 'test-only',
              'crewName': 'Žlutá ponorka',
            }),
          );
        }
        await response.close();
      });

      final link = MobilePairingLink.tryParse(
        Uri.parse('$fixture/pair#$token'),
      )!;
      final scanned = await PairingCode.fromScan('$fixture/pair#$token');
      expect(scanned.serverUrl, 'https://example.apps.hobcrew.com');
      expect(scanned.fromHobCrewLink, isTrue);
      expect(scanned.crewName, 'Žlutá ponorka');
      final unavailable = isA<PairingException>().having(
        (error) => error.failure,
        'failure',
        PairingFailure.unavailable,
      );
      await expectLater(link.redeem(), throwsA(unavailable));
      await expectLater(link.redeem(), throwsA(unavailable));
      expect(
        requests,
        List.filled(3, ('POST', '/api/mobile-pairing/redeem', fixture, token)),
      );
    },
    skip: configured != fixture ? 'Requires the local pairing origin' : false,
  );

  testWidgets(
    'a signed-out app confirms the destination and exchanges each link once',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final links = StreamController<Uri>(sync: true);
      final app = _PairingApp()
        ..phase = AuthPhase.signedOut
        ..locked = true; // An idle biometric preference is not a session lock.
      final firstToken = List.filled(43, 'a').join();
      final nextToken = List.filled(43, 'b').join();
      final requests = <String>[];
      addTearDown(app.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: app,
          child: HobsApp(
            pairingLinks: links.stream,
            redeemPairingLink: (link) async {
              requests.add(link.token);
              return crew;
            },
          ),
        ),
      );
      Future<void> open(String token) async {
        links.add(Uri.parse('$origin/pair#$token'));
        await tester.pump();
      }

      links.add(Uri.parse('hobcrew://pair/$firstToken'));
      await tester.pumpAndSettle();
      final isAndroid = defaultTargetPlatform == TargetPlatform.android;
      expect(requests, isAndroid ? [firstToken] : isEmpty);
      await open(firstToken);
      await tester.pumpAndSettle();
      expect(app.loginStarted, isFalse);
      expect(find.text(crew.crewName), findsOneWidget);
      expect(find.text(crew.serverUrl), findsOneWidget);
      expect(find.text(crew.password), findsNothing);
      await open(firstToken);
      expect(requests, [firstToken]);
      final dialog = find.byType(AlertDialog);
      await tester.tap(
        find.descendant(of: dialog, matching: find.byType(FilledButton)),
      );
      await tester.pumpAndSettle();
      expect(app.loginStarted, isTrue);
      await open(firstToken);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(Strings.current.connecting), findsOneWidget);
      app.finishLogin.complete();
      await tester.pump();
      expect(requests, [firstToken]);
      expect(find.text(Strings.current.connecting), findsNothing);

      await open(firstToken);
      expect(requests, [firstToken]);
      await open(nextToken);
      expect(requests, [firstToken, nextToken]);
      expect(find.byType(SnackBar), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      unawaited(links.close());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    }),
  );

  testWidgets('a signed-in app keeps its account on cancel or stale consent', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'welcomeSeen': true});
    final links = StreamController<Uri>(sync: true);
    final app = _PairingApp()
      ..phase = AuthPhase.signedIn
      ..activeId = 'original';
    final exchanges = <String>[];
    addTearDown(app.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: app,
        child: HobsApp(
          pairingLinks: links.stream,
          redeemPairingLink: (link) async {
            exchanges.add(link.token);
            return crew;
          },
        ),
      ),
    );
    Future<void> open(String token) async {
      links.add(Uri.parse('$origin/pair#$token'));
      await tester.pumpAndSettle();
    }

    final canceledToken = List.filled(43, 'c').join();
    final dialog = find.byType(AlertDialog);
    await open(canceledToken);
    expect(find.text(crew.serverUrl), findsOneWidget);
    expect(app.loginStarted, isFalse);
    await tester.tap(
      find.descendant(of: dialog, matching: find.byType(TextButton)),
    );
    await tester.pumpAndSettle();
    expect(app.loginStarted, isFalse);
    expect(app.activeId, 'original');

    await open(canceledToken);
    expect(exchanges, [canceledToken]);
    expect(dialog, findsNothing);

    await open(List.filled(43, 's').join());
    expect(dialog, findsOneWidget);
    app.changeActiveAccount('other');
    app.changeActiveAccount('original');
    await tester.tap(
      find.descendant(of: dialog, matching: find.byType(FilledButton)),
    );
    await tester.pumpAndSettle();
    expect(app.loginStarted, isFalse);
    expect(app.activeId, 'original');

    await tester.pumpWidget(const SizedBox.shrink());
    unawaited(links.close());
  });

  for (final status in [502, 401]) {
    test('paired sign-in handles HTTP $status while the crew starts', () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var attempts = 0;
      final startup = Stopwatch();
      server.listen((request) async {
        final response = request.response;
        if (request.uri.path == '/auth/password-login') {
          final body =
              jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          expect(body['password'], 'test-only');
          attempts++;
          startup.start();
          if (status == 401 || startup.elapsed < const Duration(seconds: 5)) {
            response.statusCode = status;
          } else {
            response.cookies.add(Cookie('hermes_session_at', 'test-session'));
          }
        } else {
          response.statusCode = 404;
        }
        await response.close();
      });
      final app = AppState(
        notifier: FakeNotifier(),
        backgroundTime: FakeBackgroundTime(),
      );
      addTearDown(app.dispose);
      await app.init();
      app.locked = true;
      final login = app.login(
        serverUrl: 'http://127.0.0.1:${server.port}',
        username: 'admin',
        password: 'test-only',
        retryTransient: true,
      );
      if (status == 502) {
        await login;
        expect(app.phase, AuthPhase.signedIn);
        expect(attempts, greaterThanOrEqualTo(3));
      } else {
        await expectLater(
          login,
          throwsA(
            isA<HermesHttpException>().having(
              (e) => e.isUnauthorized,
              'isUnauthorized',
              true,
            ),
          ),
        );
        expect(app.accounts, isEmpty);
        expect(attempts, 1);
      }
    });
  }
}
