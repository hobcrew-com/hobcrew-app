import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/api/hermes_http.dart';
import 'package:hobs/api/hermes_rpc.dart';
import 'package:hobs/api/models.dart';
import 'package:hobs/l10n/strings.dart';
import 'package:hobs/l10n/strings_cs.dart';
import 'package:hobs/state/chat_controller.dart';
import 'package:hobs/state/chat_voice.dart';
import 'package:hobs/state/voice_call.dart';
import 'package:hobs/state/voice_language.dart';
import 'package:hobs/state/voice_reply_buffer.dart';
import 'package:hobs/state/composer_draft.dart';
import 'package:hobs/ui/chat_composer_frame.dart';
import 'package:hobs/ui/chat_screen.dart';
import 'package:hobs/ui/chat_voice_controls.dart';
import 'package:hobs/ui/format.dart';
import 'package:hobs/ui/placeholders.dart';
import 'package:hobs/ui/theme.dart';
import 'package:hobs/ui/voice_call_screen.dart';
import 'package:provider/provider.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'chat_flow_test.dart' show waitFor;
import 'fake_hermes_server.dart';
import 'fake_voice_engine.dart';

const _preview = String.fromEnvironment('HOB_VOICE_PREVIEW');

void main() {
  testWidgets('message time stays legible when muted in both themes', (
    tester,
  ) async {
    final time = DateTime(2026, 12, 7, 23, 40);
    for (final theme in [HobsTheme.lightTheme(), HobsTheme.darkTheme()]) {
      await tester.pumpWidget(
        MaterialApp(
          themeAnimationDuration: Duration.zero,
          theme: theme,
          home: Scaffold(
            body: MessageActionBar(text: '', time: time),
          ),
        ),
      );
      final timeColor = tester
          .widget<Text>(find.text(clockTime(time)))
          .style!
          .color!;
      final colors = theme.colorScheme;
      final surface = colors.surface.computeLuminance();
      final timeLuminance = timeColor.computeLuminance();
      final bodyText = colors.onSurface.computeLuminance();
      expect(
        (timeLuminance - surface).abs(),
        lessThan((bodyText - surface).abs()),
      );
      final contrast = surface > timeLuminance
          ? (surface + 0.05) / (timeLuminance + 0.05)
          : (timeLuminance + 0.05) / (surface + 0.05);
      expect(contrast, greaterThanOrEqualTo(4.5));
    }
  });

  test('partial and final words only replace the selected part of a draft', () {
    const draft = DictationDraft(
      TextEditingValue(
        text: 'Prosím doplň [údaj], díky.',
        selection: TextSelection(baseOffset: 13, extentOffset: 19),
      ),
    );
    expect(draft.withWords('plán').text, 'Prosím doplň plán, díky.');
    final finalValue = draft.withWords('plán na pátek');
    expect(finalValue.text, 'Prosím doplň plán na pátek, díky.');
    expect(finalValue.selection.baseOffset, 26);
    expect(draft.withWords(''), draft.original);
  });

  test('spoken Markdown keeps link labels and list boundaries', () {
    expect(
      spokenReply(
        '## Zítra\n\n- **První**\n- [Druhý](https://example.com)\n\n```\nsecret\n```',
      ),
      'Zítra\nPrvní\nDruhý',
    );
    expect(
      spokenReply('> **A & B**, ~~původně~~ `file_name`. 2 * 3.'),
      'A & B, původně file_name. 2 * 3.',
    );
    expect(spokenChunks('Ahoj! Druhá věta. Nakonec.', 17), [
      'Ahoj! Druhá věta.',
      'Nakonec.',
    ]);
    expect(spokenChunks('abc🟢def', 4), ['abc', '🟢de', 'f']);
  });

  test('speech skips emoji and preserves nearby words and punctuation', () {
    expect(
      spokenReply(
        '100 se španělsky řekne cien. 😊¿Estás viendo un programa que se llama «100»?',
      ),
      '100 se španělsky řekne cien. ¿Estás viendo un programa que se llama «100»?',
    );
    expect(
      spokenReply('**Ahoj**👩🏽‍💻**světe** 🇨🇿 ❤️! Krok 1️⃣ a číslo 100.'),
      'Ahoj světe! Krok a číslo 100.',
    );
    expect(spokenReply('Symbol © a hodnota #100.'), 'Symbol © a hodnota #100.');
    expect(spokenReply('👋🏽 🇨🇿 ❤️'), isEmpty);
  });

  test('emoji do not hide sentence boundaries in a streamed reply', () {
    final buffer = VoiceReplyBuffer();
    expect(buffer.update(['Hotovo. 😊¿Estás viendo'], complete: false), [
      'Hotovo.',
    ]);
    expect(
      buffer.update([
        'Hotovo. 😊¿Estás viendo la televisión? 👋🏽',
      ], complete: true),
      ['¿Estás viendo la televisión?'],
    );
  });

  test('streamed speech keeps incomplete sentences and links buffered', () {
    final buffer = VoiceReplyBuffer();
    expect(
      buffer.update(['Např. verze 2.5 funguje'], complete: false),
      isEmpty,
    );
    expect(buffer.update(['Např. verze 2.5 funguje. Další'], complete: false), [
      'Např. verze 2.5 funguje.',
    ]);
    expect(
      buffer.update([
        'Např. verze 2.5 funguje. Další [návod](https://ex.',
      ], complete: false),
      isEmpty,
    );
    expect(
      buffer.update([
        'Např. verze 2.5 funguje. Další [návod](https://ex.cz). Končíme',
      ], complete: false),
      ['Další návod.'],
    );
    expect(
      buffer.update([
        'Např. verze 2.5 funguje. Další [návod](https://ex.cz). Končíme',
      ], complete: true),
      ['Končíme'],
    );
    expect(buffer.update(['Případný pozdní přepis.'], complete: true), isEmpty);
  });

  test('streamed speech skips Markdown marks before formatting closes', () {
    final buffer = VoiceReplyBuffer();
    expect(buffer.update(['**První věta. Druhá'], complete: false), [
      'První věta.',
    ]);
    expect(
      buffer.update([
        '**První věta. Druhá** je `hotová`. ~~Třetí',
      ], complete: false),
      ['Druhá je hotová.'],
    );
    expect(
      buffer.update([
        '**První věta. Druhá** je `hotová`. ~~Třetí věta.',
      ], complete: true),
      ['Třetí věta.'],
    );

    final image = VoiceReplyBuffer();
    expect(image.update(['Tady je ![obrázek'], complete: false), isEmpty);
    expect(
      image.update([
        'Tady je ![obrázek](https://example.com/obrazek.png).',
      ], complete: true),
      ['Tady je obrázek.'],
    );
  });

  test(
    'explicit language applies to a single word, with or without quotes',
    () async {
      for (final (source, translation) in [
        ('100 se španělsky řekne cien.', 'cien.'),
        ('100 se řekne španělsky: „cien“.', '„cien“.'),
        ('100 se španělsky píše **cien**.', 'cien.'),
      ]) {
        final plan = await planSpokenPhrases(
          spokenReply('$source 😊 Teď pokračuj česky.'),
          'cs',
          (parts) async {
            expect(parts, hasLength(2));
            expect(parts.last, 'Teď pokračuj česky.');
            return ['cs', 'cs'];
          },
        );
        expect(plan.map((phrase) => phrase.locale), [null, 'es-ES', null]);
        expect(plan[1].text, translation);
        expect(plan.last.text, 'Teď pokračuj česky.');
      }

      final ordinary = await planSpokenPhrases(
        'To se řekne snadno.',
        'cs',
        (parts) async => ['cs'],
      );
      expect(ordinary, [(text: 'To se řekne snadno.', locale: null)]);
    },
  );

  testWidgets('a streamed single word uses the voice named in the sentence', (
    tester,
  ) async {
    final engine = FakeInterruptibleVoiceEngine()..duplexEnabled = true;
    final voice = ChatVoice(engine);
    addTearDown(voice.dispose);
    final buffer = VoiceReplyBuffer();
    expect(
      buffer.update(['100 se španělsky řekne ci'], complete: false),
      isEmpty,
    );
    final chunk = buffer.update([
      '100 se španělsky řekne cien. 😊¿Estás',
    ], complete: false).single;
    final reading = voice.read(
      Object(),
      chunk,
      'cs',
      pauseAfterSpeech: VoiceCall.pauseAfterSpeech,
    );
    await tester.pump();
    expect(engine.spokenPhrases.single, (
      text: '100 se španělsky řekne',
      inputLanguage: 'cs',
      speechLocale: null,
    ));
    engine.playback!.complete();
    await tester.pump();
    expect(engine.spokenPhrases.last, (
      text: 'cien.',
      inputLanguage: 'cs',
      speechLocale: 'es-ES',
    ));
    engine.playback!.complete();
    await tester.pump();
    expect(await reading, isNull);
  });

  testWidgets('a translation changes voice while the microphone keeps Czech', (
    tester,
  ) async {
    final engine = FakeInterruptibleVoiceEngine()..duplexEnabled = true;
    engine.languagesByPhrase['Estoy viendo la televisión.'] = 'es';
    final voice = ChatVoice(engine);
    addTearDown(voice.dispose);
    final reading = voice.read(
      Object(),
      '„Koukám na televizi“ se řekne Estoy viendo la televisión. A teď pokračuj.',
      'cs',
      pauseAfterSpeech: VoiceCall.pauseAfterSpeech,
    );
    await tester.pump();
    expect(engine.spokenPhrases, [
      (
        text: '„Koukám na televizi“ se řekne',
        inputLanguage: 'cs',
        speechLocale: null,
      ),
    ]);
    engine.playback!.complete();
    await tester.pump();
    expect(engine.spokenPhrases.last, (
      text: 'Estoy viendo la televisión.',
      inputLanguage: 'cs',
      speechLocale: 'es-ES',
    ));
    engine.cutIn!();
    engine.capture!.complete();
    await tester.pump();
    expect(await reading, isNull);
    expect(engine.spokenPhrases, hasLength(2));
  });

  test(
    'leaving during the permission prompt prevents late recording',
    () async {
      final engine = FakeVoiceEngine()..permission = Completer<void>();
      final voice = ChatVoice(engine);
      final input = TextEditingController(text: 'Draft');
      final owner = Object();
      final pending = voice.dictate(owner, input, 'cs');
      expect(voice.activity(owner), VoiceActivity.preparing);
      await voice.cancel(Object());
      expect(voice.activity(owner), VoiceActivity.preparing);
      await voice.cancel(owner);
      engine.permission!.complete();
      expect(await pending, isNull);
      expect(engine.recording, isNull);
      expect(input.text, 'Draft');
      expect(voice.busy, isFalse);
      input.dispose();
      voice.dispose();
    },
  );

  test(
    'permission errors preserve the draft and clear the voice state',
    () async {
      final engine = FakeVoiceEngine()..dictationError = VoiceIssue.microphone;
      final voice = ChatVoice(engine);
      final input = TextEditingController(text: 'Draft');
      expect(await voice.dictate(Object(), input, 'en'), VoiceIssue.microphone);
      expect(input.text, 'Draft');
      expect(engine.locale, 'en');
      expect(voice.busy, isFalse);
      input.dispose();
      voice.dispose();
    },
  );

  testWidgets('dictation stops after a pause and keeps the final text', (
    tester,
  ) async {
    const channel = MethodChannel('plugin.csdcorp.com/speech_to_text');
    const codec = StandardMethodCodec();
    final messenger = tester.binding.defaultBinaryMessenger;
    var stops = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'initialize':
          return true;
        case 'listen':
          expectSync(call.arguments['pauseFor'], 3000);
          return true;
        case 'stop':
          stops++;
          return true;
        default:
          throw MissingPluginException(call.method);
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<ByteData?> native(String method, Object value) =>
        messenger.handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(MethodCall(method, value)),
          null,
        );

    Future<ByteData?> words(String text, int type) => native(
      'textRecognition',
      jsonEncode({
        'resultType': type,
        'alternates': [
          {'recognizedWords': text, 'confidence': 1.0},
        ],
      }),
    );

    final voice = ChatVoice.shared;
    final input = TextEditingController(text: 'Prosím');
    addTearDown(input.dispose);
    final owner = Object();
    final levels = <double>[];
    final result = voice.dictate(owner, input, 'cs', onLevel: levels.add);
    await tester.pump();
    await native('notifyStatus', 'listening');
    await native('soundLevelChange', -2.0);
    await native('soundLevelChange', 3.0);
    await native('soundLevelChange', 8.0);
    expect(levels, hasLength(3));
    expect(levels.first, 0);
    expect(levels[1], greaterThan(0));
    expect(levels.last, greaterThan(levels[1]));
    await tester.pump(const Duration(seconds: 2));
    await words('zkontroluj plán', 0);
    await tester.pump(const Duration(seconds: 2));
    expect(stops, 0);
    expect(voice.activity(owner), VoiceActivity.listening);

    await tester.pump(const Duration(seconds: 1));
    expect(stops, 1);
    await native('notifyStatus', 'notListening');
    expect(voice.activity(owner), VoiceActivity.finishing);
    await native('soundLevelChange', 9.0);
    expect(levels, hasLength(3));
    await native('notifyStatus', 'done');
    await words('zkontroluj plán.', 2);
    await tester.pump();
    expect(await result, isNull);
    expect(voice.busy, isFalse);
    expect(input.text, 'Prosím zkontroluj plán.');

    input.clear();
    final call = voice.dictate(
      owner,
      input,
      'cs',
      pauseAfterSpeech: VoiceCall.pauseAfterSpeech,
    );
    await tester.pump();
    await native('notifyStatus', 'listening');
    await tester.pump(const Duration(seconds: 2));
    expect(stops, 1, reason: 'time to start speaking stays at three seconds');
    await words('Zpráva z hovoru', 0);
    await tester.pump(const Duration(milliseconds: 1499));
    expect(stops, 1);
    await tester.pump(const Duration(milliseconds: 1));
    expect(stops, 2, reason: 'the call stops after 1.5 seconds of silence');
    await native('notifyStatus', 'notListening');
    await native('notifyStatus', 'done');
    await words('Zpráva z hovoru.', 2);
    await tester.pump();
    expect(await call, isNull);
    expect(input.text, 'Zpráva z hovoru.');

    final silent = voice.dictate(
      owner,
      input,
      'cs',
      pauseAfterSpeech: VoiceCall.pauseAfterSpeech,
    );
    await tester.pump();
    await native('notifyStatus', 'listening');
    await tester.pump(const Duration(seconds: 3));
    expect(stops, 3);
    await native('notifyStatus', 'notListening');
    await tester.pump(const Duration(milliseconds: 2500));
    expect(await silent, VoiceIssue.noWords);
    expect(voice.busy, isFalse);
    expect(input.text, 'Zpráva z hovoru.');
  });

  testWidgets(
    'device preflight checks permission, voice and output without recording',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final methods = <String>[];
      void mock(String name, Object? Function(MethodCall) handle) {
        final channel = MethodChannel(name);
        messenger.setMockMethodCallHandler(channel, (call) async {
          methods.add(call.method);
          return handle(call);
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }

      var microphoneAllowed = false;
      var speechAllowed = false;
      var voiceInstalled = false;
      var outputStatus = 'muted';
      mock(
        'hobcrew/call_audio',
        (call) => switch (call.method) {
          'microphonePermission' => microphoneAllowed,
          'outputStatus' => outputStatus,
          _ => fail('Unexpected audio method ${call.method}'),
        },
      );
      mock(
        'plugin.csdcorp.com/speech_to_text',
        (call) => switch (call.method) {
          'initialize' || 'has_permission' => speechAllowed,
          _ => fail('Unexpected speech method ${call.method}'),
        },
      );
      mock('flutter_tts', (call) {
        expect(call.arguments, 'cs-CZ');
        return switch (call.method) {
          'isLanguageAvailable' => voiceInstalled,
          'setLanguage' => 1,
          _ => fail('Unexpected reading method ${call.method}'),
        };
      });

      final voice = ChatVoice.device(speech: SpeechToText.withMethodChannel());
      addTearDown(voice.dispose);
      final owner = Object();
      Future<void> check(
        VoiceIssue? expected,
        List<String> expectedMethods,
      ) async {
        methods.clear();
        expect(await voice.prepareCall(owner, 'cs'), expected);
        expect(methods, expectedMethods);
        expect(voice.busy, isFalse);
      }

      await check(VoiceIssue.microphone, ['microphonePermission']);
      microphoneAllowed = true;
      await check(VoiceIssue.microphone, [
        'microphonePermission',
        'initialize',
        'has_permission',
      ]);
      speechAllowed = true;
      await check(VoiceIssue.readingUnavailable, [
        'microphonePermission',
        'initialize',
        'has_permission',
        'isLanguageAvailable',
      ]);
      voiceInstalled = true;
      const completeCheck = [
        'microphonePermission',
        'has_permission',
        'isLanguageAvailable',
        'setLanguage',
        'outputStatus',
      ];
      await check(VoiceIssue.outputMuted, completeCheck);
      outputStatus = 'unavailable';
      await check(VoiceIssue.outputUnavailable, completeCheck);
      outputStatus = 'ready';
      await check(null, completeCheck);
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'a pending device check is exclusive and cannot start a call after leaving',
    (tester) async {
      final check = Completer<void>();
      final engine = FakeVoiceEngine()..preflight = check;
      final voice = ChatVoice(engine);
      final call = VoiceCall(voice, Object());
      final otherCall = VoiceCall(voice, Object());
      addTearDown(() {
        call.dispose();
        otherCall.dispose();
        voice.dispose();
      });
      Future<VoiceIssue?> start(VoiceCall call) => call.start(
        language: 'cs',
        exchange: (_, _, _) => const Stream.empty(),
        keepDraft: (_) {},
        onIssue: (issue) => fail('$issue'),
      );

      final starting = start(call);
      await tester.pump();
      expect(call.active, isFalse);
      expect(voice.busy, isTrue);
      expect(engine.recording, isNull);
      await start(otherCall);
      expect(engine.preflightCalls, 1);
      call.end();
      check.complete();
      await tester.pump();
      expect(await starting, isNull);
      expect(voice.busy, isFalse);
      expect(call.active, isFalse);
      expect(otherCall.active, isFalse);
      expect(engine.recording, isNull);
    },
  );

  testWidgets('call cues play in order and the microphone waits for the beep', (
    tester,
  ) async {
    const cueDuration = Duration(milliseconds: 135);
    final engine = FakeVoiceEngine()..connectedToneDuration = cueDuration;
    final voice = ChatVoice(engine);
    final call = VoiceCall(voice, Object());
    final otherCall = VoiceCall(voice, Object());
    addTearDown(() {
      call.dispose();
      otherCall.dispose();
      voice.dispose();
    });
    Future<VoiceIssue?> start(VoiceCall call) => call.start(
      language: 'cs',
      exchange: (_, _, _) => fail('Dialing must not send a message'),
      keepDraft: (_) {},
      onIssue: (issue) => fail('$issue'),
    );

    final starting = start(call);
    await tester.pump();
    expect(call.stage, VoiceCallStage.dialing);
    expect(voice.busy, isTrue);
    expect(engine.audioEvents, ['dialing']);
    await start(otherCall);
    expect(otherCall.active, isFalse);
    await tester.pump(const Duration(milliseconds: 999));
    expect(engine.recording, isNull);
    call.hangUp();
    await tester.pump();
    expect(await starting, isNull);
    expect(voice.busy, isFalse);
    await tester.pump(const Duration(seconds: 3));
    expect(call.active, isFalse);
    expect(engine.recording, isNull);
    expect(engine.audioEvents, ['dialing', 'stop tone', 'hangup']);

    final reconnecting = start(call);
    await tester.pump();
    for (
      var step = 0;
      step < 30 && !engine.audioEvents.contains('connected');
      step++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(engine.audioEvents.skip(3), ['dialing', 'stop tone', 'connected']);
    expect(engine.recording, isNull);
    await tester.pump(cueDuration);
    await reconnecting;
    expect(engine.audioEvents.skip(3), [
      'dialing',
      'stop tone',
      'connected',
      'stop tone',
      'listening',
    ]);
    call.hangUp();
    await tester.pump();
    expect(engine.audioEvents.skip(8), ['stop listening', 'hangup']);
  });

  testWidgets(
    'mobile composer is visible while history loads and opens the keyboard on tap',
    (tester) async {
      final http = HermesHttp(baseUrl: Uri.parse('https://localhost'));
      final rpc = HermesRpc(http);
      final chat = ChatController(
        rpc: rpc,
        hob: Hob(name: 'cto', displayName: 'CTO'),
        roster: () => const [],
      );
      final draft = ComposerDraft(null);
      final voice = ChatVoice(FakeVoiceEngine());
      addTearDown(() async {
        chat.dispose();
        draft.dispose();
        voice.dispose();
        await rpc.dispose();
        http.close();
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: chat),
            ChangeNotifierProvider.value(value: draft),
            ChangeNotifierProvider.value(value: voice),
          ],
          child: const MaterialApp(home: ChatView()),
        ),
      );
      await tester.pump();
      expect(find.byType(ChatSkeleton), findsOneWidget);
      final composer = find.byType(TextField).hitTestable();
      expect(composer, findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(tester.widget<TextField>(composer).focusNode!.hasFocus, isFalse);
      await tester.tap(composer);
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      tester.testTextInput.enterText('Můj rozepsaný dotaz');
      await tester.pump();
      expect(find.text('Můj rozepsaný dotaz'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.arrow_upward),
            )
            .onPressed,
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('a pending approval releases the interruption microphone', (
    tester,
  ) async {
    final engine = FakeInterruptibleVoiceEngine()..duplexEnabled = true;
    final voice = ChatVoice(engine);
    final call = VoiceCall(voice, Object());
    final prompts = ValueNotifier(false);
    final reply = StreamController<String>.broadcast();
    final sent = <String>[];
    addTearDown(() {
      call.dispose();
      prompts.dispose();
      voice.dispose();
      unawaited(reply.close());
    });

    call.start(
      language: 'cs',
      prompts: prompts,
      awaitingInput: () => prompts.value,
      exchange: (words, _, submitted) {
        sent.add(words);
        submitted();
        return reply.stream.map((text) => (text: text, speakerId: null));
      },
      keepDraft: (_) {},
      onIssue: (issue) => fail('$issue'),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    engine.words('Začni číst.');
    final recording = engine.recording!;
    recording.complete();
    await tester.pump();
    reply.add('První věta.');
    await tester.pump();
    expect(call.canInterruptReading, isTrue);
    engine.playbackLevel!(0.7);
    expect(call.playbackLevel.value, 0.7);
    engine.cutInLevel!(0.8);
    expect(call.microphoneLevel.value, 0);
    engine.cutIn!();
    await tester.pump();
    expect(call.stage, VoiceCallStage.listening);
    expect(call.playbackLevel.value, 0);
    engine.playbackLevel!(1);
    expect(call.playbackLevel.value, 0);
    engine.cutInLevel!(0.65);
    expect(call.microphoneLevel.value, 0.65);
    engine.recognizePartial!('Předběžný přepis.');
    expect(call.pendingTranscript.value, 'Předběžný přepis.');

    prompts.value = true;
    final lateWords = engine.recognize!;
    lateWords('Povolit');
    engine.cutInLevel!(0.9);
    await tester.pump();
    expect(call.microphoneLevel.value, 0);
    expect(engine.capture!.isCompleted, isTrue);
    expect(call.stage, VoiceCallStage.waiting);
    expect(call.canInterruptReading, isFalse);
    expect(call.pendingTranscript.value, isEmpty);
    expect(engine.recording, same(recording));
    expect(sent, ['Začni číst.']);
    call.end();
    await tester.pump();
  });

  testWidgets(
    'muting preserves the draft and unmuting allows an immediate cut-in',
    (tester) async {
      final engine = FakeInterruptibleVoiceEngine()..duplexEnabled = true;
      final voice = ChatVoice(engine);
      final call = VoiceCall(voice, Object());
      final replies = StreamController<VoiceReplyChunk>();
      final sent = <String>[];
      final saved = <String>[];
      addTearDown(() {
        call.dispose();
        voice.dispose();
        unawaited(replies.close());
      });
      unawaited(
        call.start(
          language: 'cs',
          exchange: (words, _, submitted) {
            sent.add(words);
            submitted();
            return sent.length == 1 ? replies.stream : const Stream.empty();
          },
          keepDraft: saved.add,
          onIssue: (issue) => fail('$issue'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      engine.words('Rozepsaný text');
      final firstRecording = engine.recording!;
      call.toggleMicrophone();
      await tester.pump();
      expect(firstRecording.isCompleted, isTrue);
      expect(call.microphoneMuted, isTrue);
      expect(call.stage, VoiceCallStage.paused);
      expect(saved, ['Rozepsaný text']);
      expect(sent, isEmpty);
      expect(call.pendingTranscript.value, isEmpty);

      call.toggleMicrophone();
      await tester.pump();
      expect(engine.recording, isNot(same(firstRecording)));
      engine.words('Přečti mi odpověď');
      engine.recording!.complete();
      await tester.pump();
      replies.add((text: 'První věta.', speakerId: null));
      await tester.pump();
      final playback = engine.playback!;
      final lateWords = engine.recognizePartial!;
      expect(engine.lastCaptureInput, isTrue);
      expect(call.canInterruptReading, isTrue);
      call.toggleMicrophone();
      lateWords('Tento výsledek má být ignorovaný');
      await tester.pump();

      expect(engine.mutedInputs, 1);
      expect(engine.cutIn, isNull);
      expect(playback.isCompleted, isFalse);
      expect(call.canInterruptReading, isFalse);
      expect(call.pendingTranscript.value, isEmpty);
      playback.complete();
      replies.add((text: 'Druhá věta.', speakerId: null));
      await tester.pump();
      expect(engine.lastCaptureInput, isFalse);
      expect(engine.spoken, 'Druhá věta.');
      expect(call.microphoneMuted, isTrue);
      expect(sent, ['Přečti mi odpověď']);

      final mutedPlayback = engine.playback!;
      call.toggleMicrophone();
      await tester.pump();
      expect(call.canInterruptReading, isTrue);
      expect(call.stage, VoiceCallStage.speaking);
      expect(engine.playback, same(mutedPlayback));
      expect(mutedPlayback.isCompleted, isFalse);
      call.toggleMicrophone();
      call.toggleMicrophone();
      expect(engine.playback, same(mutedPlayback));
      expect(mutedPlayback.isCompleted, isFalse);
      expect(call.canInterruptReading, isTrue);
      engine.recognizePartial!('Příliš brzy');
      expect(call.pendingTranscript.value, isEmpty);

      engine.cutIn!();
      engine.recognizePartial!('Počkej');
      expect(mutedPlayback.isCompleted, isTrue);
      expect(call.stage, VoiceCallStage.listening);
      expect(call.pendingTranscript.value, 'Počkej');
      engine.recognize!('Počkej, mám otázku.');
      engine.capture!.complete();
      await tester.pump();
      expect(call.pendingTranscript.value, 'Počkej, mám otázku.');
      unawaited(replies.close());
      await tester.pump();
      expect(sent, ['Přečti mi odpověď', 'Počkej, mám otázku.']);

      call.end();
      await tester.pump();
    },
  );

  testWidgets('call buttons align with enlarged text in a mirrored layout', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 380);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final engine = FakeVoiceEngine();
    final voice = ChatVoice(engine);
    final call = VoiceCall(voice, Object());
    const strings = StringsCs();
    addTearDown(call.dispose);
    addTearDown(voice.dispose);

    call.start(
      language: 'cs',
      exchange: (_, _, _) => const Stream.empty(),
      keepDraft: (_) {},
      onIssue: (issue) => fail('$issue'),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: voice,
        child: MaterialApp(
          localizationsDelegates: const [
            Strings.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: Strings.supportedLocales,
          locale: const Locale('cs'),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Center(
                child: SizedBox(
                  width: 320,
                  child: ListenableBuilder(
                    listenable: call,
                    builder: (_, _) => VoiceCallPanel(
                      call: call,
                      hobName: 'CTO',
                      hobAvatar: (size) => SizedBox.square(dimension: size),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 3));
    final end = find.widgetWithText(FilledButton, strings.voiceCallHangUp);
    final resume = find.widgetWithText(
      FilledButton,
      strings.voiceCallEnableMicrophone,
    );
    final location = tester.getCenter(end);
    expect(resume, findsNothing);
    engine.recording!.complete();
    await tester.pump();

    expect(tester.getCenter(end), location);
    expect(tester.getCenter(resume).dy, location.dy);
    expect(tester.getRect(end).right, lessThan(tester.getRect(resume).left));
    expect(end.hitTestable(), findsOneWidget);
    expect(resume.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(end);
    await tester.pump();
  });

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
  ]) {
    testWidgets(
      'a ${platform.name} call sends, reads, interrupts and listens again',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(
          platform == TargetPlatform.macOS
              ? 680
              : (_preview.isEmpty ? 320 : 390),
          740,
        );
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        const s = StringsCs();
        final engine = FakeInterruptibleVoiceEngine();
        final voice = ChatVoice(engine);
        final draft = ComposerDraft(null);
        final before = HttpOverrides.current;
        HttpOverrides.global = null;
        final server = FakeHermesServer()
          ..history = [
            {
              'role': 'user',
              'text': 'Pomůžeš mi s plánem týdne?',
              'timestamp': 1796342400,
            },
            {
              'role': 'assistant',
              'text': 'Jasně. Který den tě zajímá?',
              'timestamp': 1796342460,
            },
          ]
          ..replyText =
              'V pátek v **10:00** máme kontrolu návrhu. 😊V **15:00** pošli podklady týmu.';
        final boundary = GlobalKey();
        final navigator = GlobalKey<NavigatorState>();
        final originalSize = tester.view.physicalSize;
        late HermesHttp http;
        late HermesRpc rpc;
        late ChatController chat;
        await tester.runAsync(() async {
          await server.start();
          http = HermesHttp(baseUrl: server.baseUrl);
          await http.postJson('/auth/password-login', {
            'provider': 'basic',
            'username': 'u',
            'password': 'p',
            'next': '',
          });
          rpc = HermesRpc(http);
          await rpc.connect();
          final response = await rpc.request('profiles.list', {
            'include_sessions': true,
          }) as Map;
          final hob = Hob.fromJson((response['profiles'] as List).first);
          chat = ChatController(rpc: rpc, hob: hob, roster: () => [hob]);
          await chat.start();
          if (_preview.isNotEmpty) {
            for (final (family, path) in [
              ('Geist', 'assets/fonts/Geist-Variable.ttf'),
              ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
            ]) {
              await (FontLoader(family)..addFont(rootBundle.load(path))).load();
            }
          }
        });
        addTearDown(() async {
          chat.dispose();
          draft.dispose();
          voice.dispose();
          await rpc.dispose();
          http.close();
          await server.stop();
          HttpOverrides.global = before;
        });
        Future<void> capture(String state) async {
          if (_preview.isEmpty) return;
          await tester.runAsync(() async {
            final render =
                boundary.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await render.toImage(pixelRatio: 2);
            final data = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            await File('$_preview/$state.png')
                .writeAsBytes(data.buffer.asUint8List());
            image.dispose();
          });
        }

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: chat),
              ChangeNotifierProvider.value(value: draft),
              ChangeNotifierProvider.value(value: voice),
            ],
            child: RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                navigatorKey: navigator,
                theme: _preview.isEmpty
                    ? HobsTheme.lightTheme()
                    : HobsTheme.darkTheme(),
                debugShowCheckedModeBanner: false,
                localizationsDelegates: const [
                  Strings.delegate,
                  ...GlobalMaterialLocalizations.delegates,
                ],
                supportedLocales: Strings.supportedLocales,
                locale: const Locale('cs'),
                home: const Scaffold(body: SizedBox()),
              ),
            ),
          ),
        );
        Future<void> openChat({bool rtl = false}) async {
          unawaited(
            navigator.currentState!.push<void>(
              MaterialPageRoute(
                builder: (context) {
                  final chat = Theme(
                    data: Theme.of(context)
                        .copyWith(platform: defaultTargetPlatform),
                    child: const ChatView(),
                  );
                  return rtl
                      ? Directionality(
                          textDirection: TextDirection.rtl,
                          child: chat,
                        )
                      : chat;
                },
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        void expectAlignedComposer(IconData voiceIcon) {
          final center = tester.getCenter(find.byType(TextField)).dy;
          for (final icon in [
            Icons.add_circle_outline,
            voiceIcon,
            Icons.arrow_upward,
          ]) {
            expect(
              tester.getCenter(find.byIcon(icon)).dy,
              closeTo(center, 0.5),
            );
          }
        }

        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        tester.view.physicalSize = const Size(900, 740);
        await openChat();
        expectAlignedComposer(Icons.call_outlined);
        final composer = tester.getRect(find.byType(ChatComposerFrame));
        expect(composer.width, 640);
        expect(composer.center.dx, 450);
        final log = tester.getRect(find.byType(ListView));
        expect(log.width, 680);
        expect(log.left + 20, composer.left);
        expect(log.right - 20, composer.right);
        expect(find.byIcon(Icons.mic_none_rounded), findsNothing);
        final hint = find.text(s.messageHint);
        expect(
          tester.getCenter(hint).dy,
          closeTo(tester.getCenter(find.byType(TextField)).dy, 1),
        );
        await capture('desktop-composer');
        await tester.enterText(
          find.byType(TextField),
          'První řádek\nDruhý řádek\nTřetí řádek',
        );
        await tester.pump();
        expectAlignedComposer(Icons.call_outlined);
        expect(find.byIcon(Icons.mic_none_rounded), findsNothing);
        navigator.currentState!.pop();
        await tester.pumpAndSettle();
        await openChat(rtl: true);
        expectAlignedComposer(Icons.call_outlined);
        expect(find.byIcon(Icons.mic_none_rounded), findsNothing);
        expect(
          tester.getCenter(find.byIcon(Icons.add_circle_outline)).dx,
          greaterThan(tester.getCenter(find.byIcon(Icons.arrow_upward)).dx),
        );
        navigator.currentState!.pop();
        await tester.pumpAndSettle();

        debugDefaultTargetPlatformOverride = platform;
        tester.view.physicalSize = originalSize;
        await openChat();
        expectAlignedComposer(Icons.call_outlined);
        final call = find.byTooltip(s.voiceCallStart);
        final input = find.byType(TextField);
        Finder pendingText(String text) => find.descendant(
          of: find.byType(VoiceTranscriptRow),
          matching: find.text(text),
        );
        final send = find.byTooltip(s.send);
        Iterable<Map> messages() =>
            server.calls.where((entry) => entry['method'] == 'prompt.submit');
        Future<void> pumpUntil(bool Function() condition) async {
          for (var attempt = 0; attempt < 120 && !condition(); attempt++) {
            await tester.pump();
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 15)),
            );
          }
          expect(condition(), isTrue);
          await tester.pump();
        }

        await tester.enterText(input, 'Psaná zpráva');
        await tester.tap(send);
        await tester.runAsync(
          () => waitFor(() => messages().length == 1 && !chat.busy),
        );
        await tester.pumpAndSettle();
        expect((messages().first['params'] as Map)['text'], 'Psaná zpráva');
        expect(engine.playback, isNull);
        expect(find.text('Přečíst nahlas'), findsNothing);
        final readButtons = find.byTooltip(s.voiceReadMessage).hitTestable();
        expect(readButtons, findsAtLeastNWidgets(2));
        expect(
          find.descendant(
            of: readButtons.first,
            matching: find.byIcon(Icons.volume_up_outlined),
          ),
          findsOneWidget,
        );
        final actions = find.ancestor(
          of: readButtons.first,
          matching: find.byType(MessageActionBar),
        );
        final actionButtons = tester.widgetList<IconButton>(
          find.descendant(of: actions, matching: find.byType(IconButton)),
        );
        expect(actionButtons, hasLength(3));
        for (final button in actionButtons) {
          final style = button.style!;
          for (final states in [
            <WidgetState>{},
            {WidgetState.hovered},
            {WidgetState.pressed},
            {WidgetState.focused},
            {WidgetState.selected},
            {WidgetState.disabled},
          ]) {
            expect(style.backgroundColor!.resolve(states), Colors.transparent);
            expect(style.overlayColor!.resolve(states), Colors.transparent);
          }
          expect(style.side!.resolve({WidgetState.focused})!.width, 1);
        }
        final copy = find.descendant(
          of: actions,
          matching: find.byTooltip(s.copy),
        );
        final timestamp = tester.widget<MessageActionBar>(actions).time!;
        final time = find.descendant(
          of: actions,
          matching: find.text(clockTime(timestamp)),
        );
        final readRect = tester.getRect(readButtons.first);
        final copyRect = tester.getRect(copy);
        expect(readRect.size, const Size(48, 48));
        expect(copyRect.size, const Size(48, 48));
        expect(copyRect.center.dy, readRect.center.dy);
        expect(copyRect.left, readRect.right);
        final quoteRect = tester.getRect(
          find.descendant(
            of: actions,
            matching: find.byTooltip(s.quoteMessage),
          ),
        );
        expect(quoteRect.size, const Size(48, 48));
        expect(quoteRect.left, copyRect.right);
        expect(tester.getRect(time).left, quoteRect.right + 6);
        final actionColors = Theme.of(tester.element(actions)).colorScheme;
        final background = find.descendant(
          of: actions,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration ==
                    BoxDecoration(
                      color: actionColors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: actionColors.outlineVariant),
                    ),
          ),
        );
        expect(actionColors.surfaceContainerLow, isNot(actionColors.surface));
        expect(
          tester.getRect(background),
          Rect.fromLTRB(
            readRect.left,
            readRect.top + 8,
            quoteRect.right,
            quoteRect.bottom - 8,
          ),
        );
        await capture('message-actions-${platform.name}');
        final messenger = tester.binding.defaultBinaryMessenger;
        Object? copiedText;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'];
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        await tester.tap(copy);
        await tester.pump();
        final copied = find.descendant(
          of: actions,
          matching: find.byTooltip(s.copied),
        );
        expect(copied, findsOneWidget);
        expect(tester.getRect(copied), copyRect);
        expect(copiedText, server.replyText);
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(copy, findsOneWidget);
        await tester.tap(readButtons.first);
        await tester.pump();
        expect(
          engine.spoken,
          startsWith('V pátek v 10:00 máme kontrolu návrhu.'),
        );
        expect(engine.spoken, isNot(contains('😊')));
        expect(engine.recording, isNull);
        final manualReading = engine.playback!;
        final stopReading = find.byTooltip(s.voiceStopReading);
        expect(
          find.descendant(
            of: stopReading,
            matching: find.byIcon(Icons.stop_rounded),
          ),
          findsOneWidget,
        );
        await tester.tap(stopReading);
        await tester.pump();
        expect(manualReading.isCompleted, isTrue);

        final replyStart = server.replyStartHold = Completer<void>();
        final streamHold = server.replyStreamHold = Completer<void>();
        addTearDown(() {
          if (!replyStart.isCompleted) replyStart.complete();
          if (!streamHold.isCompleted) streamHold.complete();
        });
        server.replyParts = [
          '**V pátek v 10:00 máme kontrolu návrhu. 😊',
          'V **15:00** pošli podklady 📎',
        ];
        await tester.enterText(input, 'Rozepsaná zpráva');
        final preflight = engine.preflight = Completer<void>();
        engine.preflightError = VoiceIssue.outputMuted;
        final surface = find.byKey(const ValueKey('voice-call-surface'));
        await tester.tap(call);
        await tester.pump();
        expect(engine.recording, isNull);
        expect(surface, findsNothing);
        expect(
          tester
              .widget<IconButton>(
                find.widgetWithIcon(IconButton, Icons.call_outlined),
              )
              .onPressed,
          isNull,
        );
        preflight.complete();
        await tester.pumpAndSettle();
        expect(find.text(s.voiceCallOutputMuted), findsOneWidget);
        expect(surface, findsNothing);
        expect(messages(), hasLength(1));

        engine.preflightError = null;
        await tester.tap(find.widgetWithText(FilledButton, s.tryAgain));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text(s.voiceCallDialing), findsOneWidget);
        final dialingMute = find.widgetWithText(FilledButton, s.voiceCallMute);
        expect(tester.widget<FilledButton>(dialingMute).onPressed, isNull);
        expect(engine.recording, isNull);
        final dialingHangUp = tester.getRect(
          find.widgetWithText(FilledButton, s.voiceCallHangUp),
        );
        await tester.pumpAndSettle();
        expect(find.text(s.voiceCallDialing), findsNothing);
        expect(
          tester.getRect(find.widgetWithText(FilledButton, s.voiceCallHangUp)),
          dialingHangUp,
        );
        expect(engine.locale, 'cs');
        expect(engine.pauseAfterSpeech, VoiceCall.pauseAfterSpeech);
        expect(
          find.descendant(
            of: surface,
            matching: find.byIcon(Icons.volume_up_outlined),
          ),
          findsNothing,
        );
        void expectPanelPlacement(Size viewport) {
          expect(tester.getSize(surface).width, viewport.width);
          expect(tester.getSize(surface).height, lessThan(150));
          expect(tester.getRect(surface).bottom, viewport.height);
        }

        expectPanelPlacement(originalSize);
        expect(find.byType(BackdropFilter), findsNothing);
        expect(input, findsNothing);
        expect(find.text('Psaná zpráva').hitTestable(), findsOneWidget);
        Finder inDialog(Finder matching) =>
            find.descendant(of: surface, matching: matching);
        Finder dialogText(String text) => inDialog(find.text(text));
        final endControl = find.widgetWithText(FilledButton, s.voiceCallHangUp);
        final wave = find.byKey(const ValueKey('voice-call-wave'));
        final userRing = find.byKey(const ValueKey('voice-call-user-ring'));
        final hobRing = find.byKey(const ValueKey('voice-call-hob-ring'));
        final waitingArc = find.byKey(const ValueKey('voice-call-waiting-arc'));
        expect(
          inDialog(find.byIcon(Icons.chat_bubble_outline_rounded)),
          findsNothing,
        );

        expect(dialogText(chat.hob.displayName), findsOneWidget);
        expect(dialogText(s.you), findsNothing);
        final speakerNameCenter = tester.getCenter(
          dialogText(chat.hob.displayName),
        );
        expect(dialogText(s.voiceCallListening).hitTestable(), findsOneWidget);
        expect(inDialog(find.byType(VoiceTranscriptRow)), findsNothing);
        expect(userRing, findsNothing);
        expect(hobRing, findsNothing);
        void expectWaveInPanel() {
          final waveBounds = tester.getRect(wave);
          final panelBounds = tester.getRect(surface);
          expect(waveBounds.left, greaterThan(panelBounds.left + 20));
          expect(waveBounds.right, lessThanOrEqualTo(panelBounds.right - 20));
          expect(waveBounds.width, greaterThan(100));
          expect(
            waveBounds.bottom,
            lessThanOrEqualTo(tester.getRect(endControl).top),
          );
        }

        expectWaveInPanel();
        expect(tester.getSize(endControl).height, greaterThanOrEqualTo(48));
        final endTrailingX = tester.getCenter(endControl).dx;
        tester.view.physicalSize = Size(originalSize.width, 380);
        await tester.pump();
        expectPanelPlacement(tester.view.physicalSize);
        expect(endControl.hitTestable(), findsOneWidget);
        expectWaveInPanel();
        expect(tester.getSize(endControl).height, greaterThanOrEqualTo(48));
        expect(tester.getCenter(endControl).dx, endTrailingX);
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = originalSize;
        await tester.pump();
        final waveformPaint = find.descendant(
          of: wave,
          matching: find.byType(CustomPaint),
        );
        expect(waveformPaint, isNot(paints..line()));
        engine.level!(0.06);
        await tester.pump();
        expect(dialogText(chat.hob.displayName), findsOneWidget);
        expect(dialogText(s.you), findsNothing);
        expect(waveformPaint, isNot(paints..line()));
        engine.level!(0.75);
        await tester.pump(const Duration(milliseconds: 280));
        expect(dialogText(chat.hob.displayName), findsOneWidget);
        expect(dialogText(s.you), findsNothing);
        engine.level!(0.75);
        await tester.pump(const Duration(milliseconds: 60));
        engine.level!(0.75);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(waveformPaint, paints..line(color: HobsTheme.dark.primary));
        expect(userRing, findsOneWidget);
        expect(dialogText(s.you), findsOneWidget);
        expect(dialogText(chat.hob.displayName), findsNothing);
        await tester.pump(const Duration(milliseconds: 180));
        await tester.pump(const Duration(milliseconds: 170));
        expect(dialogText(s.you), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 470));
        expect(waveformPaint, isNot(paints..line()));
        expect(userRing, findsNothing);
        expect(dialogText(chat.hob.displayName), findsOneWidget);
        expect(dialogText(s.you), findsNothing);
        final waveBeforeReply = tester.getRect(wave);
        final endBeforeReply = tester.getRect(endControl);
        const firstPrompt = 'Připomeň mi, co máme v pátek.';
        engine.words(firstPrompt);
        await tester.pump();
        expect(dialogText(firstPrompt), findsNothing);
        expect(pendingText(firstPrompt), findsOneWidget);
        final chatList = find.byWidgetPredicate(
          (widget) => widget is ListView && widget.reverse,
        );
        final history = tester.widget<ListView>(chatList).controller!;
        engine.words(List.filled(125, 'Připomeň mi plán na pátek.').join(' '));
        await tester.pump();
        expect(history.position.maxScrollExtent, greaterThan(200));
        history.jumpTo(history.position.maxScrollExtent);
        await tester.pump();
        expect(history.offset, greaterThan(200));

        engine.words(firstPrompt);
        await tester.pump();
        await tester.pump();
        expect(history.offset, 0);
        expect(find.bySemanticsLabel(s.voiceCallListening), findsOneWidget);
        expect(pendingText(firstPrompt), findsOneWidget);
        expect(pendingText(firstPrompt).hitTestable(), findsOneWidget);
        expect(input.hitTestable(), findsNothing);
        expect(messages(), hasLength(1));
        final draftBounds = tester.getRect(pendingText(firstPrompt));
        await capture('dictation');

        final recording = engine.recording!;
        recording.complete();
        await pumpUntil(() => messages().length == 2);
        expect(messages(), hasLength(2));
        expect(pendingText(firstPrompt), findsNothing);
        expect(find.text(firstPrompt), findsOneWidget);
        expect(tester.getRect(find.text(firstPrompt)), draftBounds);
        expect(history.offset, 0);
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.getRect(find.text(firstPrompt)), draftBounds);
        expect(waitingArc, findsOneWidget);
        final orbit = find.descendant(
          of: waitingArc,
          matching: find.byType(RotationTransition),
        );
        double turns() => tester.widget<RotationTransition>(orbit).turns.value;
        await tester.pump();
        final initialTurn = turns();
        await tester.pump(const Duration(milliseconds: 155));
        expect((turns() - initialTurn) % 1, closeTo(.25, .02));
        expect(dialogText(chat.hob.displayName), findsOneWidget);
        expect(dialogText(s.you), findsNothing);
        expect(
          tester.getCenter(dialogText(chat.hob.displayName)),
          speakerNameCenter,
        );
        expect(userRing, findsNothing);
        expect(hobRing, findsNothing);
        expect(waveformPaint, isNot(paints..line()));
        server.replyStartHold = null;
        replyStart.complete();
        await pumpUntil(() => !identical(engine.playback, manualReading));
        expect(
          (messages().last['params'] as Map)['text'],
          'Připomeň mi, co máme v pátek.',
        );
        expect(engine.spoken, 'V pátek v 10:00 máme kontrolu návrhu.');
        expect(
          chat.busy,
          isTrue,
          reason: 'speech starts before the reply completes',
        );
        expect(engine.recording, same(recording));
        expect(find.bySemanticsLabel(s.voiceCallSpeaking), findsOneWidget);
        expect(dialogText(s.voiceCallSpeaking).hitTestable(), findsOneWidget);
        expect(hobRing, findsOneWidget);
        expect(dialogText(chat.hob.displayName), findsOneWidget);
        expect(dialogText(s.you), findsNothing);
        expect(userRing, findsNothing);
        expect(waitingArc, findsNothing);
        expect(tester.getRect(wave), waveBeforeReply);
        expect(tester.getRect(endControl), endBeforeReply);
        await capture('reading');

        final readingWhileMuting = engine.playback!;
        await tester.tap(find.widgetWithText(FilledButton, s.voiceCallMute));
        await tester.pump();
        final enableMic = find.widgetWithText(
          FilledButton,
          s.voiceCallEnableMicrophone,
        );
        expect(enableMic, findsOneWidget);
        expect(inDialog(find.byTooltip(s.voiceCallMicOff)), findsOneWidget);
        expect(engine.playback, same(readingWhileMuting));
        expect(readingWhileMuting.isCompleted, isFalse);
        await tester.tap(enableMic);
        await tester.pump();

        final firstPlayback = engine.playback!;
        firstPlayback.complete();
        await tester.pump();
        await pumpUntil(() => waitingArc.evaluate().isNotEmpty);
        expect(find.bySemanticsLabel(s.voiceCallWaiting), findsOneWidget);
        expect(engine.recording, same(recording));

        streamHold.complete();
        await pumpUntil(() => !identical(engine.playback, firstPlayback));
        expect(chat.busy, isFalse);
        expect(engine.spoken, 'V 15:00 pošli podklady týmu.');
        expect(engine.recording, same(recording));
        engine.playback!.complete();
        await pumpUntil(() => !identical(engine.recording, recording));
        expect(find.bySemanticsLabel(s.voiceCallListening), findsOneWidget);
        expect(pendingText(firstPrompt), findsNothing);
        final endBeforePause = tester.getCenter(endControl);
        final resumeControl = find.widgetWithText(
          FilledButton,
          s.voiceCallEnableMicrophone,
        );
        expect(resumeControl, findsNothing);

        engine.recording!.complete();
        await pumpUntil(
          () => find.bySemanticsLabel(s.voiceCallPaused).evaluate().isNotEmpty,
        );
        expect(messages(), hasLength(2));
        void expectAlignedCallButtons(Offset expectedEnd) {
          expect(tester.getCenter(endControl), expectedEnd);
          expect(tester.getCenter(resumeControl).dy, expectedEnd.dy);
          expect(
            tester.getRect(resumeControl).right,
            lessThan(tester.getRect(endControl).left),
          );
        }

        expectAlignedCallButtons(endBeforePause);
        await capture('paused');
        tester.view.physicalSize = Size(originalSize.width, 380);
        await tester.pump();
        final endWhilePaused = tester.getCenter(endControl);
        expect(endWhilePaused.dx, endTrailingX);
        expectAlignedCallButtons(endWhilePaused);
        expect(resumeControl.hitTestable(), findsOneWidget);
        expect(endControl.hitTestable(), findsOneWidget);
        await tester.tap(resumeControl);
        await tester.pump();
        expect(tester.getCenter(endControl), endWhilePaused);
        expect(resumeControl, findsNothing);
        tester.view.physicalSize = originalSize;
        await tester.pump();
        expect(pendingText(firstPrompt), findsNothing);
        engine.words('Další zpráva');
        await tester.pump();
        await tester.tap(find.widgetWithText(FilledButton, s.voiceCallHangUp));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(input).controller!.text,
          'Rozepsaná zpráva\nDalší zpráva',
        );
        await capture('draft');
        expect(messages(), hasLength(2));
        expect(voice.busy, isFalse);

        await tester.tap(call);
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
        final beforeBack = engine.recording!;
        engine.words('Ještě mluvím');
        await tester.binding.handlePopRoute();
        await tester.idle();
        expect(beforeBack.isCompleted, isTrue);
        expect(voice.busy, isFalse);
        // A final result delivered during the outgoing route animation is ignored.
        engine.words('Výsledek z opuštěného chatu');
        await tester.pumpAndSettle();
        expect(engine.cancelledRecordings, 2);
        expect(messages(), hasLength(2));

        expect(find.byTooltip(s.voiceCallStart), findsOneWidget);
        final waitingHold = server.replyStreamHold = Completer<void>();
        server.replyParts = ['Ještě čekám na celou větu', ' Další část'];
        final previousPlayback = engine.playback;
        await tester.tap(call);
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
        final waitingRecording = engine.recording!;
        engine.words('Zpráva před návratem');
        waitingRecording.complete();
        await pumpUntil(() => messages().length == 3 && chat.busy);
        expect(find.bySemanticsLabel(s.voiceCallWaiting), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.idle();
        waitingHold.complete();
        await pumpUntil(() => !chat.busy);
        expect(engine.playback, same(previousPlayback));
        expect(engine.recording, same(waitingRecording));
        expect(voice.busy, isFalse);
        await tester.pumpAndSettle();

        final speakingHold = server.replyStreamHold = Completer<void>();
        server.replyParts = ['První věta už zní.', ' Druhá věta ještě přijde.'];
        await tester.tap(call);
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
        final speakingRecording = engine.recording!;
        engine.words('Zpráva před zavěšením');
        speakingRecording.complete();
        await pumpUntil(() => !identical(engine.playback, previousPlayback));
        final activePlayback = engine.playback!;
        expect(find.bySemanticsLabel(s.voiceCallSpeaking), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.idle();
        expect(activePlayback.isCompleted, isTrue);
        expect(voice.busy, isFalse);
        speakingHold.complete();
        await pumpUntil(() => !chat.busy);
        expect(engine.playback, same(activePlayback));
        expect(engine.recording, same(speakingRecording));
        expect(messages(), hasLength(4));
        await tester.pumpAndSettle();

        server.askApproval = true;
        server.replyStreamHold = null;
        server.replyParts = ['Povolená akce doběhla.'];
        server.replyText = 'Povolená akce doběhla.';
        await tester.tap(call);
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
        final approvalRecording = engine.recording!;
        engine.words('Spusť akci');
        approvalRecording.complete();
        await pumpUntil(() => chat.approval != null);
        expect(find.bySemanticsLabel(s.voiceCallAwaitingInput), findsOneWidget);
        expect(tester.getRect(endControl), endBeforeReply);
        expect(wave, findsOneWidget);
        expect(engine.recording, same(approvalRecording));
        expect(engine.playback, same(activePlayback));
        expect(server.approvalAnswer.isCompleted, isFalse);

        await tester.pump(const Duration(minutes: 2, seconds: 1));
        expect(
          find.widgetWithText(FilledButton, s.voiceCallHangUp).hitTestable(),
          findsOneWidget,
        );
        final fullCommand = find.text(s.approvalShowFullCommand);
        await Scrollable.ensureVisible(
          tester.element(fullCommand),
          alignment: .5,
        );
        await tester.pump();
        await tester.tap(fullCommand.hitTestable());
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is EditableText &&
                widget.readOnly &&
                widget.maxLines == null &&
                widget.controller.text == 'ls /',
          ),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel(s.voiceCallAwaitingInput), findsOneWidget);

        final allowOnce = find.text(s.allowOnce);
        await Scrollable.ensureVisible(
          tester.element(allowOnce),
          alignment: .5,
        );
        await tester.pump();
        await tester.tap(allowOnce.hitTestable());
        await pumpUntil(() => !identical(engine.playback, activePlayback));
        expect(await server.approvalAnswer.future, {'choice': 'once'});
        expect(engine.spoken, 'Povolená akce doběhla.');
        expect(engine.recording, same(approvalRecording));
        engine.playback!.complete();
        await pumpUntil(() => !identical(engine.recording, approvalRecording));
        expect(find.bySemanticsLabel(s.voiceCallListening), findsOneWidget);
        engine.duplexEnabled = true;
        server.askApproval = false;
        final interruptedHold = server.replyStreamHold = Completer<void>();
        server.replyParts = ['Přečtu první větu.', ' Tuhle větu už neuslyšíš.'];
        server.replyText = 'Přečtu první větu. Tuhle větu už neuslyšíš.';
        final beforeInterruption = engine.playback;
        final initialRecording = engine.recording!;
        engine.words('Začni číst');
        initialRecording.complete();
        await pumpUntil(() => !identical(engine.playback, beforeInterruption));
        expect(find.text(s.voiceCallSpeakToInterrupt), findsNothing);
        final cutOff = engine.playback!;
        expect(waveformPaint, isNot(paints..line()));
        engine.playbackLevel!(0.8);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(waveformPaint, paints..line(color: HobsTheme.dark.tertiary));
        engine.cutIn!();
        await tester.pump();
        expect(cutOff.isCompleted, isTrue);
        expect(dialogText(s.you), findsOneWidget);
        expect(dialogText(chat.hob.displayName), findsNothing);
        expect(find.bySemanticsLabel(s.voiceCallListening), findsOneWidget);
        expect(engine.recording, same(initialRecording));
        engine.recognizePartial!('Počkej, mám');
        tester.view.physicalSize = Size(originalSize.width, 380);
        await tester.pump();
        expect(pendingText('Počkej, mám'), findsOneWidget);
        expect(endControl.hitTestable(), findsOneWidget);
        expect(messages(), hasLength(6));
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = originalSize;
        engine.recognize!('Počkej, mám jinou otázku.');
        engine.capture!.complete();
        await tester.pump();
        expect(pendingText('Počkej, mám jinou otázku.'), findsOneWidget);
        expect(messages(), hasLength(6));
        expect(chat.busy, isTrue);
        expect(engine.playback, same(cutOff));

        // The existing turn drains before a fresh prompt is submitted.
        server.replyStreamHold = null;
        interruptedHold.complete();
        await pumpUntil(() => messages().length == 7);
        expect(
          (messages().last['params'] as Map)['text'],
          'Počkej, mám jinou otázku.',
        );
        await pumpUntil(() => !identical(engine.playback, cutOff));
        expect(engine.spoken, 'Přečtu první větu.');
        expect(pendingText('Počkej, mám jinou otázku.'), findsNothing);
        expect(find.text('Počkej, mám jinou otázku.'), findsOneWidget);
        expect(engine.recording, same(initialRecording));
        engine.cutIn!();
        await tester.pump();
        final lateWords = engine.recognize!;
        await tester.tap(find.widgetWithText(FilledButton, s.voiceCallHangUp));
        lateWords('Pozdní výsledek po zavěšení');
        await tester.pumpAndSettle();
        expect(messages(), hasLength(7));
        expect(voice.busy, isFalse);
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
}
