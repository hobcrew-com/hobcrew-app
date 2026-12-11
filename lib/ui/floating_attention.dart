import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/strings.dart';

/// The bell shares the Hob roster's workspace, outside its scrolling list and
/// above the bottom navigation. Its position is relative to that workspace.
class FloatingAttention extends StatefulWidget {
  const FloatingAttention({
    super.key,
    required this.count,
    required this.onOpen,
    required this.topInset,
    required this.child,
    this.rosterWidth,
  });

  final int count;
  final VoidCallback onOpen;
  final double topInset;
  final double? rosterWidth;
  final Widget child;

  @override
  State<FloatingAttention> createState() => _FloatingAttentionState();
}

class _FloatingAttentionState extends State<FloatingAttention>
    with SingleTickerProviderStateMixin {
  static const _positionKey = 'attentionBellPosition';
  static const _buttonSize = 52.0;
  static const _margin = 16.0;
  static const _keyStep = 28.0;

  late final AnimationController _motion;
  late final Future<SharedPreferences> _preferences;
  Offset? _position;
  Offset? _dragStart;
  Offset? _positionBeforeDrag;
  bool _loaded = false;
  bool _entering = false;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _motion = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
      value: 1,
    );
    _preferences = SharedPreferences.getInstance();
    unawaited(_restorePosition());
  }

  Future<void> _restorePosition() async {
    Offset? saved;
    try {
      final values = (await _preferences).getStringList(_positionKey);
      if (values?.length == 2) {
        final x = double.tryParse(values![0]);
        final y = double.tryParse(values[1]);
        if (x != null && y != null && x.isFinite && y.isFinite) {
          saved = Offset(x.clamp(0, 1), y.clamp(0, 1));
        }
      }
    } catch (error) {
      debugPrint('Could not restore the attention bell position: $error');
    }
    if (!mounted) return;
    setState(() {
      _position = saved;
      _loaded = true;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) _motion.value = 1;
  }

  @override
  void didUpdateWidget(FloatingAttention oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.count == 0) {
      _motion.value = 1;
      if (_dragStart != null) _position = _positionBeforeDrag;
      _dragStart = null;
      _positionBeforeDrag = null;
    } else if (widget.count > oldWidget.count && !_reduceMotion && _loaded) {
      _entering = oldWidget.count == 0;
      _motion.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  Future<void> _savePosition(Offset position) async {
    try {
      final prefs = await _preferences;
      await prefs.setStringList(_positionKey, [
        position.dx.toString(),
        position.dy.toString(),
      ]);
    } catch (error) {
      debugPrint('Could not save the attention bell position: $error');
    }
  }

  void _move(Offset target, Size range, {bool save = false}) {
    final position = Offset(
      range.width == 0
          ? _position?.dx ?? 1
          : (target.dx / range.width).clamp(0, 1),
      range.height == 0
          ? _position?.dy ?? 1
          : (target.dy / range.height).clamp(0, 1),
    );
    if (position == _position) return;
    setState(() => _position = position);
    if (save) unawaited(_savePosition(position));
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      if (_loaded && widget.count > 0)
        Positioned.fill(
          top: widget.topInset,
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.all(_margin),
            child: LayoutBuilder(builder: _buildBell),
          ),
        ),
    ],
  );

  Widget _buildBell(BuildContext context, BoxConstraints constraints) {
    if (constraints.maxWidth < _buttonSize ||
        constraints.maxHeight < _buttonSize) {
      return const SizedBox.shrink();
    }
    final range = Size(
      constraints.maxWidth - _buttonSize,
      constraints.maxHeight - _buttonSize,
    );
    final defaultRight = widget.rosterWidth == null
        ? range.width
        : (widget.rosterWidth! - _buttonSize - 2 * _margin).clamp(
            0,
            range.width,
          );
    final location = _position == null
        ? Offset(defaultRight.toDouble(), range.height)
        : Offset(_position!.dx * range.width, _position!.dy * range.height);
    final s = Strings.of(context);
    final colors = Theme.of(context).colorScheme;
    final label = '${s.attentionTitle} (${widget.count})';
    final moveHint = switch (defaultTargetPlatform) {
      TargetPlatform.macOS ||
      TargetPlatform.windows ||
      TargetPlatform.linux => s.attentionMoveKeyboardHint,
      _ => s.attentionMoveHint,
    };

    final directions = [
      (
        LogicalKeyboardKey.arrowUp,
        s.attentionMoveUp,
        const Offset(0, -_keyStep),
      ),
      (
        LogicalKeyboardKey.arrowDown,
        s.attentionMoveDown,
        const Offset(0, _keyStep),
      ),
      (
        LogicalKeyboardKey.arrowLeft,
        s.attentionMoveLeft,
        const Offset(-_keyStep, 0),
      ),
      (
        LogicalKeyboardKey.arrowRight,
        s.attentionMoveRight,
        const Offset(_keyStep, 0),
      ),
    ];

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: location.dx,
          top: location.dy,
          width: _buttonSize,
          height: _buttonSize,
          child: CallbackShortcuts(
            bindings: {
              for (final (key, _, offset) in directions)
                SingleActivator(key): () =>
                    _move(location + offset, range, save: true),
            },
            child: Tooltip(
              message: '$label. $moveHint',
              triggerMode: TooltipTriggerMode.manual,
              excludeFromSemantics: true,
              child: Semantics(
                label: label,
                hint: moveHint,
                customSemanticsActions: {
                  for (final (_, name, offset) in directions)
                    CustomSemanticsAction(label: name): () =>
                        _move(location + offset, range, save: true),
                },
                child: GestureDetector(
                  excludeFromSemantics: true,
                  onLongPressStart: (_) {
                    _motion.value = 1;
                    _dragStart = location;
                    _positionBeforeDrag = _position;
                    unawaited(HapticFeedback.selectionClick());
                  },
                  onLongPressMoveUpdate: (details) {
                    final start = _dragStart;
                    if (start != null) {
                      _move(start + details.offsetFromOrigin, range);
                    }
                  },
                  onLongPressEnd: (_) {
                    final position = _position;
                    if (position != null && position != _positionBeforeDrag) {
                      unawaited(_savePosition(position));
                    }
                    _dragStart = null;
                    _positionBeforeDrag = null;
                  },
                  onLongPressCancel: () {
                    if (_dragStart == null) return;
                    setState(() => _position = _positionBeforeDrag);
                    _dragStart = null;
                    _positionBeforeDrag = null;
                  },
                  child: AnimatedBuilder(
                    animation: _motion,
                    child: FloatingActionButton(
                      heroTag: null,
                      backgroundColor: colors.secondary,
                      foregroundColor: colors.onSecondary,
                      shape: const CircleBorder(),
                      onPressed: widget.onOpen,
                      child: ExcludeSemantics(
                        child: Badge.count(
                          count: widget.count,
                          maxCount: 99,
                          backgroundColor: const Color(0xFF4A3100),
                          textColor: const Color(0xFFFFF3D3),
                          child: AnimatedBuilder(
                            animation: _motion,
                            child: const Icon(
                              Icons.notifications_none_outlined,
                            ),
                            builder: (context, child) {
                              final ring = const Interval(
                                .24,
                                .97,
                              ).transform(_motion.value);
                              return Transform.rotate(
                                angle:
                                    math.sin(ring * math.pi * 6) *
                                    (1 - ring) *
                                    .22,
                                alignment: const Alignment(0, -.6),
                                child: child,
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                    builder: (context, child) {
                      final progress = _motion.value;
                      final enter = _entering
                          ? const Interval(
                              0,
                              .38,
                              curve: Curves.easeOut,
                            ).transform(progress)
                          : 1.0;
                      return Transform.translate(
                        offset: Offset(12 * (1 - enter), 0),
                        transformHitTests: false,
                        child: child,
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
