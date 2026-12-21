import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/group_models.dart';
import '../api/hermes_rpc.dart';
import '../api/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'flow_layout.dart';
import 'hob_avatar.dart';
import 'prompt_time.dart';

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
    final pending = [
      for (final request in app.attentionRequests)
        if (request.hob case final hob?)
          _hobTile(
            hob,
            request.isQuestion
                ? request.detail
                : s.approvalRisk(request.detail),
            request.restored
                ? s.restoredQuestion
                : request.isQuestion
                ? s.attentionQuestion
                : s.attentionApproval,
            deadline: request.deadline,
          )
        else
          _roomTile(
            request.room!,
            s.attentionApproval,
            detail: s.approvalRisk(request.detail).trim(),
          ),
    ];
    final replies = <Widget>[];
    if (app.phase == AuthPhase.signedIn && !app.locked) {
      for (final hob in app.hobs) {
        if ((app.unreadMessageCount(hob) ?? 0) > 0) {
          replies.add(_hobTile(hob, '', s.attentionReplies));
        }
      }
      for (final room in app.groups) {
        if ((app.groupUnreadMessageCount(room) ?? 0) > 0) {
          replies.add(_roomTile(room, s.attentionReplies));
        }
      }
    }

    return Theme(
      data: flowTheme(context),
      child: Scaffold(
        appBar: flowAppBar(context, s.attentionTitle),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              children: [
                _AttentionSection(
                  title: s.attentionPending,
                  empty: connected ? s.attentionEmpty : s.attentionOffline,
                  items: pending,
                  urgent: true,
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
      ),
    );
  }

  Widget _hobTile(Hob hob, String detail, String type, {DateTime? deadline}) =>
      _AttentionTile(
        deadline: deadline,
        leading: HobAvatar(hob: hob, size: 36),
        title: hob.displayName,
        type: type,
        detail: detail.trim(),
        onTap: () => onOpenHob(hob),
      );

  Widget _roomTile(GroupRoom room, String type, {String detail = ''}) =>
      _AttentionTile(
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
        type: type,
        detail: detail,
        onTap: () => onOpenGroup(room),
      );
}

class _AttentionSection extends StatelessWidget {
  const _AttentionSection({
    required this.title,
    required this.empty,
    required this.items,
    this.urgent = false,
  });

  final String title;
  final String empty;
  final List<Widget> items;
  final bool urgent;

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
              Flexible(child: Text(title, style: flowHeadingStyle(theme))),
              if (items.isNotEmpty) ...[
                const SizedBox(width: 8),
                Badge(
                  label: Text(items.length > 99 ? '99+' : '${items.length}'),
                  backgroundColor: urgent
                      ? theme.colorScheme.secondaryContainer
                      : theme.colorScheme.primaryContainer,
                  textColor: urgent
                      ? theme.colorScheme.onSecondaryContainer
                      : theme.colorScheme.onPrimaryContainer,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        FlowCard(
          child: items.isEmpty
              ? ListTile(
                  leading: Icon(
                    urgent ? Icons.notifications_none : Icons.forum_outlined,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  title: Text(empty, style: theme.textTheme.bodyMedium),
                )
              : Column(
                  children: [
                    for (final (index, item) in items.indexed) ...[
                      if (index > 0) const Divider(height: 1, thickness: 1),
                      item,
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _AttentionTile extends StatelessWidget {
  const _AttentionTile({
    required this.leading,
    required this.title,
    required this.type,
    required this.onTap,
    this.detail = '',
    this.deadline,
  });

  final Widget leading;
  final String title;
  final String type;
  final String detail;
  final DateTime? deadline;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
    leading: leading,
    title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (deadline case final end?)
          PromptTime(end: end, label: type)
        else
          Text(type),
        if (detail.isNotEmpty)
          Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis),
      ],
    ),
    trailing: const Icon(Icons.chevron_right),
    onTap: onTap,
  );
}
