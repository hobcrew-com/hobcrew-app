import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/strings.dart';

class ChatSearchBar extends StatelessWidget implements PreferredSizeWidget {
  const ChatSearchBar({
    super.key,
    required this.height,
    required this.query,
    required this.focusNode,
    required this.matchCount,
    required this.matchIndex,
    required this.onChanged,
    required this.onStep,
    required this.onClose,
  });

  final double height;
  final TextEditingController query;
  final FocusNode focusNode;
  final int matchCount;
  final int matchIndex;
  final ValueChanged<String> onChanged;
  final ValueChanged<int> onStep;
  final VoidCallback onClose;

  @override
  Size get preferredSize => Size.fromHeight(height);

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final theme = Theme.of(context);
    return AppBar(
      toolbarHeight: height,
      leading: IconButton(
        tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
        icon: const Icon(Icons.close),
        onPressed: onClose,
      ),
      titleSpacing: 0,
      title: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): onClose,
          const SingleActivator(LogicalKeyboardKey.enter): () => onStep(1),
          const SingleActivator(LogicalKeyboardKey.enter, shift: true): () =>
              onStep(-1),
        },
        child: TextField(
          controller: query,
          focusNode: focusNode,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: onChanged,
          onSubmitted: (_) => onStep(1),
          decoration: InputDecoration(
            hintText: s.searchInChat,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            isDense: true,
          ),
        ),
      ),
      actions: [
        if (query.text.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Center(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  matchCount == 0
                      ? s.searchNone
                      : s.searchCount(matchIndex + 1, matchCount),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        IconButton(
          tooltip: s.searchOlder,
          onPressed: matchCount > 1 ? () => onStep(1) : null,
          icon: const Icon(Icons.keyboard_arrow_up),
        ),
        IconButton(
          tooltip: s.searchNewer,
          onPressed: matchCount > 1 ? () => onStep(-1) : null,
          icon: const Icon(Icons.keyboard_arrow_down),
        ),
        const SizedBox(width: 4),
      ],
    );
  }
}
