import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/strings.dart';
import '../state/chat_voice.dart';
import '../state/voice_call.dart';
import '../state/app_state.dart';
import 'format.dart';
import 'keyboard.dart';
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

  Widget? messageReadButton(
    Object message,
    String markdown, {
    String? profile,
  }) {
    if (!voiceCallsSupported ||
        _voiceCall?.active == true ||
        markdown.trim().isEmpty) {
      return null;
    }
    return _MessageReadButton(
      owner: this,
      message: message,
      markdown: markdown,
      profile: profile,
    );
  }

  Widget buildVoiceChat(WidgetBuilder builder) {
    final call = _voiceCall;
    Widget page() => KeyboardRegion(child: Builder(builder: builder));
    if (call == null) return page();
    return ListenableBuilder(
      listenable: call,
      builder: (context, _) => PopScope<Object?>(
        canPop: !call.active,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) {
            call.end(keepDraft: false);
            stopVoice();
          } else if (call.active) {
            call.hangUp();
          }
        },
        child: CallbackShortcuts(
          bindings: call.active
              ? {const SingleActivator(LogicalKeyboardKey.escape): call.hangUp}
              : const {},
          child: FocusScope(autofocus: true, child: page()),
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

class _MessageReadButton extends StatelessWidget {
  const _MessageReadButton({
    required this.owner,
    required this.message,
    required this.markdown,
    required this.profile,
  });

  final Object owner;
  final Object message;
  final String markdown;
  final String? profile;

  @override
  Widget build(BuildContext context) {
    final text = spokenReply(markdown);
    if (text.isEmpty) return const SizedBox.shrink();
    final s = Strings.of(context);
    final colors = Theme.of(context).colorScheme;
    final (busy, reading) = context.select<ChatVoice, (bool, bool)>(
      (voice) => (voice.busy, voice.readingMessage(owner, message)),
    );
    return IconButton(
      tooltip: reading ? s.voiceStopReading : s.voiceReadMessage,
      style: _messageActionStyle(
        reading ? colors.primary : colors.onSurfaceVariant,
        colors.primary,
      ),
      isSelected: reading,
      icon: const Icon(Icons.volume_up_outlined),
      selectedIcon: const Icon(Icons.stop_rounded),
      onPressed: busy && !reading
          ? null
          : () async {
              final voice = context.read<ChatVoice>();
              if (voice.readingMessage(owner, message)) {
                await voice.cancel(owner);
                return;
              }
              final account = context.read<AppState?>()?.activeAccount?.id;
              final profileName = profile;
              final issue = await voice.read(
                owner,
                text,
                s.code,
                message: message,
                hob: account == null || profileName == null
                    ? null
                    : (account: account, profile: profileName),
              );
              if (context.mounted && issue != null) _showIssue(context, issue);
            },
    );
  }
}

ButtonStyle _messageActionStyle(Color foreground, Color focus) =>
    IconButton.styleFrom(
      foregroundColor: foreground,
      backgroundColor: Colors.transparent,
      disabledBackgroundColor: Colors.transparent,
      overlayColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      splashFactory: NoSplash.splashFactory,
      iconSize: 16,
      minimumSize: const Size.square(48),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
    ).copyWith(
      side: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? BorderSide(color: focus)
            : BorderSide.none,
      ),
    );

/// Places the message actions beside the timestamp.
class MessageActionBar extends StatelessWidget {
  const MessageActionBar({
    super.key,
    required this.text,
    this.onQuote,
    this.readButton,
    this.time,
  });

  final VoidCallback? onQuote;
  final String text;
  final Widget? readButton;
  final DateTime? time;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasActions = text.trim().isNotEmpty;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasActions)
          Stack(
            children: [
              Positioned.fill(
                top: 8,
                bottom: 8,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.brightness == Brightness.dark
                        ? colors.surfaceContainerHigh
                        : colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ?readButton,
                  _MessageCopyButton(text: text),
                  if (onQuote != null)
                    IconButton(
                      style: _messageActionStyle(
                        colors.onSurfaceVariant,
                        colors.primary,
                      ),
                      onPressed: onQuote,
                      tooltip: Strings.of(context).quoteMessage,
                      icon: const Icon(Icons.reply_rounded, size: 20),
                    ),
                ],
              ),
            ],
          ),
        if (time case final timestamp?) ...[
          if (hasActions) const SizedBox(width: 6),
          Flexible(
            child: Text(
              clockTime(timestamp),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _MessageCopyButton extends StatefulWidget {
  const _MessageCopyButton({required this.text});

  final String text;

  @override
  State<_MessageCopyButton> createState() => _MessageCopyButtonState();
}

class _MessageCopyButtonState extends State<_MessageCopyButton> {
  Timer? _reset;
  bool get _copied => _reset != null;

  @override
  void didUpdateWidget(covariant _MessageCopyButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _reset?.cancel();
      _reset = null;
    }
  }

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    final text = widget.text;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted || text != widget.text) return;
    _reset?.cancel();
    setState(() {
      _reset = Timer(const Duration(milliseconds: 1600), () {
        setState(() => _reset = null);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: _copied,
      child: IconButton(
        tooltip: _copied ? s.copied : s.copy,
        style: _messageActionStyle(
          _copied ? colors.primary : colors.onSurfaceVariant,
          colors.primary,
        ),
        onPressed: _copy,
        icon: AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 140),
          child: _copied
              ? const Icon(Icons.check_rounded, key: ValueKey(true))
              : const Icon(Icons.copy_outlined, key: ValueKey(false)),
        ),
      ),
    );
  }
}

/// Keeps the read control beside an outgoing bubble, clear of its text.
class MessageReadSide extends StatelessWidget {
  const MessageReadSide({super.key, required this.button, required this.child});

  final Widget? button;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final control = button;
    if (control == null) return child;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        control,
        Flexible(child: child),
      ],
    );
  }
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
