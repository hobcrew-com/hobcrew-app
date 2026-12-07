import 'package:flutter/material.dart';

class ChatColumn extends StatelessWidget {
  const ChatColumn({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
      child: child,
    ),
  );
}

class ChatComposerFrame extends StatelessWidget {
  const ChatComposerFrame({
    super.key,
    required this.child,
    this.padding = const EdgeInsetsDirectional.fromSTEB(0, 3, 8, 3),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: colors.surfaceContainerLowest,
        border: Border.all(color: colors.outline.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(22),
      ),
      child: child,
    );
  }
}

InputDecoration chatMessageDecoration(String hint) => InputDecoration(
  hintText: hint,
  filled: false,
  border: InputBorder.none,
  enabledBorder: InputBorder.none,
  focusedBorder: InputBorder.none,
  disabledBorder: InputBorder.none,
  isDense: true,
  contentPadding: const EdgeInsets.symmetric(vertical: 12),
);
