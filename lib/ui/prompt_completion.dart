import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/strings.dart';
import '../state/prompt_history.dart';
import 'chat_detail_style.dart';

/// Keep the suggestion outside EditableText so selection, IME and Send
/// always operate on just the user's draft until they explicitly accept.
class PromptCompletion extends StatefulWidget {
  const PromptCompletion({
    super.key,
    required this.history,
    required this.input,
    required this.focus,
    required this.enabled,
    required this.child,
  });

  final PromptHistory history;
  final TextEditingController input;
  final FocusNode focus;
  final bool enabled;
  final Widget child;

  @override
  State<PromptCompletion> createState() => _PromptCompletionState();
}

class _PromptCompletionState extends State<PromptCompletion> {
  String? _dismissed;
  TextEditingController get input => widget.input;
  FocusNode get focus => widget.focus;

  @override
  void initState() {
    super.initState();
    input.addListener(_edited);
  }

  void _edited() {
    if (input.text != _dismissed) _dismissed = null;
  }

  @override
  void didUpdateWidget(PromptCompletion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.input != input) {
      oldWidget.input.removeListener(_edited);
      input.addListener(_edited);
    }
    if (oldWidget.history != widget.history || oldWidget.input != input) {
      _dismissed = null;
    }
  }

  @override
  void dispose() {
    input.removeListener(_edited);
    super.dispose();
  }

  String? _suggestion() {
    final value = input.value;
    if (!widget.enabled ||
        value.text == _dismissed ||
        !focus.hasFocus ||
        !value.selection.isCollapsed ||
        value.selection.extentOffset != value.text.length ||
        !value.composing.isCollapsed) {
      return null;
    }
    return widget.history.suggest(value.text);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([input, focus, widget.history]),
    child: widget.child,
    builder: (context, child) {
      final suggestion = _suggestion();
      final suffix = suggestion == null
          ? null
          : inlineSuffix(input.text, suggestion);
      void accept() {
        if (suggestion == null || suggestion != _suggestion()) return;
        final text =
            input.text.substring(0, input.text.lastIndexOf('\n') + 1) +
            suggestion;
        input.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
        focus.requestFocus();
      }

      final desktop = const {
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      }.contains(Theme.of(context).platform);
      return CallbackShortcuts(
        bindings: {
          if (suggestion != null) ...{
            for (final key in [
              LogicalKeyboardKey.arrowRight,
              LogicalKeyboardKey.end,
              if (desktop) LogicalKeyboardKey.tab,
            ])
              SingleActivator(key, includeRepeats: false): accept,
            const SingleActivator(
              LogicalKeyboardKey.escape,
              includeRepeats: false,
            ): () =>
                setState(() => _dismissed = input.text),
          },
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedSize(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 140),
              alignment: Alignment.bottomCenter,
              curve: Curves.easeOutCubic,
              child: suggestion != null && suffix == null
                  ? _HistoryRow(
                      text: suggestion,
                      query: input.text.split('\n').last,
                      desktop: desktop,
                      accept: accept,
                    )
                  : const SizedBox(width: double.infinity),
            ),
            _InlineHint(
              key: const ValueKey('direct-composer'),
              suffix: suffix,
              suggestion: suggestion,
              accept: accept,
              child: child!,
            ),
          ],
        ),
      );
    },
  );
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    required this.text,
    required this.query,
    required this.desktop,
    required this.accept,
  });
  final String text;
  final String query;
  final bool desktop;
  final VoidCallback accept;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final action = Strings.of(context).insertPrompt;
    final match = promptHighlight(text, query);
    final preview = Text.rich(
      TextSpan(
        style: chatMessageStyle(theme, color: colors.onSurface),
        children: [
          if (!match.isValid)
            TextSpan(text: text)
          else ...[
            TextSpan(text: match.textBefore(text)),
            TextSpan(
              text: match.textInside(text),
              style: TextStyle(
                color: colors.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            TextSpan(text: match.textAfter(text)),
          ],
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: TextFieldTapRegion(
        child: Material(
          color: Color.alphaBlend(
            colors.primary.withValues(alpha: .085),
            chatPanelColor(colors),
          ),
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(21),
            bottom: Radius.circular(6),
          ),
          clipBehavior: Clip.antiAlias,
          child: Semantics(
            button: true,
            label: '$action. $text',
            onTap: accept,
            excludeSemantics: true,
            child: InkWell(
              key: const ValueKey('prompt-completion'),
              onTap: accept,
              canRequestFocus: false,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                  final room = constraints.maxWidth / scale;
                  return Padding(
                    padding: const EdgeInsets.all(13),
                    child: Row(
                      children: [
                        if (room >= 220) ...[
                          Icon(
                            Icons.history_rounded,
                            size: 20,
                            color: colors.onSurfaceVariant,
                          ),
                          const SizedBox(width: 13),
                        ],
                        Expanded(child: preview),
                        const SizedBox(width: 12),
                        if (room >= 160)
                          Text(
                            action,
                            style: TextStyle(
                              color: colors.primary,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          )
                        else
                          Icon(
                            Icons.keyboard_return_rounded,
                            color: colors.primary,
                            size: 20,
                          ),
                        if (desktop && room >= 320) ...[
                          const SizedBox(width: 9),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              border: Border.all(color: colors.outline),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              'Tab',
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InlineHint extends InheritedWidget {
  const _InlineHint({
    super.key,
    required this.suffix,
    required this.suggestion,
    required this.accept,
    required super.child,
  });
  final String? suffix;
  final String? suggestion;
  final VoidCallback accept;

  @override
  bool updateShouldNotify(_InlineHint oldWidget) =>
      suffix != oldWidget.suffix ||
      suggestion != oldWidget.suggestion ||
      accept != oldWidget.accept;
}

/// The overlay takes no space in the editor and never becomes editable text.
/// Only the remainder of the current visual line is used for preview.
class PromptField extends StatelessWidget {
  const PromptField({super.key, required this.field});
  final TextField field;

  @override
  Widget build(BuildContext context) {
    final hint = context.dependOnInheritedWidgetOfExactType<_InlineHint>();
    final suffix = hint?.suffix;
    return LayoutBuilder(
      builder: (context, constraints) {
        Widget? preview;
        Widget? button;
        if (hint != null && suffix != null) {
          final style = Theme.of(context).textTheme.bodyLarge!
              .merge(field.style);
          final draft = field.controller!.text;
          final direction = Directionality.of(context);
          final painter = TextPainter(
            text: TextSpan(text: draft, style: style),
            textDirection: direction,
            textScaler: MediaQuery.textScalerOf(context),
            locale: Localizations.maybeLocaleOf(context),
          );
          // RenderEditable reserves a one-pixel gap plus the cursor width.
          final margin = field.cursorWidth + 1;
          painter.layout(
            maxWidth: (constraints.maxWidth - margin).clamp(0, double.infinity),
          );
          final caret = painter.getOffsetForCaret(
            TextPosition(offset: draft.length),
            Rect.zero,
          );
          final left = caret.dx + margin;
          final height = painter.preferredLineHeight;
          final scrollable =
              field.maxLines != null &&
              painter.height > height * field.maxLines! + 0.5;
          painter.dispose();
          // Center the last line relative to the field, including the theme's
          // visual density. A fixed bottom inset is wrong on compact desktops.
          if (!scrollable &&
              direction == TextDirection.ltr &&
              constraints.maxWidth - left >= 48 &&
              !suffix.startsWith('\n')) {
            preview = Positioned(
              left: left,
              right: 0,
              top: caret.dy,
              bottom: 0,
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextFieldTapRegion(
                  child: Semantics(
                    label: hint.suggestion,
                    button: true,
                    onTap: hint.accept,
                    excludeSemantics: true,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        key: const ValueKey('prompt-inline'),
                        behavior: HitTestBehavior.opaque,
                        onTap: hint.accept,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minWidth: 44,
                            minHeight: caret.dy == 0 ? 44 : height,
                          ),
                          child: Align(
                            widthFactor: 1,
                            heightFactor: 1,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              suffix.replaceAll('\n', ' '),
                              style: style.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant
                                    .withValues(alpha: 0.72),
                              ),
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          } else {
            button = TextFieldTapRegion(
              child: IconButton(
                key: const ValueKey('prompt-accept'),
                tooltip: hint.suggestion,
                onPressed: hint.accept,
                icon: const Icon(Icons.arrow_forward_rounded, size: 18),
              ),
            );
          }
        }
        return Row(
          children: [
            Expanded(child: Stack(children: [field, ?preview])),
            ?button,
          ],
        );
      },
    );
  }
}
