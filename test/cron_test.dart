import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/models.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/l10n/strings_cs.dart';
import 'package:hobs/state/app_state.dart';
import 'package:hobs/state/chat_controller.dart';
import 'package:hobs/state/cron_schedule.dart';
import 'package:hobs/ui/cron_editor.dart';
import 'package:hobs/ui/cron_sheet.dart';
import 'package:hobs/ui/placeholders.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'credentials_test.dart' show settle;
import 'fake_hermes_server.dart';

/// Scheduled jobs: the editor's schedule, the job list and its actions, and
/// a job's output in the chat.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('schedule', () {
    test('calendar choices become cron expressions', () {
      final s = CronSchedule(hour: 7, minute: 30);
      expect((s..freq = CronFreq.hourly).toSchedule(), '30 * * * *');
      expect((s..freq = CronFreq.daily).toSchedule(), '30 7 * * *');
      expect((s..freq = CronFreq.weekdays).toSchedule(), '30 7 * * 1-5');
      s
        ..freq = CronFreq.weekly
        ..weekday = DateTime.sunday;
      expect(s.toSchedule(), '30 7 * * 0');
      s.weekday = DateTime.wednesday;
      expect(s.toSchedule(), '30 7 * * 3');
      s
        ..freq = CronFreq.monthly
        ..dayOfMonth = 15;
      expect(s.toSchedule(), '30 7 15 * *');
    });

    test('a delay runs once, an interval repeats in minutes', () {
      final s = CronSchedule(freq: CronFreq.once, amount: 2)
        ..unit = CronUnit.hours;
      expect(s.toSchedule(), '2h');
      expect(s.repeats, isFalse);
      s.freq = CronFreq.interval;
      expect(s.toSchedule(), 'every 120m');
      expect(s.repeats, isTrue);
      s.unit = CronUnit.days;
      expect(s.toSchedule(), 'every 2880m');
      s.amount = 0;
      expect(s.toSchedule(), isNull);
    });

    test('a typed expression needs five fields', () {
      final s = CronSchedule(freq: CronFreq.advanced);
      for (final bad in ['', '0 9 * *', '0 9 * * 1 2', 'zítra v 9']) {
        s.expression = bad;
        expect(s.toSchedule(), isNull, reason: bad);
      }
      s.expression = '  */15   8-18 * * 1-5 ';
      expect(s.toSchedule(), '*/15 8-18 * * 1-5');
    });
  });

  group('job json', () {
    test('reads the REST shape', () {
      final job = CronJob.fromJson({
        'id': 'a1',
        'name': '[bot:dev-cto] Ranní přehled',
        'prompt': 'Full prompt',
        'schedule': {
          'kind': 'cron',
          'expr': '0 9 * * *',
          'display': '0 9 * * *',
        },
        'schedule_display': '0 9 * * *',
        'repeat': {'times': 10, 'completed': 3},
        'enabled': true,
        'state': 'scheduled',
        'deliver': 'bot-chat:dev-cto',
        'live_execution': {'id': 'x'},
      });
      expect(job.name, 'Ranní přehled');
      expect(job.schedule, '0 9 * * *');
      expect(job.prompt, 'Full prompt');
      expect(job.repeatTimes, 10);
      expect(job.repeatCompleted, 3);
      expect(job.deliverHob, 'dev-cto');
      expect(job.running, isTrue);
      expect(job.paused, isFalse);
    });

    test('reads the cron.manage shape, schedule and repeat as strings', () {
      final job = CronJob.fromJson({
        'job_id': 'b2',
        'name': 'Monitoring',
        'schedule':
            '{"kind":"cron","expr":"*/5 * * * *","display":"*/5 * * * *"}',
        'repeat': '{"times":null,"completed":0}',
        'prompt_preview': 'Check the sites',
        'enabled': false,
        'deliver': 'local',
      });
      expect(job.id, 'b2');
      expect(job.schedule, '*/5 * * * *');
      expect(job.prompt, 'Check the sites');
      expect(job.repeatTimes, isNull);
      expect(job.deliverHob, isNull);
      expect(job.paused, isTrue);
    });
  });

  test(
    'only an identified live execution on a scoped REST profile can stop',
    () {
      for (final live in [
        null,
        {},
        {'id': ''},
        {'id': 'x', 'job_id': 'other'},
        {'id': 'x', 'status': 'completed'},
      ]) {
        expect(
          CronJob.fromJson({
            'id': 'j1',
            'live_execution': live,
          }, profile: 'cto').canStop,
          isFalse,
        );
      }
      expect(
        CronJob.fromJson({
          'live_execution': {'id': 'x'},
        }).canStop,
        isFalse,
      );
      final job = CronJob.fromJson({
        'live_execution': {'id': 'live', 'claimed_at': '2026-01-01T10:00:00Z'},
        'latest_execution': {'id': 'later', 'status': 'failed'},
        'repeat': {'times': 1, 'completed': 0},
        'next_run_at': '2030-01-01T10:00:00Z',
      }, profile: 'cto');
      expect(job.executionId, 'live');
      expect(job.startedAt?.toUtc().hour, 10);
      expect(job.hasNextRun, isFalse);
    },
  );

  test('terminal session and script outcomes are distinct from failures', () {
    for (final row in [
      {
        'execution_outcome': {'status': 'cancelled'},
        'is_active': true,
        'end_reason': 'interrupted',
      },
      {
        'source': 'cron_output',
        'title': 'CANCELLED · cancelled on request (Stop)',
      },
    ]) {
      final run = CronRun.fromJson(row);
      expect(run.active, isFalse);
      expect(run.failed, isFalse);
      expect(run.stopped, isTrue);
    }
    expect(
      CronRun.fromJson({'source': 'cron', 'title': 'CANCELLED · example'})
          .stopped,
      isFalse,
    );
    expect(
      CronRun.fromJson({
        'execution_outcome': {'status': 'failed'},
      }).failed,
      isTrue,
    );
  });

  test('delivery needs an identified, completed chat run', () {
    final latest = {
      'id': 'first',
      'job_id': 'job',
      'status': 'completed',
      'delivery_outcome': 'delivered',
    };
    final job = <String, dynamic>{
      'id': 'job',
      'deliver': 'bot-chat:cto',
      'latest_execution': latest,
    };
    expect(CronJob.fromJson(job).delivery, CronDelivery.delivered);
    for (final replacement in <Map<String, dynamic>>[
      {'deliver': 'local'},
      {'deliver': null},
      {'last_status': 'cancelled'},
      {
        'live_execution': {'id': 'new'},
      },
      {
        'latest_execution': {...latest, 'job_id': 'other'},
      },
      {
        'latest_execution': {...latest, 'id': ''},
      },
      {
        'latest_execution': {...latest, 'status': 'failed'},
      },
      for (final outcome in ['suppressed', 'not_configured', 'future', null])
        {
          'latest_execution': {...latest, 'delivery_outcome': outcome},
        },
      {'latest_execution': null, 'last_status': 'ok'},
    ]) {
      expect(CronJob.fromJson({...job, ...replacement}).delivery, isNull);
    }
    for (final change in <Map<String, dynamic>>[
      {'is_active': true},
      {'end_reason': 'cancelled'},
      {'cron_execution_id': null},
      for (final status in ['failed', 'missed', 'cancelled', 'running'])
        {
          'execution_outcome': {...latest, 'status': status},
        },
    ]) {
      expect(
        CronRun.fromJson({
          'cron_execution_id': 'first',
          'execution_outcome': latest,
          ...change,
        }).delivery,
        isNull,
      );
    }
    final failed = CronJob.fromJson({
      ...job,
      'last_status': 'delivery_failed',
      'latest_execution': {...latest, 'delivery_outcome': 'failed'},
    });
    expect(failed.failed, isFalse);
    expect(failed.completed, isTrue);
    expect(failed.delivery, CronDelivery.failed);
  });

  group('output in the chat', () {
    const header =
        '[Cronjob "Vibee – poptávky CZ/SK" output — scheduled job, not the '
        'user. Review it, act on anything that needs action, and summarize '
        'for the chat.]';

    test('a silent response is omitted from the bot preview', () {
      Hob hobWithPreview(String preview) => Hob.fromJson({
        'name': 'weekly-research',
        'canonical_session': {'id': 'weekly-chat', 'preview': preview},
      });

      expect(hobWithPreview(' [SILENT]\n').preview, isEmpty);
      expect(
        hobWithPreview('Report mentions [SILENT].').preview,
        'Report mentions [SILENT].',
      );
      expect(hobWithPreview(header).preview, header);
    });

    test('is told apart from what the user wrote', () {
      final parsed = ScheduledOutput.parse('$header\n\nTEST – nic nového');
      expect(parsed?.job, 'Vibee – poptávky CZ/SK');
      expect(parsed?.output, 'TEST – nic nového');
      expect(ScheduledOutput.parse('Jsme online?'), isNull);
      expect(ScheduledOutput.parse('[SILENT]'), isNull);
      // A preview cut short still names the job.
      expect(
        ScheduledOutput.jobOf('[Cronjob "Vibee – poptávky CZ/SK" output — sch'),
        'Vibee – poptávky CZ/SK',
      );
      expect(ScheduledOutput.jobOf('Hello'), isNull);
    });

    test('previews omit routing tags even before the whole name arrives', () {
      expect(ScheduledOutput.jobOf('[Cronjob "[bot:posta] Gmail"'), 'Gmail');
      expect(
        ScheduledOutput.jobOf('[Cronjob "[bot:pos'),
        Strings.current.jobFallback,
      );
    });

    test(
      'same-time runs stay independent, including silence and exact echoes',
      () {
        final rows = ChatController.historyToMessages([
          for (final answer in ['[SILENT]', 'Output', 'Summary']) ...[
            {'role': 'user', 'text': '$header\n\nOutput', 'timestamp': 12345},
            {'role': 'assistant', 'text': answer, 'timestamp': 12345},
          ],
          {'role': 'user', 'text': '$header\n\nLast output'},
          {'role': 'user', 'display_kind': 'hidden', 'text': 'system'},
          {'role': 'assistant', 'text': 'Unrelated'},
        ]);
        expect(rows.map((m) => m.displayedText), [
          'Output',
          'Output',
          'Summary',
          'Last output',
          'Unrelated',
        ]);
        expect(rows.where((m) => m.hasOriginal), [rows[2]]);
      },
    );

    test('a failed turn does not replace the scheduled result', () {
      final rows = ChatController.historyToMessages([
        {'role': 'user', 'text': '$header\n\nOutput'},
        {'role': 'assistant', 'display_kind': 'failed_turn', 'text': 'Failure'},
      ]);
      expect(rows.map((m) => m.displayedText), ['Output', 'Failure']);
    });

    test('history rows keep the job and the output', () {
      Strings.current = const StringsCs();
      final rows = ChatController.historyToMessages([
        {'role': 'user', 'text': '$header\n\n**Nic** nového.'},
        {'role': 'assistant', 'text': 'Shrnutí: nic nového.'},
      ]);
      expect(rows.first.role, ChatRole.user);
      expect(rows.first.scheduledJob, 'Vibee – poptávky CZ/SK');
      expect(rows.first.text, '**Nic** nového.');
      expect(rows.single.displayedText, 'Shrnutí: nic nového.');
      expect(rows.single.hasOriginal, isTrue);
    });
  });

  group('jobs on the server', () {
    late FakeHermesServer server;
    late AppState app;
    final hob = Hob(name: 'cto', displayName: 'CTO');

    setUp(() async {
      HttpOverrides.global = null;
      server = FakeHermesServer();
      await server.start();
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      Strings.current = const StringsCs();
      app = AppState();
      await app.login(
        serverUrl: server.baseUrl.toString(),
        username: 'u',
        password: 'p',
      );
      await settle(app);
    });

    tearDown(() async {
      app.dispose();
      await server.stop();
    });

    test('are listed per Hob over REST', () async {
      final jobs = await app.cronJobs(hob);
      expect(jobs.single.name, 'Vibee poptavky');
      expect(jobs.single.repeatTimes, 10);
      expect(jobs.single.deliverHob, 'cto');
      expect(
        await app.cronJobs(Hob(name: 'mail', displayName: 'Mail')),
        isEmpty,
      );
    });

    void makeLive() {
      server.cronJobs.single['live_execution'] = {
        'id': 'first',
        'status': 'running',
        'job_id': 'j1',
        'started_at': DateTime.now().toIso8601String(),
      };
      server.cronRuns['j1'] = [
        {'id': 'session', 'cron_execution_id': 'first', 'is_active': true},
      ];
    }

    test(
      'refuses stale, locked and cross-account or cross-profile stops',
      () async {
        makeLive();
        final job = (await app.cronJobs(hob)).single;
        final other = Hob(name: 'mail', displayName: 'Mail');
        await expectLater(
          app.stopCron(other, job, accountId: app.activeId),
          throwsStateError,
        );
        await expectLater(
          app.stopCron(hob, job, accountId: 'other'),
          throwsStateError,
        );
        app.locked = true;
        await expectLater(
          app.stopCron(hob, job, accountId: app.activeId),
          throwsStateError,
        );
        app.locked = false;
        server.cronJobs.single['live_execution'] = {'id': 'replacement'};
        expect(await app.stopCron(hob, job, accountId: app.activeId), isFalse);
        server.cronJobs.single['live_execution'] = null;
        expect(await app.stopCron(hob, job, accountId: app.activeId), isFalse);
        expect(server.cronActions, isEmpty);
      },
    );

    test(
      'stop is scoped even with matching job IDs and preserves the schedule',
      () async {
        makeLive();
        final other = {...server.cronJobs.single, 'profile': 'mail'};
        server.cronJobs.insert(0, other);
        final job = (await app.cronJobs(hob)).single;
        expect(await app.stopCron(hob, job, accountId: app.activeId), isTrue);
        final fresh = (await app.cronJobs(hob)).single;
        expect(other['live_execution'], isNotNull);
        expect(fresh.stopped, isTrue);
        expect(fresh.latestId, job.executionId);
        expect(fresh.nextRun, job.nextRun);
        expect(fresh.paused, isFalse);
        expect((await app.cronRuns(job)).single.stopped, isTrue);
        expect(server.cronActions, ['cancel j1']);
      },
    );

    test('history excludes a different job or profile', () async {
      final job = (await app.cronJobs(hob)).single;
      server.cronRuns['j1'] = [
        {'id': 'here', 'profile': 'cto', 'cron_job_id': 'j1'},
        {'id': 'elsewhere', 'profile': 'mail', 'cron_job_id': 'j1'},
        {'id': 'other', 'profile': 'cto', 'cron_job_id': 'j2'},
      ];
      expect((await app.cronRuns(job)).single.id, 'here');
    });

    for (final width in [320.0, 1280.0]) {
      testWidgets('delivery detail and read-only refresh at $width', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 850);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final current = {
          'id': 'current',
          'status': 'completed',
          'delivery_outcome': 'queued',
        };
        final job = server.cronJobs.single;
        job.addAll({
          'latest_execution': current,
          'last_status': 'delivery_queued',
          'last_run_at': '2026-12-21T08:00:00Z',
        });
        server.cronRuns['j1'] = [
          {
            'id': 'now',
            'cron_execution_id': 'current',
            'started_at': 11200,
            'ended_at': 11212,
            'execution_outcome': current,
          },
          {
            'id': 'old',
            'cron_execution_id': 'previous',
            'started_at': 5200,
            'ended_at': 5215,
            'execution_outcome': {
              'status': 'completed',
              'delivery_outcome': 'failed',
            },
          },
        ];
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: app,
            child: MaterialApp(
              home: Scaffold(
                body: CronSheet(app: app, hob: hob),
              ),
            ),
          ),
        );
        Future<void> settleIo() async {
          for (var i = 0; i < 10; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(const Duration(milliseconds: 60));
          }
        }

        await settleIo();
        expect(find.text('Čeká na doručení'), findsOneWidget);
        // Fail just the history lookup, then retry without reopening the job.
        server.cronJobs = [];
        await tester.tap(find.text('Vibee poptavky'));
        await settleIo();
        expect(find.text(const StringsCs().runsLoadFailed), findsOneWidget);
        server.cronJobs = [job];
        final retry = find.text(const StringsCs().retry);
        await tester.ensureVisible(retry);
        await tester.tap(retry);
        await settleIo();
        expect(find.text('Čeká na doručení'), findsNWidgets(2));
        expect(find.text('Běh dokončen'), findsOneWidget);
        await tester.ensureVisible(find.text('Doručení selhalo'));
        await tester.tap(find.text('Doručení selhalo'));
        await settleIo();
        expect(
          find.text(const StringsCs().cronDeliveryFailedInfo),
          findsOneWidget,
        );
        await tester.tap(find.text('Rozumím'));
        await settleIo();
        await tester.tap(find.text('Čeká na doručení').last);
        await settleIo();
        current['delivery_outcome'] = 'delivered';
        await tester.tap(find.text('Ověřit stav'));
        await settleIo();
        expect(find.text('Doručeno'), findsNWidgets(2));
        expect(find.text('Doručení selhalo'), findsOneWidget);
        expect(find.text('Čeká na doručení'), findsNothing);
        expect(server.cronActions, isEmpty);
        job['deliver'] = 'local';
        await tester.tap(find.byIcon(Icons.refresh));
        await settleIo();
        expect(find.text('Doručeno'), findsNothing);
        expect(find.text('Doručení selhalo'), findsNothing);
        expect(find.text('Dokončeno'), findsNWidgets(2));
        server.cronRuns.clear();
        await tester.tap(find.byIcon(Icons.refresh));
        await settleIo();
        expect(find.text('Úloha ještě neběžela.'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 31));
      });
    }

    for (final (width, error) in [
      (320.0, null),
      (390.0, 503),
      (430.0, 405),
      (1280.0, null),
    ]) {
      testWidgets('stop dialog, dismissal and result at $width', (
        tester,
      ) async {
        makeLive();
        server.cancelError = error;
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: app,
            child: MaterialApp(
              home: Scaffold(
                body: CronSheet(app: app, hob: hob),
              ),
            ),
          ),
        );
        Future<void> io() async {
          for (var i = 0; i < 10; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(const Duration(milliseconds: 60));
          }
        }

        await io();
        await tester.tap(find.text('Vibee poptavky'));
        await io();
        await tester.tap(find.text('Zastavit běh'));
        await io();
        await tester.tap(find.text('Nechat běžet'));
        await io();
        expect(server.cronActions, isEmpty);
        await tester.tap(find.text('Zastavit běh'));
        await io();
        await tester.tap(find.text('Zastavit běh').last);
        await io();
        expect(find.text('Běh zastaven'), findsNothing);
        if (error == 405) {
          expect(
            find.text('Tento server nepodporuje zastavení běhu.'),
            findsOneWidget,
          );
          expect(find.text('Zastavit běh'), findsNothing);
          expect(server.cronActions, isEmpty);
        } else if (error != null) {
          expect(find.text('Ověřit stav'), findsOneWidget);
          server.cronJobs.single.addAll({
            'live_execution': null,
            'last_status': 'ok',
            'latest_execution': {'id': 'first', 'status': 'completed'},
          });
          server.cronRuns['j1'] = [];
          await tester.tap(find.text('Ověřit stav'));
          await io();
          expect(find.text('Běh dokončen'), findsOneWidget);
          expect(server.cronActions, isEmpty);
        } else {
          expect(find.text('Zastavuji…'), findsOneWidget);
          await tester.pump(const Duration(seconds: 1));
          await io();
          expect(find.text('Běh zastaven'), findsOneWidget);
          expect(find.text('Zastaveno'), findsOneWidget);
          expect(server.cronActions, ['cancel j1']);
        }
        if (error != 405) expect(find.text('Spustit teď'), findsOneWidget);
        expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 31));
      });
    }

    for (final unsupported in [false, true]) {
      testWidgets(
        'polling a live run keeps its history on screen and follows the run '
        'to its end (stop unsupported: $unsupported)',
        (tester) async {
          makeLive();
          if (unsupported) server.cancelError = 405;
          await tester.pumpWidget(
            ChangeNotifierProvider.value(
              value: app,
              child: MaterialApp(
                home: Scaffold(
                  body: CronSheet(app: app, hob: hob),
                ),
              ),
            ),
          );
          var skeletons = 0;
          Future<void> io() async {
            for (var i = 0; i < 10; i++) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 20)),
              );
              await tester.pump(const Duration(milliseconds: 60));
              skeletons += find.byType(SkeletonBox).evaluate().length;
            }
          }

          await io();
          await tester.tap(find.text('Vibee poptavky'));
          await io();
          if (unsupported) {
            await tester.tap(find.text('Zastavit běh'));
            await io();
            await tester.tap(find.text('Zastavit běh').last);
            await io();
            expect(
              find.text('Tento server nepodporuje zastavení běhu.'),
              findsOneWidget,
            );
          }

          skeletons = 0;
          await tester.pump(const Duration(seconds: 5));
          await io();
          expect(skeletons, 0);

          server.cronJobs.single.addAll({
            'live_execution': null,
            'last_status': 'ok',
            'latest_execution': {'id': 'first', 'status': 'completed'},
          });
          await tester.pump(const Duration(seconds: 5));
          await io();
          expect(find.text('Běh dokončen'), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 31));
        },
      );
    }

    test('pause, resume, run, history and delete', () async {
      final job = (await app.cronJobs(hob)).single;
      await app.setCronEnabled(job, false);
      expect((await app.cronJobs(hob)).single.paused, isTrue);
      await app.setCronEnabled(job, true);
      expect((await app.cronJobs(hob)).single.paused, isFalse);

      expect(await app.cronRuns(job), isEmpty);
      await app.triggerCron(job);
      final runs = await app.cronRuns(job);
      expect(runs.single.duration, const Duration(seconds: 42));
      expect(runs.single.toolCalls, 3);
      expect(runs.single.failed, isFalse);

      await app.deleteCron(job);
      expect(await app.cronJobs(hob), isEmpty);
      expect(server.cronActions, [
        'pause j1',
        'resume j1',
        'trigger j1',
        'delete j1',
      ]);
    });

    test('a new job is tagged for the Hob like the dashboard does', () async {
      await app.createCron(
        hob,
        name: ' Ranní přehled ',
        schedule: '0 8 * * *',
        prompt: ' Shrň novinky. ',
        repeat: 5,
        continuity: true,
        toChat: true,
      );
      expect(server.cronAdds.single, {
        'action': 'add',
        'name': '[bot:cto] Ranní přehled',
        'schedule': '0 8 * * *',
        'prompt': 'Shrň novinky.',
        'profile': 'cto',
        'repeat': 5,
        'continuity': true,
        'deliver': 'bot-chat',
      });
      final added = (await app.cronJobs(hob)).last;
      expect(added.name, 'Ranní přehled');
      expect(added.deliverHob, 'cto');

      await app.createCron(
        hob,
        name: 'Jednou',
        schedule: '30m',
        prompt: 'Připomeň mi pauzu.',
      );
      expect(server.cronAdds.last.containsKey('repeat'), isFalse);
      expect(server.cronAdds.last.containsKey('deliver'), isFalse);
      expect(server.cronAdds.last.containsKey('continuity'), isFalse);
    });

    testWidgets('the sheet switches a job off and opens its detail', (
      tester,
    ) async {
      server.cronJobs.single.addAll({
        'schedule_display': '0 9 * * *',
        'prompt': 'Shrň nové poptávky.',
      });
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: MaterialApp(
            home: Scaffold(
              body: CronSheet(app: app, hob: hob),
            ),
          ),
        ),
      );
      Future<void> settleIo() async {
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
      }

      await settleIo();
      expect(find.text('Vibee poptavky'), findsOneWidget);
      expect(find.text('Každý den · V čase 09:00'), findsOneWidget);
      expect(find.text('Shrň nové poptávky.'), findsOneWidget);
      expect(find.text('Chat Hobíka CTO'), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await settleIo();
      expect(server.cronJobs.single['state'], 'paused');
      expect(find.text('Pozastaveno'), findsOneWidget);

      await tester.tap(find.text('Vibee poptavky'));
      await settleIo();
      expect(find.text('Spustit teď'), findsOneWidget);
      // The output goes to the Hob's chat, named as the roster names it.
      expect(find.text('Chat Hobíka CTO'), findsOneWidget);
      expect(find.text('Úloha ještě neběžela.'), findsOneWidget);
      expect(find.text('Proběhlo 0 z 10'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      // Idle keep-alive connections time out.
      await tester.pump(const Duration(seconds: 31));
    });

    testWidgets('the editor schedules a daily job at nine', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: app,
          child: MaterialApp(home: CronEditorScreen(hob: hob)),
        ),
      );
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Ranní přehled');
      await tester.enterText(fields.at(1), 'Shrň novinky.');
      await tester.enterText(fields.at(2), '3');
      await tester.tap(find.text('Vytvořit úlohu'));
      for (var i = 0; i < 20 && server.cronAdds.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(server.cronAdds.single['schedule'], '0 9 * * *');
      expect(server.cronAdds.single['repeat'], 3);
      expect(server.cronAdds.single['name'], '[bot:cto] Ranní přehled');
      expect(server.cronAdds.single.containsKey('deliver'), isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 31));
    });
  });
}
