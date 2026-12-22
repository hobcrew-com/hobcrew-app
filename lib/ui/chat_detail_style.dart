import 'package:flutter/material.dart';

import 'theme.dart';

const chatHistoryPadding = EdgeInsets.fromLTRB(20, 16, 20, 12);

ThemeData chatDetailTheme(ThemeData theme) => theme.copyWith(
  textTheme: theme.textTheme.apply(fontFamily: 'Instrument Sans'),
);

double chatToolbarHeight(BuildContext context) =>
    textBarHeight(context, text: 42, rest: 30);

Color chatPanelColor(ColorScheme colors) => colors.brightness == Brightness.dark
    ? colors.surfaceContainer
    : colors.surfaceContainerLowest;

TextStyle? chatMessageStyle(ThemeData theme, {Color? color}) => theme
    .textTheme
    .bodyMedium
    ?.copyWith(color: color, fontSize: 15, height: 22 / 15);

class ChatHeading extends StatelessWidget {
  const ChatHeading({
    super.key,
    required this.title,
    required this.subtitle,
    required this.subtitleColor,
  });

  final String title;
  final String subtitle;
  final Color subtitleColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: theme.textTheme.titleLarge?.copyWith(
            fontFamily: 'Fraunces',
            fontSize: 20,
            height: 1.3,
            fontWeight: FontWeight.w500,
          ),
          overflow: TextOverflow.ellipsis,
        ),
        Text(
          subtitle,
          style: theme.textTheme.bodySmall?.copyWith(
            fontSize: 12,
            height: 16 / 12,
            color: subtitleColor,
          ),
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

class ChatHeaderMenuIcon extends StatelessWidget {
  const ChatHeaderMenuIcon({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: 48,
      child: Center(
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: chatPanelColor(colors),
            shape: CircleBorder(side: BorderSide(color: colors.outlineVariant)),
          ),
          child: const SizedBox.square(
            dimension: 36,
            child: Icon(Icons.more_horiz, size: 20),
          ),
        ),
      ),
    );
  }
}

class ChatOutgoingBubble extends StatelessWidget {
  const ChatOutgoingBubble({
    this.selected = false,
    super.key,
    required this.child,
    this.pending = false,
  });

  final Widget child;
  final bool pending;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: pending ? colors.primaryContainer : colors.primary,
        boxShadow: selected
            ? [
                BoxShadow(
                  color: colors.brightness == Brightness.dark
                      ? colors.secondary
                      : const Color(0xFFBD7719),
                  spreadRadius: 5,
                ),
                BoxShadow(color: colors.surface, spreadRadius: 3),
              ]
            : null,
        borderRadius: const BorderRadiusDirectional.only(
          topStart: Radius.circular(20),
          topEnd: Radius.circular(20),
          bottomStart: Radius.circular(20),
          bottomEnd: Radius.circular(8),
        ),
      ),
      child: child,
    );
  }
}

class ChatReplyCard extends StatelessWidget {
  const ChatReplyCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: chatPanelColor(colors),
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(20),
      ),
      child: child,
    );
  }
}
