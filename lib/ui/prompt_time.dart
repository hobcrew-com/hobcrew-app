import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/strings.dart';

/// Only the label ticks. The controller checks expiry independently, even when
/// the chat is off screen or a response comes from a notification.
class PromptTime extends StatefulWidget {
  const PromptTime({super.key, required this.end, this.label, this.style});
  final DateTime end;
  final String? label;
  final TextStyle? style;
  @override
  State<PromptTime> createState() => _PromptTimeState();
}

class _PromptTimeState extends State<PromptTime> {
  late final Timer _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final seconds =
        (widget.end.difference(DateTime.now()).inMicroseconds / 1000000).ceil();
    String two(int value) => value.toString().padLeft(2, '0');
    final clock = seconds >= 3600
        ? '${seconds ~/ 3600}:${two(seconds ~/ 60 % 60)}:${two(seconds % 60)}'
        : '${seconds ~/ 60}:${two(seconds % 60)}';
    final label = widget.label;
    final value = seconds <= 0 ? s.promptExpired : s.timeLeft(clock);
    return Text(
      label == null ? value : '$label · $value',
      style: (widget.style ?? DefaultTextStyle.of(context).style).copyWith(
        color: seconds <= 30 ? Theme.of(context).colorScheme.error : null,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}
