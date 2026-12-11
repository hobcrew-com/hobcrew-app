import 'package:flutter/material.dart';

import 'theme.dart';

ThemeData flowTheme(BuildContext context) {
  final theme = Theme.of(context);
  return theme.copyWith(
    textTheme: theme.textTheme.apply(fontFamily: 'Instrument Sans'),
  );
}

TextStyle? flowHeadingStyle(ThemeData theme, {bool page = false}) {
  final style = page
      ? theme.textTheme.headlineSmall
      : theme.textTheme.titleLarge;
  return style?.copyWith(
    fontFamily: 'Fraunces',
    fontSize: page ? 26 : null,
    height: page ? 32 / 26 : null,
    fontWeight: FontWeight.w500,
    letterSpacing: page ? -0.25 : null,
  );
}

AppBar flowAppBar(
  BuildContext context,
  String title, {
  Widget? leading,
  List<Widget>? actions,
}) => AppBar(
  leading: leading,
  title: Text(title, style: flowHeadingStyle(Theme.of(context), page: true)),
  centerTitle: false,
  titleSpacing: leading == null ? 20 : 4,
  toolbarHeight: textBarHeight(context, text: 32, rest: 28),
  actions: actions,
);

Color flowSurface(ColorScheme colors) => colors.brightness == Brightness.dark
    ? colors.surfaceContainer
    : colors.surfaceContainerLowest;

class FlowCard extends StatelessWidget {
  const FlowCard({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: flowSurface(colors),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: padding == null ? child : Padding(padding: padding!, child: child),
    );
  }
}

class FlowFooter extends StatelessWidget {
  const FlowFooter({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(20, 10, 20, 12),
        child: Align(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 580),
            child: SizedBox(width: double.infinity, child: child),
          ),
        ),
      ),
    );
  }
}
