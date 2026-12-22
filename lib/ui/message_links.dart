import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:url_launcher/url_launcher.dart';

import '../api/web_links.dart';
import '../l10n/strings.dart';
import 'chat_detail_style.dart';
import 'theme.dart';

export '../api/web_links.dart' show messageLinkUri;

Future<void> openMessageLink(BuildContext context, String? href) async {
  final messenger = ScaffoldMessenger.of(context);
  final failure = Strings.of(context).linkOpenFailed;
  final uri = messageLinkUri(href);
  try {
    if (uri != null &&
        await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      return;
    }
  } catch (_) {
    // A browser may be unavailable or reject the URL.
  }
  if (messenger.mounted) {
    messenger.showSnackBar(SnackBar(content: Text(failure)));
  }
}

/// Recognize web addresses in prose without re-encoding existing escapes.
class _WebAutolinkSyntax extends md.AutolinkExtensionSyntax {
  // Brackets may appear inside a query (e.g. filter[]=new). Match paired
  // brackets there, leaving standalone closing brackets outside the address.
  static final _address = RegExp(
    r'(?:https?://|www\.)(?:[-_a-z0-9]+\.)*[-a-z0-9]+\.[-a-z0-9]+'
    r'(?:[^\s<>\[\]"„“”«»‚‘’‹›`]|\[[^\s<>\[\]"„“”«»‚‘’‹›`]*\])*',
    caseSensitive: false,
  );
  static final _boundary = RegExp(r"""[\s*_~(<>\["'„“”«»‚‘’‹›]""");
  static final _trailingPunctuation = RegExp(r"""[?!.,:*~'…]+$""");
  static final _trailingEntity = RegExp(r'&[0-9a-z]+;$');
  static final _closingParenthesis = RegExp(r'\)+$');
  static final _openParenthesis = RegExp(r'\(');
  static final _closeParenthesis = RegExp(r'\)');
  static final _www = RegExp(r'^www\.', caseSensitive: false);

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    final start = startMatchPos ?? parser.pos;
    final source = parser.source;
    final match = _address.matchAsPrefix(source, start);
    if (match == null) {
      // Preserve the Markdown extension's existing email parsing.
      return pattern.matchAsPrefix(source, start)?[2] != null &&
          super.tryMatch(parser, start);
    }

    final before = start == 0 ? '' : source[start - 1];
    if (start > 0 && !_boundary.hasMatch(before)) return false;

    final raw = match[0]!;
    final after = match.end < source.length ? source[match.end] : '';
    final markdown = parser.document.withDefaultInlineSyntaxes;
    if (before == '[' && markdown) {
      // Let Markdown resolve [label](target), [label][ref] and [label]
      // reference links before treating a bare [address] as a web address.
      if (after != ']' ||
          source.startsWith('](', match.end) ||
          source.startsWith('][', match.end) ||
          parser.document.linkReferences.containsKey(raw.toLowerCase())) {
        return false;
      }
    }

    final label = before == '<' && after == '>'
        ? raw
        : _trimProseSuffix(raw, source, start, markdown: markdown);
    final address = _www.hasMatch(label) ? 'http://$label' : label;
    final uri = messageLinkUri(address);

    parser
      ..writeText()
      ..addNode(
        uri == null
            ? md.Text(label)
            : (md.Element.text('a', label)
                ..attributes['href'] = uri.toString()),
      )
      ..consume(label.length);
    return true;
  }

  static String _trimProseSuffix(
    String raw,
    String source,
    int start, {
    required bool markdown,
  }) {
    var label = raw.replaceFirst(_trailingPunctuation, '');
    final trailing = _closingParenthesis.firstMatch(label);
    if (trailing != null) {
      final extra =
          _closeParenthesis.allMatches(label).length -
          _openParenthesis.allMatches(label).length;
      if (extra > 0) {
        label = label.substring(
          0,
          label.length - extra.clamp(0, trailing[0]!.length),
        );
      }
    }
    if (label.endsWith('_') && start > 0) {
      final endOfOpener = markdown
          ? source.lastIndexOf('_', start - 1)
          : (source[start - 1] == '_' ? start - 1 : -1);
      var beforeOpener = endOfOpener - 1;
      while (beforeOpener >= 0 && source[beforeOpener] == '_') {
        beforeOpener--;
      }
      // Leave URL underscores alone unless the nearest underscore run
      // can open emphasis, as in _read https://example.org/page_.
      if (endOfOpener >= 0 &&
          (beforeOpener < 0 || _boundary.hasMatch(source[beforeOpener])) &&
          source[endOfOpener + 1].trim().isNotEmpty) {
        final openingCount = endOfOpener - beforeOpener;
        var end = label.length;
        while (label[end - 1] == '_' && label.length - end < openingCount) {
          end--;
        }
        label = label.substring(0, end);
      }
    }
    return label.replaceFirst(_trailingEntity, '');
  }
}

class _LiteralCodeSyntax extends md.CodeSyntax {
  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Text(match[0]!));
    return true;
  }
}

final _webAutolink = _WebAutolinkSyntax();
final _chatMarkdown = md.ExtensionSet(
  md.ExtensionSet.gitHubFlavored.blockSyntaxes,
  [
    for (final syntax in md.ExtensionSet.gitHubFlavored.inlineSyntaxes)
      syntax is md.AutolinkExtensionSyntax ? _webAutolink : syntax,
  ],
);
final _plainMessage = md.Document(
  inlineSyntaxes: [_LiteralCodeSyntax(), _webAutolink],
  withDefaultInlineSyntaxes: false,
  encodeHtml: false,
);

class MessageMarkdown extends StatelessWidget {
  const MessageMarkdown({
    super.key,
    required this.data,
    this.paragraphStyle,
    this.blockSpacing = 6,
  });

  final String data;
  final TextStyle? paragraphStyle;
  final double blockSpacing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sheet = MarkdownStyleSheet.fromTheme(theme).copyWith(
      p: paragraphStyle ?? chatMessageStyle(theme),
      blockSpacing: blockSpacing,
      tableColumnWidth: const _ChatColumnWidth(),
      tableScrollbarThumbVisibility: true,
      // Leave space below the border even when the thumb expands on drag.
      tablePadding: const EdgeInsets.only(bottom: 16),
      // Flutter paints selection before the text. Keep the background on
      // the block decoration so it cannot cover the selection highlight.
      code: theme.textTheme.bodySmall?.copyWith(
        fontFamily: HobsTheme.monoFamily,
        backgroundColor: Colors.transparent,
      ),
      codeblockDecoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
    );
    // The chat handles the system inset. Applying it again would lift
    // horizontal scrollbars into the last row of each table.
    return MediaQuery.removePadding(
      context: context,
      removeBottom: true,
      child: MarkdownBody(
        data: data,
        imageBuilder: (uri, _, alt) {
          final source = messageLinkUri(uri.toString());
          return source == null
              ? Text(alt ?? '')
              : _RemoteImageButton(source: source, alt: alt);
        },
        extensionSet: _chatMarkdown,
        styleSheet: sheet,
        onTapLink: (_, href, _) => openMessageLink(context, href),
      ),
    );
  }
}

// flutter_markdown_plus enables horizontal scrolling for intrinsic columns.
// Cap both measurements so even an unbroken value wraps inside the cell.
class _ChatColumnWidth extends IntrinsicColumnWidth {
  const _ChatColumnWidth();

  static const _limit = 260.0;

  @override
  double minIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      math.min(_limit, super.minIntrinsicWidth(cells, containerWidth));

  @override
  double maxIntrinsicWidth(Iterable<RenderBox> cells, double containerWidth) =>
      math.min(_limit, super.maxIntrinsicWidth(cells, containerWidth));
}

class _RemoteImageButton extends StatelessWidget {
  const _RemoteImageButton({required this.source, this.alt});

  final Uri source;
  final String? alt;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(source.authority),
        content: SizedBox(
          width: 440,
          height: MediaQuery.sizeOf(context).height * 0.45,
          child: Image.network(
            source.toString(),
            fit: BoxFit.contain,
            semanticLabel: alt,
            frameBuilder: (context, child, frame, synchronouslyLoaded) =>
                frame != null || synchronouslyLoaded
                ? child
                : const Center(child: CircularProgressIndicator()),
            errorBuilder: (context, _, _) =>
                Center(child: Text(Strings.of(context).remoteImageLoadFailed)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(MaterialLocalizations.of(context).closeButtonLabel),
          ),
        ],
      ),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (alt case final description? when description.trim().isNotEmpty)
          Text(description, maxLines: 2, overflow: TextOverflow.ellipsis),
        Text(Strings.of(context).loadRemoteImageFrom(source.authority)),
      ],
    ),
  );
}

/// Keep the user's text and mentions as written, adding taps to web addresses.
class MessageText extends StatefulWidget {
  const MessageText(this.data, {super.key, this.plainSpan, this.style});

  final String data;
  final TextSpan Function(String)? plainSpan;
  final TextStyle? style;

  @override
  State<MessageText> createState() => _MessageTextState();
}

class _MessageTextState extends State<MessageText> {
  late List<md.Node> _nodes;
  final _recognizers = <md.Node, TapGestureRecognizer>{};

  @override
  void initState() {
    super.initState();
    _parse();
  }

  @override
  void didUpdateWidget(MessageText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.data != oldWidget.data) {
      _disposeRecognizers();
      _parse();
    }
  }

  void _parse() {
    _nodes = _plainMessage.parseInline(widget.data);
    for (final node in _nodes.whereType<md.Element>()) {
      final href = node.attributes['href'];
      if (messageLinkUri(href) != null) {
        _recognizers[node] = TapGestureRecognizer()
          ..onTap = () => openMessageLink(context, href);
      }
    }
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers.values) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        for (final node in _nodes)
          if (_recognizers[node] case final recognizer?)
            TextSpan(
              text: node.textContent,
              style: const TextStyle(decoration: TextDecoration.underline),
              recognizer: recognizer,
              mouseCursor: SystemMouseCursors.click,
            )
          else
            widget.plainSpan?.call(node.textContent) ??
                TextSpan(text: node.textContent),
      ],
    ),
    style: widget.style,
  );
}
