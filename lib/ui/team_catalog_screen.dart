import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/hermes_rpc.dart';
import '../api/models.dart';
import '../api/marketplace_hobs.dart';
import '../api/team_catalog.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import '../state/team_import.dart';
import 'hob_avatar.dart';
import 'marketplace_hob_view.dart';
import 'new_hob_screen.dart';
import 'placeholders.dart';
import 'sheets.dart';
import 'theme.dart';

/// The corner radius of every large surface on these pages: cards, covers,
/// notes. Thumbnails and blocks inside them use 12.
const _radius = 18.0;

Color _discoverPanel(ColorScheme colors) => colors.brightness == Brightness.dark
    ? colors.surfaceContainer
    : colors.surfaceContainerLowest;

ThemeData _marketplaceTheme(ThemeData theme) => theme.copyWith(
  textTheme: theme.textTheme.apply(fontFamily: 'Instrument Sans'),
);

TextStyle? _discoverHeading(ThemeData theme) =>
    theme.textTheme.headlineSmall?.copyWith(
      fontFamily: 'Fraunces',
      fontSize: 26,
      height: 32 / 26,
      fontWeight: FontWeight.w500,
      letterSpacing: -0.25,
    );

typedef MarketplaceResult = ({
  TeamImport? team,
  Hob? hob,
  bool createdFromScratch,
});

enum _CatalogTab { hobs, teams }

enum _AddMode { marketplace, custom }

/// Adds a Hob from the Marketplace or creates a custom Hob. Marketplace also
/// offers ready-made teams and their existing import flow.
class TeamCatalogScreen extends StatefulWidget {
  const TeamCatalogScreen({super.key, this.onAdded})
    : _initialCard = null,
      _startWithCustom = false;

  const TeamCatalogScreen._sheet(this._initialCard, this._startWithCustom)
    : onAdded = null;

  /// A callback makes this the Discover tab. Sheets return their result.
  final ValueChanged<MarketplaceResult>? onAdded;
  final TeamCard? _initialCard;
  final bool _startWithCustom;

  /// Returns an added Hob or team, or null when the user closes the screen.
  static Future<MarketplaceResult?> open(
    BuildContext context, {
    TeamCard? card,
    bool startWithCustom = false,
  }) => showScreenSheet<MarketplaceResult>(
    context,
    kind: SheetKind.fullscreen,
    guarded: true,
    builder: (_) => TeamCatalogScreen._sheet(card, startWithCustom),
  );

  @override
  State<TeamCatalogScreen> createState() => _TeamCatalogScreenState();
}

class _TeamCatalogScreenState extends State<TeamCatalogScreen> {
  _AddMode _mode = _AddMode.marketplace;
  bool _creatingCustom = false;
  _CatalogTab _tab = _CatalogTab.hobs;
  List<MarketplaceHob>? _hobs;
  bool _loadingHobs = false;
  bool _hobsFailed = false;
  bool _loadingCards = false;
  List<TeamCard>? _cards;
  String? _cardsError;

  TeamCard? _card;
  TeamPlan? _plan;
  String? _teamError;

  TeamImport? _import;

  @override
  void initState() {
    super.initState();
    if (widget._startWithCustom) _mode = _AddMode.custom;
    if (widget._initialCard case final card?) {
      _openCard(card);
    } else {
      _loadHobs();
    }
  }

  Future<void> _loadHobs() async {
    if (_loadingHobs) return;
    setState(() {
      _loadingHobs = true;
      _hobsFailed = false;
    });
    try {
      final hobs = await context.read<AppState>().teamCatalog.fetchHobs();
      if (mounted) setState(() => _hobs = hobs);
    } catch (_) {
      if (mounted) setState(() => _hobsFailed = true);
    } finally {
      _loadingHobs = false;
    }
  }

  @override
  void dispose() {
    _import?.dispose();
    super.dispose();
  }

  String get _lang => Strings.current.code;

  Future<void> _loadCards() async {
    if (_loadingCards) return;
    setState(() {
      _loadingCards = true;
      _cards = null;
      _cardsError = null;
    });
    try {
      final cards = await context.read<AppState>().teamCatalog.fetchIndex();
      if (mounted) setState(() => _cards = cards);
    } catch (e) {
      if (mounted) setState(() => _cardsError = AppState.describeError(e));
    } finally {
      _loadingCards = false;
    }
  }

  void _selectTab(_CatalogTab tab) {
    setState(() => _tab = tab);
    if (tab == _CatalogTab.teams && _cards == null && _cardsError == null) {
      _loadCards();
    }
  }

  void _finish(MarketplaceResult result) {
    final onAdded = widget.onAdded;
    if (onAdded != null) {
      onAdded(result);
    } else {
      Navigator.pop<MarketplaceResult>(context, result);
    }
  }

  Future<void> _openHob(MarketplaceHob template) async {
    final app = context.read<AppState>();
    final account = app.activeId;
    final hob = await Navigator.of(context).push<Hob>(
      MaterialPageRoute(builder: (_) => MarketplaceHobView(template: template)),
    );
    if (hob != null && mounted && app.activeId == account) {
      _finish((team: null, hob: hob, createdFromScratch: false));
    }
  }

  Future<void> _openAddSheet({
    TeamCard? card,
    bool startWithCustom = false,
  }) async {
    final app = context.read<AppState>();
    final account = app.activeId;
    final result = await TeamCatalogScreen.open(
      context,
      card: card,
      startWithCustom: startWithCustom,
    );
    if (result != null && mounted && app.activeId == account) _finish(result);
  }

  void _createCustomHob() {
    if (widget.onAdded != null) {
      _openAddSheet(startWithCustom: true);
    } else {
      setState(() => _mode = _AddMode.custom);
    }
  }

  Future<void> _openCard(TeamCard card) async {
    final app = context.read<AppState>();
    setState(() {
      _card = card;
      _plan = null;
      _teamError = null;
    });
    try {
      final team = await app.teamCatalog.fetchTeam(card, _lang);
      final plan = await TeamPlan.make(app, team, lang: _lang);
      if (mounted && _card == card) setState(() => _plan = plan);
    } catch (e) {
      if (mounted && _card == card) {
        setState(() => _teamError = AppState.describeError(e));
      }
    }
  }

  void _backToList() {
    if (widget._initialCard != null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _card = null;
      _plan = null;
      _teamError = null;
    });
  }

  /// The picked team's picture, kept for the import page.
  Uri? _cover;

  Future<void> _start(TeamPlan plan) async {
    final app = context.read<AppState>();
    final import = TeamImport(app, plan);
    setState(() {
      _cover = _card == null ? null : app.teamCatalog.coverOf(_card!);
      _import = import;
    });
    await _run(import);
  }

  Future<void> _run(TeamImport import) async {
    final done = await import.run();
    if (done && mounted) {
      _finish((team: import, hob: null, createdFromScratch: false));
    }
  }

  Future<void> _rollback(TeamImport import) async {
    final s = Strings.of(context);
    try {
      await import.rollback();
      if (!mounted) return;
      showToast(context, s.teamDeletedCreated);
      import.dispose();
      setState(() => _import = null);
    } catch (e) {
      if (mounted) {
        showToast(
          context,
          AppState.describeError(e),
          icon: Icons.error_outline,
        );
      }
    }
  }

  /// Leaving a half-made team keeps what was created: say so first.
  Future<void> _askLeave() async {
    final s = Strings.of(context);
    final navigator = Navigator.of(context);
    final leave = await showConfirmSheet(
      context,
      title: s.teamLeaveTitle,
      confirmLabel: s.teamLeave,
      cancelLabel: s.teamFinish,
    );
    if (leave && mounted) navigator.pop();
  }

  Widget? _teamDetail(TeamCatalogClient catalog) {
    final import = _import;
    if (import != null) {
      return ListenableBuilder(
        listenable: import,
        builder: (context, _) => PopScope(
          canPop: !import.running && import.created.isEmpty,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && !import.running) _askLeave();
          },
          child: _ImportView(
            import: import,
            cover: _cover,
            onRetry: () => _run(import),
            onRollback: () => _rollback(import),
          ),
        ),
      );
    }
    final card = _card;
    if (card != null) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _backToList();
        },
        child: Theme(
          data: _marketplaceTheme(Theme.of(context)),
          child: _TeamView(
            card: card,
            cover: catalog.coverOf(card),
            plan: _plan,
            error: _teamError,
            onBack: _backToList,
            onRetry: () => _openCard(card),
            onAdd: _start,
          ),
        ),
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final catalog = context.read<AppState>().teamCatalog;
    final embedded = widget.onAdded != null;
    final catalogView = _CatalogView(
      discover: embedded,
      tab: _tab,
      onTab: _selectTab,
      onHob: _openHob,
      hobs: _hobs,
      hobsFailed: _hobsFailed,
      onRetryHobs: _loadHobs,
      onCreateCustomHob: _createCustomHob,
      cards: _cards,
      error: _cardsError,
      coverOf: catalog.coverOf,
      onRetry: _loadCards,
      onOpen: embedded ? (card) => _openAddSheet(card: card) : _openCard,
    );
    if (embedded) {
      return Theme(
        data: _marketplaceTheme(Theme.of(context)),
        child: Scaffold(
          appBar: AppBar(
            title: const _DiscoverTitle(),
            titleSpacing: 20,
            centerTitle: false,
            toolbarHeight: textBarHeight(context, text: 50, rest: 22),
            actions: [
              _DiscoverAddButton(onPressed: _createCustomHob),
              const SizedBox(width: 16),
            ],
          ),
          body: catalogView,
        ),
      );
    }
    final detail = _teamDetail(catalog);
    return Stack(
      fit: StackFit.expand,
      children: [
        Visibility(
          visible: detail == null,
          maintainState: true,
          child: Scaffold(
            appBar: AppBar(
              leading: inSheet(context) ? const CloseButton() : null,
              title: Text(s.addHobTitle),
              centerTitle: false,
            ),
            body: Column(
              children: [
                Align(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 620),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: _AddModeSwitch(
                        mode: _mode,
                        onChanged: _creatingCustom
                            ? null
                            : (mode) => setState(() => _mode = mode),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Visibility(
                        visible: _mode == _AddMode.marketplace,
                        maintainState: true,
                        child: catalogView,
                      ),
                      Visibility(
                        visible: _mode == _AddMode.custom,
                        maintainState: true,
                        child: NewHobForm(
                          guardDismissal: detail == null,
                          onCreatingChanged: (creating) =>
                              setState(() => _creatingCustom = creating),
                          onCreated: (hob) => _finish((
                            team: null,
                            hob: hob,
                            createdFromScratch: true,
                          )),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        ?detail,
      ],
    );
  }
}

class _DiscoverTitle extends StatelessWidget {
  const _DiscoverTitle();

  @override
  Widget build(BuildContext context) {
    final (connection, account) = context
        .select<AppState, (ConnectionStatus, String?)>(
          (app) => (app.connection, app.activeAccount?.label),
        );
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final s = Strings.of(context);
    final (status, color, icon) = switch (connection) {
      ConnectionStatus.connected => (s.connected, colors.primary, Icons.circle),
      ConnectionStatus.connecting => (
        s.connecting,
        colors.secondary,
        Icons.sync,
      ),
      ConnectionStatus.disconnected => (
        s.disconnected,
        colors.error,
        Icons.cloud_off_outlined,
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(s.discover, style: _discoverHeading(theme)),
        const SizedBox(height: 2),
        Row(
          children: [
            Icon(
              icon,
              size: connection == ConnectionStatus.connected ? 8 : 14,
              color: color,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                account == null ? status : '$status · $account',
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: color,
                  fontSize: 12,
                  height: 16 / 12,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DiscoverAddButton extends StatelessWidget {
  const _DiscoverAddButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: Strings.of(context).createCustomHob,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      icon: SizedBox.square(
        dimension: 40,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: _discoverPanel(colors),
            shape: CircleBorder(side: BorderSide(color: colors.outlineVariant)),
          ),
          child: Icon(
            Icons.person_add_alt_outlined,
            size: 20,
            color: colors.onSurface,
          ),
        ),
      ),
    );
  }
}

class _AddModeSwitch extends StatelessWidget {
  const _AddModeSwitch({required this.mode, required this.onChanged});

  final _AddMode mode;
  final ValueChanged<_AddMode>? onChanged;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: colors.surfaceContainerHigh,
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            for (final (value, label, icon) in [
              (_AddMode.marketplace, s.teamsTitle, Icons.storefront_outlined),
              (_AddMode.custom, s.customHob, Icons.person_outline),
            ])
              Expanded(
                child: Semantics(
                  selected: value == mode,
                  child: TextButton(
                    onPressed: onChanged == null
                        ? null
                        : () => onChanged!(value),
                    style: TextButton.styleFrom(
                      foregroundColor: value == mode
                          ? colors.onPrimary
                          : colors.onSurfaceVariant,
                      backgroundColor: value == mode ? colors.primary : null,
                      disabledForegroundColor: value == mode
                          ? colors.onPrimary
                          : colors.onSurfaceVariant,
                      disabledBackgroundColor: value == mode
                          ? colors.primary
                          : null,
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 8,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(icon, size: 17),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(label, textAlign: TextAlign.center),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A scrolling column that can be capped for use in a sheet.
class _Body extends StatelessWidget {
  const _Body({
    required this.children,
    this.maxWidth = 620,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 32),
  });

  final List<Widget> children;
  final double maxWidth;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: ListView(primary: false, padding: padding, children: children),
    ),
  );
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: cs.errorContainer,
        borderRadius: BorderRadius.circular(_radius),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(message, style: TextStyle(color: cs.onErrorContainer)),
          ),
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(foregroundColor: cs.onErrorContainer),
              child: Text(Strings.of(context).retry),
            ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 12),
      child: Semantics(
        header: true,
        child: Text(text, style: _discoverHeading(Theme.of(context))),
      ),
    );
  }
}

// --- the catalog ------------------------------------------------------------

class _CatalogView extends StatelessWidget {
  const _CatalogView({
    required this.discover,
    required this.tab,
    required this.onTab,
    required this.onHob,
    required this.hobs,
    required this.hobsFailed,
    required this.onRetryHobs,
    required this.onCreateCustomHob,
    required this.cards,
    required this.error,
    required this.coverOf,
    required this.onRetry,
    required this.onOpen,
  });

  final bool discover;
  final _CatalogTab tab;
  final ValueChanged<_CatalogTab> onTab;
  final ValueChanged<MarketplaceHob> onHob;
  final List<MarketplaceHob>? hobs;
  final bool hobsFailed;
  final VoidCallback onRetryHobs;
  final VoidCallback onCreateCustomHob;
  final List<TeamCard>? cards;
  final String? error;
  final Uri? Function(TeamCard card) coverOf;
  final VoidCallback onRetry;
  final ValueChanged<TeamCard> onOpen;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final theme = Theme.of(context);
    final list = cards;
    final tiles = [
      for (final template in hobs ?? const <MarketplaceHob>[])
        MarketplaceHobTile(
          template: template,
          onTap: () => onHob(template),
          discover: discover,
        ),
    ];
    return _Body(
      maxWidth: discover
          ? double.infinity
          : tab == _CatalogTab.hobs
          ? 620
          : 980,
      padding: discover
          ? const EdgeInsets.fromLTRB(20, 0, 20, 32)
          : const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        _CatalogTabs(tab: tab, onTab: onTab, discover: discover),
        SizedBox(height: discover ? 16 : 12),
        if (discover || tab == _CatalogTab.hobs) ...[
          Semantics(
            header: true,
            child: Text(
              s.marketplaceTaskHeading,
              style: discover
                  ? _discoverHeading(theme)
                  : theme.textTheme.headlineSmall,
            ),
          ),
          SizedBox(height: discover ? 24 : 10),
        ],
        if (tab == _CatalogTab.hobs) ...[
          if (hobsFailed)
            _ErrorBox(message: s.marketplaceLoadFailed, onRetry: onRetryHobs)
          else if (hobs == null)
            const _CatalogSkeleton()
          else if (hobs!.isEmpty)
            _EmptyCatalog(
              message: s.marketplaceHobsEmpty,
              actionLabel: s.marketplaceCreateCustomHob,
              onAction: onCreateCustomHob,
            )
          else if (discover)
            _DiscoverRows(children: tiles)
          else
            for (final (index, tile) in tiles.indexed) ...[
              if (index > 0) const Divider(height: 1),
              tile,
            ],
        ] else ...[
          if (!discover) ...[
            Text(
              s.teamsIntro,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (error != null)
            _ErrorBox(message: s.teamsLoadFailed(error!), onRetry: onRetry)
          else if (list == null)
            const _CatalogSkeleton()
          else if (list.isEmpty)
            _EmptyCatalog(
              message: s.teamsEmpty,
              actionLabel: s.marketplaceBrowseHobs,
              onAction: () => onTab(_CatalogTab.hobs),
            )
          else if (discover)
            _DiscoverRows(
              children: [
                for (final card in list)
                  _DiscoverTeamTile(
                    card: card,
                    cover: coverOf(card),
                    onTap: () => onOpen(card),
                  ),
              ],
            )
          else
            _RowGrid(
              children: [
                for (final card in list)
                  _TeamRow(
                    card: card,
                    cover: coverOf(card),
                    onTap: () => onOpen(card),
                  ),
              ],
            ),
        ],
      ],
    );
  }
}

class _DiscoverRows extends StatelessWidget {
  const _DiscoverRows({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: _discoverPanel(colors),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (index, child) in children.indexed) ...[
            if (index > 0) Divider(height: 1, color: colors.outlineVariant),
            child,
          ],
        ],
      ),
    );
  }
}

class _DiscoverTeamTile extends StatelessWidget {
  const _DiscoverTeamTile({
    required this.card,
    required this.cover,
    required this.onTap,
  });

  final TeamCard card;
  final Uri? cover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final summary = card.summary.pick(s.code);
    final travel = card.tags.contains('travel');
    final subtitle = summary.isNotEmpty
        ? summary
        : card.members > 0
        ? s.teamMemberCount(card.members)
        : '';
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
                  child: _Cover(
                    uri: cover,
                    radius: 16,
                    aspectRatio: 4 / 3,
                    placeholder: ColoredBox(
                      color: travel
                          ? colors.tertiaryContainer
                          : colors.primaryContainer,
                      child: Center(
                        child: Icon(
                          travel
                              ? Icons.luggage_outlined
                              : Icons.groups_outlined,
                          color: travel
                              ? colors.onTertiaryContainer
                              : colors.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        card.name.pick(s.code),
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

class _EmptyCatalog extends StatelessWidget {
  const _EmptyCatalog({
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
    child: Column(
      children: [
        Text(message, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        FilledButton.tonal(
          onPressed: onAction,
          child: Text(actionLabel, textAlign: TextAlign.center),
        ),
      ],
    ),
  );
}

class _CatalogTabs extends StatelessWidget {
  const _CatalogTabs({
    required this.tab,
    required this.onTab,
    required this.discover,
  });

  final _CatalogTab tab;
  final ValueChanged<_CatalogTab> onTab;
  final bool discover;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final colors = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      children: [
        for (final (value, label) in [
          (_CatalogTab.hobs, s.hobsTitle),
          (_CatalogTab.teams, s.teamsSection),
        ])
          ChoiceChip(
            label: Text(label),
            selected: value == tab,
            selectedColor: discover ? colors.primary : colors.primaryContainer,
            backgroundColor: discover ? _discoverPanel(colors) : null,
            side: discover
                ? BorderSide(
                    color: value == tab
                        ? colors.primary
                        : colors.outlineVariant,
                  )
                : null,
            padding: discover
                ? const EdgeInsets.symmetric(horizontal: 12, vertical: 3)
                : null,
            labelStyle: TextStyle(
              color: value == tab
                  ? (discover ? colors.onPrimary : colors.onPrimaryContainer)
                  : (discover ? colors.onSurface : colors.onSurfaceVariant),
              fontSize: discover ? 14 : null,
              fontWeight: discover ? FontWeight.w600 : null,
            ),
            onSelected: (_) => onTab(value),
          ),
      ],
    );
  }
}

/// A team's picture with a placeholder while it loads or if it is unavailable.
class _Cover extends StatelessWidget {
  const _Cover({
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

class _TeamRow extends StatelessWidget {
  const _TeamRow({
    required this.card,
    required this.cover,
    required this.onTap,
  });

  final TeamCard card;
  final Uri? cover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final name = card.name.pick(s.code);
    final summary = card.summary.pick(s.code);
    return Semantics(
      button: true,
      label: [
        name,
        if (summary.isNotEmpty) summary,
        if (card.members > 0) s.teamMemberCount(card.members),
      ].join('. '),
      excludeSemantics: true,
      child: Material(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(_radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                SizedBox(width: 112, child: _Cover(uri: cover, radius: 12)),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (summary.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          summary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                      if (card.faces.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        _FaceStack(
                          faces: [
                            for (final (i, f) in card.faces.indexed)
                              ('${card.id}-$i', f),
                          ],
                          size: 22,
                        ),
                      ],
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, size: 20, color: cs.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Rows one under another on a phone, two side by side once there is room.
class _RowGrid extends StatelessWidget {
  const _RowGrid({required this.children});

  final List<Widget> children;

  static const _gap = 12.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final columns = c.maxWidth >= 720 ? 2 : 1;
      final width = (c.maxWidth - _gap * (columns - 1)) / columns;
      return Wrap(
        spacing: _gap,
        runSpacing: _gap,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

/// The shelf while the catalog loads: rows shaped like the real ones.
class _CatalogSkeleton extends StatelessWidget {
  const _CatalogSkeleton();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget row() => Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(_radius),
      ),
      child: const Row(
        children: [
          SkeletonBox(width: 112, height: 63, radius: 12),
          SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(width: 140, height: 16),
                SizedBox(height: 8),
                SkeletonBox(height: 12),
                SizedBox(height: 6),
                SkeletonBox(width: 90, height: 12),
              ],
            ),
          ),
        ],
      ),
    );
    return SkeletonPulse(
      child: _RowGrid(children: [for (var i = 0; i < 4; i++) row()]),
    );
  }
}

/// The members' faces side by side, overlapping a little: the team at a
/// glance, the way it will look in the Hob list. Each face is a name (it
/// seeds a face without a shape) and the face the catalog gives it.
class _FaceStack extends StatelessWidget {
  const _FaceStack({required this.faces, this.size = 36});

  final List<(String, TeamFace)> faces;
  final double size;

  @override
  Widget build(BuildContext context) {
    final step = size * 0.78;
    return SizedBox(
      width: size + step * (faces.length - 1),
      height: size,
      child: Stack(
        children: [
          for (final (i, (name, face)) in faces.indexed)
            Positioned(
              left: step * i,
              child: HobAvatar(
                hob: Hob(name: name, displayName: name),
                size: size,
                face: HobAvatar.resolve(
                  name: name,
                  shape: face.shape,
                  color: face.color,
                  custom: true,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// --- one team ---------------------------------------------------------------

/// A team's page: its picture, who joins and what they will do, and the
/// one button that adds it.
class _TeamView extends StatelessWidget {
  const _TeamView({
    required this.card,
    required this.cover,
    required this.plan,
    required this.error,
    required this.onBack,
    required this.onRetry,
    required this.onAdd,
  });

  final TeamCard card;
  final Uri? cover;
  final TeamPlan? plan;
  final String? error;
  final VoidCallback onBack;
  final VoidCallback onRetry;
  final ValueChanged<TeamPlan> onAdd;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final p = plan;
    final lang = s.code;
    final summary = card.summary.pick(lang);
    final description = p?.team.description.pick(lang) ?? '';
    final topInset = MediaQuery.paddingOf(context).top;
    return Scaffold(
      bottomNavigationBar: p == null
          ? null
          : DecoratedBox(
              decoration: BoxDecoration(
                color: cs.surface,
                border: Border(top: BorderSide(color: cs.outlineVariant)),
              ),
              child: SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(20, 10, 20, 8),
                child: Align(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 580),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 52),
                          textStyle: theme.textTheme.labelLarge,
                        ),
                        onPressed: () => onAdd(p),
                        icon: const Icon(Icons.group_add_outlined),
                        label: Text(s.addTeam),
                      ),
                    ),
                  ),
                ),
              ),
            ),
      body: SafeArea(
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
                          backgroundColor: cs.surface,
                          foregroundColor: cs.onSurface,
                        ),
                      ),
                    ),
                    expandedHeight: (constraints.maxWidth * 9 / 16 - topInset)
                        .clamp(kToolbarHeight, double.infinity),
                    backgroundColor: cs.surface,
                    surfaceTintColor: Colors.transparent,
                    scrolledUnderElevation: 0,
                    flexibleSpace: Stack(
                      fit: StackFit.expand,
                      children: [
                        FlexibleSpaceBar(background: _Cover(uri: cover)),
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
                                      cs.surface,
                                      cs.surface.withValues(alpha: 0.85),
                                      cs.surface.withValues(alpha: 0),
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
                    sliver: SliverList.list(
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            card.name.pick(lang),
                            style: _discoverHeading(theme),
                          ),
                        ),
                        if (summary.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            summary,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (error != null) ...[
                          const SizedBox(height: 16),
                          _ErrorBox(
                            message: s.teamsLoadFailed(error!),
                            onRetry: onRetry,
                          ),
                        ] else if (p == null)
                          const _TeamSkeleton()
                        else ...[
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              _FaceStack(
                                faces: [
                                  for (final m in p.members)
                                    (m.handle, m.spec.face),
                                ],
                              ),
                              const SizedBox(width: 12),
                              Flexible(
                                child: Text(
                                  s.teamMemberCount(p.members.length),
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (description.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            Text(description, style: theme.textTheme.bodyLarge),
                          ],
                          const SizedBox(height: 16),
                          _DiscoverRows(
                            children: [
                              _InfoRow(
                                icon: Icons.folder_outlined,
                                text: s.teamFolder(p.folderName),
                              ),
                              if (p.jobCount > 0)
                                _InfoRow(
                                  icon: Icons.schedule,
                                  text: s.teamJobsOff,
                                ),
                            ],
                          ),
                          _SectionLabel(s.teamMembersHeading),
                          for (final m in p.members)
                            _MemberTile(plan: p, member: m),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A team's page while it loads: lines where the faces and text will be.
class _TeamSkeleton extends StatelessWidget {
  const _TeamSkeleton();

  @override
  Widget build(BuildContext context) => const SkeletonPulse(
    child: Padding(
      padding: EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonBox(width: 160, height: 36, radius: 18),
          SizedBox(height: 18),
          SkeletonBox(height: 14),
          SizedBox(height: 8),
          SkeletonBox(height: 14),
          SizedBox(height: 8),
          SkeletonBox(width: 200, height: 14),
          SizedBox(height: 20),
          SkeletonBox(height: 96, radius: _radius),
        ],
      ),
    ),
  );
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Icon(icon, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}

/// A member as it will be created: face, role and handle, unfolding to its
/// instructions and jobs.
class _MemberTile extends StatelessWidget {
  const _MemberTile({required this.plan, required this.member});

  final TeamPlan plan;
  final PlannedMember member;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final spec = member.spec;
    final title = spec.title.pick(plan.lang);
    final description = spec.description.pick(plan.lang);
    final soul = plan.soulOf(member);
    final mono = theme.textTheme.bodySmall?.copyWith(
      fontFamily: 'GeistMono',
      height: 1.45,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: _discoverPanel(cs),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: cs.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          leading: HobAvatar(
            hob: Hob(name: member.handle, displayName: title),
            size: 40,
            face: HobAvatar.resolve(
              name: member.handle,
              shape: spec.face.shape,
              color: spec.face.color,
              custom: true,
            ),
          ),
          title: Text(title),
          subtitle: Text(
            [
              '@${member.handle}',
              if (description.isNotEmpty) description,
            ].join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (member.handle != spec.handle)
              _Note(s.teamHandleTaken(spec.handle)),
            if (member.model != null) _Note(s.teamModel(member.model!)),
            if (soul.isNotEmpty) ...[
              _SubLabel(s.teamInstructions),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SelectableText(soul, style: mono),
              ),
            ],
            if (spec.jobs.isNotEmpty) ...[
              _SubLabel(s.teamJobsHeading),
              for (final job in spec.jobs)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${job.name.pick(plan.lang)} · ${job.schedule}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      SelectableText(
                        plan.resolve(job.prompt.pick(plan.lang)),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SubLabel extends StatelessWidget {
  const _SubLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 6),
      child: Text(
        text,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

// --- the import -------------------------------------------------------------

class _ImportView extends StatelessWidget {
  const _ImportView({
    required this.import,
    required this.cover,
    required this.onRetry,
    required this.onRollback,
  });

  final TeamImport import;
  final Uri? cover;
  final VoidCallback onRetry;
  final VoidCallback onRollback;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final theme = Theme.of(context);
    final plan = import.plan;
    final error = import.error;
    final stopped = import.failed && !import.running;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: stopped && inSheet(context) ? const CloseButton() : null,
        title: Text(plan.team.name.pick(plan.lang)),
      ),
      body: _Body(
        children: [
          _Cover(uri: cover, radius: _radius),
          const SizedBox(height: 20),
          Text(
            stopped
                ? s.teamImportFailed(AppState.describeError(error ?? ''))
                : s.teamImporting,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: import.steps.isEmpty
                ? null
                : import.doneCount / import.steps.length,
            borderRadius: BorderRadius.circular(4),
          ),
          const SizedBox(height: 16),
          for (final step in import.steps) _StepRow(step: step, plan: plan),
          if (stopped) ...[
            const SizedBox(height: 20),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                FilledButton(onPressed: onRetry, child: Text(s.teamFinish)),
                if (import.created.isNotEmpty)
                  TextButton(
                    onPressed: onRollback,
                    child: Text(s.teamDeleteCreated),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.step, required this.plan});

  final TeamStep step;
  final TeamPlan plan;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final member = step.kind == TeamStepKind.member
        ? plan.members.firstWhere((m) => m.handle == step.label)
        : null;
    final (IconData kindIcon, String label) = switch (step.kind) {
      TeamStepKind.member => (
        Icons.person_outline,
        '${member!.spec.title.pick(plan.lang)} · @${member.handle}',
      ),
      TeamStepKind.job => (Icons.schedule, step.label),
      TeamStepKind.group => (Icons.forum_outlined, step.label),
    };
    final status = switch (step.state) {
      TeamStepState.pending => Icon(
        Icons.circle_outlined,
        size: 20,
        color: cs.outlineVariant,
      ),
      TeamStepState.running => const SizedBox.square(
        dimension: 20,
        child: Padding(
          padding: EdgeInsets.all(2),
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
      TeamStepState.done => Icon(
        Icons.check_circle,
        size: 20,
        color: cs.primary,
      ),
      TeamStepState.warning => Icon(
        Icons.warning_amber_rounded,
        size: 20,
        color: cs.secondary,
      ),
      TeamStepState.failed => Icon(Icons.error, size: 20, color: cs.error),
    };
    final warning = step.state == TeamStepState.warning
        ? (step.kind == TeamStepKind.job
              ? s.teamStepJobNotPaused
              : s.teamStepLookRefused)
        : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          status,
          const SizedBox(width: 12),
          Icon(kindIcon, size: 20, color: cs.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: theme.textTheme.bodyMedium),
                if (warning != null)
                  Text(
                    warning,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
