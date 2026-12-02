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
  Widget build(BuildContext context) => OutlinedButton.icon(
    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
    onPressed: onPressed,
    icon: const Icon(Icons.laptop_mac),
    label: Text(Strings.of(context).desktopPairingTitle),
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

  Future<void> _copyCode() async {
    try {
      await Clipboard.setData(ClipboardData(text: _request.requestCode));
      if (mounted) setState(() => _status = (s) => s.copied);
    } on PlatformException {
      if (mounted) setState(() => _status = (s) => s.desktopPairingCopyFailed);
    }
  }

  Future<void> _openWebsite() async {
    try {
      if (await launchUrl(
        DesktopPairingRequest.crewsUrl,
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } on PlatformException {
      // The visitor can still open the site in their browser.
    }
    if (mounted) setState(() => _status = (s) => s.linkOpenFailed);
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
            Text(s.desktopPairingInstructions),
            const SizedBox(height: 16),
            SelectableText(
              _request.requestCode,
              textDirection: TextDirection.ltr,
              style: codeStyle,
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: _copyCode,
                  icon: const Icon(Icons.content_copy),
                  label: Text(s.desktopPairingCopyCode),
                ),
                TextButton.icon(
                  onPressed: _openWebsite,
                  icon: const Icon(Icons.open_in_new),
                  label: Text(s.desktopPairingOpenWebsite),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(s.desktopPairingVerificationCode),
            SelectableText(
              _request.verificationCode,
              textDirection: TextDirection.ltr,
              style: codeStyle,
            ),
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
        FilledButton(
          onPressed: _checking ? null : _check,
          child: Text(_checking ? s.connecting : s.desktopPairingCheck),
        ),
      ],
    );
  }
}
