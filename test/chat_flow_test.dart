import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/group_models.dart';
import 'package:hobs/api/hermes_http.dart';
import 'package:hobs/api/hermes_rpc.dart';
import 'package:hobs/api/models.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/state/chat_controller.dart';

import 'fake_hermes_server.dart';
import 'gateway_notice_cases.dart';

Future<void> waitFor(
  bool Function() cond, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final end = DateTime.now().add(timeout);
  while (!cond()) {
    if (DateTime.now().isAfter(end)) {
      throw TimeoutException('condition not met');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late FakeHermesServer server;

  setUp(() async {
    server = FakeHermesServer();
    await server.start();
  });

  tearDown(() => server.stop());

  Future<HermesHttp> signedIn() async {
    final http = HermesHttp(baseUrl: server.baseUrl);
    await http.postJson('/auth/password-login', {
      'provider': 'basic',
      'username': 'u',
      'password': 'p',
      'next': '',
    });
    return http;
  }

  Future<List<Hob>> roster(HermesRpc rpc) async {
    await rpc.connect();
    final res =
        await rpc.request('profiles.list', {'include_sessions': true}) as Map;
    return (res['profiles'] as List)
        .cast<Map<String, dynamic>>()
        .map(Hob.fromJson)
        .where((b) => !b.hidden)
        .toList();
  }

  test('login stores session cookies and authenticates REST calls', () async {
    final http = HermesHttp(baseUrl: server.baseUrl);
    Map<String, String>? persisted;
    http.onCookiesChanged = (c) => persisted = c;

    await expectLater(
      http.postJson('/auth/password-login', {
        'provider': 'basic',
        'username': 'u',
        'password': 'bad',
        'next': '',
      }),
      throwsA(
        isA<HermesHttpException>().having((e) => e.statusCode, 'status', 401),
      ),
    );
    await http.postJson('/auth/password-login', {
      'provider': 'basic',
      'username': 'u',
      'password': 'p',
      'next': '',
    });

    expect(http.hasSession, isTrue);
    expect(persisted, {
      'hermes_session_at': 'AT1',
      'hermes_session_rt': 'RT1',
      'hermes_session_provider': 'basic',
    });
    final me = await http.getJson('/api/auth/me');
    expect(me['user_id'], 'u');
    http.close();
  });

  test(
    'roster: Bot Mode meta, canonical session, hidden hobs dropped',
    () async {
      final http = await signedIn();
      final rpc = HermesRpc(http);
      final hobs = await roster(rpc);

      expect(hobs.map((b) => b.name), ['cto', 'default']);
      final cto = hobs.first;
      expect(
        cto.displayName,
        'CTO',
        reason: 'ui_meta title wins over display_name',
      );
      expect(cto.sectionId, 's1');
      expect(cto.sectionName, 'Vibee.one');
      expect(cto.pinned, isTrue);
      expect(cto.canonical!.resumeId, 'botchat-tip');
      expect(cto.preview, 'Analytik overil zdroje');
      expect(hobs[1].displayName, 'default');
      expect(hobs[1].canonical, isNull);

      await rpc.dispose();
      http.close();
    },
  );

  test('group search ignores accents like the Hob search', () {
    final app = AppState()
      ..groups = const [
        GroupRoom(roomId: 'a', name: 'Schůzka týmu', members: []),
        GroupRoom(roomId: 'b', name: 'Finance', members: []),
      ];
    addTearDown(app.dispose);
    for (final query in ['schuzka', 'SCHŮZKA', ' tymu ']) {
      app.setQuery(query);
      expect(app.visibleGroups.single.roomId, 'a', reason: query);
    }
  });

  test('sections: folders sorted, unassigned last, pinned first', () {
    final app = AppState();
    app.hobs = [
      Hob(name: 'a', displayName: 'Alfa'),
      Hob(
        name: 'z',
        displayName: 'Zeta',
        sectionId: 'f',
        sectionName: 'Finance',
      ),
      Hob(
        name: 'o',
        displayName: 'Omega',
        sectionId: 'v',
        sectionName: 'Vibee.one',
      ),
      Hob(
        name: 'p',
        displayName: 'Pinned',
        sectionId: 'v',
        sectionName: 'Vibee.one',
        pinned: true,
      ),
    ];
    final s = app.sections;
    expect(s.map((x) => x.title), ['Finance', 'Vibee.one', 'Nezařazení']);
    expect(s[1].hobs.map((b) => b.name), ['p', 'o']);
    expect(app.hasFolders, isTrue);

    app.setQuery('zet');
    expect(app.sections.single.hobs.single.name, 'z');
  });

  test(
    'opening a hob with a Bot Chat resumes it and folds tool rows',
    () async {
      final http = await signedIn();
      final rpc = HermesRpc(http);
      final cto = (await roster(rpc)).first;
      final chat = ChatController(rpc: rpc, hob: cto);

      final hold = server.holdHistory = Completer<void>();
      final opening = chat.start();
      await waitFor(() => server.resumed.isNotEmpty);
      expect(chat.loadingHistory, isTrue);
      hold.complete();
      await opening;
      expect(chat.loadingHistory, isFalse);
      expect(server.resumed, ['botchat-tip']);
      expect(server.createParams, isEmpty);
      expect(chat.phase, ChatPhase.idle);
      expect(chat.reasoningEffort, 'high');
      expect(chat.messages.map((m) => m.role), [
        ChatRole.user,
        ChatRole.activity,
        ChatRole.assistant,
      ]);
      expect(chat.messages[1].tools.map((t) => t.name), [
        'skill_view',
        'terminal',
      ]);
      expect(chat.lastPrompt, 'nastav monitoring');

      chat.dispose();
      await rpc.dispose();
      http.close();
    },
  );

  test('first chat with a hob creates and titles its Bot Chat', () async {
    final http = await signedIn();
    final rpc = HermesRpc(http);
    final plain = (await roster(rpc))[1];
    final chat = ChatController(rpc: rpc, hob: plain);

    await chat.start();
    expect(server.createParams.single, {
      'profile': 'default',
      'title': 'Bot Chat',
      'hidden': true,
      'follow_profile_config': true,
      'close_on_disconnect': false,
    });
    expect(server.titled, ['Bot Chat']);
    expect(server.capabilitiesAnnounced, isTrue);
    expect(
      server.lastWsOrigin,
      isNull,
      reason: 'native client must not send a foreign Origin',
    );

    chat.dispose();
    await rpc.dispose();
    http.close();
  });

  for (final canonical in [true, false]) {
    test('busy submissions run in order (canonical: $canonical)', () async {
      server
        ..canonical = canonical
        ..simulateBusyInput = canonical
        ..replyDelay = const Duration(milliseconds: 350);
      final http = await signedIn();
      final rpc = HermesRpc(http);
      final chat = ChatController(
        rpc: rpc,
        hob: Hob(name: 'default', displayName: 'Hermes'),
      );
      addTearDown(() async {
        chat.dispose();
        await rpc.dispose();
        http.close();
      });
      await chat.start();
      await chat.send('First');
      expect(await chat.sendFollowUp('Second'), isTrue);
      expect(await chat.sendFollowUp('Third'), isTrue);
      expect(
        chat.messages.where((m) => m.role == ChatRole.user).single.text,
        'First',
      );
      expect(chat.queuedMessages.map((m) => m.text), ['Second', 'Third']);
      await waitFor(() => !chat.busy && chat.queuedMessages.isEmpty);
      expect(
        chat.messages.where((m) => m.role == ChatRole.user).map((m) => m.text),
        ['First', 'Second', 'Third'],
      );
      final inputs = server.calls
          .where((c) => c['method'] == 'prompt.submit')
          .toList();
      expect(inputs.map((c) => c['params']['text']), [
        'First',
        'Second',
        'Third',
      ]);
      expect(
        inputs.skip(1).every((c) => c['params']['queued'] == true),
        isTrue,
      );
    });
  }

  test('streamed turn: text, activity row, text, final', () async {
    final http = await signedIn();
    final rpc = HermesRpc(http);
    final chat = ChatController(
      rpc: rpc,
      hob: Hob(name: 'default', displayName: 'Hermes'),
    );
    await chat.start();

    await chat.send('Ahoj');
    await waitFor(() => chat.phase == ChatPhase.idle);

    expect(chat.messages.map((m) => m.role), [
      ChatRole.user,
      ChatRole.assistant,
      ChatRole.activity,
      ChatRole.assistant,
    ]);
    expect(chat.messages[1].text, 'Ahoj, ');
    expect(chat.messages[2].tools.single.name, 'web_search');
    expect(chat.messages[2].tools.single.state, ToolState.done);
    expect(chat.messages.last.text, 'Ahoj, svete!');
    expect(chat.messages.every((m) => !m.streaming), isTrue);
    final submit = server.received.firstWhere(
      (m) => m['method'] == 'prompt.submit',
    );
    expect(submit['params'], {'session_id': 'rt1', 'text': 'Ahoj'});

    await chat.setReasoningEffort('low');
    expect(server.configSets.single, {
      'session_id': 'rt1',
      'key': 'reasoning',
      'value': 'low',
      'scope': 'session',
    });
    expect(chat.reasoningEffort, 'low');

    await waitFor(() => chat.approvalMode == 'manual');
    await chat.setApprovalMode('smart');
    expect(server.configSets.last, {
      'profile': 'default',
      'session_id': 'rt1',
      'key': 'approvals.mode',
      'value': 'smart',
    });
    expect(chat.approvalMode, 'smart');
    expect(server.approvalMode, 'smart');

    chat.dispose();
    await rpc.dispose();
    http.close();
  });

  test('approval request is surfaced and answered', () async {
    server.askApproval = true;
    final http = await signedIn();
    final rpc = HermesRpc(http);
    final chat = ChatController(
      rpc: rpc,
      hob: Hob(name: 'default', displayName: 'Hermes'),
    );
    await chat.start();

    unawaited(chat.send('do it'));
    await waitFor(() => chat.approval != null);
    expect(chat.approval!.command, 'ls /');
    expect(chat.approval!.choices, ['once', 'deny']);

    chat.answerApproval('once');
    expect(await server.approvalAnswer.future, {'choice': 'once'});
    await waitFor(() => chat.phase == ChatPhase.idle);
    expect(chat.messages.last.text, 'Ahoj, svete!');
    expect(chat.approval, isNull);

    chat.dispose();
    await rpc.dispose();
    http.close();
  });

  test('cron jobs parse from cron.manage list', () async {
    final http = await signedIn();
    final rpc = HermesRpc(http);
    await rpc.connect();
    final res = await rpc.request('cron.manage', {
      'action': 'list',
      'profile': 'cto',
    }) as Map;
    final jobs = (res['jobs'] as List)
        .cast<Map<String, dynamic>>()
        .map(CronJob.fromJson)
        .toList();
    expect(jobs.single.name, 'Vibee poptavky');
    expect(jobs.single.nextRun, isNotNull);
    await rpc.dispose();
    http.close();
  });

  test('ws-ticket without session reports unauthorized', () async {
    final http = HermesHttp(baseUrl: server.baseUrl);
    final rpc = HermesRpc(http);
    var expired = false;
    rpc.onUnauthorized = () => expired = true;
    await expectLater(rpc.connect(), throwsA(isA<HermesHttpException>()));
    expect(expired, isTrue);
    await rpc.dispose();
    http.close();
  });

  group('canonical dialect (gateway Webapp)', () {
    setUp(() => server.canonical = true);
    Future<ChatController> openChat() async {
      final http = await signedIn();
      final rpc = HermesRpc(http);
      final chat = ChatController(rpc: rpc, hob: (await roster(rpc)).first);
      addTearDown(() async {
        chat.dispose();
        await rpc.dispose();
        http.close();
      });
      await chat.start();
      return chat;
    }

    test('a quoted message is structured, survives resume and stays out of the typed text', () async {
      server.history.lastWhere((row) => row['role'] == 'assistant')['row_id'] =
          42;
      final chat = await openChat();
      final target = chat.messages.last;
      final quote = target.asQuote();
      await chat.send('Why?', quote: quote);
      await waitFor(() => !chat.busy);
      final params =
          server.calls.singleWhere(
                (c) => c['method'] == 'prompt.submit',
              )['params']
              as Map;
      expect(params['reply_to'], {
        'row_id': 42,
        'author': 'assistant',
        'message_id': target.messageId,
        'excerpt': target.text,
      });
      expect(params['text'], 'Why?');
      expect(
        chat.messages.where((m) => m.text == 'Why?').single.quote,
        same(quote),
      );
      server.history.add({
        'role': 'user',
        'text': 'Why?',
        'display_metadata': {'reply_to': params['reply_to']},
      });
      await chat.reload();
      expect(chat.messages.last.quote!.matches(chat.messages[2]), isTrue);
    });

    test(
      'old server refuses the parameter before a single plain quote retry',
      () async {
        server.supportsQuotes = false;
        final chat = await openChat();
        final quote = chat.messages.first.asQuote();
        await chat.send('Explain', quote: quote);
        await waitFor(() => !chat.busy);
        final submitted = server.calls
            .where((c) => c['method'] == 'prompt.submit')
            .map((c) => c['params'] as Map)
            .toList();
        expect(submitted, hasLength(2));
        expect(
          submitted.last['submission_id'],
          submitted.first['submission_id'],
        );
        expect(submitted.last.containsKey('reply_to'), isFalse);
        expect(submitted.last['text'], '> ${quote.excerpt}\n\nExplain');
      },
    );

    test('queued quote preserves the target and cannot be steered', () async {
      server.simulateBusyInput = true;
      server.replyDelay = const Duration(milliseconds: 200);
      final chat = await openChat();
      final quote = chat.messages.last.asQuote();
      await chat.send('First');
      expect(
        await chat.sendFollowUp('Why?', quote: quote, steer: true),
        isFalse,
      );
      expect(await chat.sendFollowUp('Why?', quote: quote), isTrue);
      final last = server.calls.lastWhere(
        (c) => c['method'] == 'prompt.submit',
      )['params'];
      expect(last['queued'], true);
      expect(last['reply_to'], quote.toJson());
      await waitFor(() => !chat.queueMode);
      expect(
        chat.messages.singleWhere((m) => m.text == 'Why?').quote,
        same(quote),
      );
    });

    test(
      'expired approval disappears, rechecks once and refuses a late tap',
      () async {
        server.pendingPrompts = [
          {
            'kind': 'approval',
            'prompt_id': 'a',
            'execution_generation': 3,
            'choices': ['once', 'deny'],
            'deadline_at': DateTime.now().millisecondsSinceEpoch / 1000 + 0.6,
          },
        ];
        final chat = await openChat();
        final ref = chat.approvalRef!;
        await waitFor(
          () =>
              chat.approval == null &&
              server.resumed.length == 2 &&
              !chat.loadingHistory,
        );
        expect(chat.answerApprovalFor(ref, 'once'), false);
        expect(server.approvalAnswer.isCompleted, false);
        expect(chat.promptOutcome, PromptOutcome.expired);
      },
    );

    test('a live approval is rechecked after a pending submission', () async {
      final chat = await openChat();
      final receipt = server.submitHold = Completer<void>();
      final reply = server.replyStartHold = Completer<void>();
      addTearDown(() {
        if (!receipt.isCompleted) receipt.complete();
        reply.complete();
      });
      final sending = chat.send('Check');
      await waitFor(
        () => server.calls.any((c) => c['method'] == 'prompt.submit'),
      );
      final prompt = {
        'kind': 'approval',
        'prompt_id': 'a',
        'execution_generation': 3,
        'command': 'ls',
        'deadline_at': DateTime.now().millisecondsSinceEpoch / 1000 - 60,
      };
      server.pendingPrompts = [
        {...prompt, 'remaining_s': 45},
      ];
      server.sendPrompt('botchat-tip', prompt);
      receipt.complete();
      await sending;
      await waitFor(() => chat.approval != null && !chat.loadingHistory);
      expect(chat.approval!.command, 'ls');
      expect(server.resumed, hasLength(2));
      expect(server.approvalAnswer.isCompleted, isFalse);
    });

    test(
      'a live prompt that looks expired is checked with the server first',
      () async {
        final chat = await openChat();
        // The phone's clock runs ahead of the server's.
        final behind = DateTime.now().millisecondsSinceEpoch / 1000 - 60;
        final prompt = {
          'kind': 'clarify',
          'prompt_id': 'q',
          'execution_generation': 3,
          'question': 'Which device?',
          'deadline_at': behind,
        };
        server.pendingPrompts = [
          {...prompt, 'remaining_s': 45},
        ];
        server.sendPrompt('botchat-tip', prompt);
        await waitFor(() => chat.clarify != null && !chat.loadingHistory);
        expect(chat.clarify!.single.question, 'Which device?');
        expect(server.resumed, hasLength(2));

        // Really over: the server lists nothing, and one check is enough.
        server.pendingPrompts = [];
        server.sendPrompt('botchat-tip', {...prompt, 'prompt_id': 'late'});
        await waitFor(() => server.resumed.length == 3 && !chat.loadingHistory);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(chat.clarify, isNull);
        expect(server.resumed, hasLength(3));
      },
    );

    test('reconnect restores an earlier question and accepts its matching settlement', () async {
      server.pendingPrompts = [
        {
          'kind': 'approval',
          'prompt_id': 'a',
          'command': 'ls',
          'execution_generation': 3,
        },
      ];
      final chat = await openChat();
      final old = chat.approvalRef!;
      server.pendingPrompts = [
        {
          'kind': 'clarify',
          'prompt_id': 'q',
          'execution_generation': 2,
          'question': 'Which device?',
          'remaining_s': 25,
        },
      ];
      await server.dropConnections();
      await waitFor(() => chat.ready && chat.clarify != null);
      expect(chat.answerApprovalFor(old, 'once'), false);
      expect(chat.clarify!.single.restored, true);
      expect(
        chat.clarify!.single.deadline!.difference(DateTime.now()).inSeconds,
        inInclusiveRange(20, 25),
      );
      server.settleQuestion('botchat-tip', 'q', 2);
      await waitFor(() => chat.clarify == null);
      expect(
        server.calls.where((c) => c['method'] == 'clarify.respond'),
        isEmpty,
      );
      expect(server.approvalAnswer.isCompleted, false);
    });

    test('restored questions retain their generation and an old approval is never replayed', () async {
      final chat = await openChat();
      server.pendingPrompts = [
        {
          'kind': 'approval',
          'prompt_id': 'old',
          'execution_generation': 1,
          'restored': true,
        },
        {'kind': 'clarify', 'prompt_id': 'gone', 'remaining_s': 0},
        {
          'kind': 'clarify',
          'prompt_id': 'q',
          'question': 'Where?',
          'choices': ['Test', 'Live'],
          'execution_generation': 2,
          'remaining_s': 60,
          'restored': true,
        },
      ];
      await chat.reload();
      expect(chat.approval, isNull);
      final q = chat.clarify!.single;
      expect(q.restored, true);
      expect(q.choices, ['Test', 'Live']);
      expect(q.deadline, isNotNull);
      server.alreadyResolved = true;
      chat.answerClarify({'q': 'Test'});
      chat.answerClarify({'q': 'Live'});
      await waitFor(() => chat.promptOutcome != null);
      expect(chat.promptOutcome, PromptOutcome.resolved);
      final call = server.calls.singleWhere(
        (c) => c['method'] == 'clarify.respond',
      );
      expect(call['params'], {
        'session_id': isA<String>(),
        'profile': 'cto',
        'execution_generation': 2,
        'prompt_id': 'q',
        'answer': 'Test',
      });
      expect(chat.clarify, isNull);
    });

    for (final mode in ['supported', 'missing', 'denied']) {
      test('profile prompt history with $mode RPC', () async {
        final http = await signedIn();
        final rpc = HermesRpc(http);
        final bots = await roster(rpc);
        final chat = ChatController(
          rpc: rpc,
          hob: bots.first,
          roster: () => bots,
        );
        addTearDown(() async {
          chat.dispose();
          await rpc.dispose();
          http.close();
        });
        if (mode != 'missing') {
          server.promptHistory = {
            'default': ['Find secret'],
            if (mode == 'supported') 'cto': ['Find bugs'],
          };
        }
        await chat.start();
        final history = chat.promptHistory;
        await Future.wait([history.refresh(), history.refresh()]);
        final supported = mode == 'supported';
        expect(history.suggest('Find'), supported ? 'Find bugs' : null);
        await chat.send('@hermes test', fromComposer: true);
        if (supported) {
          await waitFor(() => history.suggest('@hermes') != null);
          expect(server.promptHistory!['cto']!.first, '@hermes test');
          expect(server.promptHistory!['default'], ['Find secret']);
        } else {
          await Future<void>.delayed(Duration.zero);
          expect(history.suggest('@hermes'), isNull);
        }
        expect(chat.error, isNull);
        expect(
          server.calls.where((m) => m['method'] == 'prompt.history.list'),
          hasLength(1),
        );
        expect(
          server.calls.where((m) => m['method'] == 'prompt.history.add'),
          hasLength(supported ? 1 : 0),
        );
        history.reset();
        expect(history.suggest('Find'), isNull);
      });
    }

    test(
      'an unknown automation format never becomes a queued prompt',
      () async {
        final chat = await openChat();
        const raw = 'Internal status in a new format';
        final before = chat.messages.length;
        final exposed = <String>[];
        chat.addListener(() {
          for (final m in [...chat.queuedMessages, ...chat.messages]) {
            if (m.text == raw) exposed.add(m.text);
          }
        });
        await server.externalTurn(
          'botchat-tip',
          generation: 4,
          automation: true,
          queuedText: raw,
          replayStart: true,
          text: 'Public answer',
        );
        await waitFor(() => chat.messages.last.text == 'Public answer');
        expect(exposed, isEmpty);
        expect(chat.messages, hasLength(before + 1));
        expect(chat.messages.last.role, ChatRole.assistant);
      },
    );

    test(
      'a declared human quote remains a user message through the queue',
      () async {
        final chat = await openChat();
        final quote = gatewayCases.first.raw;
        await server.externalTurn(
          'botchat-tip',
          generation: 4,
          queuedText: quote,
          queuedMetadata: {'presentation': 'user'},
          text: 'Reply',
        );
        await waitFor(() => chat.messages.last.text == 'Reply');
        final row = chat.messages.singleWhere((m) => m.text == quote);
        expect(row.system, isNull);
        expect(row.canQuote, isTrue);
      },
    );

    for (final raw in [
      gatewayCases.last.raw,
      '[Cronjob "[bot:cto] Weekly" output — scheduled job, not the user.]\nReport',
    ]) {
      test(
        'in-flight reconnect keeps one folded reply for ${raw.split(" ").first}',
        () async {
          final chat = await openChat();
          await server.externalTurn(
            'botchat-tip',
            generation: 3,
            queuedText: raw,
            startOnly: true,
          );
          await waitFor(() => chat.busy);
          server.history = [
            {'role': 'user', 'text': raw},
          ];
          server.pendingPrompts = [
            {
              'kind': 'approval',
              'prompt_id': 'p',
              'command': 'ls',
              'execution_generation': 3,
            },
          ];
          await server.dropConnections();
          await waitFor(() => chat.ready && chat.approval != null);
          await server.externalTurn(
            'botchat-tip',
            generation: 3,
            resumeReply: true,
            text: 'Final',
          );
          await waitFor(() => !chat.busy);
          expect(chat.messages.single.reply, 'Final');
          expect(chat.messages.single.foldsReply, isTrue);
        },
      );
    }

    for (final example in gatewayCases) {
      test(
        '${example.kind} stays off my side during queue, replay and reconnect',
        () async {
          final chat = await openChat();
          final exposed = <String>[];
          final private = example.kind == SystemTurnKind.agentMessage;
          chat.addListener(() {
            for (final m in [...chat.queuedMessages, ...chat.messages]) {
              if ((m.role == ChatRole.user &&
                      m.system == null &&
                      m.text == example.raw) ||
                  (private &&
                      m.role == ChatRole.assistant &&
                      m.text.startsWith('Answer '))) {
                exposed.add(m.text);
              }
            }
          });
          server.history = [];
          for (final source in ['queue', 'both', 'start']) {
            final before = chat.messages.length;
            final reply = 'Answer $source';
            await server.externalTurn(
              'botchat-tip',
              generation: 4 + server.history.length,
              queuedText: source == 'start' ? null : example.raw,
              startPayload: {
                if (source != 'queue') 'text': example.raw,
                if (source == 'both') 'display_kind': example.wire,
              },
              replayStart: true,
              text: reply,
            );
            await waitFor(() => !chat.busy && chat.messages.length > before);
            expect(exposed, isEmpty);
            expect(chat.queuedMessages, isEmpty);
            final added = chat.messages.skip(before);
            expect(added, hasLength(private ? 1 : 2));
            expect(added.first.system?.kind, example.kind);
            expect(added.first.canQuote, isFalse);
            expect(private ? added.first.reply : added.last.text, reply);
            // A complete transport replay includes deltas, not just the start.
            await server.externalTurn(
              'botchat-tip',
              generation: 4 + server.history.length,
              queuedText: source == 'start' ? null : example.raw,
              startPayload: {'text': example.raw},
              text: reply,
            );
            server.history.addAll([
              {
                'role': 'user',
                'text': example.raw,
                if (source == 'both') 'display_kind': example.wire,
              },
              {'role': 'assistant', 'text': reply},
            ]);
          }
          await server.externalTurn(
            'botchat-tip',
            generation: 11,
            text: 'After replay',
          );
          await waitFor(() => chat.messages.last.text == 'After replay');
          expect(
            chat.messages.where((m) => m.system?.kind == example.kind),
            hasLength(3),
          );
          expect(
            chat.messages.where((m) => m.text.startsWith('Answer ')),
            hasLength(private ? 0 : 3),
          );
          await server.dropConnections();
          await waitFor(
            () =>
                server.resumed.length >= 2 &&
                chat.ready &&
                !chat.loadingHistory,
          );
          expect(exposed, isEmpty);
          expect(
            chat.messages.where((m) => m.system?.kind == example.kind),
            hasLength(3),
          );
          expect(chat.messages, hasLength(private ? 3 : 6));
        },
      );
    }

    test('projected cron survives queue, replay and reconnect', () async {
      const meta = {
        'presentation': 'notice',
        'display_text': 'Cronjob "[bot:posta] Mail" output',
      };
      const start = {'text': 'Report', 'display_kind': 'internal_notification'};
      server.history = [];
      final chat = await openChat();
      final exposed = <String>[];
      chat.addListener(() {
        for (final m in [...chat.queuedMessages, ...chat.messages]) {
          if ((m.role == ChatRole.user && m.scheduledJob != 'Mail') ||
              m.text.contains('Cronjob')) {
            exposed.add(m.text);
          }
        }
      });
      for (final queued in [true, false]) {
        await server.externalTurn(
          'botchat-tip',
          generation: queued ? 4 : 5,
          queuedText: queued ? 'Report' : null,
          queuedMetadata: queued ? meta : null,
          automation: true,
          startPayload: {...start, if (!queued) 'display_metadata': meta},
          replayStart: true,
          text: 'Summary $queued',
        );
        await waitFor(
          () =>
              !chat.busy &&
              chat.messages.isNotEmpty &&
              chat.messages.last.displayedText == 'Summary $queued',
        );
        server.history.addAll([
          {'role': 'user', ...start, 'display_metadata': meta},
          {'role': 'assistant', 'text': 'Summary $queued'},
        ]);
      }
      void check() {
        expect(exposed, isEmpty);
        expect(chat.queuedMessages, isEmpty);
        expect(chat.messages.map((m) => m.scheduledJob), ['Mail', 'Mail']);
        expect(chat.messages.map((m) => m.displayedText), [
          'Summary true',
          'Summary false',
        ]);
      }

      check();
      await server.dropConnections();
      await waitFor(
        () => server.resumed.length >= 2 && chat.ready && !chat.loadingHistory,
      );
      check();
    });

    test('manual cron receipt stays private through queue, replay and reconnect', () async {
      const receipt =
          '[ASYNC DELEGATION COMPLETE — deleg_fc645383]\n'
          'A background subagent you dispatched earlier has finished.\n'
          "Original goal: Manual run of cron job '[bot:cto] Weekly' (8904b3e31d11)\n"
          'Role: cron_run  Model: example\n--- RESULT ---\nResult: ok\n'
          'Delivery target: bot-chat:cto (output queued for delivery; completion unverified, do not resend)';
      const delivery =
          '[Cronjob "[bot:cto] Weekly" output — scheduled job, not the user.]\nReport';
      final chat = await openChat();
      final exposed = <String>[];
      chat.addListener(() {
        for (final m in [...chat.queuedMessages, ...chat.messages]) {
          if (m.text.contains('ASYNC DELEGATION') ||
              m.text.contains('[Cronjob')) {
            exposed.add(m.text);
          }
        }
      });
      await server.externalTurn(
        'botchat-tip',
        generation: 4,
        queuedText: receipt,
        replayStart: true,
        text: 'Finished',
      );
      await waitFor(() => !chat.busy && chat.messages.last.text == 'Finished');
      expect(exposed, isEmpty);
      await server.externalTurn(
        'botchat-tip',
        generation: 5,
        queuedText: delivery,
        replayStart: true,
        text: 'Summary',
      );
      await waitFor(
        () => !chat.busy && chat.messages.last.displayedText == 'Summary',
      );
      expect(
        chat.messages.where((m) => m.scheduledJob == 'Weekly'),
        hasLength(1),
      );
      server.history = [
        {
          'role': 'user',
          'text': receipt,
          'display_kind': 'async_delegation_complete',
        },
        {'role': 'assistant', 'text': 'Finished'},
        {'role': 'user', 'text': delivery},
        {'role': 'assistant', 'text': 'Summary'},
      ];
      await server.dropConnections();
      await waitFor(
        () => server.resumed.length >= 2 && chat.ready && !chat.loadingHistory,
      );
      expect(exposed, isEmpty);
      expect(chat.messages.map((m) => m.displayedText), [
        'Finished',
        'Summary',
      ]);
      expect(chat.messages.last.scheduledJob, 'Weekly');
    });

    for (final source in ['queue', 'both', 'untyped start']) {
      test('live cron from $source never appears as my message', () async {
        const raw =
            '[Cronjob "[bot:posta] Hodinová kontrola e-mailů (Centrum)" '
            'output — scheduled job, not the user. Review it, act on anything '
            'that needs action, and summarize for the chat.]\n\nReport';
        final http = await signedIn();
        final rpc = HermesRpc(http);
        final chat = ChatController(rpc: rpc, hob: (await roster(rpc)).first);
        addTearDown(() async {
          chat.dispose();
          await rpc.dispose();
          http.close();
        });
        await chat.start();
        final before = chat.messages.length;
        final exposed = <String>[];
        chat.addListener(() {
          for (final m in [
            ...chat.queuedMessages,
            ...chat.messages.skip(before),
          ]) {
            if (m.role == ChatRole.user && m.scheduledJob == null) {
              exposed.add(m.text);
            }
          }
        });
        await server.externalTurn(
          'botchat-tip',
          generation: 4,
          replayStart: true,
          queuedText: source == 'untyped start' ? null : raw,
          startPayload: {
            if (source != 'queue') 'text': raw,
            if (source == 'both') 'display_kind': 'internal_notification',
          },
          text: 'Summary',
        );
        await waitFor(
          () => !chat.busy && chat.messages.last.displayedText == 'Summary',
        );
        expect(exposed, isEmpty);
        expect(chat.queuedMessages, isEmpty);
        expect(chat.messages, hasLength(before + 1));
        expect(
          chat.messages.last.scheduledJob,
          'Hodinová kontrola e-mailů (Centrum)',
        );
        expect(chat.messages.last.text, 'Report');
      });
    }

    test(
      'a replayed scheduled start yields just one result with its original',
      () async {
        final http = await signedIn();
        final rpc = HermesRpc(http);
        final chat = ChatController(rpc: rpc, hob: (await roster(rpc)).first);
        addTearDown(() async {
          chat.dispose();
          await rpc.dispose();
          http.close();
        });
        await chat.start();
        final before = chat.messages.length;
        await server.externalTurn(
          'botchat-tip',
          generation: 4,
          replayStart: true,
          startPayload: {
            'display_kind': 'internal_notification',
            'text': '[Cronjob "[bot:cto] Daily" output — scheduled job, not the user.]\n\nReport',
          },
          text: 'Summary',
        );
        await waitFor(
          () => !chat.busy && chat.messages.last.displayedText == 'Summary',
        );
        expect(chat.messages, hasLength(before + 1));
        expect(chat.messages.last.scheduledJob, 'Daily');
        expect(chat.messages.last.text, 'Report');
      },
    );

    test(
      'a live process card appears once and survives a history reload',
      () async {
        const notice =
            '[IMPORTANT: Background process example finished.\n'
            'Command: make\nOutput: details]';
        const summary = 'Background Process Finished: make';
        const reply = 'Hotovo.';
        final http = await signedIn();
        final rpc = HermesRpc(http);
        final chat = ChatController(rpc: rpc, hob: (await roster(rpc)).first);
        addTearDown(() async {
          chat.dispose();
          await rpc.dispose();
          http.close();
        });
        await chat.start();

        await server.externalTurn(
          'botchat-tip',
          startPayload: {
            'display_kind': 'process_complete',
            'display_text': summary,
            'text': notice,
          },
          generation: 4,
          replayStart: true,
          text: reply,
        );
        await waitFor(() => chat.messages.last.text == reply && !chat.busy);
        final live = chat.messages.where((m) => m.system != null).single;
        expect(live.system?.kind, SystemTurnKind.processDone);
        expect(live.system?.summary, 'make');
        expect(live.text, notice);
        expect(live.expanded, isFalse);
        expect(chat.messages[chat.messages.length - 2], same(live));
        expect(chat.messages.last.role, ChatRole.assistant);

        server.history = [
          {
            'role': 'user',
            'text': notice,
            'display_kind': 'process_complete',
            'display_metadata': {'display_text': summary},
          },
          {'role': 'assistant', 'text': reply},
        ];
        await chat.reload();
        expect(chat.messages.length, 2);
        expect(chat.messages.first.system?.summary, live.system?.summary);
        expect(chat.messages.last.text, reply);
      },
    );

    test('resume uses only canonical params and display rows', () async {
      final http = await signedIn();
      final rpc = HermesRpc(http);
      final cto = (await roster(rpc)).first;
      expect(rpc.canonical, isTrue);
      final chat = ChatController(rpc: rpc, hob: cto);

      await chat.start();
      expect(chat.error, isNull);
      expect(chat.phase, ChatPhase.idle);
      final resume = server.calls.firstWhere(
        (c) => c['method'] == 'session.resume',
      );
      expect(resume['params'], {
        'session_id': 'botchat-tip',
        'profile': 'cto',
        'display_projection': true,
      });
      expect(chat.messages.map((m) => m.role), [
        ChatRole.user,
        ChatRole.activity,
        ChatRole.assistant,
      ]);
      expect(
        server.createParams,
        isEmpty,
        reason: 'must not mint a new Bot Chat',
      );

      chat.dispose();
      await rpc.dispose();
      http.close();
    });

    test('gateway preserves URLs in chat history and replies', () async {
      const url = 'https://example.org/a%20b?next=%2Fdocs&lang=cs#intro';
      const question = 'Podívej se na ($url).';
      const answer = '[Návod]($url)';
      server.history = [
        {'role': 'user', 'text': question},
        {'role': 'assistant', 'content': answer},
      ];
      server.replyText = answer;
      final http = await signedIn();
      final rpc = HermesRpc(http);
      final chat = ChatController(rpc: rpc, hob: (await roster(rpc)).first);
      addTearDown(() async {
        chat.dispose();
        await rpc.dispose();
        http.close();
      });

      await chat.start();
      expect(chat.messages.map((m) => m.text), [question, answer]);

      await chat.send(question);
      await waitFor(() => chat.phase == ChatPhase.idle);
      expect(chat.lastPrompt, question);
      expect(chat.messages.last.text, answer);
    });

    test('Kapitán welcomes the user before they send anything', () async {
      const greeting = 'Ahoj, jsem Kapitán, tvůj AI pomocník v HobCrew.';
      server.roster.singleWhere(
        (profile) => profile['name'] == 'default',
      )['canonical_session'] = {
        'id': 'kapitan-chat',
        'message_count': 1,
      };
      server.history = [
        {'role': 'assistant', 'content': greeting},
      ];
      final http = await signedIn();
      final rpc = HermesRpc(http);
      final hobs = await roster(rpc);
      final chat = ChatController(
        rpc: rpc,
        hob: hobs.singleWhere((hob) => hob.name == 'default'),
      );
      addTearDown(() async {
        chat.dispose();
        await rpc.dispose();
        http.close();
      });

      await chat.start();

      expect(chat.messages.single.role, ChatRole.assistant);
      expect(chat.messages.single.text, greeting);
      expect(server.createParams, isEmpty);
      expect(
        server.calls.any((call) => call['method'] == 'prompt.submit'),
        isFalse,
      );
    });

    test('first chat creates Bot Chat with canonical params', () async {
      final http = await signedIn();
      final rpc = HermesRpc(http);
      final plain = (await roster(rpc))[1];
      final chat = ChatController(rpc: rpc, hob: plain);

      await chat.start();
      expect(chat.error, isNull);
      final p = server.createParams.single;
      expect(p.keys.toSet(), {
        'profile',
        'title',
        'hidden',
        'follow_profile_config',
        'request_id',
        'source',
      });
      expect(p['title'], 'Bot Chat');
      expect(
        server.titled,
        isEmpty,
        reason: 'canonical create records the title',
      );

      chat.dispose();
      await rpc.dispose();
      http.close();
    });

    test(
      'submit, approval event, interrupt and reasoning are fenced',
      () async {
        server.askApproval = true;
        final http = await signedIn();
        final rpc = HermesRpc(http);
        final chat = ChatController(
          rpc: rpc,
          hob: Hob(name: 'default', displayName: 'Hermes'),
        );
        await chat.start();

        unawaited(chat.send('do it'));
        await waitFor(() => chat.approval != null);
        final submit = server.calls.firstWhere(
          (c) => c['method'] == 'prompt.submit',
        );
        expect((submit['params'] as Map)['submission_id'], isA<String>());
        expect(chat.approval!.command, 'ls /');

        chat.answerApproval('once');
        expect(await server.approvalAnswer.future, {'choice': 'once'});
        final respond = server.calls.firstWhere(
          (c) => c['method'] == 'approval.respond',
        );
        expect(respond['params'], {
          'profile': 'default',
          'session_id': 'rt1',
          'execution_generation': 4,
          'prompt_id': 'p-approval',
          'choice': 'once',
        });
        await waitFor(() => chat.phase == ChatPhase.idle);
        expect(chat.messages.last.text, 'Ahoj, svete!');

        await chat.interrupt();
        final intr = server.calls.lastWhere(
          (c) => c['method'] == 'session.interrupt',
        );
        expect(intr['params'], {
          'profile': 'default',
          'session_id': 'rt1',
          'execution_generation': 4,
        });

        await chat.setReasoningEffort('high');
        final mutate = server.calls.lastWhere(
          (c) => c['method'] == 'session.mutate',
        );
        expect((mutate['params'] as Map)['operation'], 'reasoning');
        expect((mutate['params'] as Map)['payload'], {'effort': 'high'});
        expect(chat.error, isNull);

        chat.dispose();
        await rpc.dispose();
        http.close();
      },
    );

    test(
      'a named profile\'s turn is routed to that profile\'s owner',
      () async {
        // Regression: session verbs without `profile` reached the launch
        // profile's owner, which holds no subscription for the session and
        // answered 4001 `permission_denied`.
        final http = await signedIn();
        final rpc = HermesRpc(http);
        final cto = (await roster(rpc)).first;
        final chat = ChatController(rpc: rpc, hob: cto);
        await chat.start();

        await chat.send('ahoj');
        await waitFor(() => chat.phase == ChatPhase.idle);
        expect(chat.messages.where((m) => m.role == ChatRole.error), isEmpty);
        expect(chat.messages.last.text, 'Ahoj, svete!');
        final submit = server.calls.lastWhere(
          (c) => c['method'] == 'prompt.submit',
        );
        expect((submit['params'] as Map)['profile'], 'cto');

        await chat.interrupt();
        await chat.setReasoningEffort('low');
        expect(chat.error, isNull);
        expect(chat.reasoningEffort, 'low');

        chat.dispose();
        await rpc.dispose();
        http.close();
      },
    );
  });
}
