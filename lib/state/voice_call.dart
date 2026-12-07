import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show TextEditingController;

import 'chat_voice.dart';

/// A plain-text segment ready for the speech engine.
typedef VoiceReplyChunk = ({String text, String? speakerId});

typedef VoiceExchange = Stream<VoiceReplyChunk> Function(
  String text,
  Future<void> ended,
  VoidCallback submitted,
);

enum VoiceCallStage { dialing, listening, waiting, speaking, paused }

/// A call reuses the ordinary chat transport. Its own buffer keeps typing and
/// dictation independent, so starting a call can never send an existing draft.
class VoiceCall extends ChangeNotifier {
  VoiceCall(this.audio, this.owner);

  static const pauseAfterSpeech = Duration(milliseconds: 1500);
  static final _random = Random();

  final ChatVoice audio;
  final Object owner;
  final _transcript = TextEditingController();
  final _pendingTranscript = ValueNotifier<String>('');
  ValueListenable<String> get pendingTranscript => _pendingTranscript;
  final _playbackLevel = ValueNotifier<double>(0);
  ValueListenable<double> get playbackLevel => _playbackLevel;
  final _microphoneLevel = ValueNotifier<double>(0);
  ValueListenable<double> get microphoneLevel => _microphoneLevel;
  Timer? _levelTimeout;
  Timer? _speechCandidate;
  Timer? _speechTimeout;
  bool _userSpeaking = false;
  bool get userSpeaking => _userSpeaking;

  void _showTranscript() => _updateTranscript(_transcript.text);

  void _updateTranscript(String words) {
    if (_pendingTranscript.value == words) return;
    _pendingTranscript.value = words;
    if (words.trim().isNotEmpty) {
      if (stage == VoiceCallStage.listening) _markUserSpeaking();
      _run?.onTranscriptChanged?.call();
    }
  }

  _CallRun? _run;
  Object? _preparation;
  VoiceCallStage? get stage => _run?.stage;
  bool get active => _run != null;
  bool get microphoneMuted =>
      _run?.muted == true || stage == VoiceCallStage.paused;
  String? get speakerId => _run?.speakerId;
  bool get canInterruptReading => _run?.monitoring ?? false;

  Future<VoiceIssue?> start({
    required String language,
    required VoiceExchange exchange,
    required ValueChanged<String> keepDraft,
    required ValueChanged<VoiceIssue> onIssue,
    Listenable? prompts,
    bool Function()? awaitingInput,
    VoidCallback? onTranscriptChanged,
    bool Function()? canStart,
  }) async {
    if (active || _preparation != null || audio.busy) return null;
    final preparation = _preparation = Object();
    final run = _CallRun(
      language,
      exchange,
      keepDraft,
      onIssue,
      awaitingInput,
      onTranscriptChanged,
    );
    final issue = await audio.prepareCall(
      owner,
      language,
      onReady: () async {
        if (!identical(_preparation, preparation) ||
            canStart?.call() == false) {
          return;
        }
        _run = run;
        final connected = Completer<void>();
        final timer = Timer(
          Duration(milliseconds: 1000 + _random.nextInt(2001)),
          connected.complete,
        );
        notifyListeners();
        try {
          await audio.playDialingTone(
            owner,
            Future.any([connected.future, run.ended.future]),
          );
          if (identical(_run, run) && canStart?.call() != false) {
            await audio.playConnectedTone(owner, run.ended.future);
          }
        } finally {
          timer.cancel();
        }
      },
    );
    if (!identical(_preparation, preparation)) return null;
    _preparation = null;
    if (canStart?.call() == false) {
      if (identical(_run, run)) end();
      return null;
    }
    if (issue != null) return issue;
    if (!identical(_run, run)) return null;
    if (prompts != null && awaitingInput != null) {
      void suspendForPrompt() {
        if (!awaitingInput()) return;
        if (run.monitoring || run.stage == VoiceCallStage.speaking) {
          _resetLevel();
          unawaited(audio.cancel(owner));
        }
      }

      prompts.addListener(suspendForPrompt);
      run.detachPrompts = () => prompts.removeListener(suspendForPrompt);
    }
    unawaited(_conversation(run));
    return null;
  }

  void toggleMicrophone() {
    final run = _run;
    if (run == null || run.stage == VoiceCallStage.dialing) return;
    if (microphoneMuted) {
      run.muted = false;
      if (run.stage == VoiceCallStage.paused && !audio.busy) {
        unawaited(_conversation(run));
      } else {
        if (run.stage == VoiceCallStage.speaking) {
          unawaited(audio.setMicrophoneEnabled(owner, true));
        }
        notifyListeners();
      }
      return;
    }
    run.muted = true;
    run.inputEpoch++;
    final draft = _transcript.text.trim();
    final pending = _pendingTranscript.value.trim();
    if (run.stage == VoiceCallStage.listening &&
        (draft.isNotEmpty || pending.isNotEmpty)) {
      run.keepDraft(draft.isNotEmpty ? draft : pending);
      _transcript.clear();
      _updateTranscript('');
    }
    _clearUserSpeech();
    _microphoneLevel.value = 0;
    run.monitoring = false;
    unawaited(audio.setMicrophoneEnabled(owner, false));
    notifyListeners();
  }

  Future<void> _conversation(_CallRun run) async {
    while (identical(_run, run)) {
      if (run.muted) {
        _show(run, VoiceCallStage.paused);
        return;
      }
      if (_transcript.text.trim().isEmpty) {
        final inputEpoch = run.inputEpoch;
        _show(run, VoiceCallStage.listening);
        _transcript.addListener(_showTranscript);
        final issue = await audio.dictate(
          owner,
          _transcript,
          run.language,
          pauseAfterSpeech: pauseAfterSpeech,
          onLevel: (level) => _updateLevel(run, level),
        );
        _transcript.removeListener(_showTranscript);
        if (!identical(_run, run)) return;
        if (inputEpoch != run.inputEpoch) continue;
        if (issue != null && issue != VoiceIssue.noWords) {
          end();
          run.onIssue(issue);
          return;
        }
      }
      final words = _transcript.text.trim();
      if (words.isEmpty) {
        _show(run, VoiceCallStage.paused);
        return;
      }

      _updateTranscript(words);
      run.speakerId = null;
      _show(run, VoiceCallStage.waiting);
      _transcript.clear();
      var interrupted = false;
      try {
        await for (final chunk in run.exchange(words, run.ended.future, () {
          if (identical(_run, run)) _updateTranscript('');
        })) {
          if (!identical(_run, run)) return;
          // Keep the normal reply subscription until the turn is settled.
          // An approval can still arrive after the customer cuts in.
          if (interrupted ||
              run.awaitingInput?.call() == true ||
              chunk.text.isEmpty) {
            continue;
          }
          run.speakerId = chunk.speakerId;
          _show(run, VoiceCallStage.speaking);
          int? speechEpoch;
          bool acceptsSpeech() =>
              identical(_run, run) &&
              !run.muted &&
              speechEpoch == run.inputEpoch;
          final issue = await audio.read(
            owner,
            chunk.text,
            run.language,
            pauseAfterSpeech: pauseAfterSpeech,
            captureInput: !run.muted,
            onLevel: (level) {
              if (acceptsSpeech()) _updateLevel(run, level);
            },
            onPlaybackLevel: (level) =>
                _updateLevel(run, level, speaking: true),
            onMonitoring: (active) {
              if (!identical(_run, run)) return;
              run.monitoring = active && !run.muted;
              notifyListeners();
            },
            onSpeech: () {
              if (!identical(_run, run) || !run.monitoring || run.muted) return;
              speechEpoch = run.inputEpoch;
              interrupted = true;
              _show(run, VoiceCallStage.listening);
              _markUserSpeaking();
            },
            onPartialWords: (words) {
              if (acceptsSpeech() && interrupted && words.trim().isNotEmpty) {
                _updateTranscript(words);
              }
            },
            onWords: (words) {
              if (!acceptsSpeech() || !interrupted) return;
              _transcript.text = words;
              _showTranscript();
            },
          );
          if (!identical(_run, run)) return;
          if (issue != null) {
            end();
            run.onIssue(issue);
            return;
          }
          if (interrupted) {
            final captured = _transcript.text.trim();
            _updateTranscript(captured);
          }
          run.monitoring = false;
          _show(run, VoiceCallStage.waiting);
        }
      } catch (_) {
        if (!identical(_run, run)) return;
        end();
        run.onIssue(VoiceIssue.callUnavailable);
        return;
      }
    }
  }

  void _updateLevel(_CallRun run, double level, {bool speaking = false}) {
    final stage = speaking ? VoiceCallStage.speaking : VoiceCallStage.listening;
    if (!identical(_run, run) ||
        run.stage != stage ||
        !level.isFinite ||
        (!speaking && run.muted)) {
      return;
    }
    _levelTimeout?.cancel();
    final meter = speaking ? _playbackLevel : _microphoneLevel;
    meter.value = level.clamp(0, 1);
    if (!speaking && level >= .12) {
      if (_userSpeaking || _speechCandidate != null) {
        _markUserSpeaking();
      } else {
        _speechCandidate = Timer(const Duration(milliseconds: 260), () {
          _speechCandidate = null;
        });
      }
    }
    // Some audio services stop sending levels during silence.
    if (meter.value > 0) {
      _levelTimeout = Timer(const Duration(milliseconds: 180), _resetLevel);
    }
  }

  void _markUserSpeaking() {
    _speechCandidate?.cancel();
    _speechCandidate = null;
    _speechTimeout?.cancel();
    _speechTimeout = Timer(const Duration(milliseconds: 800), () {
      _clearUserSpeech();
      notifyListeners();
    });
    if (_userSpeaking) return;
    _userSpeaking = true;
    notifyListeners();
  }

  void _clearUserSpeech() {
    _speechCandidate?.cancel();
    _speechCandidate = null;
    _speechTimeout?.cancel();
    _speechTimeout = null;
    _userSpeaking = false;
  }

  void _resetLevel() {
    _levelTimeout?.cancel();
    _levelTimeout = null;
    _microphoneLevel.value = 0;
    _playbackLevel.value = 0;
  }

  void _show(_CallRun run, VoiceCallStage stage) {
    if (stage != run.stage) {
      _resetLevel();
      _clearUserSpeech();
    }
    run.stage = stage;
    notifyListeners();
  }

  void hangUp() => _end(keepDraft: true, playTone: true);

  void end({bool keepDraft = true}) => _end(keepDraft: keepDraft);

  void _end({required bool keepDraft, bool playTone = false}) {
    final preparing = _preparation != null;
    _preparation = null;
    final run = _run;
    if (run == null) {
      if (preparing) unawaited(audio.cancel(owner));
      return;
    }
    _run = null;
    _resetLevel();
    _clearUserSpeech();
    run.detachPrompts?.call();
    run.ended.complete();
    unawaited(playTone ? audio.hangUp(owner) : audio.cancel(owner));
    final words = _transcript.text.trim();
    if (keepDraft && words.isNotEmpty) run.keepDraft(words);
    _transcript.clear();
    _updateTranscript('');
    notifyListeners();
  }

  @override
  void dispose() {
    end(keepDraft: false);
    _transcript.dispose();
    _pendingTranscript.dispose();
    _playbackLevel.dispose();
    _microphoneLevel.dispose();
    super.dispose();
  }
}

class _CallRun {
  _CallRun(
    this.language,
    this.exchange,
    this.keepDraft,
    this.onIssue,
    this.awaitingInput,
    this.onTranscriptChanged,
  );

  final String language;
  final VoiceExchange exchange;
  final ValueChanged<String> keepDraft;
  final ValueChanged<VoiceIssue> onIssue;
  final bool Function()? awaitingInput;
  final ended = Completer<void>();
  VoiceCallStage stage = VoiceCallStage.dialing;
  bool monitoring = false;
  bool muted = false;
  int inputEpoch = 0;
  String? speakerId;
  final VoidCallback? onTranscriptChanged;
  VoidCallback? detachPrompts;
}

typedef VoiceReplyUpdate = ({List<VoiceReplyChunk> chunks, bool done});

/// Publishes new text as the chat receives it. Ending a call removes the
/// listener immediately, even when playback is waiting for new text.
Stream<VoiceReplyChunk> watchVoiceReply(
  Listenable chat,
  Future<void> ended,
  VoiceReplyUpdate Function() read, {
  required bool Function() failed,
  required bool Function() awaitingInput,
}) {
  late final StreamController<VoiceReplyChunk> output;
  Timer? timeout;

  late final VoidCallback check;

  void detach() {
    timeout?.cancel();
    chat.removeListener(check);
  }

  void finish([VoiceIssue? issue]) {
    if (output.isClosed) return;
    detach();
    if (issue != null) output.addError(issue);
    unawaited(output.close());
  }

  check = () {
    if (output.isClosed) return;
    if (failed()) {
      finish(VoiceIssue.callUnavailable);
      return;
    }
    if (awaitingInput()) {
      timeout?.cancel();
      timeout = null;
      return;
    }
    timeout ??= Timer(const Duration(minutes: 2), () {
      finish(VoiceIssue.callUnavailable);
    });
    final update = read();
    for (final chunk in update.chunks) {
      output.add(chunk);
    }
    if (update.done) finish();
  };

  output = StreamController<VoiceReplyChunk>(
    onListen: () {
      chat.addListener(check);
      unawaited(ended.then((_) => finish()));
      check();
    },
    onCancel: detach,
  );
  return output.stream;
}
