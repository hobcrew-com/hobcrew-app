import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../api/models.dart';
import '../l10n/strings.dart';

class QuoteStrip extends StatelessWidget {
  const QuoteStrip({
    super.key,
    required this.quote,
    required this.hobName,
    this.onCancel,
    this.onJump,
  });
  final MessageQuote quote;
  final String hobName;
  final VoidCallback? onCancel;
  final VoidCallback? onJump;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = Strings.of(context);
    final draft = onCancel != null;
    final accent = draft ? cs.primary : cs.onPrimary;
    final content = Container(
      padding: EdgeInsets.fromLTRB(12, 6, draft ? 0 : 10, 6),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: accent, width: 3)),
        color: draft
            ? cs.primaryContainer.withValues(alpha: .38)
            : cs.onPrimary.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            fit: draft ? FlexFit.tight : FlexFit.loose,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  quote.author == ChatRole.user ? s.you : hobName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  quote.excerpt,
                  maxLines: draft ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: draft ? cs.onSurface : cs.onPrimary,
                  ),
                ),
              ],
            ),
          ),
          if (draft)
            IconButton(
              tooltip: s.removeQuote,
              onPressed: onCancel,
              icon: const Icon(Icons.close, size: 18),
            ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: draft
          ? content
          : Tooltip(
              message: s.showQuoted,
              child: InkWell(onTap: onJump, child: content),
            ),
    );
  }
}

/// Leave long press, vertical drags and the mouse to text selection and
/// scrolling. With a mouse, the reply button quotes.
class SwipeToQuote extends StatefulWidget {
  const SwipeToQuote({super.key, required this.child, required this.onQuote});
  final Widget child;
  final VoidCallback onQuote;
  @override
  State<SwipeToQuote> createState() => _SwipeToQuoteState();
}

class _SwipeToQuoteState extends State<SwipeToQuote> {
  static final _devices = {
    for (final kind in PointerDeviceKind.values)
      if (kind != PointerDeviceKind.mouse) kind,
  };

  double _drag = 0;
  void _reset() => setState(() => _drag = 0);
  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    supportedDevices: _devices,
    onHorizontalDragUpdate: (event) =>
        setState(() => _drag = (_drag + event.delta.dx).clamp(0, 68)),
    onHorizontalDragCancel: _reset,
    onHorizontalDragEnd: (_) {
      if (_drag >= 48) widget.onQuote();
      _reset();
    },
    child: ClipRect(
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          if (_drag > 8)
            Icon(
              Icons.reply_rounded,
              color: _drag >= 48
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.outline,
            ),
          Transform.translate(offset: Offset(_drag, 0), child: widget.child),
        ],
      ),
    ),
  );
}
