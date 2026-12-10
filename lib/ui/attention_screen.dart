import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/group_models.dart';
import '../api/hermes_rpc.dart';
import '../api/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'hob_avatar.dart';

class AttentionScreen extends StatelessWidget {
  const AttentionScreen({
    super.key,
    required this.onOpenHob,
    required this.onOpenGroup,
  });

  final ValueChanged<Hob> onOpenHob;
  final ValueChanged<GroupRoom> onOpenGroup;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = Strings.of(context);
    final connected = app.connection == ConnectionStatus.connected;
    final pending = <Widget>[];
    final replies = <Widget>[];
    if (app.phase == AuthPhase.signedIn && !app.locked) {
      for (final hob in app.hobs) {
        final attention = app.attentionFor(hob);
        final approval = attention.approval;
        if (approval != null) {
          pending.add(
            _hobTile(
              hob,
              approval.description.trim().isNotEmpty
                  ? approval.description
                  : s.attentionApproval,
              s.attentionApproval,
            ),
          );
        }
        for (final question in attention.questions) {
          pending.add(_hobTile(hob, question.question, s.attentionQuestion));
        }
        if ((app.unreadMessageCount(hob) ?? 0) > 0) {
          replies.add(_hobTile(hob, hob.displayName, s.attentionReplies));
        }
      }
      for (final room in app.groups) {
        for (final _ in app.attentionForGroup(room)) {
          pending.add(_roomTile(room, s.attentionApproval));
        }
        if ((app.groupUnreadMessageCount(room) ?? 0) > 0) {
          replies.add(_roomTile(room, s.attentionReplies));
        }
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(s.attentionTitle)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              _AttentionSection(
                title: s.attentionPending,
                empty: connected ? s.attentionEmpty : s.attentionOffline,
                items: pending,
              ),
              const SizedBox(height: 20),
              _AttentionSection(
                title: s.attentionReplies,
                empty: s.attentionNoReplies,
                items: replies,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _hobTile(Hob hob, String title, String type) => _AttentionTile(
    leading: HobAvatar(hob: hob, size: 36),
    title: title.trim().isEmpty ? type : title,
    subtitle: title == hob.displayName ? type : '${hob.displayName} · $type',
    onTap: () => onOpenHob(hob),
  );

  Widget _roomTile(GroupRoom room, String type) => _AttentionTile(
    leading: const Icon(Icons.forum_outlined),
    title: room.name.isNotEmpty
        ? room.name
        : room.members
              .map(
                (member) => member.displayName.isNotEmpty
                    ? member.displayName
                    : member.handle,
              )
              .join(', '),
    subtitle: type,
    onTap: () => onOpenGroup(room),
  );
}

class _AttentionSection extends StatelessWidget {
  const _AttentionSection({
    required this.title,
    required this.empty,
    required this.items,
  });

  final String title;
  final String empty;
  final List<Widget> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Row(
            children: [
              Flexible(child: Text(title, style: theme.textTheme.titleSmall)),
              const SizedBox(width: 8),
              Badge(
                label: Text(items.length > 99 ? '99+' : '${items.length}'),
                backgroundColor: theme.colorScheme.secondaryContainer,
                textColor: theme.colorScheme.onSecondaryContainer,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(empty, style: theme.textTheme.bodyMedium),
          ),
        ...items,
      ],
    );
  }
}

class _AttentionTile extends StatelessWidget {
  const _AttentionTile({
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final Widget leading;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      leading: leading,
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    ),
  );
}
