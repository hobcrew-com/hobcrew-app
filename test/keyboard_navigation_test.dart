import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/l10n/strings_cs.dart';
import 'package:hobs/main.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/ui/accounts_ui.dart';
import 'package:hobs/ui/chat_screen.dart';
import 'package:hobs/ui/flow_layout.dart';
import 'package:hobs/ui/group_chat_screen.dart';
import 'package:hobs/ui/hobs_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'credentials_test.dart' show settle, waitFor;
import 'fake_hermes_server.dart';
import 'marketplace_fixture.dart';

enum _Flow { link, settings, model, renameGroup, newGroup, search }

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeHermesServer server;
  late AppState app;
  const s = StringsCs();

  setUp(() async {
    HttpOverrides.global = null;
    server = FakeHermesServer();
    server.roster.add({
      'name': 'posta',
      'ui_meta': {
        'hermes-bots': {'title': 'Pošta'},
      },
    });
    await server.start();
    SharedPreferences.setMockInitialValues({'welcomeSeen': true});
    FlutterSecureStorage.setMockInitialValues({});
    app = AppState()..teamCatalog = marketplaceTestClient();
    await app.login(
      serverUrl: server.baseUrl.toString(),
      username: 'u',
      password: 'p',
    );
    await settle(app);
    await waitFor(() => app.groupsSupported != null);
  });
  tearDown(() async {
    app.dispose();
    await server.stop();
  });

  for (final width in [390.0, 1280.0]) {
    Future<void> start(WidgetTester tester, {Widget? page}) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 844);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.localesTestValue = const [Locale('cs')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(value: app, child: const HobsApp()),
      );
      await tester.pumpAndSettle();
      if (page != null) {
        Navigator.of(tester.element(find.byType(HobsScreen)))
            .push(MaterialPageRoute<void>(builder: (_) => page));
        await tester.pumpAndSettle();
      }
    }

    testWidgets('account form reserves the keyboard once at $width', (
      tester,
    ) async {
      await start(tester);
      EditAccountScreen.open(
        tester.element(find.byType(HobsScreen)),
        app.activeId,
      );
      await tester.pumpAndSettle();
      final screen = find.byType(EditAccountScreen);
      final field = find
          .descendant(of: screen, matching: find.byType(TextField))
          .first;
      final form = find.descendant(of: screen, matching: find.byType(ListView));
      final footer = find.descendant(
        of: screen,
        matching: find.byType(FlowFooter),
      );
      final original = tester.getRect(form);
      await tester.enterText(field, 'Edited');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(footer).dy, lessThanOrEqualTo(544));
      expect(
        tester.getBottomLeft(form).dy,
        closeTo(tester.getTopLeft(footer).dy, 1),
      );
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(tester.getRect(form), original);
      await tester.pumpWidget(const SizedBox());
    });

    for (final flow in _Flow.values) {
      testWidgets(
        'return from ${flow.name} keeps the draft and full height at $width',
        (tester) async {
          final hob = app.hobNamed('cto')!;
          final group = flow == _Flow.renameGroup || flow == _Flow.newGroup;
          if (group) {
            final room = await tester.runAsync(() async {
              final room = await app.createGroup([hob, app.hobNamed('posta')!]);
              final chat = app.groupChatFor(room);
              await waitFor(() => !chat.loading);
              return room;
            });
            await start(
              tester,
              page: GroupChatScreen(room: room!, onGroupCreated: (_) {}),
            );
          } else if (flow == _Flow.search) {
            await start(tester);
          } else {
            await tester.runAsync(() async {
              final chat = app.chatFor(hob);
              await waitFor(() => chat.ready);
            });
            await start(tester, page: ChatScreen(hob: hob));
          }
          Future<void> tap(Finder f) async {
            await tester.tap(f);
            await tester.pumpAndSettle();
          }

          Future<void> back() async {
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
          }

          final input = find.byType(TextField).first;
          final bottom = tester.getBottomLeft(input).dy;
          const inset = FakeViewPadding(bottom: 300);
          await tester.enterText(input, 'Draft');
          tester.view.viewInsets = inset;
          await tester.pumpAndSettle();
          if (flow != _Flow.search) {
            expect(tester.getBottomLeft(input).dy, lessThan(bottom - 250));
          }
          switch (flow) {
            case _Flow.renameGroup:
            case _Flow.newGroup:
              await tap(find.byTooltip(s.groupOptions));
              await tap(
                find.text(
                  flow == _Flow.renameGroup
                      ? s.renameGroup
                      : s.newGroupFromChat,
                ),
              );
            case _Flow.search:
              await tap(find.byTooltip(s.newGroupChat).hitTestable().first);
            case _Flow.settings:
            case _Flow.model:
              await tap(find.byKey(const ValueKey('chat-settings')));
              if (flow == _Flow.model) {
                await tap(find.byKey(const ValueKey('session-model')));
              }
            case _Flow.link:
              await tap(find.byKey(const ValueKey('attach')));
              await tap(find.text(s.addLink));
          }
          if (flow != _Flow.settings) {
            expect(find.byType(TextField), findsAtLeastNWidgets(2));
            await tester.enterText(find.byType(TextField).last, 'Test');
            await tester.pumpAndSettle();
            expect(tester.testTextInput.isVisible, isTrue);
          }
          if (flow == _Flow.renameGroup || flow == _Flow.link) {
            await tap(find.text(s.cancel));
          } else {
            await back();
            if (flow == _Flow.model) await back();
          }
          // The last platform frame may still contain the sheet keyboard.
          expect(tester.testTextInput.isVisible, isFalse);
          expect(tester.getBottomLeft(input).dy, bottom);
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          expect(find.text('Draft'), findsOneWidget);
          expect(tester.getBottomLeft(input).dy, bottom);
          await tester.showKeyboard(input);
          tester.view.viewInsets = inset;
          await tester.pumpAndSettle();
          expect(tester.testTextInput.isVisible, isTrue);
          expect(tester.getBottomLeft(input).dy, lessThanOrEqualTo(544));
          await tester.pumpWidget(const SizedBox());
          // Drain the local server request deadlines in the test clock.
          if (flow == _Flow.search || flow == _Flow.model) {
            await tester.pump(const Duration(seconds: 30));
          }
        },
      );
    }
  }
}
