import 'package:flutter/material.dart';

import '../l10n/strings.dart';
import '../state/app_state.dart';
import '../state/pairing.dart';
import 'flow_layout.dart';

/// Keeps consent tied to the account that was active when pairing started.
class PairingConfirmation {
  PairingConfirmation(this._app)
    : _accountId = _app.activeId,
      _phase = _app.phase;

  final AppState _app;
  final String _accountId;
  final AuthPhase _phase;

  bool get canContinue =>
      _app.appActive &&
      _app.activeId == _accountId &&
      _app.phase == _phase &&
      _phase != AuthPhase.loading &&
      (_phase == AuthPhase.signedOut || !_app.locked);

  static final _hiddenNameCharacters = RegExp(
    r'[\u0000-\u001f\u007f-\u009f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]',
  );

  Future<bool> confirm(BuildContext context, PairingCode code) async {
    if (!canContinue) return false;
    final server = Uri.tryParse(code.serverUrl);
    if (server == null ||
        (server.scheme != 'https' && server.scheme != 'http') ||
        server.host.isEmpty) {
      return false;
    }
    final address = Uri(
      scheme: server.scheme,
      host: server.host,
      port: server.hasPort ? server.port : null,
      path: server.path,
    ).toString();
    final crewName = code.crewName
        .replaceAll(_hiddenNameCharacters, ' ')
        .trim();
    var stillCurrent = true;
    void checkAccount() {
      if (!canContinue) stillCurrent = false;
    }

    _app.addListener(checkAccount);
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) {
          final s = Strings.of(context);
          final theme = flowTheme(context);
          return Theme(
            data: theme,
            child: AlertDialog(
              scrollable: true,
              title: Text(s.mobilePairingTitle, style: flowHeadingStyle(theme)),
              content: FlowCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (crewName.isNotEmpty) ...[
                      Text(crewName, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 12),
                    ],
                    Text(s.serverLabel, style: theme.textTheme.labelLarge),
                    const SizedBox(height: 4),
                    Text(address, textDirection: TextDirection.ltr),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(s.cancel),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(s.signIn),
                ),
              ],
            ),
          );
        },
      );
      return accepted == true && stillCurrent && canContinue;
    } finally {
      _app.removeListener(checkAccount);
    }
  }
}
