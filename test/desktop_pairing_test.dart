import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/state/pairing.dart';
import 'package:hobs/ui/accounts_ui.dart';
import 'package:hobs/ui/login_screen.dart';
import 'package:hobs/ui/theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SigningApp extends AppState {
  String? signedInTo;

  @override
  Future<void> login({
    required String serverUrl,
    required String username,
    required String password,
    String crewName = '',
    bool rememberPassword = true,
    bool retryTransient = false,
  }) async {
    signedInTo = serverUrl;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test('a Mac request has a new public code and opens a bare crews URL', () {
    final request = DesktopPairingRequest();
    expect(request.requestCode, matches(r'^[0-9a-f]{64}$'));
    expect(DesktopPairingRequest().requestCode, isNot(request.requestCode));
    expect(
      request.verificationCode,
      matches(r'^[0-9a-f]{4}(-[0-9a-f]{4}){3}$'),
    );
    expect(
      request.verificationCode.replaceAll('-', ''),
      request.requestCode.substring(48),
    );
    const origin = String.fromEnvironment(
      'HOBCREW_PAIRING_ORIGIN',
      defaultValue: 'https://hobcrew.com',
    );
    expect(DesktopPairingRequest.crewsUrl, Uri.parse('$origin/crews'));
  });

  const fixture = 'http://127.0.0.1:38194';
  const configuredOrigin = String.fromEnvironment('HOBCREW_PAIRING_ORIGIN');
  test(
    'checking sends only the private verifier and keeps the configured crew boundary',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 38194);
      addTearDown(() => server.close(force: true));
      final verifiers = <String>[];
      server.listen((request) async {
        expect(request.method, 'POST');
        expect(request.uri.toString(), '/api/mobile-pairing/redeem');
        expect(request.headers.value('origin'), fixture);
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        expect(body.keys, ['desktopVerifier']);
        verifiers.add(body['desktopVerifier'] as String);
        final response = request.response;
        response.headers.contentType = ContentType.json;
        if (verifiers.length == 1) {
          response.statusCode = HttpStatus.gone;
        } else {
          response.write(
            jsonEncode({
              'v': 1,
              'url': verifiers.length == 2
                  ? 'https://example.apps.hobcrew.com'
                  : 'https://outside.example',
              'user': 'example',
              'password': 'test-only',
              'crewName': 'Example crew',
            }),
          );
        }
        await response.close();
      });

      final request = DesktopPairingRequest();
      expect(await request.check(), isNull);
      final approved = await request.check();
      expect(approved?.serverUrl, 'https://example.apps.hobcrew.com');
      expect(approved?.crewName, 'Example crew');
      expect(approved?.fromHobCrewLink, isTrue);
      expect(verifiers.first, verifiers[1]);
      expect(verifiers.first, matches(r'^[A-Za-z0-9_-]{43}$'));
      expect(base64Url.decode('${verifiers.first}='), hasLength(32));
      expect(
        sha256.convert(utf8.encode(verifiers.first)).toString(),
        request.requestCode,
      );
      await expectLater(
        DesktopPairingRequest().check(),
        throwsA(
          isA<PairingException>().having(
            (error) => error.failure,
            'failure',
            PairingFailure.unavailable,
          ),
        ),
      );
      expect(verifiers.last, isNot(verifiers.first));
    },
    skip: configuredOrigin == fixture
        ? false
        : 'Requires the local pairing origin',
  );

  for (final addingServer in [false, true]) {
    testWidgets(
      'Mac offers pairing and password as separate paths (adding server: $addingServer)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(520, 540);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        SharedPreferences.setMockInitialValues({});
        final clipboard =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const launcher = MethodChannel('plugins.flutter.io/url_launcher');
        final opened = <String>[];
        clipboard.setMockMethodCallHandler(launcher, (call) async {
          opened.add((call.arguments as Map)['url'] as String);
          return true;
        });
        addTearDown(() => clipboard.setMockMethodCallHandler(launcher, null));
        String? copied;
        clipboard.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
        addTearDown(
          () =>
              clipboard.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        final app = AppState()
          ..phase = addingServer ? AuthPhase.signedIn : AuthPhase.signedOut;
        addTearDown(app.dispose);
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: app,
            child: MaterialApp(
              theme: addingServer
                  ? HobsTheme.darkTheme()
                  : HobsTheme.lightTheme(),
              home: addingServer
                  ? const AddServerScreen()
                  : const LoginScreen(),
            ),
          ),
        );
        final s = Strings.current;
        expect(find.text(s.serverLabel), findsNothing);
        await tester.tap(find.text(s.signInWithPassword));
        await tester.pumpAndSettle();
        expect(find.text(s.serverLabel), findsOneWidget);
        expect(find.text(s.desktopPairingStart), findsNothing);
        await tester.ensureVisible(find.text(s.back));
        await tester.tap(find.text(s.back));
        await tester.pumpAndSettle();
        await tester.tap(find.text(s.desktopPairingStart));
        await tester.pumpAndSettle();
        expect(find.text(s.desktopPairingPasteTitle), findsOneWidget);
        expect(find.text(s.desktopPairingVerificationCode), findsOneWidget);
        final code = tester
            .widget<SelectableText>(find.byType(SelectableText))
            .data!;
        expect(code, matches(r'^[0-9a-f]{64}$'));
        final comparison = code
            .substring(48)
            .replaceAllMapped(RegExp(r'.{4}(?!$)'), (part) => '${part[0]}-');
        expect(find.text(comparison), findsOneWidget);
        await tester.ensureVisible(find.text(s.desktopPairingCopyCode));
        await tester.tap(find.text(s.desktopPairingCopyCode));
        await tester.pumpAndSettle();
        expect(copied, code);
        expect(opened, [DesktopPairingRequest.crewsUrl.toString()]);
        expect(opened.single, isNot(contains(code)));
        await tester.tap(find.text(s.cancel));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(app.accounts, isEmpty);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'a dismissed Mac request stays closed and a fresh approval needs server consent',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final app = _SigningApp()..phase = AuthPhase.signedOut;
      addTearDown(app.dispose);
      late HttpServer server;
      late Completer<HttpRequest> incoming;
      await tester.runAsync(() async {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 38194);
        server.listen((request) async {
          await request.drain<void>();
          incoming.complete(request);
        });
      });
      try {
        await tester.pumpWidget(
          ChangeNotifierProvider<AppState>.value(
            value: app,
            child: const MaterialApp(home: LoginScreen()),
          ),
        );
        final s = Strings.current;
        Future<HttpRequest> startCheck() async {
          await tester.tap(find.text(s.desktopPairingStart));
          await tester.pumpAndSettle();
          final check = tester.widget<FilledButton>(
            find.widgetWithText(FilledButton, s.desktopPairingCheck),
          );
          return (await tester.runAsync(() async {
            incoming = Completer<HttpRequest>();
            check.onPressed!();
            return incoming.future.timeout(const Duration(seconds: 3));
          }))!;
        }

        Future<void> approve(HttpRequest request) async {
          await tester.runAsync(() async {
            request.response.headers.contentType = ContentType.json;
            request.response.write(
              jsonEncode({
                'v': 1,
                'url': 'https://example.apps.hobcrew.com',
                'user': 'example',
                'password': 'test-only',
                'crewName': 'Example crew',
              }),
            );
            await request.response.close();
          });
          await tester.pumpAndSettle();
        }

        final canceledRequest = await startCheck();
        await tester.tap(find.text(s.cancel));
        await approve(canceledRequest);
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        expect(app.signedInTo, isNull);

        final approvedRequest = await startCheck();
        await approve(approvedRequest);
        // The socket delivers the response on the real I/O loop, not a
        // widget-test frame.
        for (
          var attempt = 0;
          attempt < 50 && find.text('Example crew').evaluate().isEmpty;
          attempt++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pumpAndSettle();
        }
        expect(find.text('Example crew'), findsOneWidget);
        expect(find.text('https://example.apps.hobcrew.com'), findsOneWidget);
        expect(app.signedInTo, isNull);
        final consent = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, s.signIn),
        );
        await tester.tap(consent);
        await tester.pumpAndSettle();
        expect(app.signedInTo, 'https://example.apps.hobcrew.com');
      } finally {
        await tester.runAsync(() => server.close(force: true));
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    skip: configuredOrigin != fixture,
  );
}
