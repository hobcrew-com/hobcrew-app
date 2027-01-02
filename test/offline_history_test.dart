import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/models.dart';
import 'package:hobs/state/offline_history.dart';
import 'package:sqlite3/sqlite3.dart';

import 'gateway_notice_cases.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  const secrets = FlutterSecureStorage();
  OfflineHistory open() =>
      OfflineHistory(secrets: secrets, directory: () async => directory);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('hobs-history-test-');
    FlutterSecureStorage.setMockInitialValues({});
  });

  tearDown(() => directory.delete(recursive: true));

  test('recover projected jobs saved by 1.0.42 but preserve peers', () async {
    const title = 'Cronjob "[bot:posta] Mail" output';
    final history = open();
    await history.saveChat('crew', 'posta', [
      for (final reply in ['Summary', '[SILENT]'])
        ChatMessage(role: ChatRole.user, text: 'Report')
          ..system = const SystemTurn(
            kind: SystemTurnKind.agentMessage,
            summary: title,
          )
          ..reply = reply,
      ChatMessage(role: ChatRole.user, text: 'Private')
        ..system = const SystemTurn(
          kind: SystemTurnKind.agentMessage,
          sender: 'Colleague',
          summary: title,
        ),
    ]);
    for (var pass = 0; pass < 2; pass++) {
      final rows = await history.chat('crew', 'posta');
      expect(rows.map((m) => m.scheduledJob), ['Mail', 'Mail', null]);
      expect(rows.first.system, isNull);
      expect(rows.first.displayedText, 'Summary');
      expect(rows[1].displayedText, 'Report');
      expect(rows.last.system?.sender, 'Colleague');
      await history.saveChat('crew', 'posta', rows);
    }
  });

  test(
    'old gateway bubbles migrate once and retain private reply boundaries',
    () async {
      final history = open();
      await history.saveChat('crew', 'cto', [
        for (final example in gatewayCases) ...[
          ChatMessage(role: ChatRole.user, text: example.raw),
          if (example.kind == SystemTurnKind.processDone)
            GatewayNotice.parse(example.raw)!.message()!,
          ChatMessage(role: ChatRole.assistant, text: 'Reply'),
        ],
        ChatMessage(role: ChatRole.user, text: gatewayCases.first.raw)
          ..authored = true,
      ]);
      for (var pass = 0; pass < 2; pass++) {
        final rows = await history.chat('crew', 'cto');
        expect(
          rows.where((m) => m.system != null).map((m) => m.system!.kind),
          gatewayCases.map((e) => e.kind),
        );
        expect(rows.where((m) => m.role == ChatRole.assistant), hasLength(4));
        expect(rows[rows.length - 2].reply, 'Reply');
        expect(rows.last.system, isNull);
        expect(rows.last.text, gatewayCases.first.raw);
        await history.saveChat('crew', 'cto', rows);
      }
    },
  );

  test('old live cron bubbles reopen as a single scheduled result', () async {
    final history = open();
    await history.saveChat('one', 'posta', [
      ChatMessage(
        role: ChatRole.user,
        text: '[ASYNC DELEGATION COMPLETE — deleg_abcd]\nRole: cron_run  Model: example',
      ),
      ChatMessage(
        role: ChatRole.user,
        text: '[Cronjob "[bot:posta] Mail" output — scheduled job, not the user.]\n\nReport',
      ),
      ChatMessage(role: ChatRole.assistant, text: 'Summary'),
    ]);
    final job = (await history.chat('one', 'posta')).single;
    expect(job.scheduledJob, 'Mail');
    expect(job.text, 'Report');
    expect(job.displayedText, 'Summary');
    expect(job.canQuote, isFalse);
  });

  test('quoted messages link back to the same offline row', () async {
    final original = ChatMessage(
      role: ChatRole.assistant,
      text: 'Earlier answer',
    );
    await open().saveChat('one', 'cto', [
      original,
      ChatMessage(
        role: ChatRole.user,
        text: 'Which one?',
        quote: original.asQuote(),
      ),
    ]);
    final saved = await open().chat('one', 'cto');
    expect(saved.last.quote!.matches(saved.first), isTrue);
    expect(saved.last.quote!.excerpt, 'Earlier answer');
    expect(await open().chat('two', 'cto'), isEmpty);
  });

  test(
    'retains recent text, accounts are isolated, and disk requires the key',
    () async {
      final history = open();
      const sensitive = 'private text that must never appear on disk';
      await history.saveChat('crew-a', 'cto', [
        for (var i = 0; i <= OfflineHistory.messageLimit; i++)
          ChatMessage(role: ChatRole.user, text: '$sensitive $i'),
        ChatMessage(
          role: ChatRole.assistant,
          text: 'unfinished',
          streaming: true,
        ),
        ChatMessage(role: ChatRole.error, text: 'connection error'),
      ]);
      final stored = await open().chat('crew-a', 'cto');
      expect(stored, hasLength(OfflineHistory.messageLimit));
      expect(stored.first.text, '$sensitive 1');
      expect(stored.last.text, '$sensitive ${OfflineHistory.messageLimit}');
      expect(await open().chat('crew-b', 'cto'), isEmpty);

      final file = directory.listSync().whereType<File>().single;
      expect(
        latin1.decode(await file.readAsBytes()),
        isNot(contains(sensitive)),
      );
      final withoutKey = sqlite3.open(file.path, mode: OpenMode.readOnly);
      try {
        expect(
          () => withoutKey.select('SELECT data FROM snapshots'),
          throwsA(isA<SqliteException>()),
        );
      } finally {
        withoutKey.close();
      }

      await history.erase('crew-a');
      expect(await open().chat('crew-a', 'cto'), isEmpty);
      expect(await secrets.readAll(), isEmpty);
      expect(directory.listSync(), isEmpty);
    },
  );

  test(
    'saved run retains both texts and does not absorb a later answer',
    () async {
      final history = open();
      await history.saveChat('', 'cto', [
        ChatMessage(role: ChatRole.user, text: 'Raw')
          ..scheduledJob = 'Daily'
          ..reply = 'Result',
        ChatMessage(role: ChatRole.user, text: 'Second')
          ..scheduledJob = 'Daily',
        ChatMessage(role: ChatRole.assistant, text: 'Separate'),
      ]);
      final rows = await history.chat('', 'cto');
      expect(rows.map((m) => m.displayedText), [
        'Result',
        'Second',
        'Separate',
      ]);
      expect(rows.first.text, 'Raw');
      expect(rows.first.hasOriginal, isTrue);
    },
  );

  test('missing secure key never falls back to plaintext', () async {
    final history = open();
    await history.saveChat('', 'cto', [
      ChatMessage(role: ChatRole.user, text: 'previous account key'),
    ]);
    expect(await open().chat('', 'cto'), hasLength(1));
    FlutterSecureStorage.setMockInitialValues({});
    expect(await open().chat('', 'cto'), isEmpty);

    await open().saveChat('', 'cto', [
      ChatMessage(role: ChatRole.user, text: 'new account key'),
    ]);
    expect((await open().chat('', 'cto')).single.text, 'new account key');
  });
}
