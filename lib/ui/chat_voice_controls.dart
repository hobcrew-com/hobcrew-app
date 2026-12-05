import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/strings.dart';
import '../state/chat_voice.dart';
import '../state/voice_call.dart';
import '../state/app_state.dart';
import 'sheets.dart';

/// An OS permission dialog can make the app briefly inactive. Cancel on
/// actual backgrounding, route changes and disposal instead.
mixin ChatVoiceLifecycle<T extends StatefulWidget> on State<T> {
  late final chatVoice = context.read<ChatVoice?>() ?? ChatVoice.shared;
  ChatVoice? _attachedVoice;
  VoiceCall? _voiceCall;
  VoiceCall get voiceCall => _voiceCall!;
  bool _scheduled = false;
  bool _transcriptFollowScheduled = false;

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: stopVoice, onPause: stopVoice);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attachedVoice = chatVoice;
    if (voiceCallsSupported) _voiceCall ??= VoiceCall(chatVoice, this);
    if (ModalRoute.isCurrentOf(context) == false) stopVoiceAfterBuild();
  }

  void stopVoice() {
    _voiceCall?.end();
    final voice = _attachedVoice;
    if (voice != null) unawaited(voice.cancel(this));
  }

  Widget buildVoiceChat(WidgetBuilder builder) {
    final call = _voiceCall;
    if (call == null) return Builder(builder: builder);
    return ListenableBuilder(
      listenable: call,
      builder: (context, _) => PopScope<Object?>(
        canPop: !call.active,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) {
            call.end(keepDraft: false);
          } else if (call.active) {
            call.hangUp();
          }
        },
        child: CallbackShortcuts(
          bindings: call.active
              ? {const SingleActivator(LogicalKeyboardKey.escape): call.hangUp}
              : const {},
          child: FocusScope(autofocus: true, child: Builder(builder: builder)),
        ),
      ),
    );
  }

  Future<void> startVoiceCall({
    required FocusNode focus,
    required bool Function() canStart,
    required TextEditingController input,
    required ScrollController scroll,
    required VoiceExchange exchange,
    required Listenable prompts,
    required bool Function() awaitingInput,
  }) async {
    bool stillInChat() =>
        mounted &&
        ModalRoute.isCurrentOf(context) != false &&
        context.read<AppState?>()?.locked != true &&
        canStart();

    final s = Strings.of(context);
    focus.unfocus();
    while (stillInChat()) {
      final issue = await voiceCall.start(
        language: s.code,
        canStart: stillInChat,
        exchange: exchange,
        prompts: prompts,
        awaitingInput: awaitingInput,
        onTranscriptChanged: () {
          if (_transcriptFollowScheduled) return;
          _transcriptFollowScheduled = true;
          final binding = WidgetsBinding.instance;
          binding.addPostFrameCallback((_) {
            _transcriptFollowScheduled = false;
            if (mounted && voiceCall.active && scroll.hasClients) {
              scroll.jumpTo(0);
            }
          });
          // The draft's row can be outside the viewport while a partial arrives.
          binding.ensureVisualUpdate();
        },
        keepDraft: (words) {
          final existing = input.text.trimRight();
          input.text = existing.isEmpty ? words : '$existing\n$words';
        },
        onIssue: (issue) {
          if (mounted) _showIssue(context, issue);
        },
      );
      if (issue == null || !mounted || !stillInChat()) return;
      final retry = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(s.voiceCallNotReady),
          content: Text(_voiceIssueText(s, issue, preparing: true)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(s.tryAgain),
            ),
          ],
        ),
      );
      if (retry != true) return;
    }
  }

  Widget voiceScope(Widget child) {
    final locked = context.select<AppState?, bool>(
      (app) => app?.locked == true,
    );
    if (locked &&
        (chatVoice.activity(this) != null || _voiceCall?.active == true)) {
      stopVoiceAfterBuild();
    }
    return ChangeNotifierProvider.value(value: chatVoice, child: child);
  }

  void stopVoiceAfterBuild() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) stopVoice();
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _voiceCall?.dispose();
    final voice = _attachedVoice;
    if (voice?.activity(this) != null) {
      // Cancel synchronously so late results cannot touch the disposed input.
      unawaited(voice!.cancel(this));
    }
    super.dispose();
  }
}

bool get voiceCallsSupported =>
    !kIsWeb &&
    switch (defaultTargetPlatform) {
      TargetPlatform.android ||
      TargetPlatform.iOS ||
      TargetPlatform.macOS => true,
      _ => false,
    };

void _showIssue(BuildContext context, VoiceIssue issue) {
  showToast(
    context,
    _voiceIssueText(Strings.of(context), issue),
    icon: Icons.info_outline,
  );
}

String _voiceIssueText(Strings s, VoiceIssue issue, {bool preparing = false}) =>
    switch (issue) {
      VoiceIssue.microphone => s.voiceMicrophone,
      VoiceIssue.dictationUnavailable => s.voiceDictationUnavailable,
      VoiceIssue.noWords => s.voiceNoWords,
      VoiceIssue.readingUnavailable =>
        preparing ? s.voiceCallNeedsVoice : s.voiceReadingUnavailable,
      VoiceIssue.outputMuted => s.voiceCallOutputMuted,
      VoiceIssue.outputUnavailable => s.voiceCallOutputUnavailable,
      VoiceIssue.callUnavailable =>
        preparing ? s.voiceCallPrepareFailed : s.voiceCallUnavailable,
    };

class VoiceCallButton extends StatelessWidget {
  const VoiceCallButton({super.key, required this.onStart});

  final VoidCallback? onStart;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: Strings.of(context).voiceCallStart,
    onPressed: context.select<ChatVoice, bool>((voice) => voice.busy)
        ? null
        : onStart,
    icon: const Icon(Icons.call_outlined, size: 21),
  );
}

/// A live draft at the same position as the next outgoing chat message.
class VoiceTranscriptRow extends StatelessWidget {
  const VoiceTranscriptRow({
    super.key,
    required this.call,
    required this.bubble,
  });

  final VoiceCall call;
  final Widget Function(String) bubble;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: call.pendingTranscript,
    builder: (context, text, _) =>
        text.trim().isEmpty ? const SizedBox.shrink() : bubble(text),
  );
}
