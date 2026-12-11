import 'package:flutter/material.dart';

import 'chat_detail_style.dart';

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
    this.padding = const EdgeInsetsDirectional.fromSTEB(2, 3, 4, 3),
    required this.focusNode,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: focusNode,
      child: child,
      builder: (context, child) => Container(
        padding: padding,
        decoration: BoxDecoration(
          color: chatPanelColor(colors),
          border: Border.all(
            color: focusNode.hasFocus ? colors.primary : colors.outline,
          ),
          borderRadius: BorderRadius.circular(26),
        ),
        child: child,
      ),
    );
  }
}

class ChatComposerFooter extends StatelessWidget {
  const ChatComposerFooter({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: ChatColumn(child: child),
    );
  }
}

const chatComposerPadding = EdgeInsets.fromLTRB(20, 12, 20, 16);

InputDecoration chatMessageDecoration(ThemeData theme, String hint) =>
    InputDecoration(
      hintText: hint,
      hintStyle: chatMessageStyle(
        theme,
        color: theme.colorScheme.onSurfaceVariant,
      ),
      filled: false,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(vertical: 12),
    );
