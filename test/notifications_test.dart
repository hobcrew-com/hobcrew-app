import 'dart:convert';
import 'dart:typed_data';
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/crew_push.dart';
import 'package:hobs/api/group_models.dart';
import 'package:hobs/api/hermes_http.dart';
import 'package:hobs/api/hermes_rpc.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/l10n/strings_cs.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/state/chat_controller.dart';
import 'package:hobs/state/notifications.dart';
import 'package:hobs/state/read_sync.dart';
import 'package:hobs/ui/attention_screen.dart';
import 'package:hobs/ui/chat_screen.dart';
import 'package:hobs/ui/group_chat_screen.dart';
import 'package:hobs/ui/hobs_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'biometric_lock_test.dart' show FakeBiometrics;
import 'credentials_test.dart' show settle, waitFor;
import 'fake_hermes_server.dart';

class Shown {
  Shown(this.key, this.title, this.body, this.blocking);

  /// [NotifyTarget.key]: `hob:<name>` or `group:<room id>`.
  final String key;
  final String title;
  final String body;
  final bool blocking;

  @override
  String toString() => '$key: $title / $body';
}

/// Records what the app would show instead of calling the plugin.
class FakeNotifier implements Notifier {
  final shown = <Shown>[];
  final cleared = <String>[];
  final _taps = StreamController<String>.broadcast();
  String? launchedFor;
  bool grant = true;
  int permissionAsks = 0;

  void tap(String payload) => _taps.add(payload);

  @override
  Stream<String> get taps => _taps.stream;

  @override
  Future<String?> init() async => launchedFor;

  @override
  Future<bool> requestPermission() async {
    permissionAsks++;
    return grant;
  }

  @override
  Future<bool?> permitted() async => grant;

  @override
  Future<void> show({
    required String key,
    required String title,
    required String body,
    required bool blocking,
    Uint8List? face,
    String? approve,
  }) async {
    shown.add(Shown(key, title, body, blocking));
    approvals.add(approve);
  }

  /// The request id each shown notification offered buttons for.
  final List<String?> approvals = [];

  @override
  Future<void> clear(String key) async => cleared.add(key);

  int clearedAll = 0;

  @override
  Future<void> clearAll() async => clearedAll++;
}

class FakeBackgroundTime extends BackgroundTime {
  int begins = 0;
  int ends = 0;
  bool held = false;

  @override
  Future<void> begin() async {
    if (held) return;
    held = true;
    begins++;
  }

  @override
  Future<void> end() async {
    if (!held) return;
    held = false;
    ends++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late FakeHermesServer server;
  late FakeNotifier notifier;
  late FakeBackgroundTime background;

  setUp(() async {
    server = FakeHermesServer();
    await server.start();
    notifier = FakeNotifier();
    background = FakeBackgroundTime();
    Strings.current = const StringsCs();
  });

  tearDown(() => server.stop());

  Future<AppState> signedIn({
    bool lock = false,
    Map<String, Object> prefs = const {},
    Future<void> Function(bool)? updatePushRegistration,
    CrewPushUpdate updateCrewPush =
        updateCrewPushDevice,
  }) async {
    SharedPreferences.setMockInitialValues({
      'server_url': server.baseUrl.toString(),
      'username': 'u',
      'biometric_lock': lock,
      'auto_login': true,
      ...prefs,
    });
    FlutterSecureStorage.setMockInitialValues({'password': 'p'});
    final app = AppState(
      biometrics: FakeBiometrics(),
      notifier: notifier,
      backgroundTime: background,
      updatePushRegistration: updatePushRegistration,
      updateCrewPush: updateCrewPush,
    );
    await app.init();
    await settle(app);
    return app;
  }

  /// Opens the cto chat the way the hob list does, then leaves it.
  Future<ChatController> openChat(AppState app, {bool leave = true}) async {
    final hob = app.hobs.firstWhere((b) => b.name == 'cto');
    app.setOpenHob(hob.name);
    final chat = app.chatFor(hob);
    await waitFor(() => chat.ready);
    if (leave) app.setOpenHob(null);
    return chat;
  }

  test('a reply finished in the background notifies without revealing its contents', () async {
    final app = await signedIn();
    final chat = await openChat(app, leave: false);

    await chat.send('ahoj');
    expect(notifier.permissionAsks, 1, reason: 'asked on the first prompt');
    app.onAppHidden();
    await waitFor(() => !chat.busy);
    await waitFor(() => notifier.shown.isNotEmpty);

    final n = notifier.shown.single;
    expect(n.key, 'hob:cto');
    expect(n.title, app.hobNamed('cto')!.displayName);
    expect(n.body, Strings.current.notifyReplyDone);
    expect(n.blocking, isFalse);

    // A second prompt does not ask again.
    await chat.send('znovu');
    await waitFor(() => !chat.busy);
    expect(notifier.permissionAsks, 1);
    app.dispose();
  });

  test('private mode hides names and detailed mode adds safe excerpts', () async {
    final app = await signedIn(prefs: {'notification_privacy': 'private', 'language': 'cs'});
    addTearDown(app.dispose);
    final chat = await openChat(app);
    final hob = app.hobNamed('cto')!;
    app.onAppHidden();
    const question = HobAlert(AlertKind.clarify, '**Kdy** přijdeš?');
    chat.onAlert!(hob, question);
    await waitFor(() => notifier.shown.isNotEmpty);
    expect(notifier.shown.single.title, 'HobCrew');
    expect(notifier.shown.single.body, 'Máte nové upozornění.');
    await app.setNotificationPrivacy(NotificationPrivacy.detailed);
    chat.onAlert!(hob, question);
    await waitFor(() => notifier.shown.length == 2);
    expect(notifier.shown.last.title, hob.displayName);
    expect(notifier.shown.last.body, endsWith('Kdy přijdeš?'));
    chat.onAlert!(hob, const HobAlert(AlertKind.scheduledReply, '[Cronjob internal]'));
    await waitFor(() => notifier.shown.length == 3);
    expect(notifier.shown.last.body, Strings.current.notifyScheduled);
  });

  test('a privacy change bypasses cached registration and retries a failed update', () async {
    final updates = <PushPreferences>[];
    final app = await signedIn(updateCrewPush: (http, fid, lang, enabled, prefs) async {
      updates.add(prefs);
      if (updates.length == 2) throw Exception('offline');
      return enabled;
    });
    addTearDown(app.dispose);
    await app.setNotificationsEnabled(true);
    app.setPushInstallation('A' * 22);
    await waitFor(() => updates.isNotEmpty);
    expect(updates.single.hobNames['cto'], app.hobNamed('cto')!.displayName);
    await app.setNotificationPrivacy(NotificationPrivacy.private);
    await waitFor(() => app.privacyPending);
    expect(updates.last.hobNames, isEmpty);
    await app.setNotificationPrivacy(NotificationPrivacy.private);
    await waitFor(() => !app.privacyPending);
    expect(updates.map((p) => p.privacy), ['standard', 'private', 'private']);
  });

  test('a follow-up notification keeps the question private', () async {
    final app = await signedIn();
    final chat = await openChat(app);
    app.onAppHidden();
    final hob = app.hobs.firstWhere((h) => h.name == 'cto');
    chat.onAlert!(hob, const HobAlert(AlertKind.clarify, 'Kdy?'));
    await waitFor(() => notifier.shown.isNotEmpty);
    expect(notifier.shown.single.body, Strings.current.notifyQuestion);
    expect(notifier.shown.single.body, isNot(contains('Kdy?')));
    app.dispose();
  });

  test('approval.request (canonical event) notifies while backgrounded and '
      'the reconnect snapshot does not repeat it', () async {
    server
      ..canonical = true
      ..askApproval = true;
    final app = await signedIn();
    final chat = await openChat(app, leave: false);
    app.onAppHidden();
    expect(background.begins, 0, reason: 'nothing streaming yet');

    unawaited(chat.send('ls'));
    await waitFor(() => chat.approval != null);
    await waitFor(() => notifier.shown.isNotEmpty);
    final n = notifier.shown.single;
    expect(n.title, app.hobNamed('cto')!.displayName);
    expect(n.body, Strings.current.notifyApprovalNeeded);
    expect(n.blocking, isTrue);

    // The socket drops; the resume snapshot still lists the prompt.
    server.pendingPrompts = [
      {
        'prompt_id': 'p-approval',
        'kind': 'approval',
        'command': 'ls /',
        'choices': ['once', 'deny'],
      },
    ];
    final resumes = server.resumed.length;
    await server.dropConnections();
    await waitFor(() => server.resumed.length > resumes);
    await waitFor(() => chat.approval != null);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(notifier.shown, hasLength(1), reason: 'no duplicate on replay');
    app.dispose();
  });

  test('an old notification action only opens the chat', () async {
    server
      ..canonical = true
      ..askApproval = true;
    final app = await signedIn();
    final chat = await openChat(app, leave: false);
    app.onAppHidden();

    unawaited(chat.send('ls'));
    await waitFor(() => chat.approval != null);
    await waitFor(() => notifier.shown.isNotEmpty);
    expect(notifier.approvals.single, isNull);
    final ref = chat.approvalRef;

    // A stale button (another request) is ignored; the chat still opens.
    app.openChatFromNotification('hob:cto#once#prompt:older');
    expect(chat.approval, isNotNull);
    expect(app.pendingChat, 'cto');

    app.openChatFromNotification('hob:cto#once#$ref');
    expect(chat.approval, isNotNull);
    expect(
      server.calls.where((call) => call['method'] == 'approval.respond'),
      isEmpty,
    );
    chat.answerApproval('once');
    await waitFor(() => !chat.busy);
    app.dispose();
  });

  test('biometric protection keeps notification approvals in the app', () async {
    server
      ..canonical = true
      ..askApproval = true;
    final app = await signedIn(lock: true);
    addTearDown(app.dispose);
    await app.unlock();
    final chat = await openChat(app);
    app.relockAfter = Duration.zero;
    app.onAppHidden();
    expect(app.locked, isFalse, reason: 'the lock screen updates on resume');

    unawaited(chat.send('Review this request'));
    await waitFor(() => chat.approval != null);
    await waitFor(() => notifier.shown.isNotEmpty);
    expect(notifier.approvals.single, isNull);
    expect(notifier.shown.single.blocking, isTrue);

    final approvalCalls = server.calls.where(
      (call) => call['method'] == 'approval.respond',
    );
    // A previous notification can still deliver a button action before resume.
    notifier.tap('hob:cto#once#${chat.approvalRef}');
    await waitFor(() => app.pendingChat == 'cto');
    expect(chat.approval, isNotNull);
    expect(approvalCalls, isEmpty);

    app.onAppResumed();
    expect(app.locked, isTrue);
    expect(app.takePendingChat(), isNull);
    await app.unlock();
    expect(app.takePendingChat()?.name, 'cto');

    chat.answerApproval('once');
    await waitFor(() => !chat.busy);
    expect(approvalCalls, hasLength(1));
  });

  test('a notification action cannot approve while signing out', () async {
    server
      ..canonical = true
      ..askApproval = true;
    final app = await signedIn();
    addTearDown(app.dispose);
    final chat = await openChat(app);
    app.onAppHidden();

    unawaited(chat.send('Review this request'));
    await waitFor(() => chat.approval != null);
    await waitFor(() => notifier.shown.isNotEmpty);
    final ref = chat.approvalRef;
    expect(ref, isNotNull);

    final logout = app.logout();
    expect(app.phase, AuthPhase.loading);
    app.openChatFromNotification('hob:cto#once#$ref');
    expect(chat.approval, isNotNull);
    await logout;

    expect(
      server.calls.where((call) => call['method'] == 'approval.respond'),
      isEmpty,
    );
    expect(app.takePendingChat(), isNull);
  });

  test('legacy approval server request notifies and keeps iOS time for the '
      'running turn', () async {
    server.askApproval = true;
    final app = await signedIn();
    final chat = await openChat(app);

    unawaited(chat.send('ls'));
    await waitFor(() => chat.busy);
    app.onAppHidden();
    expect(background.begins, 1, reason: 'a reply is still streaming');

    await waitFor(() => chat.approval != null);
    await waitFor(() => notifier.shown.isNotEmpty);
    expect(notifier.shown.single.body, Strings.current.notifyApprovalNeeded);

    chat.answerApproval('once');
    await waitFor(() => !chat.busy);
    await waitFor(() => notifier.shown.length == 2);
    expect(notifier.shown.last.body, Strings.current.notifyReplyDone);
    expect(background.ends, 1, reason: 'released once the turn ended');

    // The next turn's request reuses the id (the fake server always sends
    // `srq-approval`, a real one may restart its count on a new socket):
    // it is a new prompt and must notify again.
    server.approvalAnswer = Completer();
    unawaited(chat.send('ls'));
    await waitFor(() => chat.approval != null);
    await waitFor(() => notifier.shown.length == 3);
    expect(notifier.shown.last.blocking, isTrue);
    chat.answerApproval('once');
    await waitFor(() => !chat.busy);
    app.dispose();
  });

  test(
    'the chat on screen does not notify; another hob\'s chat does',
    () async {
      final app = await signedIn();
      final chat = await openChat(app, leave: false);

      await chat.send('ahoj');
      await waitFor(() => !chat.busy);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(notifier.shown, isEmpty, reason: 'user is looking at it');

      // Still in the foreground, but looking at another hob.
      app.setOpenHob('default');
      await chat.send('znovu');
      await waitFor(() => !chat.busy);
      await waitFor(() => notifier.shown.length == 1);

      // Back to the cto chat: its notification goes away.
      notifier.cleared.clear();
      app.setOpenHob('cto');
      expect(notifier.cleared, ['hob:cto']);
      app.dispose();
    },
  );

  test('a request id reused after a reconnect notifies again', () async {
    server.askApproval = true;
    final app = await signedIn();
    final chat = await openChat(app);
    app.onAppHidden();

    unawaited(chat.send('ls'));
    await waitFor(() => notifier.shown.length == 1);

    // The socket drops before anyone answers; the turn is gone with it.
    final resumes = server.resumed.length;
    await server.dropConnections();
    await waitFor(() => server.resumed.length > resumes);
    await waitFor(() => !chat.busy);

    // The next turn's request arrives with the same id on the new socket.
    server.approvalAnswer = Completer();
    unawaited(chat.send('ls'));
    await waitFor(() => notifier.shown.where((n) => n.blocking).length == 2);
    chat.answerApproval('once');
    await waitFor(() => !chat.busy);
    app.dispose();
  });

  test('history replay on reconnect does not notify', () async {
    server.replayCompleteOnResume = true;
    final app = await signedIn();
    final chat = await openChat(app);
    expect(chat.messages, isNotEmpty);
    app.onAppHidden();

    final resumes = server.resumed.length;
    await server.dropConnections();
    await waitFor(() => server.resumed.length > resumes);
    await waitFor(() => app.connection == ConnectionStatus.connected);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(notifier.shown, isEmpty);
    app.dispose();
  });

  test('turned off in settings: nothing shows', () async {
    final app = await signedIn(prefs: {'notifications': false});
    expect(app.notificationsEnabled, isFalse);
    final chat = await openChat(app);
    app.onAppHidden();
    await chat.send('ahoj');
    await waitFor(() => !chat.busy);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(notifier.shown, isEmpty);
    expect(notifier.permissionAsks, 0);

    notifier.grant = false;
    await app.setNotificationsEnabled(true);
    expect(app.notificationsEnabled, isTrue);
    expect(app.notificationsBlocked, isTrue);
    final p = await SharedPreferences.getInstance();
    expect(p.getBool('notifications'), isTrue);
    app.dispose();
  });

  test(
    'push registration follows the app and OS notification settings',
    () async {
      final updates = <bool>[];
      final app = await signedIn(
        updatePushRegistration: (enabled) async {
          updates.add(enabled);
        },
      );
      addTearDown(app.dispose);
      expect(updates, isEmpty);

      await app.setNotificationsEnabled(true);
      await waitFor(() => updates.length == 1);
      expect(updates, [true]);

      notifier.grant = false;
      app.onAppResumed();
      await waitFor(() => updates.length == 2);
      expect(updates, [true, false]);

      notifier.grant = true;
      app.onAppResumed();
      await waitFor(() => updates.length == 3);
      await app.setNotificationsEnabled(false);
      await waitFor(() => updates.length == 4);
      expect(updates, [true, false, true, false]);
    },
  );

  test('push registration and removal run in order', () async {
    final registering = Completer<void>();
    final updates = <bool>[];
    final app = await signedIn(
      updatePushRegistration: (enabled) async {
        updates.add(enabled);
        if (enabled) await registering.future;
      },
    );
    addTearDown(app.dispose);

    await app.setNotificationsEnabled(true);
    await waitFor(() => updates.isNotEmpty);
    await app.setNotificationsEnabled(false);
    expect(updates, [true]);

    registering.complete();
    await waitFor(() => updates.length == 2);
    expect(updates, [true, false]);
  });

  Future<AppState> enrolled({Future<bool>? registration}) async {
    server.canonical = true;
    final started = Completer<void>();
    final app = await signedIn(
      updateCrewPush: (http, fid, language, enabled, preferences) async {
        if (!enabled) return false;
        if (!started.isCompleted) started.complete();
        return registration ?? true;
      },
    );
    addTearDown(app.dispose);
    await app.setNotificationsEnabled(true);
    app.setPushInstallation('A' * 22);
    await started.future;
    return app;
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    test(
      'background chat leaves replies and prompts to push on $platform',
      () async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final app = await enrolled();
        final chat = await openChat(app, leave: false);
        final capabilities = server.calls.firstWhere(
          (call) => call['method'] == 'client.capabilities',
        );
        expect(capabilities['params']['client']['name'], 'hobcrew');
        expect(server.capabilitiesAnnounced, isTrue);
        server.replyDelay = const Duration(milliseconds: 80);
        await chat.send('ahoj');
        app.onAppHidden();
        await waitFor(() => !chat.busy);
        expect(background.held, isFalse);
        final hob = app.hobs.firstWhere((h) => h.name == 'cto');
        chat.onAlert!(hob, const HobAlert(AlertKind.clarify, 'Kdy?'));
        chat.onAlert!(hob, const HobAlert(AlertKind.approval, 'ls'));
        await Future<void>.delayed(Duration.zero);
        expect(notifier.shown, isEmpty);

        app.setAppActive(true);
        app.setOpenHob('default');
        await chat.send('další');
        await waitFor(() => notifier.shown.isNotEmpty);
        expect(notifier.shown.single.key, 'hob:cto');
      },
    );
  }

  for (final accepted in [true, false]) {
    test(
      'a reply during push registration waits for the result ($accepted)',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final registering = Completer<bool>();
        final app = await enrolled(registration: registering.future);
        final chat = await openChat(app);
        app.onAppHidden();
        await chat.send('ahoj');
        await waitFor(() => !chat.busy);
        await Future<void>.delayed(Duration.zero);
        expect(notifier.shown, isEmpty);
        if (accepted) {
          registering.complete(true);
        } else {
          registering.completeError(const SocketException('offline'));
        }
        await Future<void>.delayed(Duration.zero);
        expect(notifier.shown, hasLength(accepted ? 0 : 1));
      },
    );
  }

  test('a non-managed URL cannot register a push device', () async {
    final http = HermesHttp(baseUrl: server.baseUrl);
    addTearDown(http.close);
    expect(await updateCrewPushDevice(http, 'A' * 22, 'cs', true, (privacy: 'private', hobNames: {})), isFalse);
  });

  test('scheduled outputs still notify on a subscribed phone', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final app = await enrolled();
    await openChat(app);
    app.onAppHidden();
    server.history = [
      ...server.history,
      {
        'role': 'user',
        'text': '[Cronjob "[bot:cto] Daily" output — scheduled job, not the user.]\n\nReport',
        'display_kind': 'internal_notification',
      },
      {'role': 'assistant', 'text': 'Summary'},
    ];
    await server.externalTurn('botchat-tip', text: 'Summary', generation: 4);
    await waitFor(() => notifier.shown.isNotEmpty);
    expect(notifier.shown.single.key, 'hob:cto');
    expect(notifier.shown.single.body, Strings.current.notifyScheduled);
    expect(notifier.shown.single.blocking, isFalse);
  });

  test('a push only opens a Hob in the active crew after unlock', () async {
    final app = await signedIn(lock: true);
    addTearDown(app.dispose);
    final host = server.baseUrl.host;
    String tag(String value) => sha256.convert(utf8.encode(value)).toString();
    Map<String, String> payload(String crewHost) => {
      'kind': 'hob_activity',
      'crew': tag(crewHost),
      'hob': tag('$crewHost\x00cto'),
    };

    app.openPushActivity(payload(host));
    expect(app.hasPendingChat, isTrue);
    expect(app.takePendingChat(), isNull);
    await app.unlock();
    expect(app.takePendingChat()?.name, 'cto');
    expect(app.hasPendingChat, isFalse);
    expect(app.takePendingChat(), isNull);

    app.openPushActivity(payload('other.apps.hobcrew.com'));
    expect(app.takePendingChat(), isNull);
  });

  test('a tapped notification opens the chat only after unlocking', () async {
    notifier.launchedFor = 'cto';
    final app = await signedIn(lock: true);
    expect(app.locked, isTrue);
    expect(app.pendingChat, 'cto');
    expect(app.takePendingChat(), isNull, reason: 'the lock comes first');

    await app.unlock();
    expect(app.takePendingChat()?.name, 'cto');
    expect(app.pendingChat, isNull);

    // A tap while running.
    notifier.tap('cto');
    await waitFor(() => app.pendingChat == 'cto');
    expect(app.takePendingChat()?.name, 'cto');

    // A hob that no longer exists is dropped.
    notifier.tap('gone');
    await waitFor(() => app.pendingChat == 'gone');
    expect(app.takePendingChat(), isNull);
    expect(app.pendingChat, isNull);
    app.dispose();
  });

  for (final canonical in [true, false]) {
    test('a Hob whose chat was never opened notifies an approval and a '
        'finished reply while backgrounded '
        '(${canonical ? 'canonical' : 'legacy'})', () async {
      server
        ..canonical = canonical
        ..history = [
          ...server.history,
          for (var i = 0; i < 50; i++) {'role': 'user', 'text': 'stara $i'},
        ];
      final app = await signedIn();
      // Watched without its history: the payload stays small.
      await waitFor(() => app.watchedHobs.contains('cto'));
      await waitFor(() => server.resumed.contains('botchat-tip'));
      final watch = server.resumeParams.singleWhere(
        (p) => p['session_id'] == 'botchat-tip',
      );
      expect(watch['omit_messages'], isTrue);
      expect(watch['profile'], 'cto');
      expect(app.watchedHobs, {'cto'}, reason: 'only Hobs with a Bot Chat');
      expect(
        server.calls.where((c) => c['method'] == 'model.options'),
        isEmpty,
        reason: 'a watcher skips the model reads',
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(notifier.shown, isEmpty, reason: 'attaching alerts nothing');

      app.onAppHidden();
      unawaited(server.externalTurn('botchat-tip', approval: true));
      await waitFor(() => notifier.shown.isNotEmpty);
      final ask = notifier.shown.single;
      expect(ask.key, 'hob:cto');
      expect(ask.title, app.hobNamed('cto')!.displayName);
      expect(ask.body, Strings.current.notifyApprovalNeeded);
      expect(ask.blocking, isTrue);
      expect(background.begins, 0, reason: 'it ran before going away');

      server.approvalAnswer.complete({'choice': 'once'});
      await waitFor(() => notifier.shown.length == 2);
      final done = notifier.shown.last;
      expect(done.key, 'hob:cto');
      expect(done.body, Strings.current.notifyReplyDone);
      expect(done.blocking, isFalse);
      expect(notifier.permissionAsks, 0, reason: 'asked on a prompt only');

      // The socket drops and the watcher re-attaches: nothing repeats.
      server.replayCompleteOnResume = true;
      final resumes = server.resumed.length;
      await server.dropConnections();
      await waitFor(() => server.resumed.length > resumes);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(notifier.shown, hasLength(2));
      app.dispose();
    });
  }

  test('an external scheduled delivery restores its source once in an open chat', () async {
    final app = await signedIn();
    addTearDown(app.dispose);
    final chat = await openChat(app, leave: false);
    const source =
        '[Cronjob "[bot:cto] Daily" output — scheduled job, not the user.]\n\nReport';
    server.history = [
      ...server.history,
      {'role': 'user', 'text': source, 'display_kind': 'internal_notification'},
      {'role': 'assistant', 'text': 'Summary'},
    ];
    await server.externalTurn('botchat-tip', text: 'Summary', generation: 4);
    await waitFor(
      () => chat.ready && chat.messages.lastOrNull?.scheduledJob == 'Daily',
    );
    expect(chat.messages.last.text, 'Report');
    expect(chat.messages.last.displayedText, 'Summary');
    expect(
      chat.messages.where((m) => m.displayedText == 'Summary'),
      hasLength(1),
    );
    expect(notifier.shown, isEmpty);
  });

  test(
    'a reply to another Hob stays quiet, a reply to the user does not',
    () async {
      server.history = [
        ...server.history,
        {
          'role': 'user',
          'display_kind': 'internal_notification',
          'text': 'Message from 🤖 Analytik (@analytik): Hotovo?',
        },
      ];
      final app = await signedIn();
      await waitFor(() => server.resumed.contains('botchat-tip'));
      app.onAppHidden();
      await server.externalTurn('botchat-tip', text: 'Ano, hotovo.');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(notifier.shown, isEmpty, reason: 'the answer is for Analytik');

      server.history = [
        ...server.history,
        {'role': 'user', 'text': 'Jak to vypadá?'},
      ];
      await server.externalTurn('botchat-tip', text: 'Dobře.');
      await waitFor(() => notifier.shown.isNotEmpty);
      expect(notifier.shown.single.body, Strings.current.notifyReplyDone);
      app.dispose();
    },
  );

  test(
    'opening a watched Hob loads its history and does not alert again',
    () async {
      final app = await signedIn();
      await waitFor(() => server.resumed.contains('botchat-tip'));
      app.onAppHidden();
      await server.externalTurn('botchat-tip');
      await waitFor(() => notifier.shown.length == 1);

      // The user taps it.
      app.onAppResumed();
      notifier.tap('hob:cto');
      await waitFor(() => app.pendingChat == 'cto');
      final hob = app.takePendingChat()!;
      app.setOpenHob(hob.name);
      expect(notifier.cleared, contains('hob:cto'));
      final chat = app.chatFor(hob);
      await waitFor(() => chat.ready && chat.messages.isNotEmpty);
      expect(chat.watchOnly, isFalse);
      expect(app.watchedHobs, isEmpty);
      expect(server.resumeParams.last['omit_messages'], isNull);
      expect(chat.messages.last.text, 'Monitoring sverim Analytikovi.');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(notifier.shown, hasLength(1));
      app.dispose();
    },
  );

  test('attention lists a waiting approval even when alerts are off', () async {
    server.canonical = true;
    final app = await signedIn();
    await waitFor(() => server.resumed.contains('botchat-tip'));
    await app.setNotificationsEnabled(false);
    expect(app.watchedHobs, {'cto'});
    final hob = app.hobNamed('cto')!;

    unawaited(server.externalTurn('botchat-tip', approval: true));
    await waitFor(() => app.attentionFor(hob).approval != null);
    expect(app.attentionCount, 1);
    expect(notifier.shown, isEmpty);

    server.approvalAnswer.complete({'choice': 'once'});
    await waitFor(() => app.attentionCount == 0);
    expect(notifier.shown, isEmpty);
    app.dispose();
  });

  test('pending requests belong to the unlocked signed-in session', () async {
    server
      ..canonical = true
      ..pendingPrompts = [
        {'prompt_id': 'q', 'kind': 'clarify', 'question': 'Kdy?'},
        {
          'prompt_id': 'a',
          'kind': 'approval',
          'command': 'ls',
          'choices': ['once', 'deny'],
        },
      ];
    final app = await signedIn();
    addTearDown(app.dispose);
    await waitFor(() => app.attentionCount == 2);
    expect(app.attentionRequests.map((item) => item.isQuestion), [false, true]);
    app.locked = true;
    expect(app.attentionRequests, isEmpty);
    app.locked = false;
    app.phase = AuthPhase.signedOut;
    expect(app.attentionRequests, isEmpty);
  });

  const attentionKey = ValueKey('dashboard-attention');

  Future<AppState> pumpAttention(
    WidgetTester tester, {
    required int count,
    double width = 320,
  }) async {
    final app = (await tester.runAsync(() async {
      final app = await signedIn(
        prefs: {'welcomeSeen': true, 'language': 'cs'},
      );
      await waitFor(() => app.attentionCount == count);
      return app;
    }))!;
    tester.view.physicalSize = Size(width, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: const MaterialApp(home: HobsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    return app;
  }

  Future<void> closeDashboard(WidgetTester tester, AppState app) async {
    await tester.pumpWidget(const SizedBox());
    app.dispose();
    // Drain timeouts for the refresh started on leaving a chat.
    await tester.pump(const Duration(minutes: 2));
  }

  Future<void> openHobRequest(
    WidgetTester tester,
    Finder target,
    AppState app,
  ) async {
    await tester.tap(target);
    await tester.pump();
    expect(app.openHob, 'cto');
    // Let the real test socket return session.resume before advancing
    // animated loading frames on the widget test clock.
    final chat = app.chatFor(app.hobNamed('cto')!);
    for (var i = 0; i < 50 && chat.loadingHistory; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(chat.loadingHistory, isFalse);
    expect(chat.error, isNull);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a single question opens the chat even during a search and clears on resolution',
    (tester) async {
      server
        ..canonical = true
        ..pendingPrompts = [
          {
            'prompt_id': 'question',
            'kind': 'clarify',
            'question': 'Který termín?',
            'choices': ['Středa', 'Čtvrtek'],
          },
        ];
      final app = await pumpAttention(tester, count: 1);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      final question = find.text('Který termín?');
      expect(question, findsOneWidget);
      expect(
        tester.widget<Text>(question).style?.color,
        Theme.of(tester.element(question)).colorScheme.secondary,
      );
      expect(find.byIcon(Icons.reply), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      await tester.enterText(find.byType(TextField), 'unmatched');
      await tester.pumpAndSettle();
      final bell = find.byKey(attentionKey);
      expect(find.byTooltip('Čeká na vás (1)'), findsOneWidget);
      expect(tester.getSize(bell).height, greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull);
      expect(
        tester.getBottomLeft(bell).dy,
        lessThan(tester.getTopLeft(find.byType(TextField)).dy),
      );
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpAndSettle();
      await openHobRequest(tester, bell, app);
      expect(find.byType(AttentionScreen), findsNothing);
      expect(app.openHob, 'cto');
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(find.text('Který termín?'), findsOneWidget);
      expect(app.chatFor(app.hobNamed('cto')!).error, isNull);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        server.pendingPrompts = [];
        await app.chatFor(app.hobNamed('cto')!).reload();
        await waitFor(() => app.attentionCount == 0);
      });
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(bell, findsNothing);
      expect(app.query, 'unmatched');
      expect(app.openHob, isNull);
      expect(find.byType(HobsScreen), findsOneWidget);
      await closeDashboard(tester, app);
    },
  );

  testWidgets('one approval opens the desktop pane without approving', (
    tester,
  ) async {
    server
      ..canonical = true
      ..pendingPrompts = [
        {
          'prompt_id': 'a',
          'kind': 'approval',
          'command': 'ls',
          'choices': ['once', 'deny'],
        },
      ];
    final app = await pumpAttention(tester, count: 1, width: 1100);
    expect(find.byTooltip('Čeká na vás (1)'), findsOneWidget);
    await openHobRequest(tester, find.byKey(attentionKey), app);
    expect(tester.widget<ChatScreen>(find.byType(ChatScreen)).embedded, isTrue);
    expect(app.openHob, 'cto');
    expect(
      server.calls.where((c) => c['method'] == 'approval.respond'),
      isEmpty,
    );
    await closeDashboard(tester, app);
  });

  testWidgets(
    'several requests in one chat open the overview and clear once settled',
    (tester) async {
      server
        ..canonical = true
        ..pendingPrompts = [
          {
            'prompt_id': 'question',
            'kind': 'clarify',
            'question': 'Který termín?',
            'choices': ['Středa', 'Čtvrtek'],
          },
          {
            'prompt_id': 'second',
            'kind': 'clarify',
            'question': 'Které místo?',
          },
        ];
      final app = await pumpAttention(tester, count: 2);
      final bell = find.byKey(attentionKey);
      expect(find.byTooltip('Čeká na vás (2)'), findsOneWidget);
      expect(
        find.descendant(of: bell, matching: find.text('2')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(bell);
      await tester.pumpAndSettle();
      final overview = find.byType(AttentionScreen);
      expect(overview, findsOneWidget);
      final overviewStrings = Strings.of(tester.element(overview));
      final pending = find.descendant(
        of: overview,
        matching: find.text(overviewStrings.attentionPending),
      );
      final replies = find.descendant(
        of: overview,
        matching: find.text(overviewStrings.attentionReplies),
      );
      expect(pending, findsOneWidget);
      expect(replies, findsOneWidget);
      expect(
        tester.getTopLeft(pending).dy,
        lessThan(tester.getTopLeft(replies).dy),
      );
      final question = find.descendant(
        of: overview,
        matching: find.text('Který termín?'),
      );
      expect(question, findsOneWidget);
      await openHobRequest(tester, question, app);
      expect(app.openHob, 'cto');
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        server.pendingPrompts = [];
        await app.chatFor(app.hobNamed('cto')!).reload();
        await waitFor(() => app.attentionCount == 0);
      });
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(overview, findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(HobsScreen), findsOneWidget);
      expect(bell, findsNothing);
      await closeDashboard(tester, app);
    },
  );

  group('group chats', () {
    void addRoom(String id, {String name = 'Porada'}) {
      server.rooms[id] = {
        'room_id': id,
        'name': name,
        'members': [
          GroupMember.localSeat('cto'),
          GroupMember.localSeat('posta'),
        ],
        'authority_epoch': 1,
        'created_at': 1795205794,
        'updated_at': 1795205794,
      };
      server.roomLogs[id] = [];
    }

    setUp(() {
      server.roster.add({
        'name': 'posta',
        'ui_meta': {
          'hermes-bots': {'title': 'Pošta'},
        },
      });
    });

    test(
      'group messages still notify locally with crew push enabled',
      () async {
        addRoom('r1');
        final app = await enrolled();
        await waitFor(() => app.groups.isNotEmpty);
        app.onAppHidden();
        server.postMemberMessage('r1', 'cto', 'Hotovo.');
        await waitFor(() => notifier.shown.isNotEmpty);
        expect(notifier.shown.single.key, 'group:r1');
      },
    );

    test('a member message notifies while the group is not on screen, not '
        'when it is, and never twice', () async {
      addRoom('r1');
      final app = await signedIn();
      await waitFor(() => app.groups.isNotEmpty);

      // Another client's round: the app has never opened this group.
      server.postMemberMessage('r1', 'cto', '**Mám** hotovo.');
      await waitFor(() => notifier.shown.isNotEmpty);
      final n = notifier.shown.single;
      expect(n.key, 'group:r1');
      expect(n.title, contains(app.hobNamed('cto')!.displayName));
      expect(n.body, Strings.current.notifyGroupMessage);
      expect(n.blocking, isFalse);

      // Replays: a reconnect, another groups.changed, a roster refresh.
      await server.dropConnections();
      await waitFor(() => app.connection == ConnectionStatus.connected);
      server.announceRoom('r1');
      await app.refreshGroups();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(notifier.shown, hasLength(1), reason: 'nothing new');

      // Opened: its notification goes away and its messages stay quiet.
      final room = app.groupById('r1')!;
      final chat = app.groupChatFor(room);
      app.setOpenGroup('r1');
      expect(notifier.cleared, contains('group:r1'));
      await waitFor(() => !chat.loading);
      server.postMemberMessage('r1', 'posta', 'Vidím to.');
      await waitFor(() => chat.lastSeq == 2);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(notifier.shown, hasLength(1), reason: 'the user is looking');

      // The first message the user sends asks for the permission.
      await chat.send('díky');
      expect(notifier.permissionAsks, 1);
      await waitFor(() => chat.lastSeq == 8);
      expect(notifier.shown, hasLength(1));

      // In the background the open group notifies again.
      app.onAppHidden();
      server.postMemberMessage('r1', 'posta', 'Ještě jedna věc.');
      await waitFor(() => notifier.shown.length == 2);
      expect(notifier.shown.last.body, Strings.current.notifyGroupMessage);

      // Its log replays after a reconnect: nothing repeats.
      await server.dropConnections();
      await waitFor(() => app.connection == ConnectionStatus.connected);
      await chat.refresh();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(notifier.shown, hasLength(2));
      app.dispose();
    });

    test('two clients exchange direct and group reads without swallowing later replies', () async {
      addRoom('r1');
      final phone = await signedIn();
      addTearDown(phone.dispose);
      final mac = await signedIn();
      addTearDown(mac.dispose);
      await waitFor(() => phone.groups.isNotEmpty && mac.groups.isNotEmpty);
      expect(server.readMarkers, isEmpty);
      final session = server.roster.first['canonical_session'] as Map;
      void reply(int timestamp) {
        session['last_active'] = timestamp;
        server.restHistoryByProfile['cto'] = [
          {'role': 'assistant', 'text': 'Test', 'timestamp': timestamp},
        ];
      }

      reply(1795187100);
      server.postMemberMessage('r1', 'cto', 'Done');
      await phone.refreshHobs();
      await mac.refreshHobs();
      await waitFor(
        () =>
            mac.unreadMessageCount(mac.hobNamed('cto')!) == 1 &&
            mac.isGroupUnread(mac.groupById('r1')!),
      );
      await waitFor(() => phone.isGroupUnread(phone.groupById('r1')!));
      // A Mac can deliver the click before the window focus event.
      phone.setAppActive(false);
      phone.setOpenHob('cto');
      phone.setOpenHob(null);
      phone.setOpenGroup('r1');
      phone.setOpenGroup(null);
      phone.setAppActive(true);
      await waitFor(() => server.readMarkers.length == 2);
      await mac.refreshHobs();
      await waitFor(() => !mac.hasUnread);
      expect(notifier.cleared, contains('hob:cto'));
      reply(1795187200);
      await phone.refreshHobs();
      await mac.refreshHobs();
      await waitFor(
        () => phone.unreadMessageCount(phone.hobNamed('cto')!) == 1,
      );
      mac.markAllRead();
      await waitFor(() => server.readMarkers.containsValue(1795187200000));
      await phone.refreshHobs();
      await waitFor(() => !phone.hasUnread);
    });

    test('retry a failed read without sharing a hidden window read', () async {
      server.readStatus = 503;
      final app = await signedIn();
      addTearDown(app.dispose);
      app.setAppActive(false);
      app.markSeen('cto');
      app.setAppActive(true);
      server.readStatus = 200;
      await app.refreshHobs();
      expect(server.readMarkers, isEmpty);
      server.readStatus = 503;
      app.markSeen('cto');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.readMarkers, isEmpty);
      server.readStatus = 200;
      await app.refreshHobs();
      await waitFor(() => server.readMarkers.isNotEmpty);
      expect(
        server.readMarkers[ReadSync.key('hob', 'cto', 'botchat-root')],
        1795187000000,
      );
    });

    test('read keys distinguish a replacement session or group log', () {
      expect(
        ReadSync.key('hob', 'a', 's1'),
        isNot(ReadSync.key('hob', 'a', 's2')),
      );
      expect(
        ReadSync.key('group', 'a', 1),
        isNot(ReadSync.key('group', 'a', 2)),
      );
    });

    test('mark all as read clears unread chats and the notifications, and '
        'stays after a restart', () async {
      addRoom('r1');
      final app = await signedIn();
      await waitFor(() => app.groups.isNotEmpty);
      expect(app.hasUnread, isFalse, reason: 'first sight counts as read');

      server.postMemberMessage('r1', 'cto', 'Mám hotovo.');
      await waitFor(() => notifier.shown.isNotEmpty);
      await app.refreshGroups();
      await waitFor(() => app.hasUnread);
      expect(app.isGroupUnread(app.groupById('r1')!), isTrue);

      app.markAllRead();
      expect(app.hasUnread, isFalse);
      expect(app.isGroupUnread(app.groupById('r1')!), isFalse);
      expect(notifier.clearedAll, 1);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      app.dispose();

      // The markers are saved: a fresh start still sees the room as read.
      final again = AppState(
        biometrics: FakeBiometrics(),
        notifier: notifier,
        backgroundTime: background,
      );
      await again.init();
      await settle(again);
      await waitFor(() => again.groups.isNotEmpty);
      expect(again.isGroupUnread(again.groupById('r1')!), isFalse);
      again.dispose();
    });

    testWidgets('one group approval opens its room without resolving it', (
      tester,
    ) async {
      addRoom('r1');
      server.groupPendingActions = [
        {
          'kind': 'approval',
          'member_id': 'cto',
          'task_id': 't1',
          'execution_generation': 1,
          'request_id': 'q1',
          'approval': {
            'command': 'ls',
            'choices': ['once', 'deny'],
          },
        },
      ];
      final app = await pumpAttention(tester, count: 1, width: 390);
      expect(find.text('Čeká na schválení'), findsOneWidget);
      await tester.runAsync(() => tester.tap(find.byKey(attentionKey)));
      await tester.pumpAndSettle();
      expect(app.openGroup, 'r1');
      expect(find.byType(GroupChatScreen), findsOneWidget);
      expect(find.byType(AttentionScreen), findsNothing);
      expect(app.attentionCount, 1);
      await closeDashboard(tester, app);
    });

    test('a pending approval in a group notifies once', () async {
      addRoom('r1');
      final app = await signedIn();
      await waitFor(() => app.groups.isNotEmpty);
      app.onAppHidden();

      server.groupPendingActions = [
        {
          'kind': 'approval',
          'member_id': 'cto',
          'task_id': 't1',
          'execution_generation': 1,
          'request_id': 'q1',
          'approval': {
            'command': 'ls /',
            'choices': ['once', 'deny'],
          },
        },
      ];
      server.announceRoom('r1');
      await waitFor(() => notifier.shown.isNotEmpty);
      final n = notifier.shown.single;
      expect(n.key, 'group:r1');
      expect(n.body, Strings.current.notifyGroupApproval);
      expect(n.blocking, isTrue);

      server.announceRoom('r1');
      await waitFor(() => server.groupStateCalls.length >= 2);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(notifier.shown, hasLength(1));
      app.dispose();
    });

    test('turned off in settings: groups stay quiet', () async {
      addRoom('r1');
      final app = await signedIn(prefs: {'notifications': false});
      await waitFor(() => app.groups.isNotEmpty);
      server.postMemberMessage('r1', 'cto', 'Ahoj.');
      await waitFor(() => app.groupById('r1')?.latestSeq == 1);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(notifier.shown, isEmpty);
      expect(
        server.groupStateCalls,
        contains('r1'),
        reason: 'the overview still checks for pending requests',
      );

      // What came while they were off is not news when they come back on.
      await app.setNotificationsEnabled(true);
      await app.refreshGroups();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(notifier.shown, isEmpty);
      app.dispose();
    });

    test(
      'a tapped group notification opens the group only after unlocking',
      () async {
        addRoom('r1');
        notifier.launchedFor = 'group:r1';
        final app = await signedIn(lock: true);
        expect(app.pendingGroup, 'r1');
        expect(app.pendingChat, isNull);
        expect(app.takePendingGroup(), isNull, reason: 'the lock comes first');

        await app.unlock();
        await waitFor(() => app.groups.isNotEmpty);
        expect(app.takePendingGroup()?.roomId, 'r1');
        expect(app.pendingGroup, isNull);

        // A tap while running; a Hob tap replaces a waiting group.
        notifier.tap('group:r1');
        await waitFor(() => app.pendingGroup == 'r1');
        notifier.tap('hob:cto');
        await waitFor(() => app.pendingChat == 'cto');
        expect(app.pendingGroup, isNull);
        expect(app.takePendingChat()?.name, 'cto');

        // A group that is gone is dropped.
        notifier.tap('group:gone');
        await waitFor(() => app.pendingGroup == 'gone');
        expect(app.takePendingGroup(), isNull);
        expect(app.pendingGroup, isNull);
        app.dispose();
      },
    );
  });

  test('notification preview flattens markdown and shortens', () {
    expect(notificationPreview('**Hotovo**\n\n- a\n- b'), 'Hotovo - a - b');
    expect(notificationPreview('[odkaz](https://x.cz) ok'), 'odkaz ok');
    final long = notificationPreview('x' * 300);
    expect(long.length, 140);
    expect(long.endsWith('…'), isTrue);
    expect(notificationId('hob:cto'), notificationId('hob:cto'));
    expect(notificationId('hob:cto'), isNot(notificationId('hob:default')));
    // A Hob keeps the id its notifications had before the `hob:` prefix.
    expect(notificationId('hob:cto'), notificationId('cto'));
    expect(notificationId('group:cto'), isNot(notificationId('hob:cto')));
    expect(NotifyTarget.parse('cto'), const NotifyTarget.hob('cto'));
    expect(NotifyTarget.parse('hob:cto'), const NotifyTarget.hob('cto'));
    expect(NotifyTarget.parse('group:r1'), const NotifyTarget.group('r1'));
    expect(NotifyTarget.parse('group:'), isNull);
  });
}
