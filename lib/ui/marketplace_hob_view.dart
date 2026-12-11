import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/marketplace_hobs.dart';
import '../api/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'hob_avatar.dart';

class MarketplaceHobTile extends StatelessWidget {
  const MarketplaceHobTile({
    super.key,
    required this.template,
    required this.onTap,
    this.discover = false,
  });

  final MarketplaceHob template;
  final VoidCallback onTap;
  final bool discover;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final lang = Strings.of(context).code;
    final copy = template.copyFor(lang);
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: discover ? 14 : 0,
              vertical: 14,
            ),
            child: Row(
              children: [
                _CatalogAvatar(template: template, size: discover ? 48 : 44),
                SizedBox(width: discover ? 14 : 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        copy.title,
                        style: discover
                            ? theme.textTheme.titleSmall?.copyWith(
                                fontSize: 14,
                                height: 20 / 14,
                                fontWeight: FontWeight.w600,
                              )
                            : theme.textTheme.titleMedium,
                      ),
                      SizedBox(height: discover ? 2 : 3),
                      Text(
                        '${template.nameFor(lang)} · ${copy.role}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontSize: discover ? 13 : null,
                          height: discover ? 18 / 13 : null,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right,
                  size: discover ? 20 : null,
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

class MarketplaceHobView extends StatefulWidget {
  const MarketplaceHobView({super.key, required this.template});

  final MarketplaceHob template;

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
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final template = widget.template;
    final copy = template.copyFor(s.code);
    final installed = context.select<AppState, bool>(
      (app) => app.installedMarketplaceHob(template) != null,
    );
    return PopScope(
      canPop: !_adding,
      child: Scaffold(
        appBar: AppBar(title: Text(s.teamsTitle)),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                Row(
                  children: [
                    _CatalogAvatar(template: template, size: 52),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '${template.nameFor(s.code)} · ${copy.role}',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Semantics(
                  header: true,
                  child: Text(copy.title, style: theme.textTheme.headlineSmall),
                ),
                const SizedBox(height: 8),
                Text(copy.description, style: theme.textTheme.bodyLarge),
                const SizedBox(height: 24),
                _Sample(copy: copy),
              ],
            ),
          ),
        ),
        bottomNavigationBar: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border(top: BorderSide(color: colors.outlineVariant)),
          ),
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Align(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 588),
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
                      onPressed: _adding ? null : () => _add(s.code),
                      child: _adding
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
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

class _CatalogAvatar extends StatelessWidget {
  const _CatalogAvatar({required this.template, required this.size});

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
    if (MediaQuery.disableAnimationsOf(context)) return avatar;
    return Hero(tag: (_CatalogAvatar, template), child: avatar);
  }
}
