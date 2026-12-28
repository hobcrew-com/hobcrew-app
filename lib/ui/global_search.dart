import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api/hermes_http.dart';
import '../api/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import '../state/chat_controller.dart';
import '../state/global_search.dart';
import '../state/hob_names.dart';
import 'format.dart';
import 'hob_avatar.dart';

enum _Scope { all, hobs, messages }

class GlobalResults extends StatefulWidget {
  const GlobalResults({
    super.key,
    required this.query,
    required this.http,
    required this.roster,
    required this.matches,
    required this.onOpen,
    required this.onPreview,
    required this.clear,
    this.selected,
    this.groups,
    this.hidden,
  });
  final String query;
  final HermesHttp? http;
  final List<Hob> roster, matches;
  final String? selected;
  final ValueChanged<Hob> onOpen;
  final ValueChanged<ConversationHit> onPreview;
  final VoidCallback clear;
  final Widget? groups, hidden;
  @override
  State<GlobalResults> createState() => GlobalResultsState();
}

class GlobalResultsState extends State<GlobalResults> {
  _Scope _scope = _Scope.all;
  final _hits = <String, ConversationHit>{};
  final _failed = <String, Hob>{};
  Timer? _timer;
  ConversationSearch? _request;
  bool _busy = false;
  int _run = 0;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(GlobalResults oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != oldWidget.query ||
        widget.http != oldWidget.http ||
        !_sameRoster(oldWidget.roster, widget.roster)) {
      _schedule();
    }
  }

  static bool _sameRoster(List<Hob> a, List<Hob> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    final sessions = {for (final h in a) h.name: h.canonical?.resumeId};
    return b.every(
      (h) =>
          sessions.containsKey(h.name) &&
          sessions[h.name] == h.canonical?.resumeId,
    );
  }

  @override
  void dispose() {
    _run++;
    _timer?.cancel();
    _request?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _schedule({bool retry = false}) {
    final run = ++_run;
    _timer?.cancel();
    _request?.cancel();
    final targets = retry ? _failed.values.toList() : widget.roster;
    _failed.clear();
    if (!retry) {
      _hits.clear();
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
    _busy = false;
    if (_scope == _Scope.hobs || !targets.any((h) => h.canonical != null)) {
      return;
    }
    final http = widget.http;
    if (http == null) {
      for (final h in targets) {
        if (h.canonical != null) _failed[h.name] = h;
      }
      return;
    }
    _busy = true;
    final request = _request = ConversationSearch(http);
    _timer = Timer(
      retry ? Duration.zero : const Duration(milliseconds: 350),
      () async {
        await request.run(
          widget.query,
          targets,
          onHit: (hit) {
            if (mounted && run == _run) {
              setState(() => _hits[hit.hob.name] = hit);
            }
          },
          onFailure: (h) {
            if (mounted && run == _run) setState(() => _failed[h.name] = h);
          },
        );
        if (mounted && run == _run) setState(() => _busy = false);
      },
    );
  }

  void openFirst() {
    if (_scope != _Scope.messages && widget.matches.isNotEmpty) {
      widget.onOpen(widget.matches.first);
    } else if (_scope != _Scope.hobs && _hits.isNotEmpty) {
      widget.onPreview(
        _hits[widget.roster.firstWhere((h) => _hits.containsKey(h.name)).name]!,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final people = _scope == _Scope.messages ? <Hob>[] : widget.matches;
    final showGroups = _scope == _Scope.all && widget.groups != null;
    final showHidden = _scope != _Scope.messages && widget.hidden != null;
    final hits = [for (final h in widget.roster) ?_hits[h.name]];
    final empty = people.isEmpty && !showGroups && !showHidden && hits.isEmpty;
    Widget title(String text, int n) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 5),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.titleSmall?.copyWith(color: cs.primary),
            ),
          ),
          Text(
            '$n',
            style: theme.textTheme.labelMedium?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
    Widget row(Hob h, [ConversationHit? hit]) {
      final active = hit != null && h.name == widget.selected;
      final snippet = hit == null
          ? h.description
          : '${hit.own ? '${s.you} · ' : ''}${hit.snippet}';
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Material(
          color: active
              ? cs.primaryContainer.withValues(alpha: .5)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            key: ValueKey(
              'search-${hit == null ? "hob" : "message"}-${h.name}',
            ),
            borderRadius: BorderRadius.circular(16),
            onTap: () => hit == null ? widget.onOpen(h) : widget.onPreview(hit),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HobAvatar(hob: h, size: 38),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: _Marked(
                                h.displayName,
                                hit == null ? widget.query : '',
                                theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: active ? cs.primary : cs.onSurface,
                                ),
                                lines: 1,
                              ),
                            ),
                            Icon(
                              Icons.chevron_right,
                              size: 19,
                              color: cs.onSurfaceVariant,
                            ),
                          ],
                        ),
                        if (snippet.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          _Marked(
                            snippet,
                            widget.query,
                            theme.textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                            lines: 2,
                            excerpt: true,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              for (final v in _Scope.values)
                Expanded(
                  child: Semantics(
                    selected: _scope == v,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: _scope == v
                            ? cs.primaryContainer
                            : Colors.transparent,
                        foregroundColor: _scope == v
                            ? cs.onPrimaryContainer
                            : cs.onSurfaceVariant,
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                      ),
                      onPressed: () {
                        if (_scope == v) return;
                        setState(() {
                          final restart =
                              _scope == _Scope.hobs || v == _Scope.hobs;
                          _scope = v;
                          if (restart) _schedule();
                          if (_scroll.hasClients) _scroll.jumpTo(0);
                        });
                      },
                      child: Text(switch (v) {
                        _Scope.all => s.searchEverything,
                        _Scope.hobs => s.hobsTitle,
                        _Scope.messages => s.searchMessages,
                      }),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            key: const PageStorageKey('hob-list'),
            controller: _scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              if (people.isNotEmpty) ...[
                title(s.hobsTitle, people.length),
                for (final h in people) row(h),
              ],
              if (showGroups)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: widget.groups,
                ),
              if (showHidden)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: widget.hidden,
                ),
              if (_failed.isNotEmpty)
                Container(
                  margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                  decoration: BoxDecoration(
                    color: cs.secondaryContainer,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _failed.length == 1
                            ? s.searchOneFailed(
                                _failed.values.first.displayName,
                              )
                            : s.searchUnavailable,
                        style: TextStyle(color: cs.onSecondaryContainer),
                      ),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() => _schedule(retry: true)),
                        child: Text(s.retry),
                      ),
                    ],
                  ),
                ),
              if (hits.isNotEmpty) ...[
                title(s.inMessages, hits.length),
                for (final (i, hit) in hits.indexed) ...[
                  if (i != 0)
                    Divider(
                      height: 1,
                      indent: 70,
                      endIndent: 20,
                      color: cs.outlineVariant.withValues(alpha: .45),
                    ),
                  row(hit.hob, hit),
                ],
              ],
              if (_busy)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    s.findingMessages,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              if (!_busy && empty && _failed.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 32,
                    horizontal: 20,
                  ),
                  child: Column(
                    children: [
                      Icon(
                        Icons.search_off_outlined,
                        size: 40,
                        color: cs.onSurfaceVariant,
                      ),
                      const SizedBox(height: 14),
                      Text(
                        s.nothingFound,
                        style: theme.textTheme.titleLarge,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 6),
                      Text(s.searchHint, textAlign: TextAlign.center),
                      const SizedBox(height: 14),
                      OutlinedButton(
                        onPressed: widget.clear,
                        child: Text(s.clearSearch),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Marked extends StatelessWidget {
  const _Marked(
    this.text,
    this.query,
    this.style, {
    this.lines,
    this.excerpt = false,
  });
  final String text, query;
  final TextStyle? style;
  final int? lines;
  final bool excerpt;
  @override
  Widget build(BuildContext context) {
    final terms = searchTerms(query);
    if (terms.isEmpty) {
      return Text(
        text,
        style: style,
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
      );
    }
    final regex = RegExp(terms.map(RegExp.escape).join('|'));
    final folded = foldAccents(text);
    final spans = <TextSpan>[];
    var start = 0;
    // Case folding may expand a code point in some languages.
    if (folded.length == text.length) {
      for (final m in regex.allMatches(folded)) {
        if (excerpt && spans.isEmpty) {
          start = searchExcerptStart(text, m.start);
          if (start > 0) spans.add(const TextSpan(text: '… '));
        }
        spans.add(TextSpan(text: text.substring(start, m.start)));
        spans.add(
          TextSpan(
            text: text.substring(m.start, m.end),
            style: const TextStyle(
              backgroundColor: Color(0xFFFFE5A7),
              color: Color(0xFF443416),
              fontWeight: FontWeight.w600,
            ),
          ),
        );
        start = m.end;
        if (excerpt) break;
      }
    }
    spans.add(TextSpan(text: text.substring(start)));
    return Text.rich(
      TextSpan(children: spans),
      style: style,
      maxLines: lines,
      overflow: lines == null ? null : TextOverflow.ellipsis,
    );
  }
}

/// A REST-only preview. Reading a result must not start or resume an agent.
class ConversationPreview extends StatefulWidget {
  const ConversationPreview({
    super.key,
    required this.hit,
    required this.http,
    required this.close,
    required this.open,
    required this.embedded,
  });
  final ConversationHit hit;
  final HermesHttp http;
  final bool embedded;
  final VoidCallback close, open;
  @override
  State<ConversationPreview> createState() => _ConversationPreviewState();
}

class _ConversationPreviewState extends State<ConversationPreview> {
  final _messages = <ChatMessage>[];
  final _matches = <int>[];
  int _index = 0;
  int _offset = 0;
  String? _cursor;
  bool _more = true, _loading = false, _failed = false;
  late final _terms = searchTerms(widget.hit.query);
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool advance = false}) async {
    if (_loading || !_more) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    final previous = _matches.length;
    try {
      final page = await HistoryPage.load(
        widget.http,
        widget.hit,
        offset: _offset,
        cursor: _cursor,
      );
      if (!mounted) return;
      _offset += page.rows.length;
      _more = page.more;
      _cursor = page.cursor;
      // Search indexes individual messages. Decode each independently so a
      // reply to another Hob or a scheduled job retains its text and time.
      for (final raw in page.rows.reversed) {
        if (raw['role'] != 'user' && raw['role'] != 'assistant') continue;
        final body = raw['display_content'] ?? raw['content'] ?? raw['text'];
        if (body is! String) continue;
        final row = ChatController.historyToMessages([
          {...raw, 'text': body},
        ]).firstOrNull;
        if (row == null || row.system != null) continue;
        if (row.displayedText.trim().isEmpty ||
            row.displayedText.trim() == '[SILENT]') {
          continue;
        }
        if (matchesSearch(row.displayedText, _terms)) {
          _matches.add(_messages.length);
        }
        _messages.add(row);
      }
      if (previous == 0) {
        final exact = _matches.indexWhere(
          (i) => widget.hit.describes(_messages[i]),
        );
        if (exact >= 0) _index = exact;
      } else if (advance && _matches.length > previous) {
        _index = previous;
      }
    } catch (_) {
      _failed = true;
    }
    if (mounted) setState(() => _loading = false);
  }

  Widget _bubble(int i, int current) {
    final m = _messages[i];
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final own =
        m.role == ChatRole.user && m.system == null && m.scheduledJob == null;
    final selected = i == current;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Align(
        alignment: own ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 580),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          decoration: BoxDecoration(
            color: own ? cs.primaryContainer : cs.surfaceContainerLowest,
            border: Border.all(
              width: selected ? 2 : 1,
              color: selected ? cs.secondary : cs.outlineVariant,
            ),
            borderRadius: BorderRadius.circular(20).copyWith(
              bottomLeft: Radius.circular(own ? 20 : 6),
              bottomRight: Radius.circular(own ? 6 : 20),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              _Marked(
                m.displayedText,
                widget.hit.query,
                theme.textTheme.bodyLarge?.copyWith(
                  color: own ? cs.onPrimaryContainer : cs.onSurface,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                dayTime(m.time),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: own ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _context() {
    final i = _matches[_index];
    const center = ValueKey('current-match');
    return CustomScrollView(
      key: ValueKey(i),
      anchor: .24,
      center: center,
      slivers: [
        SliverList.builder(
          itemCount: _messages.length - i - 1,
          itemBuilder: (_, j) => _bubble(i + j + 1, i),
        ),
        SliverList.builder(
          key: center,
          itemCount: i + 1,
          itemBuilder: (_, j) => _bubble(i - j, i),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final hit = widget.hit;
    if (app.locked || app.http != widget.http || !hit.stillVisible(app.hobs)) {
      return Scaffold(
        appBar: AppBar(leading: CloseButton(onPressed: widget.close)),
      );
    }
    final s = Strings.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final empty = _matches.isEmpty;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.close,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: false,
            centerTitle: false,
            leading: widget.embedded
                ? null
                : BackButton(onPressed: widget.close),
            titleSpacing: widget.embedded ? 20 : 0,
            title: Row(
              children: [
                HobAvatar(hob: hit.hob, size: 36),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    hit.hob.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontFamily: 'Fraunces',
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              if (widget.embedded) CloseButton(onPressed: widget.close),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Column(
              children: [
                ColoredBox(
                  color: cs.surfaceContainer,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 16, right: 4),
                    child: Row(
                      children: [
                        Icon(Icons.search, color: cs.primary, size: 19),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            hit.query,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: cs.primary,
                            ),
                          ),
                        ),
                        if (!empty)
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              s.searchCount(_index + 1, _matches.length),
                            ),
                          ),
                        IconButton(
                          onPressed: _index + 1 < _matches.length
                              ? () => setState(() => _index++)
                              : null,
                          tooltip: s.searchOlder,
                          icon: const Icon(Icons.keyboard_arrow_up),
                        ),
                        IconButton(
                          onPressed: _index > 0
                              ? () => setState(() => _index--)
                              : null,
                          tooltip: s.searchNewer,
                          icon: const Icon(Icons.keyboard_arrow_down),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_loading)
                  LinearProgressIndicator(semanticsLabel: s.loadingMessages),
                if (_failed)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(s.searchLoadFailed),
                  ),
                if ((_more || _failed) && !_loading)
                  TextButton(
                    onPressed: () =>
                        _load(advance: empty || _index == _matches.length - 1),
                    child: Text(_failed ? s.retry : s.searchOlderMessages),
                  ),
                Expanded(
                  child: empty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Text(
                              _loading
                                  ? s.loadingMessages
                                  : _failed
                                  ? ''
                                  : s.searchMissing,
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      : _context(),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: FilledButton.icon(
                    onPressed: widget.open,
                    label: Text(s.searchChat),
                    icon: const Icon(Icons.arrow_forward, size: 18),
                    iconAlignment: IconAlignment.end,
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
