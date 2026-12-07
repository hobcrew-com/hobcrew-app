import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show TextEditingController;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:speech_to_text/speech_to_text.dart';

import 'hob_voice.dart';
import 'voice_language.dart';

const _initialDictationPause = Duration(seconds: 3);

enum VoiceActivity { preparing, listening, finishing, reading, stopping }

enum CallTone { dialing, connected, hangup }

enum VoiceIssue implements Exception {
  microphone,
  dictationUnavailable,
  noWords,
  readingUnavailable,
  outputMuted,
  outputUnavailable,
  callUnavailable,
}

abstract interface class VoiceEngine {
  Future<void> prepareCall(
    String language, {
    required bool Function() cancelled,
  });
  Future<Duration?> startCallTone(
    CallTone tone, {
    required bool Function() cancelled,
  });
  Future<void> stopCallTone();
  Future<void> dictate(
    String language, {
    required Duration pauseAfterSpeech,
    required bool Function() cancelled,
    required VoidCallback onListening,
    required VoidCallback onFinishing,
    required ValueChanged<String> onWords,
    ValueChanged<double>? onLevel,
  });
  Future<void> cancelDictation();
  Future<List<String?>> identifySpeechLanguages(List<String> phrases);
  Future<List<SystemVoice>> availableVoices();
  Future<void> read(
    String language,
    String text, {
    required String? speechLocale,
    HobVoiceSettings? settings,
    required bool Function() cancelled,
  });
  Future<void> stopReading();
}

/// Optional duplex audio used only while a call is reading a reply.
abstract interface class VoiceInterruptionEngine {
  /// Returns false when this device needs the ordinary playback path.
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
  });
  Future<void> setInterruptionInputEnabled(bool enabled);
  Future<void> stopInterruptibleReading();
}

/// A single audio operation across chats. A chat may only stop its own audio.
class ChatVoice extends ChangeNotifier {
  ChatVoice(this._engine);

  ChatVoice.device({SpeechToText? speech})
    : this(_DeviceVoiceEngine(speech ?? SpeechToText()));

  static final shared = ChatVoice.device();

  final VoiceEngine _engine;
  _VoiceRun? _run;

  bool get busy => _run != null;
  bool dictating(Object owner) =>
      identical(_run?.owner, owner) && _run?.isDictation == true;
  VoiceActivity? activity(Object owner) =>
      identical(_run?.owner, owner) ? _run?.activity : null;
  bool readingMessage(Object owner, Object message) =>
      activity(owner) == VoiceActivity.reading && _run?.message == message;

  Future<VoiceIssue?> prepareCall(
    Object owner,
    String language, {
    Future<void> Function()? onReady,
  }) async {
    if (busy) return VoiceIssue.callUnavailable;
    final run = _VoiceRun(
      owner,
      VoiceActivity.preparing,
      isDictation: false,
      isPreflight: true,
    );
    _run = run;
    notifyListeners();
    try {
      await _engine.prepareCall(language, cancelled: () => run.cancelled);
      if (!run.cancelled) await onReady?.call();
      return null;
    } catch (error) {
      return error is VoiceIssue ? error : VoiceIssue.callUnavailable;
    } finally {
      await _complete(run);
    }
  }

  Future<VoiceIssue?> dictate(
    Object owner,
    TextEditingController input,
    String language, {
    Duration pauseAfterSpeech = _initialDictationPause,
    ValueChanged<double>? onLevel,
  }) async {
    if (busy) return null;
    final run = _VoiceRun(owner, VoiceActivity.preparing);
    final draft = DictationDraft(input.value);
    var lastWritten = input.text;
    var heardWords = false;
    _run = run;
    notifyListeners();
    try {
      await _engine.dictate(
        language,
        pauseAfterSpeech: pauseAfterSpeech,
        cancelled: () => run.cancelled,
        onListening: () {
          if (run.cancelled || run.activity != VoiceActivity.preparing) return;
          run.activity = VoiceActivity.listening;
          notifyListeners();
        },
        onFinishing: () {
          if (run.activity != VoiceActivity.listening) return;
          run.activity = VoiceActivity.finishing;
          notifyListeners();
        },
        onLevel: onLevel == null
            ? null
            : (level) {
                if (identical(_run, run) &&
                    run.activity == VoiceActivity.listening) {
                  onLevel(level);
                }
              },
        onWords: (words) {
          if (run.cancelled || words.trim().isEmpty) return;
          heardWords = true;
          if (input.text != lastWritten) return;
          final value = draft.withWords(words);
          lastWritten = value.text;
          input.value = value;
        },
      );
      return !run.cancelled && !heardWords ? VoiceIssue.noWords : null;
    } catch (error) {
      return run.cancelled
          ? null
          : (error is VoiceIssue ? error : VoiceIssue.dictationUnavailable);
    } finally {
      await _complete(run);
    }
  }

  Future<void> playDialingTone(Object owner, Future<void> until) async {
    final run = _run;
    if (run == null || !identical(run.owner, owner) || !run.isPreflight) return;
    var stopped = false;
    unawaited(
      _engine.startCallTone(
        CallTone.dialing,
        cancelled: () => stopped || run.cancelled,
      ),
    );
    try {
      await until;
    } finally {
      stopped = true;
      await _engine.stopCallTone();
    }
  }

  Future<void> playConnectedTone(Object owner, Future<void> ended) async {
    final run = _run;
    if (run == null || !identical(run.owner, owner) || run.cancelled) return;
    final duration = await _engine.startCallTone(
      CallTone.connected,
      cancelled: () => run.cancelled,
    );
    if (duration == null) return;
    Timer? timer;
    try {
      if (!run.cancelled && duration > Duration.zero) {
        final played = Completer<void>();
        timer = Timer(duration, played.complete);
        await Future.any([played.future, ended]);
      }
    } finally {
      timer?.cancel();
      await _engine.stopCallTone();
    }
  }

  Future<void> hangUp(Object owner) async {
    final run = _run;
    if (run != null && identical(run.owner, owner)) {
      await cancel(owner);
      await run.finished.future;
    }
    if (busy) return;
    await _engine.startCallTone(CallTone.hangup, cancelled: () => busy);
  }

  Future<List<SystemVoice>> availableVoices() => _engine.availableVoices();

  Future<VoiceIssue?> read(
    Object owner,
    String text,
    String language, {
    Object? message,
    HobVoiceScope? hob,
    HobVoiceSettings? settings,
    Duration? pauseAfterSpeech,
    bool captureInput = true,
    ValueChanged<bool>? onMonitoring,
    VoidCallback? onSpeech,
    ValueChanged<String>? onPartialWords,
    ValueChanged<String>? onWords,
    ValueChanged<double>? onLevel,
    ValueChanged<double>? onPlaybackLevel,
  }) async {
    if (busy) return null;
    if (text.trim().isEmpty) return VoiceIssue.readingUnavailable;
    final run = _VoiceRun(
      owner,
      VoiceActivity.reading,
      isDictation: false,
      message: message,
    );
    _run = run;
    notifyListeners();
    try {
      final engine = _engine;
      run.duplexInputEnabled = captureInput;
      final selection =
          settings ??
          (hob == null
              ? null
              : await HobVoiceSettings.load(hob)
                    .onError((_, _) => const HobVoiceSettings()));
      if (run.cancelled) return null;
      final phrases = selection == null
          ? await planSpokenPhrases(
              text,
              language,
              engine.identifySpeechLanguages,
            )
          : <SpokenPhrase>[(text: text, locale: selection.locale)];
      var interrupted = false;
      for (final phrase in phrases) {
        if (run.cancelled || interrupted) break;
        if (pauseAfterSpeech != null && engine is VoiceInterruptionEngine) {
          final duplex = engine as VoiceInterruptionEngine;
          run.stopDuplex = duplex.stopInterruptibleReading;
          run.setDuplexInputEnabled = duplex.setInterruptionInputEnabled;
          final handled = await duplex.readWithInterruptions(
            language,
            phrase.text,
            speechLocale: phrase.locale,
            pauseAfterSpeech: pauseAfterSpeech,
            captureInput: run.duplexInputEnabled,
            cancelled: () => run.cancelled,
            onMonitoring: (active) {
              if (!run.cancelled) onMonitoring?.call(active);
            },
            onSpeech: () {
              if (run.cancelled || !run.duplexInputEnabled) return;
              interrupted = true;
              run.activity = VoiceActivity.listening;
              onSpeech?.call();
              notifyListeners();
            },
            onLevel: onLevel == null
                ? null
                : (level) {
                    if (identical(_run, run) &&
                        run.activity == VoiceActivity.listening) {
                      onLevel(level);
                    }
                  },
            onPlaybackLevel: onPlaybackLevel == null
                ? null
                : (level) {
                    if (identical(_run, run) &&
                        run.activity == VoiceActivity.reading) {
                      onPlaybackLevel(level);
                    }
                  },
            onPartialWords: (words) {
              if (!run.cancelled) onPartialWords?.call(words);
            },
            onWords: (words) {
              if (!run.cancelled) onWords?.call(words);
            },
          );
          run.stopDuplex = null;
          run.setDuplexInputEnabled = null;
          if (handled || run.cancelled) continue;
        }
        await engine.read(
          language,
          phrase.text,
          speechLocale: phrase.locale,
          settings: selection,
          cancelled: () => run.cancelled,
        );
      }
      return null;
    } catch (_) {
      return run.cancelled ? null : VoiceIssue.readingUnavailable;
    } finally {
      await _complete(run);
    }
  }

  Future<void> setMicrophoneEnabled(Object owner, bool enabled) async {
    final run = _run;
    if (run == null || !identical(run.owner, owner) || run.cancelled) return;
    if (run.isDictation) {
      if (!enabled) await cancel(owner);
      return;
    }
    run.duplexInputEnabled = enabled;
    if (run.setDuplexInputEnabled case final setInputEnabled?) {
      try {
        await setInputEnabled(enabled);
      } catch (_) {
        // Release input even if muting the native reader fails.
        if (!enabled && identical(_run, run)) await cancel(owner);
      }
    }
  }

  Future<void> cancel(Object owner) async {
    final run = _run;
    if (run == null || !identical(run.owner, owner) || run.cancelled) return;
    run.cancelled = true;
    if (run.isPreflight) return;
    run.activity = VoiceActivity.stopping;
    final finishing = run.interruption;
    run.interruption = () async {
      try {
        await finishing;
      } catch (_) {
        // Still ask the platform to release the microphone.
      }
      if (run.isDictation) {
        await _engine.cancelDictation();
      } else if (run.stopDuplex case final stop?) {
        await stop();
      } else {
        await _engine.stopReading();
      }
    }();
    notifyListeners();
    try {
      await run.interruption;
    } catch (_) {
      // The platform may already have released audio.
    }
  }

  Future<void> _complete(_VoiceRun run) async {
    Future<void>? interruption;
    do {
      interruption = run.interruption;
      try {
        await interruption;
      } catch (_) {
        // Audio failures are handled by the initiating action.
      }
    } while (!identical(interruption, run.interruption));
    _run = null;
    run.finished.complete();
    notifyListeners();
  }
}

class _VoiceRun {
  _VoiceRun(
    this.owner,
    this.activity, {
    this.isDictation = true,
    this.isPreflight = false,
    this.message,
  });

  final Object owner;
  final bool isDictation;
  final bool isPreflight;
  final Object? message;
  VoiceActivity activity;
  bool cancelled = false;
  final finished = Completer<void>();
  Future<void>? interruption;
  Future<void> Function()? stopDuplex;
  Future<void> Function(bool)? setDuplexInputEnabled;
  bool duplexInputEnabled = false;
}

/// Each recognition result replaces just the dictated part of the draft.
class DictationDraft {
  const DictationDraft(this.original);

  final TextEditingValue original;

  TextEditingValue withWords(String recognized) {
    final words = recognized.trim();
    if (words.isEmpty) return original;
    final text = original.text;
    final selection = original.selection;
    final valid = selection.isValid && selection.end <= text.length;
    final before = text.substring(0, valid ? selection.start : text.length);
    final after = text.substring(valid ? selection.end : text.length);
    final leftSpace = before.isNotEmpty && !RegExp(r'\s$').hasMatch(before);
    final rightSpace =
        after.isNotEmpty && !RegExp(r'^[\s.,!?;:)]').hasMatch(after);
    final inserted = '${leftSpace ? ' ' : ''}$words';
    return TextEditingValue(
      text: '$before$inserted${rightSpace ? ' ' : ''}$after',
      selection: TextSelection.collapsed(
        offset: before.length + inserted.length,
      ),
    );
  }
}

// The parser treats unmatched delimiters as literal text. That happens
// regularly while a reply is still streaming inside emphasis or inline code.
final _unfinishedSpeechMarkup = RegExp(
  r'`+|(?<![\p{L}\p{N}])(?:\*+|_+|~~+)(?=\S)|'
  r'(?<=\S)(?:\*+|_+|~~+)(?![\p{L}\p{N}])',
  unicode: true,
);
final _standaloneSpeechMarkup = RegExp(
  r'^[ \t]*(?:#{1,6}|>+|\*+|_+|~+|[-+])[ \t]*$',
  multiLine: true,
);

// Keep ordinary numbers and text symbols. Strip whole emoji sequences,
// including keycaps, flags, skin tones and joined pictographs.
const _speechEmoji =
    r'(?:[#*0-9]?\uFE0F?\u20E3|'
    r'(?:\p{Emoji}\uFE0F|[\p{Emoji_Presentation}☺☹❤](?!\uFE0E))'
    r'[\p{Emoji_Modifier}\u{E0020}-\u{E007F}]*'
    r'(?:\u200D\p{Extended_Pictographic}[\uFE0F\p{Emoji_Modifier}]*)*)';
final _speechEmojiRun = RegExp(
  r'[ \t]*'
  '$_speechEmoji'
  '(?:[ \t]*$_speechEmoji)*'
  r'[ \t]*',
  unicode: true,
);
final _afterSpeechEmoji = RegExp(r'^[\s,.;:!?…)\]}»]');
final _beforeSpeechEmoji = RegExp(r'[\s(\[{«„“¿¡]$');

String _spokenMarkdownText(String text) => text
    .replaceAll(_unfinishedSpeechMarkup, '')
    .replaceAll(_standaloneSpeechMarkup, '');

/// Converts a Markdown reply to speech without formatting, targets or emoji.
String spokenReply(String markdown) {
  final blocks = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  ).parseLines(const LineSplitter().convert(markdown));
  final result = StringBuffer();
  const separated = {'p', 'blockquote', 'li', 'br', 'tr', 'td', 'th'};
  void write(md.Node node) {
    if (node is md.Element) {
      if (node.tag == 'pre' || node.tag == 'hr') return;
      if (node.tag == 'img') {
        result.write(_spokenMarkdownText(node.attributes['alt'] ?? ''));
      } else if (node.tag == 'code') {
        result.write(node.textContent);
      } else {
        node.children?.forEach(write);
      }
      if (separated.contains(node.tag)) result.write('\n');
    } else {
      result.write(_spokenMarkdownText(node.textContent));
    }
  }

  for (final block in blocks) {
    write(block);
    result.write('\n');
  }
  final plain = result.toString();
  return plain
      .replaceAllMapped(_speechEmojiRun, (emoji) {
        if (emoji.start == 0 ||
            emoji.end == plain.length ||
            _beforeSpeechEmoji.hasMatch(plain[emoji.start - 1]) ||
            _afterSpeechEmoji.hasMatch(plain[emoji.end])) {
          return '';
        }
        return ' ';
      })
      .replaceAll(RegExp(r'\n{2,}'), '\n')
      .trim();
}

Iterable<String> spokenChunks(String text, int limit) sync* {
  RangeError.checkValueInInterval(limit, 2, 4000, 'limit');
  final boundary = RegExp(r'[.!?]\s+|\n|\s+');
  var remaining = text.trim();
  while (remaining.length > limit) {
    final window = remaining.substring(0, limit + 1);
    final breaks = boundary
        .allMatches(window)
        .where((match) => match.start < limit)
        .toList();
    final sentence = breaks.where(
      (match) => match[0]!.contains(RegExp(r'[.!?\n]')),
    );
    var end = sentence.lastOrNull?.end ?? breaks.lastOrNull?.end ?? limit;
    if (end < limit ~/ 2) end = breaks.lastOrNull?.end ?? limit;
    if (end > limit) end = limit;
    // Keep an emoji's UTF-16 surrogate pair together.
    if (remaining.codeUnitAt(end - 1) & 0xFC00 == 0xD800) end--;
    yield remaining.substring(0, end).trim();
    remaining = remaining.substring(end).trimLeft();
  }
  if (remaining.isNotEmpty) yield remaining;
}

class _DeviceVoiceEngine implements VoiceEngine, VoiceInterruptionEngine {
  _DeviceVoiceEngine(this._speech);

  static const _callAudio = MethodChannel('hobcrew/call_audio');
  int _readId = 0;

  @override
  Future<Duration?> startCallTone(
    CallTone tone, {
    required bool Function() cancelled,
  }) async {
    try {
      final apple =
          !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.macOS ||
              defaultTargetPlatform == TargetPlatform.iOS);
      final wav = apple
          ? await rootBundle.load('assets/audio/${tone.name}.wav')
          : null;
      if (cancelled()) return null;
      final millis = await _callAudio.invokeMethod<int>('startCallTone', {
        'name': tone.name,
        if (wav != null)
          'data': wav.buffer.asUint8List(wav.offsetInBytes, wav.lengthInBytes),
      });
      return millis == null ? null : Duration(milliseconds: millis);
    } on PlatformException {
      // The visual dialing state still works when audio output is unavailable.
    } on MissingPluginException {
      // This platform has no native call audio.
    } on FlutterError {
      // Keep the call usable if the optional tone asset is unavailable.
    }
    return null;
  }

  @override
  Future<void> stopCallTone() async {
    try {
      await _callAudio.invokeMethod<void>('stopCallTone');
    } on PlatformException {
      // The tone is finite even if the device has lost its audio route.
    } on MissingPluginException {
      // This platform has no native call audio.
    }
  }

  @override
  Future<List<String?>> identifySpeechLanguages(List<String> phrases) async {
    if (!kIsWeb) {
      try {
        final languages = await _callAudio
            .invokeListMethod<String?>('identifySpeechLanguages', phrases)
            .timeout(const Duration(milliseconds: 350));
        if (languages != null && languages.length == phrases.length) {
          return languages;
        }
      } on MissingPluginException {
        // Devices without language detection use the configured voice.
      } on PlatformException {
        // Continue with the configured voice when detection fails.
      } on TimeoutException {
        // Do not let a slow system language detector hold up playback.
      }
    }
    return List<String?>.filled(phrases.length, null);
  }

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
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.macOS)) {
      return false;
    }
    final id = ++_readId;
    _callAudio.setMethodCallHandler((call) async {
      final args = call.arguments as Map;
      if (cancelled() || args['id'] != id) return;
      switch (call.method) {
        case 'monitoring':
          onMonitoring(args['active'] == true);
        case 'speech':
          onSpeech();
        case 'level':
          if (args['value'] case final num level) {
            onLevel?.call(level.toDouble());
          }
        case 'playbackLevel':
          if (args['value'] case final num level) {
            onPlaybackLevel?.call(level.toDouble());
          }
        case 'partialWords':
          onPartialWords(args['text'] as String);
        case 'words':
          onWords(args['text'] as String);
      }
    });
    try {
      final handled = await _callAudio.invokeMethod<bool>('read', {
        'id': id,
        'locale': _localeTag(language),
        'speechLocale': ?speechLocale,
        'text': text,
        'pauseMs': pauseAfterSpeech.inMilliseconds,
        'captureInput': captureInput,
      });
      return handled ?? false;
    } on MissingPluginException {
      return false;
    } finally {
      _callAudio.setMethodCallHandler(null);
      onMonitoring(false);
    }
  }

  @override
  Future<void> setInterruptionInputEnabled(bool enabled) =>
      _callAudio.invokeMethod<void>('setInputEnabled', enabled);

  @override
  Future<void> stopInterruptibleReading() =>
      _callAudio.invokeMethod<void>('stop');

  static String _localeTag(String language) =>
      language == 'cs' ? 'cs-CZ' : 'en-US';

  final SpeechToText _speech;
  late final _tts = FlutterTts()
    ..setCompletionHandler(() => _finishUtterance(true))
    ..setCancelHandler(() => _finishUtterance(false))
    ..setErrorHandler((_) => _finishUtterance(false));
  Completer<void>? _dictation;
  Future<dynamic>? _startingSpeech;
  VoidCallback? _onListening;
  VoidCallback? _onNotListening;
  Completer<bool>? _utterance;

  @override
  Future<void> prepareCall(
    String language, {
    required bool Function() cancelled,
  }) async {
    // Apple can already have speech consent while microphone consent is
    // still pending. Request the microphone separately before initialization.
    if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      final granted = await _callAudio.invokeMethod<bool>(
        'microphonePermission',
      );
      if (cancelled()) return;
      if (granted != true) throw VoiceIssue.microphone;
    }
    final available = await _initializeSpeech();
    if (cancelled()) return;
    if (!await _speech.hasPermission) throw VoiceIssue.microphone;
    if (!available) throw VoiceIssue.dictationUnavailable;
    if (cancelled()) return;

    await _selectVoice(language, cancelled: cancelled);
    if (cancelled()) return;
    final output = await _callAudio.invokeMethod<String>('outputStatus');
    switch (output) {
      case 'ready':
        return;
      case 'muted':
        throw VoiceIssue.outputMuted;
      default:
        throw VoiceIssue.outputUnavailable;
    }
  }

  Future<bool> _initializeSpeech() => _speech.initialize(
    options: [SpeechToText.androidNoBluetooth],
    onStatus: (status) {
      switch (status) {
        case SpeechToText.listeningStatus:
          _onListening?.call();
        case SpeechToText.notListeningStatus:
          _onNotListening?.call();
        case SpeechToText.doneStatus:
          _finish();
      }
    },
    onError: (error) {
      final issue = switch (error.errorMsg) {
        'error_permission' => VoiceIssue.microphone,
        'error_no_match' || 'error_speech_timeout' => VoiceIssue.noWords,
        _ => VoiceIssue.dictationUnavailable,
      };
      _finish(issue);
    },
  );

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
    final available = await _initializeSpeech();
    if (cancelled()) return;
    if (!available) {
      throw await _speech.hasPermission
          ? VoiceIssue.dictationUnavailable
          : VoiceIssue.microphone;
    }
    // Android's locale listing only queries the on-device recognizer on
    // recent versions. The system service can accept a locale directly.
    final done = _dictation = Completer<void>();
    final startup = Timer(
      const Duration(seconds: 5),
      () => _finish(VoiceIssue.dictationUnavailable),
    );
    Timer? finalResultTimer;
    _onNotListening = () {
      if (cancelled() || done.isCompleted) return;
      onFinishing();
      // The recognizer can close the microphone before returning its final result.
      // Keep any partial draft if it never sends another callback.
      finalResultTimer ??= Timer(const Duration(milliseconds: 2500), _finish);
    };
    _onListening = () {
      startup.cancel();
      if (!cancelled() && !done.isCompleted) onListening();
    };
    var heardSpeech = false;
    var canShortenPause = false;
    void shortenPause() {
      if (!heardSpeech ||
          !canShortenPause ||
          !_speech.isListening ||
          cancelled()) {
        return;
      }
      _speech.changePauseFor(pauseAfterSpeech);
      canShortenPause = false;
    }

    try {
      _startingSpeech = _speech.listen(
        onSoundLevelChange: onLevel == null
            ? null
            : (level) {
                if (!identical(_dictation, done) || !level.isFinite) return;
                // Apple reports dBFS. Android recognition services use a
                // different scale, with typical conversation around 0–10.
                final normalized =
                    defaultTargetPlatform == TargetPlatform.android
                    ? (level - 0.5) / 8.5
                    : (level + 52) / 37;
                onLevel(normalized.clamp(0, 1));
              },
        onResult: (result) {
          if (!identical(_dictation, done)) return;
          final words = result.recognizedWords;
          if (!result.finalResult && words.trim().isNotEmpty) {
            heardSpeech = true;
            shortenPause();
          }
          onWords(words);
        },
        listenOptions: SpeechListenOptions(
          localeId: _localeTag(language),
          listenMode: ListenMode.dictation,
          pauseFor: _initialDictationPause,
          listenFor: const Duration(seconds: 45),
          autoPunctuation: true,
        ),
      );
      await Future.wait<void>([
        _startingSpeech!.then<void>((_) {
          canShortenPause = pauseAfterSpeech < _initialDictationPause;
          shortenPause();
          if (_speech.isListening) _onListening?.call();
        }),
        done.future.timeout(const Duration(seconds: 52)),
      ], eagerError: true);
    } catch (_) {
      await _speech.cancel();
      rethrow;
    } finally {
      startup.cancel();
      finalResultTimer?.cancel();
      _onListening = null;
      _onNotListening = null;
      _dictation = null;
      _startingSpeech = null;
    }
  }

  void _finish([VoiceIssue? issue]) {
    final done = _dictation;
    if (done == null || done.isCompleted) return;
    if (issue == null) {
      done.complete();
    } else {
      done.completeError(issue);
    }
  }

  @override
  Future<void> cancelDictation() async {
    final run = _dictation;
    if (run == null) return;
    await _startingSpeech;
    if (!identical(_dictation, run)) return;
    try {
      await _speech.cancel();
    } finally {
      _finish();
    }
  }

  @override
  Future<List<SystemVoice>> availableVoices() async {
    final entries = await _tts.getVoices;
    if (entries is! List) return [];
    final voices = <String, SystemVoice>{};
    for (final entry in entries.whereType<Map>()) {
      final name = entry['name'];
      final locale = entry['locale'];
      if (name is! String ||
          name.isEmpty ||
          locale is! String ||
          locale.isEmpty ||
          entry['network_required'] == '1' ||
          entry['features'].toString().split('\t').contains('notInstalled')) {
        continue;
      }
      final identifier = entry['identifier'];
      final voice = SystemVoice(
        name: name,
        locale: locale,
        identifier: identifier is String && identifier.isNotEmpty
            ? identifier
            : null,
      );
      voices[voice.id] = voice;
    }
    return voices.values.toList()..sort((a, b) {
      final locale = a.locale.compareTo(b.locale);
      if (locale != 0) return locale;
      final name = a.name.compareTo(b.name);
      return name != 0 ? name : a.id.compareTo(b.id);
    });
  }

  Future<SystemVoice?> _findVoice(
    HobVoiceSettings settings,
    String locale,
  ) async {
    final id = settings.voiceId;
    if (id == null) return null;
    try {
      return (await availableVoices())
          .where(
            (voice) =>
                voice.id == id &&
                voice.matches(locale, exact: settings.locale != null),
          )
          .firstOrNull;
    } catch (_) {
      return null;
    }
  }

  Future<bool> _setReadingVoice(SystemVoice voice) async {
    try {
      final result = await _tts.setVoice(voice.platformVoice);
      return result == 1 || result == true;
    } on PlatformException {
      return false;
    }
  }

  Future<void> _selectVoice(
    String language, {
    String? speechLocale,
    HobVoiceSettings? settings,
    required bool Function() cancelled,
  }) async {
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final configured = await _tts.setIosAudioCategory(
          IosTextToSpeechAudioCategory.playback,
          [IosTextToSpeechAudioCategoryOptions.mixWithOthers],
        );
        if (configured != 1 && configured != true) {
          throw VoiceIssue.readingUnavailable;
        }
      }
      if (settings != null) {
        final selected = await _findVoice(
          settings,
          settings.locale ?? _localeTag(language),
        );
        if (cancelled()) return;
        if (selected != null && await _setReadingVoice(selected)) return;
      }
      if (cancelled()) return;
      if (speechLocale != null &&
          await _tts.isLanguageAvailable(speechLocale) == true) {
        final selected = await _tts.setLanguage(speechLocale);
        if (selected == 1 || selected == true) return;
      }
      final locale = _localeTag(language);
      if (await _tts.isLanguageAvailable(locale) != true) {
        throw VoiceIssue.readingUnavailable;
      }
      final selected = await _tts.setLanguage(locale);
      if (selected != 1 && selected != true) {
        throw VoiceIssue.readingUnavailable;
      }
    } catch (error) {
      if (error is VoiceIssue) rethrow;
      throw VoiceIssue.readingUnavailable;
    }
  }

  @override
  Future<void> read(
    String language,
    String text, {
    required String? speechLocale,
    HobVoiceSettings? settings,
    required bool Function() cancelled,
  }) async {
    await _selectVoice(
      language,
      speechLocale: speechLocale,
      settings: settings,
      cancelled: cancelled,
    );
    for (final chunk in spokenChunks(text, 1000)) {
      if (cancelled()) return;
      final done = _utterance = Completer<bool>();
      try {
        // Use the completion and cancel callbacks. On Apple platforms, the
        // plugin's awaitSpeakCompletion call can hang after stop.
        final accepted = await _tts.speak(chunk, focus: true);
        if (cancelled()) return;
        if ((accepted != 1 && accepted != true) || !await done.future) {
          if (!cancelled()) throw VoiceIssue.readingUnavailable;
        }
      } finally {
        _utterance = null;
      }
    }
  }

  void _finishUtterance(bool completed) {
    final done = _utterance;
    if (done != null && !done.isCompleted) done.complete(completed);
  }

  @override
  Future<void> stopReading() async {
    try {
      await _tts.stop();
    } finally {
      _finishUtterance(false);
    }
  }
}
