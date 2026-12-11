import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/group_models.dart';
import '../api/hermes_rpc.dart';
import '../api/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import '../state/credentials_store.dart';
import '../state/share_inbox.dart';
import 'accounts_ui.dart';
import 'attention_screen.dart';
import 'floating_attention.dart';
import 'hob_avatar.dart';
import 'chat_screen.dart';
import 'format.dart';
import 'group_chat_screen.dart';
import 'new_group_sheet.dart';
import 'placeholders.dart';
import 'settings_screen.dart';
import 'share_target_sheet.dart';
import 'sheets.dart';
import 'team_catalog_screen.dart';
import 'theme.dart';
import 'welcome_sheet.dart';

enum _HomeTab { hobs, discover, account }

const _rosterInsets = EdgeInsets.symmetric(horizontal: 20);
Color _dashboardPanelColor(ColorScheme colors) =>
    colors.brightness == Brightness.dark
    ? colors.surfaceContainer
    : colors.surfaceContainerLowest;

/// Hob roster grouped into the user's folders. On wide screens the chat
/// opens beside the list; on narrow screens it opens on its own.
class HobsScreen extends StatefulWidget {
  const HobsScreen({super.key});

  @override
  State<HobsScreen> createState() => _HobsScreenState();
}

class _HobsScreenState extends State<HobsScreen> {
  String? _selected;
  bool _wide = false;
  _HomeTab _tab = _HomeTab.hobs;
  bool _visitedDiscover = false;

  void _selectTab(_HomeTab tab) {
    if (_tab == tab) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _tab = tab;
      if (tab == _HomeTab.discover) _visitedDiscover = true;
    });
    if (_wide) _syncOpenChat();
  }

  void _syncOpenChat() {
    final app = context.read<AppState>();
    final visible = _wide && _tab == _HomeTab.hobs;
    final hob = visible ? app.hobNamed(_selected ?? '')?.name : null;
    final room = visible ? app.groupById(_selectedGroup ?? '')?.roomId : null;
    if (app.openHob != hob) app.setOpenHob(hob);
    if (app.openGroup != room) app.setOpenGroup(room);
  }

  /// The share last offered, so one share opens the picker once.
  List<SharedItem>? _offeredShare;

  /// Room id of the group chat open beside the list (wide screens).
  String? _selectedGroup;

  static const _splitBreakpoint = 840.0;

  /// Width of the list beside a chat on wide windows: dragged by the line
  /// between them, kept on this device.
  double _paneWidth = 340;
  static const _paneMin = 280.0;
  static const _paneMax = 520.0;
  static const _paneKey = 'listPaneWidth';

  /// The search field, for the keyboard shortcut that jumps into it.
  final _searchFocus = FocusNode();
  final _rosterKey = GlobalKey<_HobListState>();

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final w = p.getDouble(_paneKey);
      if (w != null && mounted) {
        setState(() => _paneWidth = w.clamp(_paneMin, _paneMax));
      }
    });
  }

  @override
  void dispose() {
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _savePaneWidth() async =>
      (await SharedPreferences.getInstance()).setDouble(_paneKey, _paneWidth);

  /// ⌘ on Apple keyboards, Ctrl elsewhere.
  static SingleActivator _shortcut(LogicalKeyboardKey key) {
    final apple = switch (defaultTargetPlatform) {
      TargetPlatform.macOS || TargetPlatform.iOS => true,
      _ => false,
    };
    return SingleActivator(key, meta: apple, control: !apple);
  }

  /// A share from another app: once the Hob list is visible (signed in,
  /// unlocked), ask which Hob gets it and open that chat with it in the
  /// composer.
  bool _welcomeChecked = false;

  /// A share is waiting for its Hob (or was just offered).
  bool get _sharePending {
    try {
      return context.read<ShareInbox>().pending != null;
    } on ProviderNotFoundException {
      return false;
    }
  }

  /// The first time a signed-in list has loaded on this device.
  void _maybeWelcome(AppState app) {
    // Not over something the user came for: a share to place, a chat a
    // notification opens.
    if (_welcomeChecked ||
        app.phase != AuthPhase.signedIn ||
        app.locked ||
        app.loadingHobs ||
        app.hasPendingChat ||
        _sharePending) {
      return;
    }
    _welcomeChecked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) maybeShowWelcome(context, app.hobs);
    });
  }

  void _maybeOfferShare(AppState app) {
    ShareInbox? inbox;
    try {
      inbox = context.watch<ShareInbox>();
    } on ProviderNotFoundException {
      return;
    }
    final items = inbox.pending;
    if (items == null || app.locked || identical(items, _offeredShare)) {
      return;
    }
    _offeredShare = items;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _offerShare(inbox!, items),
    );
  }

  Future<void> _offerShare(ShareInbox inbox, List<SharedItem> items) async {
    if (!mounted) return;
    final app = context.read<AppState>();
    Navigator.of(context).popUntil((r) => r.isFirst);
    final hob = await showShareTargetSheet(context, items);
    if (!mounted) return;
    if (hob == null) {
      inbox.dismiss();
      return;
    }
    await inbox.deliverTo(app.draftFor(hob));
    if (mounted) unawaited(_open(hob, _wide));
  }

  Future<void> _open(Hob hob, bool wide) async {
    final app = context.read<AppState>();
    if (wide) {
      setState(() {
        _selected = hob.name;
        _selectedGroup = null;
      });
      _selectTab(_HomeTab.hobs);
      _syncOpenChat();
      return;
    }
    _selectTab(_HomeTab.hobs);
    _searchFocus.unfocus();
    app.setOpenGroup(null);
    app.setOpenHob(hob.name);
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => ChatScreen(hob: hob)));
    if (!mounted) return;
    // A notification may have replaced this chat with another one already.
    if (app.openHob == hob.name) app.setOpenHob(null);
    app.refreshHobs(silent: true);
  }

  bool _openingPending = false;

  /// A tapped notification: once the lock is gone and the hob (or group) is
  /// known, show its chat on top of the list (closing whatever was open above
  /// it).
  void _openPending(bool wide) {
    if (_openingPending) return;
    _openingPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _openingPending = false;
      if (!mounted) return;
      final app = context.read<AppState>();
      final hob = app.takePendingChat();
      if (hob != null) {
        Navigator.of(context).popUntil((r) => r.isFirst);
        _open(hob, wide);
        return;
      }
      final room = app.takePendingGroup();
      if (room == null) return;
      Navigator.of(context).popUntil((r) => r.isFirst);
      _openGroup(room, wide);
    });
  }

  Future<void> _openGroup(GroupRoom room, bool wide) async {
    final app = context.read<AppState>();
    if (wide) {
      setState(() {
        _selectedGroup = room.roomId;
        _selected = null;
      });
      _selectTab(_HomeTab.hobs);
      _syncOpenChat();
      return;
    }
    _selectTab(_HomeTab.hobs);
    _searchFocus.unfocus();
    app.setOpenHob(null);
    app.setOpenGroup(room.roomId);
    final account = app.activeId;
    final created = await Navigator.of(context).push<GroupRoom>(
      MaterialPageRoute(
        builder: (context) => GroupChatScreen(
          room: room,
          onGroupCreated: (created) => Navigator.of(context).pop(created),
        ),
      ),
    );
    if (!mounted || app.activeId != account) return;
    // A notification may have replaced this group with another chat already.
    if (app.openGroup == room.roomId) app.setOpenGroup(null);
    if (created != null) await _openGroup(created, _wide);
  }

  /// Opens the Hob or team chat after adding it from the catalog or form.
  Future<void> _newHob(bool wide) async {
    final app = context.read<AppState>();
    final account = app.activeId;
    final result = await TeamCatalogScreen.open(context);
    if (result == null || !mounted || app.activeId != account) return;
    await _openAdded(result, wide);
  }

  Future<void> _openAdded(MarketplaceResult result, bool wide) async {
    final s = Strings.of(context);
    final app = context.read<AppState>();
    if (result.hob case final hob?) {
      if (result.createdFromScratch) {
        showToast(context, s.hobCreated(hob.displayName));
      }
      await _open(hob, wide);
      return;
    }
    final import = result.team!;
    showToast(
      context,
      s.teamReady(import.plan.team.name.pick(import.plan.lang)),
    );
    final room = import.room;
    if (room != null) {
      await _openGroup(room, wide);
      return;
    }
    final first = import.created.isEmpty
        ? null
        : app.hobNamed(import.created.first);
    if (first != null) await _open(first, wide);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    _maybeOfferShare(app);
    _maybeWelcome(app);
    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= _splitBreakpoint;
        if (wide != _wide) {
          _wide = wide;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && ModalRoute.of(context)?.isCurrent == true) {
              _syncOpenChat();
            }
          });
        }
        if (app.hasPendingChat && !app.locked) {
          _openPending(wide);
        }
        // Hidden hobs stay open too: they can be opened from their group.
        final name = _selected;
        final selected = name == null ? null : app.hobNamed(name);
        final group = _selectedGroup == null
            ? null
            : app.groupById(_selectedGroup!);
        final list = _HobList(
          key: _rosterKey,
          searchFocus: _searchFocus,
          onDiscover: () => _selectTab(_HomeTab.discover),
          onNewHob: () => _newHob(wide),
          selected: wide ? _selected : null,
          heroes: !wide,
          selectedGroup: wide ? _selectedGroup : null,
          onOpen: (b) => _open(b, wide),
          onOpenGroup: (r) => _openGroup(r, wide),
          onDeleted: (hob) {
            if (_selected == hob.name) setState(() => _selected = null);
          },
        );
        // Keyboard: new Hob, find, settings. Over both panes, so they work
        // with the cursor in a chat too.
        Widget keys(Widget child) => CallbackShortcuts(
          bindings: {
            _shortcut(LogicalKeyboardKey.keyN): () => _newHob(wide),
            _shortcut(LogicalKeyboardKey.keyK): () {
              _selectTab(_HomeTab.hobs);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _searchFocus.requestFocus();
              });
            },
            _shortcut(LogicalKeyboardKey.comma): () =>
                _selectTab(_HomeTab.account),
          },
          child: Focus(autofocus: true, child: child),
        );
        if (!wide) return keys(_home(context, app, list));
        final pane = _paneWidth.clamp(
          _paneMin,
          (c.maxWidth - 360).clamp(_paneMin, _paneMax),
        );
        return keys(
          _home(
            context,
            app,
            Row(
              children: [
                SizedBox(width: pane, child: list),
                _PaneDivider(
                  onDrag: (dx) => setState(
                    () => _paneWidth = (pane + dx).clamp(_paneMin, _paneMax),
                  ),
                  onDone: _savePaneWidth,
                ),
                Expanded(
                  child: group != null
                      ? GroupChatScreen(
                          key: ValueKey('group:${group.roomId}'),
                          room: group,
                          embedded: true,
                          onClosed: () => setState(() => _selectedGroup = null),
                          onGroupCreated: (room) => _openGroup(room, _wide),
                        )
                      : selected == null
                      ? const _EmptyDetail()
                      : ChatScreen(
                          key: ValueKey(selected.name),
                          hob: selected,
                          embedded: true,
                        ),
                ),
              ],
            ),
            rosterWidth: pane,
          ),
        );
      },
    );
  }

  Widget _home(
    BuildContext context,
    AppState app,
    Widget roster, {
    double? rosterWidth,
  }) {
    void openAttention() => Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => AttentionScreen(
          onOpenHob: (hob) {
            final current = app.hobNamed(hob.name);
            if (current == null || app.locked) return;
            if (_wide) Navigator.of(context).pop();
            _open(current, _wide);
          },
          onOpenGroup: (room) {
            final current = app.groupById(room.roomId);
            if (current == null || app.locked) return;
            if (_wide) Navigator.of(context).pop();
            _openGroup(current, _wide);
          },
        ),
      ),
    );

    Widget destination(_HomeTab tab, Widget child) => TickerMode(
      enabled: _tab == tab,
      child: ExcludeFocus(
        excluding: _tab != tab,
        child: HeroMode(
          enabled: _tab == tab,
          child: tab == _HomeTab.hobs
              ? child
              : PrimaryScrollController.none(child: child),
        ),
      ),
    );

    return PopScope(
      canPop: _tab == _HomeTab.hobs,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _selectTab(_HomeTab.hobs);
      },
      child: Scaffold(
        body: IndexedStack(
          index: _tab.index,
          sizing: StackFit.expand,
          children: [
            destination(
              _HomeTab.hobs,
              FloatingAttention(
                count: app.attentionCount,
                onOpen: openAttention,
                topInset:
                    MediaQuery.paddingOf(context).top +
                    _HobListState._toolbarHeight(context),
                rosterWidth: rosterWidth,
                child: roster,
              ),
            ),
            destination(
              _HomeTab.discover,
              _visitedDiscover
                  ? TeamCatalogScreen(
                      onAdded: (result) => _openAdded(result, _wide),
                    )
                  : const SizedBox.shrink(),
            ),
            destination(
              _HomeTab.account,
              SettingsScreen(accountActions: _AccountButton(app: app)),
            ),
          ],
        ),
        bottomNavigationBar: _navigation(context),
      ),
    );
  }

  Widget _navigation(BuildContext context) {
    final s = Strings.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: _dashboardPanelColor(cs),
        border: Border(top: BorderSide(color: cs.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: _rosterInsets,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Row(
                        children: [
                          for (final tab in _HomeTab.values)
                            Expanded(
                              child: AnimatedContainer(
                                duration:
                                    MediaQuery.disableAnimationsOf(context)
                                    ? Duration.zero
                                    : const Duration(milliseconds: 120),
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 6,
                                ),
                                decoration: ShapeDecoration(
                                  color: _tab == tab
                                      ? cs.primaryContainer
                                      : Colors.transparent,
                                  shape: const StadiumBorder(),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  NavigationBarTheme(
                    data: NavigationBarThemeData(
                      iconTheme: WidgetStateProperty.resolveWith((states) {
                        return IconThemeData(
                          color: states.contains(WidgetState.selected)
                              ? cs.onPrimaryContainer
                              : cs.onSurfaceVariant,
                        );
                      }),
                      labelTextStyle: WidgetStateProperty.resolveWith((states) {
                        final selected = states.contains(WidgetState.selected);
                        return theme.textTheme.labelMedium?.copyWith(
                          fontFamily: 'Instrument Sans',
                          fontSize: 12,
                          height: 16 / 12,
                          color: selected
                              ? cs.onPrimaryContainer
                              : cs.onSurfaceVariant,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        );
                      }),
                    ),
                    child: NavigationBar(
                      height: textBarHeight(context, text: 16, rest: 46),
                      backgroundColor: Colors.transparent,
                      indicatorColor: Colors.transparent,
                      labelBehavior:
                          NavigationDestinationLabelBehavior.alwaysShow,
                      labelPadding: EdgeInsets.zero,
                      elevation: 0,
                      selectedIndex: _tab.index,
                      onDestinationSelected: (index) =>
                          _selectTab(_HomeTab.values[index]),
                      destinations: [
                        NavigationDestination(
                          icon: const Icon(Icons.forum_outlined, size: 20),
                          selectedIcon: const Icon(Icons.chat_bubble, size: 20),
                          label: s.hobsTitle,
                        ),
                        NavigationDestination(
                          icon: const Icon(Icons.explore_outlined, size: 20),
                          selectedIcon: const Icon(Icons.explore, size: 20),
                          label: s.discover,
                        ),
                        NavigationDestination(
                          icon: const Icon(Icons.person_outline, size: 20),
                          selectedIcon: const Icon(Icons.person, size: 20),
                          label: s.account,
                        ),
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

/// The line between the list and the chat. Dragging it (mouse or finger)
/// resizes the list; it shows a resize cursor and thickens under the
/// pointer.
class _PaneDivider extends StatefulWidget {
  const _PaneDivider({required this.onDrag, required this.onDone});

  final ValueChanged<double> onDrag;
  final VoidCallback onDone;

  @override
  State<_PaneDivider> createState() => _PaneDividerState();
}

class _PaneDividerState extends State<_PaneDivider> {
  bool _active = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      label: Strings.of(context).resizeList,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        onEnter: (_) => setState(() => _active = true),
        onExit: (_) => setState(() => _active = false),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: (_) => setState(() => _active = true),
          onHorizontalDragUpdate: (d) => widget.onDrag(d.delta.dx),
          onHorizontalDragEnd: (_) {
            setState(() => _active = false);
            widget.onDone();
          },
          // A wide grab area around a one-point line.
          child: SizedBox(
            width: 9,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: _active ? 3 : 1,
                color: _active ? cs.primary : cs.outlineVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The right pane of a wide window before a chat is picked: a few of the
/// user's own Hobs, waiting.
class _EmptyDetail extends StatelessWidget {
  const _EmptyDetail();

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = Strings.of(context);
    final faces = app.hobs.where((b) => !b.hidden).take(3).toList();
    return Scaffold(
      body: EmptyState(
        art: faces.isEmpty
            ? const EmptyArt(icon: Icons.forum_outlined)
            : GroupAvatars(hobs: faces, size: 72),
        title: s.pickHob,
        body: s.pickHobHint,
      ),
    );
  }
}

class _HobList extends StatefulWidget {
  const _HobList({
    super.key,
    required this.onOpen,
    required this.onOpenGroup,
    required this.onDiscover,
    required this.onNewHob,
    this.onDeleted,
    this.selected,
    this.selectedGroup,
    this.heroes = false,
    this.searchFocus,
  });

  /// The search field's focus, owned by the screen for ⌘K.
  final FocusNode? searchFocus;

  /// Faces fly into the chat's header: only when the chat opens over the
  /// list, never beside it.
  final bool heroes;

  final void Function(Hob hob) onOpen;

  /// After [hob] was deleted on the server.
  final void Function(Hob hob)? onDeleted;
  final void Function(GroupRoom room) onOpenGroup;
  final VoidCallback onDiscover;
  final VoidCallback onNewHob;
  final String? selected;
  final String? selectedGroup;

  @override
  State<_HobList> createState() => _HobListState();
}

class _HobListState extends State<_HobList> {
  final _search = TextEditingController();

  /// The list sits under the bar: a hairline marks where the bar ends.
  bool _scrolled = false;

  @override
  void initState() {
    super.initState();
    _search.text = context.read<AppState>().query;
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final inherited = Theme.of(context);
    final theme = inherited.copyWith(
      textTheme: inherited.textTheme.apply(fontFamily: 'Instrument Sans'),
    );
    final s = Strings.of(context);
    final sections = app.sections;
    final shortcuts = app.query.trim().isEmpty ? app.hobShortcuts : <Hob>[];
    final shortcutsHeight = shortcuts.isEmpty
        ? 0.0
        : textBarHeight(context, text: 16, rest: 90);
    final cs = theme.colorScheme;
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(28),
      borderSide: BorderSide(color: cs.outline),
    );
    return Theme(
      data: theme,
      child: Scaffold(
        appBar: AppBar(
          centerTitle: false,
          titleSpacing: 20,
          // Title and status line; grows with large system text.
          toolbarHeight: _toolbarHeight(context),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                s.hobsTitle,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontFamily: 'Fraunces',
                  fontSize: 26,
                  fontWeight: FontWeight.w500,
                  letterSpacing: -0.25,
                  height: 32 / 26,
                ),
              ),
              _ConnectionLine(
                status: app.connection,
                server: app.activeAccount?.label,
              ),
            ],
          ),
          actions: [
            if (app.hasUnread)
              _DashboardAction(
                tooltip: s.markAllRead,
                onPressed: app.markAllRead,
                icon: Icons.done_all,
              ),
            if (app.groupsSupported == true && app.visibleGroups.isEmpty)
              _DashboardAction(
                tooltip: s.newGroupChat,
                onPressed: _newGroup,
                icon: Icons.group_add_outlined,
              ),
            _DashboardAction(
              tooltip: s.addHobTitle,
              onPressed: widget.onNewHob,
              icon: Icons.person_add_alt_1_outlined,
            ),
            const SizedBox(width: 16),
          ],
          bottom: PreferredSize(
            preferredSize: Size.fromHeight(
              _searchHeight(context) + shortcutsHeight + 1,
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  child: TextField(
                    controller: _search,
                    focusNode: widget.searchFocus,
                    onChanged: app.setQuery,
                    textInputAction: TextInputAction.search,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 15,
                      height: 22 / 15,
                    ),
                    decoration: InputDecoration(
                      hintText: s.searchHobs,
                      hintStyle: TextStyle(color: cs.onSurfaceVariant),
                      prefixIcon: Icon(
                        Icons.search,
                        size: 20,
                        color: cs.onSurfaceVariant,
                      ),
                      suffixIcon: app.query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: s.clearSearch,
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () {
                                _search.clear();
                                app.setQuery('');
                              },
                            ),
                      isDense: true,
                      filled: true,
                      fillColor: _dashboardPanelColor(cs),
                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                      border: fieldBorder,
                      enabledBorder: fieldBorder,
                      focusedBorder: fieldBorder.copyWith(
                        borderSide: BorderSide(color: cs.primary, width: 1.5),
                      ),
                    ),
                  ),
                ),
                if (shortcuts.isNotEmpty)
                  Padding(
                    padding: _rosterInsets,
                    child: SizedBox(
                      key: const ValueKey('hob-shortcuts'),
                      height: shortcutsHeight,
                      child: Row(
                        children: [
                          for (final (index, hob) in shortcuts.indexed) ...[
                            if (index > 0) const SizedBox(width: 8),
                            Expanded(
                              key: ValueKey(hob.name),
                              child: _HobShortcut(
                                hob: hob,
                                unreadCount: app.unreadMessageCount(hob),
                                selected: widget.selected == hob.name,
                                onTap: () => widget.onOpen(hob),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                _ScrollEdge(visible: _scrolled),
              ],
            ),
          ),
        ),
        body: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.depth == 0 && n.metrics.axis == Axis.vertical) {
              final scrolled = n.metrics.pixels > 0.5;
              if (scrolled != _scrolled) setState(() => _scrolled = scrolled);
            }
            return false;
          },
          child: RefreshIndicator(
            onRefresh: () {
              HapticFeedback.selectionClick();
              return app.refreshHobs();
            },
            child: _buildBody(app, theme, s, sections),
          ),
        ),
      ),
    );
  }

  static double _toolbarHeight(BuildContext context) =>
      textBarHeight(context, text: 50, rest: 20);

  /// The search field and its margins grow with the system text size.
  static double _searchHeight(BuildContext context) =>
      textBarHeight(context, text: 22, rest: 42);

  Widget _buildBody(
    AppState app,
    ThemeData theme,
    Strings s,
    List<HobSection> sections,
  ) {
    final hasConversations =
        app.hobs.isNotEmpty ||
        app.hiddenHobs.isNotEmpty ||
        app.groups.isNotEmpty;
    if (app.loadingHobs && !hasConversations) {
      return const HobListSkeleton();
    }
    if (app.hobsError != null && !hasConversations) {
      return EmptyState(
        art: const EmptyArt(icon: Icons.cloud_off_outlined, error: true),
        title: s.hobsLoadFailed,
        body: app.hobsError,
        action: OutlinedButton(
          onPressed: app.refreshHobs,
          child: Text(s.retry),
        ),
      );
    }
    final hidden = app.hiddenHobs;
    final rooms = app.visibleGroups;
    final groupSection = rooms.isEmpty ? null : _groups(app, rooms);
    if (sections.isEmpty && groupSection == null && hidden.isEmpty) {
      if (app.hobs.isEmpty) {
        return EmptyState(
          art: HobAvatar(
            hob: Hob(
              name: 'hob',
              displayName: 'Hob',
              shape: HobAvatar.blobShape('hello', null),
            ),
            size: 72,
          ),
          title: s.noHobsTitle,
          body: s.noHobs,
          action: FilledButton.icon(
            onPressed: widget.onDiscover,
            icon: const Icon(Icons.explore_outlined),
            label: Text(s.discover),
          ),
        );
      }
      return EmptyState(
        art: const EmptyArt(icon: Icons.search_off),
        title: s.noMatches,
        action: TextButton(
          onPressed: () {
            _search.clear();
            app.setQuery('');
          },
          child: Text(s.clearSearch),
        ),
      );
    }
    if (!app.hasFolders) {
      final hobs = sections.expand((section) => section.hobs).toList();
      return CustomScrollView(
        key: const PageStorageKey('hob-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (groupSection != null)
            SliverPadding(
              padding: _rosterInsets,
              sliver: SliverToBoxAdapter(child: groupSection),
            ),
          if (hobs.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              sliver: SliverMainAxisGroup(
                slivers: [
                  if (groupSection != null)
                    SliverToBoxAdapter(
                      child: _SectionHeader(
                        title: s.unassigned,
                        count: hobs.length,
                        collapsed: false,
                        unread: 0,
                      ),
                    ),
                  DecoratedSliver(
                    decoration: ShapeDecoration(
                      color: _dashboardPanelColor(theme.colorScheme),
                      shape: _conversationShape(theme.colorScheme),
                    ),
                    sliver: SliverPadding(
                      padding: const EdgeInsets.all(1),
                      sliver: SliverList.separated(
                        itemCount: hobs.length,
                        itemBuilder: (_, index) => _hobRow(
                          app,
                          hobs[index],
                          radius: BorderRadius.vertical(
                            top: Radius.circular(index == 0 ? 19 : 0),
                            bottom: Radius.circular(
                              index == hobs.length - 1 ? 19 : 0,
                            ),
                          ),
                        ),
                        separatorBuilder: (_, _) => const Divider(height: 1),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            sliver: SliverToBoxAdapter(child: _hiddenGroup(app, hidden)),
          ),
        ],
      );
    }
    // Folders are the draggable items; "unassigned" always stays last.
    final folders = [
      for (final s in sections)
        if (s.key != HobSection.unassignedKey) s,
    ];
    final rest = [
      for (final s in sections)
        if (s.key == HobSection.unassignedKey) s,
    ];
    return ReorderableListView.builder(
      key: const PageStorageKey('hob-folders'),
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      physics: const AlwaysScrollableScrollPhysics(),
      onReorderStart: (_) => HapticFeedback.selectionClick(),
      header: groupSection,
      buildDefaultDragHandles: false,
      itemCount: folders.length,
      onReorderItem: (from, to) {
        final others = [...folders]..removeAt(from);
        app.moveSection(
          folders[from].key,
          before: to < others.length ? others[to].key : null,
        );
      },
      proxyDecorator: (child, _, _) => Material(
        elevation: 6,
        color: theme.colorScheme.surface,
        child: child,
      ),
      itemBuilder: (context, i) => KeyedSubtree(
        key: ValueKey(folders[i].key),
        child: _section(app, folders[i], dragIndex: i),
      ),
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final s in rest) _section(app, s),
          _hiddenGroup(app, hidden),
        ],
      ),
    );
  }

  /// The group chats' folder: rooms newest first, collapsible like the rest.
  Widget _groups(AppState app, List<GroupRoom> rooms) {
    const key = HobSection.groupsKey;
    final isCollapsed = app.collapsed.contains(key) && app.query.isEmpty;
    final s = Strings.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _SectionHeader(
          title: s.groupChats,
          count: rooms.length,
          collapsed: isCollapsed,
          unread: rooms.where(app.isGroupUnread).length,
          onTap: () => app.toggleSection(key),
          action: app.groupsSupported == true
              ? IconButton(
                  tooltip: s.newGroupChat,
                  onPressed: _newGroup,
                  icon: const Icon(Icons.group_add_outlined, size: 20),
                )
              : null,
        ),
        if (!isCollapsed)
          _ConversationCard(
            children: [
              for (final r in rooms)
                _GroupRow(
                  key: ValueKey(r.roomId),
                  room: r,
                  hobs: [for (final m in r.members) app.memberHob(m)],
                  preview: app.groupPreview(r),
                  lastActive: app.groupLastActive(r),
                  selected: r.roomId == widget.selectedGroup,
                  unreadCount: app.groupUnreadMessageCount(r),
                  working: app.isGroupWorking(r),
                  onTap: () => widget.onOpenGroup(r),
                ),
            ],
          ),
      ],
    );
  }

  Widget _hobRow(AppState app, Hob b, {BorderRadius? radius}) => _HobRow(
    key: ValueKey(b.name),
    hob: b,
    hero: widget.heroes,
    radius: radius,
    selected: b.name == widget.selected,
    unreadCount: app.unreadMessageCount(b),
    working: app.isWorking(b),
    onTap: () => widget.onOpen(b),
    onMenu: (at, mouse) => _hobMenu(app, b, at, mouse: mouse),
    onSwipePin: () => _change(() => app.setHobPinned(b, !b.pinned)),
    onSwipeHide: () => _setHidden(app, b, !b.hidden),
  );

  /// Hidden hobs in one closed group at the end, the dashboard's way back to
  /// them. A search opens it.
  Widget _hiddenGroup(AppState app, List<Hob> hidden) {
    if (hidden.isEmpty) return const SizedBox.shrink();
    final open = app.hiddenExpanded || app.query.isNotEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _SectionHeader(
          title: Strings.of(context).hiddenHobs,
          count: hidden.length,
          collapsed: !open,
          unread: hidden.where(app.isUnread).length,
          onTap: app.toggleHidden,
        ),
        if (open)
          _ConversationCard(
            children: [for (final b in hidden) _hobRow(app, b)],
          ),
      ],
    );
  }

  /// Pin, hide, move and delete: what a long-press (or right-click) on a hob
  /// offers, in a popover at the finger or pointer on every screen size.
  Future<void> _hobMenu(
    AppState app,
    Hob hob,
    Offset at, {
    required bool mouse,
  }) async {
    final s = Strings.of(context);
    final error = Theme.of(context).colorScheme.error;
    final actions = [
      (
        _HobAction.pin,
        hob.pinned ? Icons.push_pin : Icons.push_pin_outlined,
        hob.pinned ? s.unpinHob : s.pinHob,
      ),
      (
        _HobAction.hide,
        hob.hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
        hob.hidden ? s.unhideHob : s.hideHob,
      ),
      (_HobAction.move, Icons.drive_file_move_outlined, s.moveToFolder),
      (_HobAction.duplicate, Icons.content_copy_outlined, s.duplicateHob),
      if (app.groupsSupported == true)
        (_HobAction.groups, Icons.forum_outlined, s.hobGroupsMenu),
    ];
    final action = await showMenu<_HobAction>(
      context: context,
      position: _menuPosition(at),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      items: [
        for (final (value, icon, label) in actions)
          PopupMenuItem(
            value: value,
            child: _MenuRow(icon: icon, label: label),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: _HobAction.delete,
          child: _MenuRow(
            icon: Icons.delete_outline,
            label: s.deleteHob,
            color: error,
          ),
        ),
      ],
    );
    if (action == null || !mounted) return;
    switch (action) {
      case _HobAction.pin:
        await _change(() => app.setHobPinned(hob, !hob.pinned));
      case _HobAction.hide:
        await _setHidden(app, hob, !hob.hidden);
      case _HobAction.move:
        await _moveToFolder(app, hob, at);
      case _HobAction.duplicate:
        await _duplicate(app, hob);
      case _HobAction.groups:
        await _groupsOf(app, hob);
      case _HobAction.delete:
        await _delete(app, hob);
    }
  }

  /// Copies the hob on the server; the copy shows up in the list.
  Future<void> _duplicate(AppState app, Hob hob) async {
    final s = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    showToast(
      context,
      s.hobDuplicating(hob.displayName),
      icon: Icons.content_copy,
    );
    try {
      final copy = await app.duplicateHob(hob);
      if (mounted) showToast(context, s.hobDuplicated(copy.displayName));
    } catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(s.hobDuplicateFailed(AppState.describeError(e))),
          ),
        );
    }
  }

  /// The group chats the hob sits in, to open one, and a new group that
  /// starts with it. Members of an existing group cannot change.
  Future<void> _groupsOf(AppState app, Hob hob) async {
    final s = Strings.of(context);
    final picked = await showContentSheet<Object>(
      context,
      kind: SheetKind.bottom,
      builder: (context) {
        final theme = Theme.of(context);
        final cs = theme.colorScheme;
        final rooms = app.groupsOf(hob);
        return Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            isWideWindow(context) ? 20 : sheetHandleGap,
            16,
            20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  s.hobGroupsTitle(hob.displayName),
                  style: theme.textTheme.titleLarge,
                ),
              ),
              const SizedBox(height: 8),
              if (rooms.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    s.hobNoGroups,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                )
              else
                for (final r in rooms)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    leading: GroupAvatars(
                      hobs: [for (final m in r.members) app.memberHob(m)],
                    ),
                    title: Text(r.name, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      r.members.map(app.memberName).join(', '),
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.pop(context, r),
                  ),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: () => Navigator.pop(context, hob),
                icon: const Icon(Icons.group_add_outlined),
                label: Text(s.newGroupWith(hob.displayName)),
              ),
              const SizedBox(height: 10),
              Text(
                s.hobGroupsHint,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        );
      },
    );
    if (!mounted) return;
    if (picked is GroupRoom) widget.onOpenGroup(picked);
    if (picked is Hob) await _newGroup(withHob: picked);
  }

  Future<void> _newGroup({Hob? withHob}) async {
    final room = await showNewGroupDialog(
      context,
      initialProfiles: [?withHob?.name],
    );
    if (room != null && mounted) widget.onOpenGroup(room);
  }

  /// Asks in a bottom sheet, then deletes the hob on the server. Its chat,
  /// if open beside the list, closes with it.
  Future<void> _delete(AppState app, Hob hob) async {
    final s = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showConfirmSheet(
      context,
      icon: Icons.delete_outline,
      title: s.deleteHobTitle(hob.displayName),
      message: s.deleteHobMessage,
      confirmLabel: s.deleteHob,
      cancelLabel: s.cancel,
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await app.deleteHob(hob);
      HapticFeedback.lightImpact();
    } catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(s.hobDeleteFailed(AppState.describeError(e)))),
        );
      return;
    }
    widget.onDeleted?.call(hob);
    if (mounted) showToast(context, s.hobDeleted(hob.displayName));
  }

  RelativeRect _menuPosition(Offset at) {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    return RelativeRect.fromRect(at & Size.zero, Offset.zero & overlay.size);
  }

  /// Runs a hob change. The list already shows it; when the server refuses,
  /// the hob goes back and a snackbar says so.
  Future<bool> _change(Future<void> Function() write) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = Strings.of(context).hobChangeFailed;
    try {
      await write();
      return true;
    } catch (_) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(failed)));
      return false;
    }
  }

  /// Hiding takes the hob out of sight, so the snackbar offers to undo it.
  Future<void> _setHidden(AppState app, Hob hob, bool hidden) async {
    final messenger = ScaffoldMessenger.of(context);
    final s = Strings.of(context);
    if (hidden) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(s.hobHidden(hob.displayName)),
            action: SnackBarAction(
              label: s.undo,
              onPressed: () => _change(() => app.setHobHidden(hob, false)),
            ),
          ),
        );
    }
    await _change(() => app.setHobHidden(hob, hidden));
  }

  /// Picks a folder for [hob]: an existing one, none, or a new one by name.
  Future<void> _moveToFolder(AppState app, Hob hob, Offset at) async {
    final s = Strings.of(context);
    final folders = app.folders;
    final choices = <(_FolderChoice, IconData, String)>[
      for (final f in folders)
        (
          _FolderChoice(id: f.id, name: f.name),
          f.id == hob.sectionId ? Icons.folder : Icons.folder_outlined,
          f.name,
        ),
      if (hob.sectionId != null)
        (
          const _FolderChoice(id: null),
          Icons.inbox_outlined,
          s.removeFromFolder,
        ),
      (
        const _FolderChoice.create(),
        Icons.create_new_folder_outlined,
        s.newFolder,
      ),
    ];
    bool current(_FolderChoice c) => c.id != null && c.id == hob.sectionId;
    final choice = await showMenu<_FolderChoice>(
      context: context,
      position: _menuPosition(at),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      items: [
        for (final (value, icon, label) in choices)
          PopupMenuItem(
            value: value,
            enabled: !current(value),
            child: _MenuRow(icon: icon, label: label),
          ),
      ],
    );
    if (choice == null || !mounted) return;
    if (!choice.create) {
      await _change(() => app.moveHobToFolder(hob, choice.id, choice.name));
      return;
    }
    final name = await showTextSheet(
      context,
      title: s.newFolderTitle,
      label: s.folderNameLabel,
      action: s.create,
      cancel: s.cancel,
      maxLength: 60,
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    await _change(() => app.moveHobToNewFolder(hob, name));
  }

  /// One folder: its header and, unless collapsed, its hobs. [dragIndex] is
  /// set for folders the user can drag to a new place and rename.
  Widget _section(AppState app, HobSection s, {int? dragIndex}) {
    final isCollapsed = app.collapsed.contains(s.key) && app.query.isEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _SectionHeader(
          title: s.title,
          count: s.hobs.length,
          collapsed: isCollapsed,
          unread: s.hobs.where(app.isUnread).length,
          onTap: () => app.toggleSection(s.key),
          dragIndex: dragIndex,
          onRename: dragIndex == null ? null : () => _renameSection(app, s),
        ),
        if (!isCollapsed)
          _ConversationCard(
            children: [for (final b in s.hobs) _hobRow(app, b)],
          ),
      ],
    );
  }

  Future<void> _renameSection(AppState app, HobSection section) async {
    final s = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final name = await showTextSheet(
      context,
      title: s.renameFolderTitle,
      label: s.folderNameLabel,
      initial: section.title,
      action: s.save,
      cancel: s.cancel,
      maxLength: 60,
    );
    if (name == null || name.trim().isEmpty || name.trim() == section.title) {
      return;
    }
    try {
      await app.renameSection(section.key, name);
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(s.renameFolderFailed)));
    }
  }
}

enum _HobAction { pin, hide, move, duplicate, groups, delete }

/// A target of "Move to folder": folder [id] (null takes the hob out of its
/// folder), or a new folder the user names next.
class _FolderChoice {
  const _FolderChoice({required this.id, this.name}) : create = false;
  const _FolderChoice.create() : id = null, name = null, create = true;

  final String? id;
  final String? name;
  final bool create;
}

class _DashboardAction extends StatelessWidget {
  const _DashboardAction({
    required this.tooltip,
    required this.onPressed,
    required this.icon,
  });

  final String tooltip;
  final VoidCallback onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      icon: SizedBox.square(
        dimension: 40,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: _dashboardPanelColor(colors),
            shape: CircleBorder(side: BorderSide(color: colors.outlineVariant)),
          ),
          child: Icon(icon, size: 20, color: colors.onSurface),
        ),
      ),
    );
  }
}

RoundedRectangleBorder _conversationShape(ColorScheme colors) =>
    RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: BorderSide(color: colors.outlineVariant),
    );

class _ConversationCard extends StatelessWidget {
  const _ConversationCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: _dashboardPanelColor(colors),
        shape: _conversationShape(colors),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, child) in children.indexed) ...[
              if (index > 0) const Divider(height: 1),
              child,
            ],
          ],
        ),
      ),
    );
  }
}

/// Hold a folder's title to reorder it, or use the drag handle with a mouse.
class _SectionHeader extends StatefulWidget {
  const _SectionHeader({
    required this.title,
    required this.count,
    required this.collapsed,
    required this.unread,
    this.onTap,
    this.dragIndex,
    this.onRename,
    this.action,
  });

  final String title;
  final int count;
  final bool collapsed;
  final int unread;
  final VoidCallback? onTap;
  final Widget? action;

  /// Position among the draggable folders; null for a fixed header.
  final int? dragIndex;
  final VoidCallback? onRename;

  @override
  State<_SectionHeader> createState() => _SectionHeaderState();
}

class _SectionHeaderState extends State<_SectionHeader> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final muted = cs.onSurfaceVariant;
    final s = Strings.of(context);
    final index = w.dragIndex;
    final label = Semantics(
      header: true,
      expanded: w.onTap == null ? null : !w.collapsed,
      child: InkWell(
        onTap: w.onTap,
        onSecondaryTap: w.onRename,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  w.title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: cs.onSurface,
                    fontFamily: 'Fraunces',
                    fontSize: 20,
                    height: 26 / 20,
                    fontWeight: FontWeight.w500,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (w.collapsed && w.unread > 0) ...[
                _UnreadMark(color: HobsColors.of(context).attention),
                const SizedBox(width: 8),
              ],
              Text(
                '${w.count}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: muted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 4),
              if (w.onTap != null)
                AnimatedRotation(
                  turns: w.collapsed ? -0.25 : 0,
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 160),
                  child: Icon(Icons.expand_more, size: 18, color: muted),
                ),
            ],
          ),
        ),
      ),
    );
    if (index == null) {
      return Row(
        children: [
          Expanded(child: label),
          ?w.action,
        ],
      );
    }
    return MouseRegion(
      onEnter: (e) {
        if (e.kind == PointerDeviceKind.mouse) setState(() => _hover = true);
      },
      onExit: (_) => setState(() => _hover = false),
      child: Row(
        children: [
          // Holding the header picks the folder up, for touch screens.
          Expanded(
            child: ReorderableDelayedDragStartListener(
              index: index,
              child: label,
            ),
          ),
          SizedBox.square(
            dimension: 44,
            child: PopupMenuButton<void>(
              tooltip: s.folderOptions,
              padding: EdgeInsets.zero,
              iconSize: 18,
              icon: Icon(Icons.more_horiz, color: muted),
              itemBuilder: (_) => [
                PopupMenuItem(onTap: w.onRename, child: Text(s.renameFolder)),
              ],
            ),
          ),
          // The drag handle is for a mouse; fingers hold the header.
          if (_hover)
            ReorderableDragStartListener(
              index: index,
              child: Tooltip(
                message: s.moveFolder,
                child: MouseRegion(
                  cursor: SystemMouseCursors.grab,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(Icons.drag_handle, size: 18, color: muted),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A small lantern dot for closed folders with unread chats.
class _UnreadMark extends StatelessWidget {
  const _UnreadMark({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

class _UnreadCountBadge extends StatelessWidget {
  const _UnreadCountBadge(this.count);

  final int? count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final count = this.count;
    return Container(
      constraints: const BoxConstraints(
        minWidth: 20,
        maxWidth: 44,
        minHeight: 20,
        maxHeight: 44,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: ShapeDecoration(
        color: cs.secondaryContainer,
        shape: StadiumBorder(side: BorderSide(color: cs.surface)),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          count == null ? '…' : (count > 99 ? '99+' : '$count'),
          style: theme.textTheme.labelSmall?.copyWith(
            color: cs.onSecondaryContainer,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

class _HobShortcut extends StatelessWidget {
  const _HobShortcut({
    required this.hob,
    required this.unreadCount,
    required this.selected,
    required this.onTap,
  });

  final Hob hob;
  final int? unreadCount;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final s = Strings.of(context);
    final count = unreadCount;
    final unread = count != 0;
    return Semantics(
      button: true,
      selected: selected,
      label: [
        hob.displayName,
        if (unread) count == null ? s.a11yUnread : s.a11yUnreadMessages(count),
      ].join(', '),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final size = constraints.maxWidth.clamp(0, 64).toDouble();
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          width: size,
                          height: size,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _dashboardPanelColor(colors),
                            border: Border.all(
                              color: selected
                                  ? colors.primary
                                  : colors.outlineVariant,
                            ),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: HobAvatar(hob: hob, size: size * 0.78),
                        ),
                        if (unread)
                          PositionedDirectional(
                            top: -4,
                            end: -4,
                            child: _UnreadCountBadge(count),
                          ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 6),
                Text(
                  hob.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 12,
                    height: 16 / 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HobRow extends StatefulWidget {
  const _HobRow({
    super.key,
    required this.hob,
    this.hero = false,
    this.radius,
    required this.selected,
    required this.unreadCount,
    required this.working,
    required this.onTap,
    required this.onMenu,
    this.onSwipePin,
    this.onSwipeHide,
  });

  final Hob hob;
  final bool hero;
  final BorderRadius? radius;
  final bool selected;
  final int? unreadCount;
  final bool working;
  final VoidCallback onTap;

  /// Opens the hob's menu at [at] (global). [mouse] for a right-click.
  final void Function(Offset at, bool mouse) onMenu;

  /// Swiping the row right pins (or unpins) it; left hides (or shows) it.
  final VoidCallback? onSwipePin;
  final VoidCallback? onSwipeHide;

  @override
  State<_HobRow> createState() => _HobRowState();
}

class _HobRowState extends State<_HobRow> {
  /// Where the finger went down, so the menu opens under it.
  Offset? _down;

  @override
  Widget build(BuildContext context) {
    final hob = widget.hob;
    final selected = widget.selected;
    final count = widget.unreadCount;
    final unread = count != 0;
    final working = widget.working;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = Strings.of(context);
    final job = ScheduledOutput.jobOf(hob.preview);
    final fromHob = SystemTurn.ofPreview(hob.preview);
    final preview = job != null
        ? s.scheduledRunPrompt(job)
        : fromHob != null
        ? '${s.messageFromHob(fromHob.sender)}: ${plainPreview(fromHob.text)}'
        : plainPreview(hob.preview.isNotEmpty ? hob.preview : hob.description);
    final row = Material(
      borderRadius: widget.radius,
      clipBehavior: widget.radius == null ? Clip.none : Clip.antiAlias,
      color: selected
          ? cs.primaryContainer.withValues(alpha: 0.6)
          : Colors.transparent,
      child: Listener(
        onPointerDown: (e) => _down = e.position,
        child: InkWell(
          onTap: widget.onTap,
          onLongPress: () {
            HapticFeedback.mediumImpact();
            final box = context.findRenderObject() as RenderBox?;
            widget.onMenu(
              _down ??
                  box?.localToGlobal(box.size.center(Offset.zero)) ??
                  Offset.zero,
              false,
            );
          },
          onSecondaryTapUp: (d) => widget.onMenu(d.globalPosition, true),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HobHero(
                  name: hob.name,
                  enabled: widget.hero,
                  child: Container(
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: cs.brightness == Brightness.dark
                          ? cs.surfaceContainerHigh
                          : cs.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: HobAvatar(hob: hob, size: 36, working: working),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    hob.displayName,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: unread
                                          ? FontWeight.w700
                                          : FontWeight.w600,
                                      fontSize: 14,
                                      height: 20 / 14,
                                    ),
                                  ),
                                ),
                                if (hob.pinned) ...[
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.push_pin_outlined,
                                    size: 13,
                                    color: cs.outline,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            working ? s.working : relativeAge(hob.lastActive),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: working
                                  ? HobsColors.of(context).working
                                  : cs.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              preview.isEmpty ? s.noMessagesYet : preview,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: preview.isNotEmpty && unread
                                    ? cs.onSurface
                                    : cs.onSurfaceVariant,
                                fontSize: 13,
                                height: 18 / 13,
                                fontStyle: preview.isEmpty
                                    ? FontStyle.italic
                                    : null,
                              ),
                            ),
                          ),
                          if (unread) ...[
                            const SizedBox(width: 8),
                            _UnreadCountBadge(count),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final pin = widget.onSwipePin;
    final hide = widget.onSwipeHide;
    // One stop for a screen reader: who, its state, the latest line; tap
    // opens the chat, and the swipe actions are offered as actions.
    final spoken = Semantics(
      container: true,
      button: true,
      selected: selected,
      excludeSemantics: true,
      label: [
        hob.displayName,
        if (hob.pinned) s.a11yPinned,
        if (unread) count == null ? s.a11yUnread : s.a11yUnreadMessages(count),
        if (working) s.working else relativeAge(hob.lastActive),
        preview.isEmpty ? s.noMessagesYet : preview,
      ].where((p) => p.isNotEmpty).join(', '),
      onTap: widget.onTap,
      customSemanticsActions: {
        CustomSemanticsAction(label: hob.pinned ? s.unpinHob : s.pinHob): ?pin,
        CustomSemanticsAction(label: hob.hidden ? s.unhideHob : s.hideHob):
            ?hide,
      },
      child: row,
    );
    if (pin == null || hide == null || _pointerPlatform) return spoken;
    // Phones and tablets: a swipe is the quick way to pin or hide. The row
    // springs back; the list reorders itself after the change.
    return Dismissible(
      key: ValueKey('swipe-${hob.name}'),
      dismissThresholds: const {
        DismissDirection.startToEnd: 0.3,
        DismissDirection.endToStart: 0.3,
      },
      confirmDismiss: (direction) async {
        HapticFeedback.selectionClick();
        direction == DismissDirection.startToEnd ? pin() : hide();
        return false;
      },
      background: _SwipeAction(
        alignment: Alignment.centerLeft,
        color: cs.primaryContainer,
        foreground: cs.onPrimaryContainer,
        icon: hob.pinned ? Icons.push_pin : Icons.push_pin_outlined,
        label: hob.pinned ? s.unpinHob : s.pinHob,
      ),
      secondaryBackground: _SwipeAction(
        alignment: Alignment.centerRight,
        color: cs.surfaceContainerHighest,
        foreground: cs.onSurface,
        icon: hob.hidden
            ? Icons.visibility_outlined
            : Icons.visibility_off_outlined,
        label: hob.hidden ? s.unhideHob : s.hideHob,
      ),
      child: spoken,
    );
  }

  static bool get _pointerPlatform => switch (defaultTargetPlatform) {
    TargetPlatform.macOS ||
    TargetPlatform.windows ||
    TargetPlatform.linux => true,
    _ => false,
  };
}

/// What a swipe on a Hob row will do, shown under the row as it slides.
class _SwipeAction extends StatelessWidget {
  const _SwipeAction({
    required this.alignment,
    required this.color,
    required this.foreground,
    required this.icon,
    required this.label,
  });

  final Alignment alignment;
  final Color color;
  final Color foreground;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final left = alignment == Alignment.centerLeft;
    return ColoredBox(
      color: color,
      child: Align(
        alignment: alignment,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (left) Icon(icon, color: foreground, size: 20),
              if (left) const SizedBox(width: 8),
              Text(
                label,
                style: Theme.of(context).textTheme.labelLarge
                    ?.copyWith(color: foreground),
              ),
              if (!left) const SizedBox(width: 8),
              if (!left) Icon(icon, color: foreground, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

/// One group chat in the list: the members' faces, the room name, and the
/// newest message once the app has the room open.
class _GroupRow extends StatelessWidget {
  const _GroupRow({
    super.key,
    required this.room,
    required this.hobs,
    required this.preview,
    required this.lastActive,
    required this.selected,
    required this.unreadCount,
    required this.working,
    required this.onTap,
  });

  final GroupRoom room;
  final List<Hob> hobs;
  final String? preview;
  final DateTime? lastActive;
  final bool selected;
  final int? unreadCount;
  final bool working;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = Strings.of(context);
    final count = unreadCount;
    final unread = count != 0;
    final name = room.name.isEmpty ? s.groupChats : room.name;
    final status = working ? s.working : relativeAge(lastActive);
    final line = preview == null
        ? '${s.groupMembers(room.members.length)} · '
              '${hobs.map((b) => b.displayName).join(', ')}'
        : plainPreview(preview!);
    final row = Material(
      color: selected
          ? cs.primaryContainer.withValues(alpha: 0.6)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: cs.tertiaryContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  Icons.groups_outlined,
                  size: 22,
                  color: cs.onTertiaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: unread
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                              fontSize: 14,
                              height: 20 / 14,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          status,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: working
                                ? HobsColors.of(context).working
                                : cs.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            line,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: unread
                                  ? cs.onSurface
                                  : cs.onSurfaceVariant,
                              fontSize: 13,
                              height: 18 / 13,
                            ),
                          ),
                        ),
                        if (unread) ...[
                          const SizedBox(width: 8),
                          _UnreadCountBadge(count),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      excludeSemantics: true,
      label: [
        name,
        if (unread) count == null ? s.a11yUnread : s.a11yUnreadMessages(count),
        if (status.isNotEmpty) status,
        line,
      ].join(', '),
      onTap: onTap,
      child: row,
    );
  }
}

/// The connection state in words under the screen title, so the colored
/// mark never has to be decoded on its own.
class _ConnectionLine extends StatelessWidget {
  const _ConnectionLine({required this.status, this.server});

  final ConnectionStatus status;
  final String? server;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hobs = HobsColors.of(context);
    final s = Strings.of(context);
    final (color, label) = switch (status) {
      ConnectionStatus.connected => (hobs.working, s.connected),
      ConnectionStatus.connecting => (hobs.attention, s.connecting),
      ConnectionStatus.disconnected => (
        theme.colorScheme.error,
        s.disconnected,
      ),
    };
    final connected = status == ConnectionStatus.connected;
    final server = this.server;
    final text = server == null ? label : '$label · $server';
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    return AnimatedSize(
      duration: duration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (connected)
              _UnreadMark(color: color)
            else
              Icon(
                status == ConnectionStatus.connecting
                    ? Icons.sync
                    : Icons.cloud_off_outlined,
                size: 14,
                color: color,
              ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: color,
                  fontSize: 12,
                  height: 16 / 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Hairline under the bar, shown only while the list is scrolled under it.
class _ScrollEdge extends StatelessWidget {
  const _ScrollEdge({required this.visible});

  final bool visible;

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: visible ? 1 : 0,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 160),
      child: Divider(
        height: 1,
        thickness: 1,
        color: Theme.of(context).colorScheme.outlineVariant,
      ),
    );
  }
}

/// The active account's mark. Opens the account menu: who is signed in
/// where, the other saved servers to switch to, and the account actions.
class _AccountButton extends StatelessWidget {
  const _AccountButton({required this.app});

  final AppState app;

  Future<void> _switch(BuildContext context, ServerAccount to) async {
    final s = Strings.of(context);
    // The list leaves the screen while the other account loads; the
    // navigator's own context stays to show the toast.
    final root = Navigator.of(context, rootNavigator: true).context;
    await app.switchAccount(to.id);
    if (root.mounted && app.phase == AuthPhase.signedIn) {
      showToast(root, s.switchedTo(to.label), icon: Icons.swap_horiz);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = Strings.of(context);
    final active =
        app.activeAccount ??
        ServerAccount(
          id: app.activeId,
          name: '',
          color: accountColors.first,
          serverUrl: app.serverUrl,
          username: app.username,
        );
    final others = [
      for (final a in app.accounts)
        if (a.id != active.id) a,
    ];
    // The connection's state as a dot on the avatar, always there: green
    // when connected, lantern while connecting, red when cut off.
    final hobs = HobsColors.of(context);
    final (dot, state) = switch (app.connection) {
      ConnectionStatus.connected => (hobs.working, s.connected),
      ConnectionStatus.connecting => (hobs.attention, s.connecting),
      ConnectionStatus.disconnected => (cs.error, s.disconnected),
    };
    return PopupMenuButton<String>(
      tooltip: '${s.account}: ${active.label}, $state',
      position: PopupMenuPosition.under,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      constraints: const BoxConstraints(minWidth: 260, maxWidth: 320),
      onSelected: (v) {
        if (v == 'logout') app.logout();
        if (v == 'add') AddServerScreen.open(context);
        if (v == 'manage') AccountsScreen.open(context);
        if (v.startsWith('switch:')) {
          final to = app.accountById(v.substring(7));
          if (to != null) _switch(context, to);
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          enabled: false,
          child: Row(
            children: [
              AccountBadge(account: active, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      active.label,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: cs.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      accountLine(active),
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: dot,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          state,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: cs.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (others.isNotEmpty) const PopupMenuDivider(),
        for (final a in others)
          PopupMenuItem(
            value: 'switch:${a.id}',
            child: Row(
              children: [
                AccountBadge(account: a, size: 28),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(a.label, overflow: TextOverflow.ellipsis),
                      Text(
                        accountLine(a),
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'add',
          child: _MenuRow(icon: Icons.add, label: s.addServer),
        ),
        if (app.accounts.length > 1)
          PopupMenuItem(
            value: 'manage',
            child: _MenuRow(
              icon: Icons.manage_accounts_outlined,
              label: s.manageAccounts,
            ),
          ),
        PopupMenuItem(
          value: 'logout',
          child: _MenuRow(
            icon: Icons.logout,
            label: others.isEmpty ? s.signOut : s.signOutFrom(active.label),
          ),
        ),
      ],
      padding: EdgeInsets.zero,
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          AccountBadge(account: active),
          Positioned(
            right: -1,
            bottom: -1,
            child: AnimatedContainer(
              key: const ValueKey('connection-dot'),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 240),
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: dot,
                shape: BoxShape.circle,
                // A ring in the bar's color keeps it apart from the avatar.
                border: Border.all(
                  color: theme.scaffoldBackgroundColor,
                  width: 2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.label, this.color});

  final IconData icon;
  final String label;

  /// For a destructive item (Delete).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 12),
        // Folder names can be long: never wider than the menu.
        Flexible(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: color == null ? null : TextStyle(color: color),
          ),
        ),
      ],
    );
  }
}
