import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/strings.dart';
import '../state/chat_voice.dart';
import '../state/voice_call.dart';
import 'theme.dart';

/// Persistent call controls below the chat history.
class VoiceCallPanel extends StatelessWidget {
  const VoiceCallPanel({
    super.key,
    required this.call,
    required this.hobName,
    required this.hobAvatar,
    this.awaitingInput = false,
  });

  final VoiceCall call;
  final String hobName;
  final Widget Function(double size) hobAvatar;
  final bool awaitingInput;

  static final _theme = HobsTheme.darkTheme().copyWith(
    textTheme: HobsTheme.darkTheme().textTheme.apply(
      fontFamily: 'Instrument Sans',
    ),
  );
  static const _hangUpColor = Color(0xFFA63E34);

  @override
  Widget build(BuildContext context) => Theme(
    data: _theme,
    child: Builder(builder: _panel),
  );

  Widget _panel(BuildContext context) {
    final s = Strings.of(context);
    final cs = Theme.of(context).colorScheme;
    final muted = call.microphoneMuted;

    return Material(
      key: const ValueKey('voice-call-surface'),
      color: cs.surfaceContainer,
      shape: Border(top: BorderSide(color: cs.outlineVariant)),
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _speakerStage(context),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: call.stage == VoiceCallStage.dialing
                              ? null
                              : call.toggleMicrophone,
                          icon: muted
                              ? Tooltip(
                                  message: s.voiceCallMicOff,
                                  child: const Icon(
                                    Icons.mic_off_outlined,
                                    size: 20,
                                  ),
                                )
                              : const Icon(Icons.mic_none_rounded, size: 20),
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              muted
                                  ? s.voiceCallEnableMicrophone
                                  : s.voiceCallMute,
                              maxLines: 1,
                            ),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: muted
                                ? cs.tertiaryContainer
                                : null,
                            foregroundColor: muted
                                ? cs.onTertiaryContainer
                                : null,
                            minimumSize: const Size(0, 48),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: call.hangUp,
                          icon: const Icon(Icons.call_end_rounded, size: 20),
                          label: Text(s.voiceCallHangUp),
                          style: FilledButton.styleFrom(
                            backgroundColor: _hangUpColor,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(0, 48),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _speakerStage(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = Strings.of(context);
    final listening =
        call.stage == VoiceCallStage.listening &&
        !call.microphoneMuted &&
        context.select<ChatVoice, bool>(
          (audio) => audio.activity(call.owner) == VoiceActivity.listening,
        );
    final speaking = call.stage == VoiceCallStage.speaking;
    final dialing = call.stage == VoiceCallStage.dialing;
    final waiting = call.stage == VoiceCallStage.waiting && !awaitingInput;
    final micOff = call.microphoneMuted;
    final (status, statusIcon, statusColor) = awaitingInput
        ? (s.voiceCallAwaitingInput, Icons.task_alt, cs.tertiary)
        : switch (call.stage) {
            VoiceCallStage.dialing || null => (
              s.voiceCallDialing,
              Icons.call_outlined,
              cs.onSurfaceVariant,
            ),
            VoiceCallStage.listening when micOff => (
              s.voiceCallMicOff,
              Icons.mic_off_outlined,
              cs.onSurfaceVariant,
            ),
            VoiceCallStage.listening => (
              s.voiceCallListening,
              Icons.hearing,
              cs.primary,
            ),
            VoiceCallStage.waiting => (
              s.voiceCallWaiting,
              Icons.more_horiz,
              cs.onSurfaceVariant,
            ),
            VoiceCallStage.speaking => (
              s.voiceCallSpeaking,
              Icons.graphic_eq,
              cs.tertiary,
            ),
            VoiceCallStage.paused => (
              s.voiceCallPaused,
              Icons.mic_off_outlined,
              cs.onSurfaceVariant,
            ),
          };
    final showHob = !call.userSpeaking;
    final name = showHob ? hobName : s.you;
    final ring = showHob
        ? (speaking ? cs.tertiary : null)
        : (listening ? cs.primary : null);
    const size = 42.0;
    return Row(
      children: [
        Flexible(
          flex: 3,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: size + 8,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(
                      child: ExcludeSemantics(
                        child: AnimatedSwitcher(
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 220),
                          child: KeyedSubtree(
                            key: ValueKey((
                              showHob,
                              showHob ? call.speakerId : null,
                            )),
                            child: showHob
                                ? hobAvatar(size)
                                : CircleAvatar(
                                    radius: size / 2,
                                    backgroundColor: cs.surfaceContainerHigh,
                                    foregroundColor: cs.onSurfaceVariant,
                                    child: const Icon(
                                      Icons.person_rounded,
                                      size: 24,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                    if (ring != null)
                      DecoratedBox(
                        key: ValueKey(
                          showHob
                              ? 'voice-call-hob-ring'
                              : 'voice-call-user-ring',
                        ),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: ring, width: 1.5),
                        ),
                      ),
                    if (dialing || waiting)
                      _WaitingOrbit(
                        key: const ValueKey('voice-call-waiting-arc'),
                        color: cs.onSurfaceVariant,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 5,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(statusIcon, color: statusColor, size: 16),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Semantics(
                      container: true,
                      liveRegion: true,
                      label: status,
                      excludeSemantics: true,
                      child: Text(
                        status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: statusColor,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(
                height: 24,
                child: dialing
                    ? null
                    : _CallWave(
                        key: const ValueKey('voice-call-wave'),
                        level: speaking
                            ? call.playbackLevel
                            : call.microphoneLevel,
                        listening: listening && call.userSpeaking,
                        speaking: speaking,
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _WaitingOrbit extends StatefulWidget {
  const _WaitingOrbit({super.key, required this.color});

  final Color color;

  @override
  State<_WaitingOrbit> createState() => _WaitingOrbitState();
}

class _WaitingOrbitState extends State<_WaitingOrbit>
    with SingleTickerProviderStateMixin {
  late final _rotation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 620),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _rotation.reset();
    } else if (!_rotation.isAnimating) {
      _rotation.repeat();
    }
  }

  @override
  void dispose() {
    _rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RotationTransition(
    turns: _rotation,
    child: RepaintBoundary(
      child: CustomPaint(painter: _WaitingArc(widget.color)),
    ),
  );
}

class _WaitingArc extends CustomPainter {
  const _WaitingArc(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = (Offset.zero & size).deflate(1);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    for (var index = 0; index < 3; index++) {
      paint.color = color.withValues(alpha: .32 + index * .32);
      canvas.drawArc(bounds, -math.pi / 2 + index * .54, .40, false, paint);
    }
  }

  @override
  bool shouldRepaint(_WaitingArc oldDelegate) => oldDelegate.color != color;
}

class _CallWave extends StatefulWidget {
  const _CallWave({
    super.key,
    required this.level,
    required this.listening,
    required this.speaking,
  });

  final ValueListenable<double> level;
  final bool listening;
  final bool speaking;

  @override
  State<_CallWave> createState() => _CallWaveState();
}

class _CallWaveState extends State<_CallWave>
    with SingleTickerProviderStateMixin {
  late final _meter = AnimationController(vsync: this);
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    widget.level.addListener(_updateMeter);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _updateMeter();
  }

  @override
  void didUpdateWidget(covariant _CallWave oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.level != widget.level) {
      oldWidget.level.removeListener(_updateMeter);
      widget.level.addListener(_updateMeter);
      _meter.value = 0;
    }
    _updateMeter();
  }

  void _updateMeter() {
    final active = widget.listening || widget.speaking;
    final level = active ? widget.level.value : 0.0;
    if (_reduceMotion || !active) {
      _meter.value = level;
    } else {
      unawaited(
        _meter.animateTo(
          level,
          duration: Duration(milliseconds: level > _meter.value ? 45 : 160),
          curve: Curves.easeOut,
        ),
      );
    }
  }

  @override
  void dispose() {
    widget.level.removeListener(_updateMeter);
    _meter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: CustomPaint(
        painter: _CallWavePainter(
          meter: widget.listening || widget.speaking ? _meter : null,
          idleColor: colors.onSurfaceVariant.withValues(alpha: .36),
          activeColor: widget.speaking ? colors.tertiary : colors.primary,
        ),
      ),
    );
  }
}

class _CallWavePainter extends CustomPainter {
  _CallWavePainter({
    required this.meter,
    required this.idleColor,
    required this.activeColor,
  }) : super(repaint: meter);

  final Animation<double>? meter;
  final Color idleColor;
  final Color activeColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final count = math.max(2, (size.width / 8).round());
    final step = size.width / (count - 1);
    final stroke = math.min(3.5, math.min(size.height / 2, step / 2));
    final left = stroke / 2;
    final width = size.width - stroke;
    final center = size.height / 2;
    final amplitude = (meter?.value ?? 0) * 0.94;
    final paint = Paint()
      ..color = Color.lerp(idleColor, activeColor, (amplitude * 8).clamp(0, 1))!
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;

    for (var index = 0; index < count; index++) {
      final position = index / (count - 1);
      final envelope =
          (.40 + .60 * math.pow(math.sin(index * 2.4), 2)) *
          _peak(position, .5, .17);
      final length = (size.height - stroke) * amplitude * envelope;
      final x = left + position * width;
      if (length < 0.2) {
        canvas.drawCircle(Offset(x, center), stroke / 2, paint);
      } else {
        canvas.drawLine(
          Offset(x, center - length / 2),
          Offset(x, center + length / 2),
          paint,
        );
      }
    }
  }

  double _peak(double position, double center, double width) {
    final distance = (position - center) / width;
    return math.exp(-distance * distance);
  }

  @override
  bool shouldRepaint(_CallWavePainter oldDelegate) =>
      oldDelegate.idleColor != idleColor ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.meter != meter;
}
