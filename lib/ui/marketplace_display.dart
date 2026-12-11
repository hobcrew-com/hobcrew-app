import 'package:flutter/material.dart';

class MarketplaceCatalogTile extends StatelessWidget {
  const MarketplaceCatalogTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.cover,
    required this.placeholder,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final Uri? cover;
  final Widget placeholder;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                SizedBox(
                  width: 96,
                  child: MarketplaceCover(
                    uri: cover,
                    radius: 16,
                    aspectRatio: 4 / 3,
                    placeholder: placeholder,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontSize: 14,
                          height: 20 / 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontSize: 13,
                            height: 18 / 13,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MarketplaceDetailBody extends StatelessWidget {
  const MarketplaceDetailBody({
    super.key,
    required this.cover,
    required this.onBack,
    required this.children,
    this.placeholder,
  });

  final Uri? cover;
  final VoidCallback onBack;
  final List<Widget> children;
  final Widget? placeholder;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final topInset = MediaQuery.paddingOf(context).top;
    return SafeArea(
      top: false,
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: LayoutBuilder(
            builder: (context, constraints) => CustomScrollView(
              primary: false,
              slivers: [
                SliverAppBar(
                  automaticallyImplyLeading: false,
                  pinned: true,
                  leadingWidth: 72,
                  leading: Center(
                    child: BackButton(
                      onPressed: onBack,
                      style: IconButton.styleFrom(
                        backgroundColor: colors.surface,
                        foregroundColor: colors.onSurface,
                      ),
                    ),
                  ),
                  expandedHeight: (constraints.maxWidth * 9 / 16 - topInset)
                      .clamp(kToolbarHeight, double.infinity),
                  backgroundColor: colors.surface,
                  surfaceTintColor: Colors.transparent,
                  scrolledUnderElevation: 0,
                  flexibleSpace: Stack(
                    fit: StackFit.expand,
                    children: [
                      FlexibleSpaceBar(
                        background: MarketplaceCover(
                          uri: cover,
                          placeholder: placeholder,
                        ),
                      ),
                      if (topInset > 0)
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: topInset + 20,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    colors.surface,
                                    colors.surface.withValues(alpha: 0.85),
                                    colors.surface.withValues(alpha: 0),
                                  ],
                                  stops: [0, topInset / (topInset + 20), 1],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                  sliver: SliverList.list(children: children),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

ThemeData marketplaceTheme(ThemeData theme) => theme.copyWith(
  textTheme: theme.textTheme.apply(fontFamily: 'Instrument Sans'),
);

TextStyle? marketplaceHeading(ThemeData theme) =>
    theme.textTheme.headlineSmall?.copyWith(
      fontFamily: 'Fraunces',
      fontSize: 26,
      height: 32 / 26,
      fontWeight: FontWeight.w500,
      letterSpacing: -0.25,
    );

/// A Marketplace picture with a placeholder while it loads or if it is unavailable.
class MarketplaceCover extends StatelessWidget {
  const MarketplaceCover({
    super.key,
    required this.uri,
    this.radius = 0,
    this.aspectRatio = 16 / 9,
    this.placeholder,
  });

  final Uri? uri;
  final double radius;
  final double aspectRatio;
  final Widget? placeholder;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fallback =
        placeholder ??
        ColoredBox(
          color: cs.primaryContainer,
          child: Center(
            child: Icon(
              Icons.groups_outlined,
              size: 48,
              color: cs.onPrimaryContainer.withValues(alpha: 0.5),
            ),
          ),
        );
    final url = uri?.toString();
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: AspectRatio(
        aspectRatio: aspectRatio,
        child: url == null
            ? fallback
            : Image.network(
                url,
                width: double.infinity,
                height: double.infinity,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                frameBuilder: (context, child, frame, sync) => sync
                    ? child
                    : AnimatedSwitcher(
                        duration: const Duration(milliseconds: 250),
                        child: frame == null ? fallback : child,
                      ),
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}
