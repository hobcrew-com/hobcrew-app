import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/strings.dart';
import 'placeholders.dart';
import 'theme.dart';
import 'prompt_time.dart';

// The Unicode Bidi_Control property. Show these characters without applying
// them to the surrounding command or dropping them from the review.
final _bidiControls = RegExp(r'[\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]');

/// A selectable, copyable representation for reviewing a command.
String visiblePromptCommand(String command) =>
    command.replaceAllMapped(_bidiControls, (match) {
      final hex = match[0]!.codeUnitAt(0).toRadixString(16).padLeft(4, '0');
      return '⟦U+${hex.toUpperCase()}⟧';
    });

/// What a waiting card asks for: a permission (lantern), a question
/// (moss) or a failure to deal with (error).
enum PromptTone { approval, question, problem }

/// A card above the composer that holds the chat until the user answers:
/// a Hob wants to run a command, asks something, or got stuck. It stands
/// apart from the messages: its own surface, a badge with the reason, and
/// the answers as real buttons.
class PromptCard extends StatelessWidget {
  const PromptCard({
    super.key,
    required this.tone,
    required this.icon,
    required this.title,
    this.subtitle,
    this.deadline,
    this.body,
    this.command,
    required this.actions,
    this.secondary = const [],
    this.inlineReview = false,
  });

  final PromptTone tone;
  final IconData icon;
  final String title;
  final String? subtitle;
  final DateTime? deadline;

  /// Free content between the header and the buttons (a description, a
  /// question with its choices).
  final Widget? body;

  /// The server's command. Hidden direction controls are shown explicitly.
  final String? command;

  /// The main answers, side by side; the last one is the suggested one.
  final List<Widget> actions;

  /// Quieter answers under the main ones ("allow for this chat").
  final List<Widget> secondary;

  /// A call supplies a scrollable review area for its pending requests.
  final bool inlineReview;

  Future<void> _showFullCommand(
    BuildContext context,
    String command,
    TextStyle? style,
  ) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(Strings.of(context).approvalFullCommand),
      content: SelectableText(
        command,
        textDirection: TextDirection.ltr,
        style: style,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).closeButtonLabel),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final strings = Strings.of(context);
    final (badgeBg, badgeFg) = switch (tone) {
      PromptTone.approval => (cs.secondaryContainer, cs.onSecondaryContainer),
      PromptTone.question => (cs.primaryContainer, cs.onPrimaryContainer),
      PromptTone.problem => (cs.errorContainer, cs.onErrorContainer),
    };
    final original = command;
    final cmd = original == null ? null : visiblePromptCommand(original);
    final codeStyle = theme.textTheme.bodySmall?.copyWith(
      fontFamily: HobsTheme.monoFamily,
      height: 1.45,
      color: cs.onSurface,
    );
    return AppearIn(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Semantics(
          container: true,
          liveRegion: true,
          child: Container(
            constraints: inlineReview
                ? null
                : BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.5,
                  ),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cs.outlineVariant),
              boxShadow: [
                BoxShadow(
                  color: cs.shadow.withValues(alpha: 0.08),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: _PromptContent(
              scrollable: !inlineReview,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: badgeBg,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(icon, size: 20, color: badgeFg),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (deadline case final end?)
                              PromptTime(
                                end: end,
                                label: subtitle,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              )
                            else if (subtitle != null)
                              Text(
                                subtitle!,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (body != null) ...[const SizedBox(height: 12), body!],
                  if (cmd != null && cmd.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    if (cmd != original) ...[
                      Text(strings.approvalCommandHiddenCharacters),
                      const SizedBox(height: 8),
                    ],
                    Container(
                      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: SelectableText(
                              cmd,
                              maxLines: 8,
                              minLines: 1,
                              textDirection: TextDirection.ltr,
                              style: codeStyle,
                            ),
                          ),
                          IconButton(
                            tooltip: MaterialLocalizations.of(context)
                                .copyButtonLabel,
                            visualDensity: VisualDensity.compact,
                            iconSize: 16,
                            color: cs.onSurfaceVariant,
                            onPressed: () =>
                                Clipboard.setData(ClipboardData(text: cmd)),
                            icon: const Icon(Icons.copy_outlined),
                          ),
                        ],
                      ),
                    ),
                    if (inlineReview)
                      Material(
                        type: MaterialType.transparency,
                        child: ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          expandedCrossAxisAlignment:
                              CrossAxisAlignment.stretch,
                          title: Text(strings.approvalShowFullCommand),
                          children: [
                            SelectableText(
                              cmd,
                              textDirection: TextDirection.ltr,
                              style: codeStyle,
                            ),
                          ],
                        ),
                      )
                    else
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          onPressed: () =>
                              _showFullCommand(context, cmd, codeStyle),
                          child: Text(strings.approvalShowFullCommand),
                        ),
                      ),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      for (var i = 0; i < actions.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        Expanded(child: actions[i]),
                      ],
                    ],
                  ),
                  if (secondary.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 4,
                      children: secondary,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PromptContent extends StatelessWidget {
  const _PromptContent({required this.scrollable, required this.child});

  final bool scrollable;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const padding = EdgeInsets.fromLTRB(16, 14, 16, 12);
    return scrollable
        ? SingleChildScrollView(padding: padding, child: child)
        : Padding(padding: padding, child: child);
  }
}

/// A full-height button for a [PromptCard]'s main row.
ButtonStyle promptButtonStyle() =>
    const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 46)));
