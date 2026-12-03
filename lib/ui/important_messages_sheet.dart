import 'package:flutter/material.dart';

import '../api/models.dart';
import '../l10n/strings.dart';
import '../state/chat_controller.dart';
import '../state/important_messages.dart';
import 'format.dart';
import 'sheets.dart';

Future<ImportantMessage?> showImportantMessages(
  BuildContext context,
  ChatController chat,
) => showScreenSheet<ImportantMessage>(
  context,
  kind: SheetKind.side,
  builder: (_) => _ImportantMessagesSheet(chat: chat),
);

class _ImportantMessagesSheet extends StatelessWidget {
  const _ImportantMessagesSheet({required this.chat});

  final ChatController chat;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(s.importantMessages),
        actions: [
          IconButton(
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: chat,
          builder: (context, _) => _buildList(context),
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context) {
    final s = Strings.of(context);
    final state = chat.importantMessages;
    if (state.unavailable) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            s.importantMessagesNeedsServer,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    if (!state.loaded) {
      return Center(
        child: state.loadFailed
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s.importantMessagesLoadFailed,
                    textAlign: TextAlign.center,
                  ),
                  TextButton(onPressed: state.load, child: Text(s.tryAgain)),
                ],
              )
            : const CircularProgressIndicator(),
      );
    }
    final entries = state.entries;
    final status = state.conflicted
        ? s.importantMessagesConflict
        : state.pending
        ? s.importantMessagesPending
        : null;
    if (entries.isEmpty && status == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(s.noImportantMessages, textAlign: TextAlign.center),
        ),
      );
    }
    final available = state.resolve(
      chat.importantMessageSession,
      chat.messages,
    );
    return Column(
      children: [
        if (status != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Semantics(liveRegion: true, child: Text(status)),
          ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: entries.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final entry = entries[index];
              final original = available[entry];
              final author = entry.role == ChatRole.user
                  ? s.you
                  : chat.hob.displayName;
              return ListTile(
                leading: Icon(
                  Icons.star,
                  color: Theme.of(context).colorScheme.tertiary,
                ),
                title: Text(
                  entry.preview,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '$author · ${dayLabel(entry.time)} · ${clockTime(entry.time)}'
                  '${original == null ? '\n${s.importantMessageUnavailable}' : ''}',
                ),
                trailing: IconButton(
                  tooltip: s.removeImportant,
                  onPressed: () async {
                    final saved = await state.remove(entry);
                    if (!saved && context.mounted) {
                      showToast(
                        context,
                        s.importantMessageSaveFailed,
                        icon: Icons.error_outline,
                      );
                    }
                  },
                  icon: const Icon(Icons.star_outline),
                ),
                onTap: original == null
                    ? null
                    : () => Navigator.pop(context, entry),
              );
            },
          ),
        ),
      ],
    );
  }
}
