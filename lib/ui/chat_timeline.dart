import 'package:flutter/material.dart';

import '../api/hermes_http.dart';
import '../l10n/strings.dart';
import '../state/chat_timeline.dart';
import 'format.dart';

class TimelineSheet extends StatefulWidget {
  const TimelineSheet({
    super.key,
    required this.scope,
    required this.active,
    required this.changes,
    required this.previous,
    required this.onUnsupported,
  });
  final TimelineScope scope;
  final bool Function() active;
  final Listenable changes;
  final TimelinePage? previous;
  final VoidCallback onUnsupported;

  @override
  State<TimelineSheet> createState() => _TimelineSheetState();
}

enum _Problem { list, message, unavailable }

class _TimelineSheetState extends State<TimelineSheet> {
  late final _scroll = ScrollController(
    initialScrollOffset: widget.previous?.listOffset ?? 0,
  );
  late final _source = ChatTimeline(
    widget.scope,
    active: () => mounted && widget.active(),
  );
  List<TimelineEntry>? _entries;
  int? _opening;
  _Problem? _problem;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_problem != null) {
      setState(() {
        _problem = null;
        _entries = null;
      });
    }
    try {
      final entries = await _source.entries();
      if (mounted) setState(() => _entries = entries);
    } catch (error) {
      if (!mounted || !widget.active()) return;
      final unavailable =
          error is HermesHttpException &&
          (error.statusCode == 404 || error.statusCode == 405);
      if (unavailable) widget.onUnsupported();
      setState(
        () => _problem = unavailable ? _Problem.unavailable : _Problem.list,
      );
    }
  }

  Future<void> _open(int id) async {
    if (_opening != null) return;
    setState(() => _opening = id);
    try {
      final page = await _source.select(id, _scroll.offset);
      if (mounted && widget.active() && ModalRoute.of(context)!.isCurrent) {
        Navigator.pop(context, page);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _opening = null;
          _problem = _Problem.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListenableBuilder(
      listenable: widget.changes,
      builder: (context, _) {
        if (!widget.active()) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && ModalRoute.of(context)!.isCurrent) {
              Navigator.pop(context);
            }
          });
          return const SizedBox.shrink();
        }
        return SafeArea(
          top: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 0, 14, 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.timeline,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontFamily: 'Fraunces',
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            s.timelineSubtitle,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const CloseButton(),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(child: _body(s, theme)),
            ],
          ),
        );
      },
    );
  }

  String _sectionLabel(DateTime t, DateTime now, Strings s) {
    final days = DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime.utc(t.year, t.month, t.day)).inDays;
    if (days == 0 || days == 1) {
      final label = days == 0 ? s.today : s.yesterday;
      return label[0].toUpperCase() + label.substring(1);
    }
    final date = MaterialLocalizations.of(context);
    return t.year == now.year
        ? date.formatMediumDate(t)
        : date.formatFullDate(t);
  }

  Widget _body(Strings s, ThemeData theme) {
    final entries = _entries;
    final colors = theme.colorScheme;
    if (_problem != null || entries?.isEmpty == true) {
      final blank = _problem == null;
      final back = blank || _problem == _Problem.unavailable;
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: Column(
            children: [
              CircleAvatar(
                radius: 30,
                backgroundColor: colors.primaryContainer,
                child: Icon(
                  blank ? Icons.history : Icons.cloud_off_outlined,
                  size: 28,
                  color: colors.onPrimaryContainer,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                switch (_problem) {
                  null => s.timelineEmpty,
                  _Problem.list => s.timelineFailed,
                  _Problem.message => s.timelineMissing,
                  _Problem.unavailable => s.timelineUnavailable,
                },
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
              if (blank)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(s.timelineEmptyHint, textAlign: TextAlign.center),
                ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: back ? () => Navigator.pop(context) : _load,
                child: Text(
                  back
                      ? s.timelineBack
                      : _problem == _Problem.message
                      ? s.timelineRefresh
                      : s.tryAgain,
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (entries == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final now = DateTime.now();
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 20),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final item = entries[index];
        final first =
            index == 0 || !sameDay(entries[index - 1].time, item.time);
        final last =
            index + 1 == entries.length ||
            !sameDay(entries[index + 1].time, item.time);
        final selected = widget.previous?.messages.first.rowId == item.id;
        final clean = plainPreview(item.preview);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (first)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 18, 8, 6),
                child: Semantics(
                  header: true,
                  child: Text(
                    _sectionLabel(item.time, now, s),
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: colors.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            Semantics(
              button: true,
              selected: selected,
              child: Material(
                color: selected
                    ? colors.primaryContainer.withValues(alpha: .5)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _opening == null ? () => _open(item.id) : null,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 60),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: IntrinsicHeight(
                        child: Row(
                          children: [
                            Text(
                              clockTime(item.time),
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            SizedBox(
                              width: 12,
                              height: double.infinity,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  if (!first || !last)
                                    Positioned.fill(
                                      child: Column(
                                        children: [
                                          for (final draw in [!first, !last])
                                            Expanded(
                                              child: Container(
                                                width: 1.5,
                                                color: draw
                                                    ? colors.primary.withValues(
                                                        alpha: .32,
                                                      )
                                                    : null,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: colors.primary,
                                      border: Border.all(
                                        width: 2,
                                        color: colors.surface,
                                      ),
                                    ),
                                    child: const SizedBox.square(dimension: 12),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                child: Text(
                                  clean.isEmpty ? item.preview : clean,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyLarge?.copyWith(
                                    fontWeight: selected
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: selected ? colors.primary : null,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            if (_opening == item.id)
                              const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            else
                              Icon(
                                Icons.chevron_right,
                                size: 19,
                                color: colors.onSurfaceVariant,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (!last)
              Divider(
                height: 1,
                indent: 84,
                endIndent: 8,
                color: colors.outlineVariant.withValues(alpha: .5),
              ),
          ],
        );
      },
    );
  }
}
