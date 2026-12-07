import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hobs/state/chat_voice.dart';
import 'package:hobs/state/hob_voice.dart';

class FakeVoiceEngine implements VoiceEngine {
  late ValueChanged<String> words;
  ValueChanged<double>? level;
  Completer<void>? recording;
  Completer<void>? playback;
  Completer<void>? permission;
  String? spoken;
  String? locale;
  HobVoiceSettings? selection;
  List<SystemVoice> voices = [];
  Duration? pauseAfterSpeech;
  VoiceIssue? dictationError;
  var cancelledRecordings = 0;

  Completer<void>? preflight;
  VoiceIssue? preflightError;
  var preflightCalls = 0;
  final audioEvents = <String>[];
  Duration connectedToneDuration = Duration.zero;
  final languagesByPhrase = <String, String>{};
  final spokenPhrases =
      <({String text, String inputLanguage, String? speechLocale})>[];

  @override
  Future<List<String?>> identifySpeechLanguages(List<String> phrases) async => [
    for (final phrase in phrases) languagesByPhrase[phrase],
  ];

  @override
  Future<Duration?> startCallTone(
    CallTone tone, {
    required bool Function() cancelled,
  }) async {
    if (cancelled()) return null;
    audioEvents.add(tone.name);
    return tone == CallTone.connected ? connectedToneDuration : Duration.zero;
  }

  @override
  Future<void> stopCallTone() async {
    audioEvents.add('stop tone');
  }

  @override
  Future<void> prepareCall(
    String language, {
    required bool Function() cancelled,
  }) async {
    preflightCalls++;
    await preflight?.future;
    if (cancelled()) return;
    if (preflightError case final error?) throw error;
  }

  @override
  Future<void> dictate(
    String language, {
    required Duration pauseAfterSpeech,
    required bool Function() cancelled,
    required VoidCallback onListening,
    required VoidCallback onFinishing,
    required ValueChanged<String> onWords,
    ValueChanged<double>? onLevel,
  }) async {
    locale = language;
    this.pauseAfterSpeech = pauseAfterSpeech;
    await permission?.future;
    if (cancelled()) return;
    if (dictationError case final error?) throw error;
    audioEvents.add('listening');
    final run = recording = Completer<void>();
    words = onWords;
    level = onLevel;
    onListening();
    await run.future;
  }

  @override
  Future<void> cancelDictation() async {
    cancelledRecordings++;
    audioEvents.add('stop listening');
    if (recording case final run? when !run.isCompleted) run.complete();
  }

  @override
  Future<List<SystemVoice>> availableVoices() async => voices;

  @override
  Future<void> read(
    String language,
    String text, {
    required String? speechLocale,
    HobVoiceSettings? settings,
    required bool Function() cancelled,
  }) async {
    locale = language;
    spoken = text;
    selection = settings;
    spokenPhrases.add((
      text: text,
      inputLanguage: language,
      speechLocale: speechLocale,
    ));
    final run = playback = Completer<void>();
    await run.future;
  }

  @override
  Future<void> stopReading() async {
    if (playback case final run? when !run.isCompleted) run.complete();
  }
}

class FakeInterruptibleVoiceEngine extends FakeVoiceEngine
    implements VoiceInterruptionEngine {
  bool duplexEnabled = false;
  VoidCallback? cutIn;
  ValueChanged<String>? recognize;
  ValueChanged<String>? recognizePartial;
  ValueChanged<double>? cutInLevel;
  ValueChanged<double>? playbackLevel;
  Completer<void>? capture;

  @override
  Future<bool> readWithInterruptions(
    String language,
    String text, {
    required Duration pauseAfterSpeech,
    required String? speechLocale,
    required bool captureInput,
    required bool Function() cancelled,
    required ValueChanged<bool> onMonitoring,
    required VoidCallback onSpeech,
    required ValueChanged<String> onPartialWords,
    required ValueChanged<String> onWords,
    ValueChanged<double>? onLevel,
    ValueChanged<double>? onPlaybackLevel,
  }) async {
    if (!duplexEnabled) return false;
    capture = null;
    void startCapture() {
      capture = Completer<void>();
      playback!.complete();
      onSpeech();
    }

    startInterruptionCapture = startCapture;
    monitoring = onMonitoring;
    cutIn = captureInput ? startCapture : null;
    recognize = onWords;
    recognizePartial = onPartialWords;
    cutInLevel = onLevel;
    playbackLevel = onPlaybackLevel;
    lastCaptureInput = captureInput;
    onMonitoring(captureInput);
    try {
      await read(
        language,
        text,
        speechLocale: speechLocale,
        cancelled: cancelled,
      );
      await capture?.future;
      return true;
    } finally {
      startInterruptionCapture = null;
      monitoring = null;
      onMonitoring(false);
    }
  }

  bool? lastCaptureInput;
  int mutedInputs = 0;
  VoidCallback? startInterruptionCapture;
  ValueChanged<bool>? monitoring;

  @override
  Future<void> setInterruptionInputEnabled(bool enabled) async {
    if (enabled) {
      cutIn = startInterruptionCapture;
      monitoring?.call(cutIn != null);
      return;
    }
    mutedInputs++;
    cutIn = null;
    monitoring?.call(false);
    if (capture case final recording? when !recording.isCompleted) {
      recording.complete();
    }
  }

  @override
  Future<void> stopInterruptibleReading() async {
    if (playback case final run? when !run.isCompleted) run.complete();
    if (capture case final run? when !run.isCompleted) run.complete();
  }
}
