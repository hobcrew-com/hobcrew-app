import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/marketplace_hobs.dart';
import '../api/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'hob_avatar.dart';
import 'marketplace_display.dart';

class MarketplaceHobTile extends StatelessWidget {
  const MarketplaceHobTile({
    super.key,
    required this.template,
    required this.cover,
    required this.onTap,
  });

  final MarketplaceHob template;
  final Uri? cover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final lang = Strings.of(context).code;
    final copy = template.copyFor(lang);
    return MarketplaceCatalogTile(
      title: copy.title,
      subtitle: '${template.nameFor(lang)} · ${copy.role}',
      cover: cover,
      placeholder: _HobCoverPlaceholder(template: template, size: 44),
      onTap: onTap,
    );
  }
}

class MarketplaceHobView extends StatefulWidget {
  const MarketplaceHobView({super.key, required this.template, this.cover});

  final MarketplaceHob template;
  final Uri? cover;

  @override
  State<MarketplaceHobView> createState() => _MarketplaceHobViewState();
}

class _MarketplaceHobViewState extends State<MarketplaceHobView> {
  bool _adding = false;
  bool _failed = false;

  Future<void> _add(String lang) async {
    if (_adding) return;
    final app = context.read<AppState>();
    setState(() {
      _adding = true;
      _failed = false;
    });
    try {
      final hob = await app.addMarketplaceHob(widget.template, lang);
      if (mounted) Navigator.pop(context, hob);
    } catch (_) {
      if (mounted) {
        setState(() {
          _adding = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final theme = marketplaceTheme(Theme.of(context));
    final colors = theme.colorScheme;
    final template = widget.template;
    final copy = template.copyFor(s.code);
    final installed = context.select<AppState, bool>(
      (app) => app.installedMarketplaceHob(template) != null,
    );
    return PopScope(
      canPop: !_adding,
      child: Theme(
        data: theme,
        child: Scaffold(
          body: MarketplaceDetailBody(
            cover: widget.cover,
            onBack: () => Navigator.maybePop(context),
            placeholder: _HobCoverPlaceholder(template: template, size: 72),
            children: [
              Semantics(
                header: true,
                child: Text(copy.title, style: marketplaceHeading(theme)),
              ),
              const SizedBox(height: 4),
              Text(
                '${template.nameFor(s.code)} · ${copy.role}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              Text(copy.description, style: theme.textTheme.bodyLarge),
              const SizedBox(height: 24),
              _Sample(copy: copy),
            ],
          ),
          bottomNavigationBar: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surface,
              border: Border(top: BorderSide(color: colors.outlineVariant)),
            ),
            child: SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(20, 10, 20, 8),
              child: Align(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 580),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_failed)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            s.marketplaceAddFailed,
                            style: TextStyle(color: colors.error),
                          ),
                        )
                      else if (!installed)
                        Text(
                          template.needsWeb
                              ? s.marketplaceWebAccessNote
                              : s.marketplaceAccessNote,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      const SizedBox(height: 6),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 52),
                        ),
                        onPressed: _adding ? null : () => _add(s.code),
                        child: _adding
                            ? const SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(
                                installed
                                    ? s.marketplaceOpenChat
                                    : s.marketplaceAddHob,
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Sample extends StatefulWidget {
  const _Sample({required this.copy});

  final MarketplaceHobCopy copy;

  @override
  State<_Sample> createState() => _SampleState();
}

class _SampleState extends State<_Sample> {
  bool _showInput = false;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const inset = EdgeInsets.symmetric(horizontal: 14);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: inset.copyWith(top: 14, bottom: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    s.marketplaceSampleOutput,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.copy.exampleOutput,
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Semantics(
            container: true,
            expanded: _showInput,
            child: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: colors.onSurface,
                padding: inset.copyWith(top: 12, bottom: 12),
                minimumSize: const Size(0, 52),
              ),
              onPressed: () => setState(() => _showInput = !_showInput),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _showInput
                          ? s.marketplaceHideSample
                          : s.marketplaceTrySample,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(_showInput ? Icons.expand_less : Icons.expand_more),
                ],
              ),
            ),
          ),
          if (_showInput)
            Padding(
              padding: inset.copyWith(bottom: 14),
              child: Text(widget.copy.exampleInput),
            ),
        ],
      ),
    );
  }
}

class _HobCoverPlaceholder extends StatelessWidget {
  const _HobCoverPlaceholder({required this.template, required this.size});

  final MarketplaceHob template;
  final double size;

  @override
  Widget build(BuildContext context) {
    final avatar = ExcludeSemantics(
      child: HobAvatar(
        hob: Hob(
          name: template.profileName,
          displayName: template.nameFor(Strings.of(context).code),
          shape: template.shape,
          color: template.color,
        ),
        size: size,
      ),
    );
    return ColoredBox(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Center(
        child: MediaQuery.disableAnimationsOf(context)
            ? avatar
            : Hero(tag: (_HobCoverPlaceholder, template), child: avatar),
      ),
    );
  }
}
