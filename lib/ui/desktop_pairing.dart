import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/strings.dart';
import '../state/pairing.dart';
import 'theme.dart';

class DesktopPairingButton extends StatelessWidget {
  const DesktopPairingButton({super.key, required this.onPressed});

  static bool get isSupported => defaultTargetPlatform == TargetPlatform.macOS;

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
    onPressed: onPressed,
    icon: const Icon(Icons.laptop_mac),
    label: Text(Strings.of(context).desktopPairingStart),
  );
}

class DesktopPairingDialog extends StatefulWidget {
  const DesktopPairingDialog._();

  static Future<PairingCode?> open(BuildContext context) =>
      showDialog<PairingCode>(
        context: context,
        builder: (_) => const DesktopPairingDialog._(),
      );

  @override
  State<DesktopPairingDialog> createState() => _DesktopPairingDialogState();
}

class _DesktopPairingDialogState extends State<DesktopPairingDialog> {
  final _request = DesktopPairingRequest();
  String Function(Strings)? _status;
  bool _checking = false;

  bool _openingWebsite = false;

  Future<void> _copyAndOpenWebsite() async {
    if (_openingWebsite) return;
    setState(() {
      _openingWebsite = true;
      _status = null;
    });
    var copied = false;
    try {
      await Clipboard.setData(ClipboardData(text: _request.requestCode));
      copied = true;
    } on PlatformException {
      // The code can also be selected and copied manually.
    }
    if (!mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) {
      setState(() => _openingWebsite = false);
      return;
    }
    var opened = false;
    try {
      opened = await launchUrl(
        DesktopPairingRequest.crewsUrl,
        mode: LaunchMode.externalApplication,
      );
    } on PlatformException {
      // The website is also named in the instructions.
    }
    if (!mounted) return;
    setState(() {
      _openingWebsite = false;
      _status = (s) => !copied
          ? s.desktopPairingCopyFailed
          : opened
          ? s.copied
          : s.linkOpenFailed;
    });
  }

  Future<void> _check() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _status = null;
    });
    final PairingCode? result;
    try {
      result = await _request.check();
    } on PairingException {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _status = (s) => s.desktopPairingCheckFailed;
      });
      return;
    }
    if (!mounted) return;
    if (result != null && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, result);
      return;
    }
    setState(() {
      _checking = false;
      _status = (s) => s.desktopPairingPending;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final textTheme = Theme.of(context).textTheme;
    final codeStyle = textTheme.bodyMedium?.copyWith(
      fontFamily: HobsTheme.monoFamily,
    );
    final status = _status?.call(s);
    return AlertDialog(
      scrollable: true,
      title: Text(s.desktopPairingTitle),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                s.desktopPairingPasteTitle,
                style: textTheme.titleSmall,
              ),
            ),
            const SizedBox(height: 4),
            Text(s.desktopPairingInstructions),
            const SizedBox(height: 12),
            SelectableText(
              _request.requestCode,
              textDirection: TextDirection.ltr,
              style: codeStyle,
            ),
            FilledButton.icon(
              onPressed: _openingWebsite || _checking
                  ? null
                  : _copyAndOpenWebsite,
              icon: const Icon(Icons.open_in_new),
              label: Text(s.desktopPairingCopyCode),
            ),
            const Divider(height: 24),
            Semantics(
              header: true,
              child: Text(
                s.desktopPairingVerificationCode,
                style: textTheme.titleSmall,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _request.verificationCode,
              textDirection: TextDirection.ltr,
              style: codeStyle,
            ),
            const SizedBox(height: 6),
            Text(s.desktopPairingCompare),
            if (status != null) ...[
              const SizedBox(height: 12),
              Semantics(liveRegion: true, child: Text(status)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton.tonal(
          onPressed: _checking || _openingWebsite ? null : _check,
          child: Text(_checking ? s.connecting : s.desktopPairingCheck),
        ),
      ],
    );
  }
}
