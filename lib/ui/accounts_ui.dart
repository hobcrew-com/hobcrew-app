import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/hermes_rpc.dart' show ConnectionStatus;
import '../api/server_address.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import '../state/credentials_store.dart';
import '../state/pairing.dart';
import 'desktop_pairing.dart';
import 'flow_layout.dart';
import 'pair_scan_screen.dart';
import 'pairing_confirmation.dart';
import 'sheets.dart';
import 'theme.dart';

Color accountColor(String hex) {
  final v = int.tryParse(hex.replaceFirst('#', ''), radix: 16);
  return Color((v ?? 0x1D9E75) | 0xFF000000);
}

/// "dan · hermes.example.com": who and where, under the account's name.
String accountLine(ServerAccount a) =>
    a.username.isEmpty ? a.host : '${a.username} · ${a.host}';

ServerAccount displayedAccount(AppState app) =>
    app.activeAccount ??
    ServerAccount(
      id: app.activeId,
      name: '',
      color: accountColors.first,
      serverUrl: app.serverUrl,
      username: app.username,
    );

(Color, String) accountConnection(
  BuildContext context,
  ConnectionStatus status,
) {
  final s = Strings.of(context);
  final colors = HobsColors.of(context);
  return switch (status) {
    ConnectionStatus.connected => (colors.working, s.connected),
    ConnectionStatus.connecting => (colors.attention, s.connecting),
    ConnectionStatus.disconnected => (
      Theme.of(context).colorScheme.error,
      s.disconnected,
    ),
  };
}

/// Checks a server address typed into a form; null when it is fine.
String? validateServerUrl(String? value, Strings s) {
  final text = (value ?? '').trim();
  if (text.isEmpty) return s.fieldRequired;
  try {
    parseServerAddress(text);
  } on ServerAddressProblem catch (problem) {
    return switch (problem) {
      ServerAddressProblem.invalid => s.serverInvalid,
      ServerAddressProblem.insecure => s.serverRequiresHttps,
    };
  }
  return null;
}

/// An account's mark: its color with the first letter of its name.
class AccountBadge extends StatelessWidget {
  const AccountBadge({super.key, required this.account, this.size = 36});

  final ServerAccount account;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = accountColor(account.color);
    final label = account.label;
    final ink = ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : const Color(0xFF14201A);
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        child: label.isEmpty
            ? Icon(Icons.dns_outlined, size: size * 0.5, color: ink)
            : Text(
                label.characters.first.toUpperCase(),
                style: TextStyle(
                  color: ink,
                  fontSize: size * 0.42,
                  fontWeight: FontWeight.w700,
                  height: 1,
                ),
              ),
      ),
    );
  }
}

/// Flat filled fields, like the login form.
InputDecoration accountField(
  BuildContext context,
  String label,
  IconData icon, {
  Widget? suffix,
  String? hint,
  String? helper,
}) {
  final cs = Theme.of(context).colorScheme;
  final flat = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide.none,
  );
  return InputDecoration(
    labelText: label,
    hintText: hint,
    helperText: helper,
    helperMaxLines: 2,
    prefixIcon: Icon(icon, color: cs.onSurfaceVariant),
    suffixIcon: suffix,
    filled: true,
    fillColor: cs.surfaceContainerHigh,
    border: flat,
    enabledBorder: flat,
    focusedBorder: flat.copyWith(
      borderSide: BorderSide(color: cs.primary, width: 1.5),
    ),
    errorBorder: flat.copyWith(borderSide: BorderSide(color: cs.error)),
    focusedErrorBorder: flat.copyWith(
      borderSide: BorderSide(color: cs.error, width: 1.5),
    ),
  );
}

/// The colors an account can take, as a row of round swatches.
class AccountColorPicker extends StatelessWidget {
  const AccountColorPicker({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final cs = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final (i, hex) in accountColors.indexed)
          Semantics(
            label: s.accountColorName(i),
            selected: hex == value,
            inMutuallyExclusiveGroup: true,
            button: true,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => onChanged(hex),
              child: Padding(
                // 48 points to tap, the swatch itself smaller.
                padding: const EdgeInsets.all(6),
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: accountColor(hex),
                    shape: BoxShape.circle,
                    border: hex == value
                        ? Border.all(color: cs.onSurface, width: 2.5)
                        : null,
                  ),
                  child: hex == value
                      ? const Icon(Icons.check, size: 18, color: Colors.white)
                      : null,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The error under a form, read out when it appears.
class FormErrorBox extends StatelessWidget {
  const FormErrorBox(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cs.errorContainer,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.error_outline, size: 20, color: cs.onErrorContainer),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: TextStyle(color: cs.onErrorContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A password field with a show/hide eye.
class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    required this.label,
    this.helper,
    this.validator,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final String? helper;
  final FormFieldValidator<String>? validator;
  final ValueChanged<String>? onSubmitted;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _show = false;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    return TextFormField(
      controller: widget.controller,
      decoration: accountField(
        context,
        widget.label,
        Icons.lock_outline,
        helper: widget.helper,
        suffix: IconButton(
          icon: Icon(
            _show ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          ),
          tooltip: _show ? s.hidePassword : s.showPassword,
          onPressed: () => setState(() => _show = !_show),
        ),
      ),
      obscureText: !_show,
      autofillHints: const [AutofillHints.password],
      onFieldSubmitted: widget.onSubmitted,
      validator: widget.validator,
    );
  }
}

/// Adds a Hermes server under a name and color, signs in to it and
/// switches there. Nothing is saved until the sign-in works.
class AddServerScreen extends StatefulWidget {
  const AddServerScreen({super.key, this.scanPairingCode});

  /// Reads a server's pairing QR code; null when the user backs out. The
  /// camera scanner unless a test supplies its own.
  final Future<PairingCode?> Function(BuildContext context)? scanPairingCode;

  /// A full-screen sheet on phones, a large dialog on wide windows. True
  /// when the new account signed in.
  static Future<bool?> open(BuildContext context) => showScreenSheet<bool>(
    context,
    kind: SheetKind.fullscreen,
    guarded: true,
    builder: (_) => const AddServerScreen(),
  );

  @override
  State<AddServerScreen> createState() => _AddServerScreenState();
}

class _AddServerScreenState extends State<AddServerScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _server = TextEditingController(text: 'https://');
  final _user = TextEditingController();
  final _pass = TextEditingController();
  late String _color = context.read<AppState>().nextAccountColor();
  bool _remember = true;
  bool _busy = false;
  String? Function()? _error;

  /// Where a camera can read the server's pairing code, the server is
  /// scanned or typed in; the address fields open for the second, or filled
  /// by the scan.
  late bool _choosing = _canScan || DesktopPairingButton.isSupported;

  bool get _canScan => widget.scanPairingCode != null || PairScanScreen.canScan;

  bool get _dirty =>
      _name.text.isNotEmpty ||
      _user.text.isNotEmpty ||
      _pass.text.isNotEmpty ||
      _server.text.trim() != 'https://';

  @override
  void dispose() {
    _name.dispose();
    _server.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _submit({
    String crewName = '',
    bool retryTransient = false,
  }) async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final app = context.read<AppState>();
    final nav = Navigator.of(context);
    try {
      await app.addAccount(
        name: _name.text.trim(),
        color: _color,
        serverUrl: _server.text.trim(),
        username: _user.text.trim(),
        password: _pass.text,
        crewName: crewName,
        rememberPassword: _remember,
        retryTransient: retryTransient,
      );
      if (mounted) nav.pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = () => AppState.describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scan() => _pair(widget.scanPairingCode ?? PairScanScreen.open);

  Future<void> _pair(
    Future<PairingCode?> Function(BuildContext) resolve,
  ) async {
    final confirmation = PairingConfirmation(context.read<AppState>());
    final code = await resolve(context);
    if (code == null || !mounted) return;
    if (!await confirmation.confirm(context, code) || !mounted) return;
    // The filled form, so a refused sign-in says why next to what the code
    // carried.
    setState(() {
      _choosing = false;
      _error = null;
      _server.text = code.serverUrl;
      _user.text = code.username;
      _pass.text = code.password;
    });
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !confirmation.canContinue) return;
    await _submit(
      crewName: code.crewName,
      retryTransient: code.fromHobCrewLink,
    );
  }

  Future<void> _askDiscard() async {
    final s = Strings.of(context);
    final nav = Navigator.of(context);
    final ok = await showConfirmSheet(
      context,
      title: s.discardChangesTitle,
      confirmLabel: s.discardChanges,
      cancelLabel: s.keepEditing,
      destructive: true,
    );
    if (ok && mounted) nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final theme = flowTheme(context);
    final error = _error?.call();
    final preview = ServerAccount(
      id: '',
      name: _name.text,
      color: _color,
      serverUrl: _server.text.trim(),
      username: _user.text.trim(),
    );
    final connectionCard = FlowCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_choosing) ...[
            if (DesktopPairingButton.isSupported)
              DesktopPairingButton(
                onPressed: _busy
                    ? null
                    : () => _pair(DesktopPairingDialog.open),
              )
            else
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                onPressed: _busy ? null : _scan,
                icon: const Icon(Icons.qr_code_scanner),
                label: Text(s.scanQr),
              ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _choosing = false;
                      _error = null;
                    }),
              icon: const Icon(Icons.keyboard_outlined),
              label: Text(
                DesktopPairingButton.isSupported
                    ? s.signInWithPassword
                    : s.enterManually,
              ),
            ),
            if (error != null) ...[
              const SizedBox(height: 12),
              FormErrorBox(error),
            ],
          ] else ...[
            if (DesktopPairingButton.isSupported)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _choosing = true;
                          _error = null;
                        }),
                  icon: const Icon(Icons.arrow_back),
                  label: Text(s.back),
                ),
              ),
            TextFormField(
              controller: _server,
              decoration: accountField(
                context,
                s.serverLabel,
                Icons.dns_outlined,
              ),
              keyboardType: TextInputType.url,
              autocorrect: false,
              validator: (v) => validateServerUrl(v, s),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _user,
              decoration: accountField(
                context,
                s.usernameLabel,
                Icons.person_outline,
              ),
              autocorrect: false,
              autofillHints: const [AutofillHints.username],
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? s.fieldRequired : null,
            ),
            const SizedBox(height: 12),
            PasswordField(
              controller: _pass,
              label: s.passwordLabel,
              onSubmitted: (_) => _submit(),
              validator: (v) => (v ?? '').isEmpty ? s.fieldRequired : null,
            ),
            const SizedBox(height: 4),
            CheckboxListTile(
              value: _remember,
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _remember = v ?? true),
              title: Text(s.rememberPassword),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
            if (error != null) ...[
              const SizedBox(height: 12),
              FormErrorBox(error),
            ],
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: _busy ? null : _submit,
              child: _busy
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(s.signInAndSwitch),
            ),
            // Typing after all: the scan stays one tap away.
            if (_canScan) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: _busy ? null : _scan,
                icon: const Icon(Icons.qr_code_scanner),
                label: Text(s.scanQr),
              ),
            ],
          ],
        ],
      ),
    );
    return PopScope(
      canPop: !_dirty && !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) _askDiscard();
      },
      child: Theme(
        data: theme,
        child: Scaffold(
          appBar: flowAppBar(
            context,
            s.addServer,
            leading: inSheet(context) ? const CloseButton() : null,
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Form(
                key: _form,
                onChanged: () => setState(() {}),
                child: AutofillGroup(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    children: [
                      if (_choosing) ...[
                        connectionCard,
                        const SizedBox(height: 12),
                      ],
                      if (!_choosing || !DesktopPairingButton.isSupported) ...[
                        FlowCard(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Center(
                                child: AccountBadge(account: preview, size: 52),
                              ),
                              if (preview.label.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Text(
                                  preview.label,
                                  textAlign: TextAlign.center,
                                  style: flowHeadingStyle(theme),
                                ),
                              ],
                              const SizedBox(height: 16),
                              TextFormField(
                                controller: _name,
                                decoration: accountField(
                                  context,
                                  s.accountName,
                                  Icons.label_outline,
                                  hint: s.accountNameHint,
                                ),
                                textCapitalization:
                                    TextCapitalization.sentences,
                              ),
                              const SizedBox(height: 16),
                              Text(
                                s.accountColor,
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 4),
                              AccountColorPicker(
                                value: _color,
                                onChanged: (c) => setState(() => _color = c),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (!_choosing) ...[
                        const SizedBox(height: 12),
                        connectionCard,
                      ],
                      const SizedBox(height: 10),
                      Text(
                        s.addServerHint,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Settings > Accounts: every saved server, in the user's order, to rename,
/// recolor, give a new password or remove.
class AccountsScreen extends StatelessWidget {
  const AccountsScreen({super.key});

  static Future<void> open(BuildContext context) => showScreenSheet<void>(
    context,
    kind: SheetKind.side,
    builder: (_) => const AccountsScreen(),
  );

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = Strings.of(context);
    final theme = flowTheme(context);
    final cs = theme.colorScheme;
    final accounts = app.accounts;
    return Theme(
      data: theme,
      child: Scaffold(
        appBar: flowAppBar(
          context,
          s.accounts,
          leading: inSheet(context) ? const CloseButton() : null,
        ),
        bottomNavigationBar: FlowFooter(
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: () => AddServerScreen.open(context),
            icon: const Icon(Icons.add),
            label: Text(s.addServer),
          ),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ReorderableListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              buildDefaultDragHandles: false,
              header: Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
                child: Text(
                  s.accountsHint,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              itemCount: accounts.length,
              onReorderItem: app.reorderAccounts,
              itemBuilder: (context, i) {
                final a = accounts[i];
                final active = a.id == app.activeId;
                return Padding(
                  key: ValueKey('account-${a.id}'),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: FlowCard(
                    child: ListTile(
                      contentPadding: const EdgeInsetsDirectional.fromSTEB(
                        14,
                        8,
                        4,
                        8,
                      ),
                      leading: AccountBadge(account: a),
                      title: Text(a.label, overflow: TextOverflow.ellipsis),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            accountLine(a),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (active)
                            Text(
                              s.accountActive,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: cs.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                      onTap: () => EditAccountScreen.open(context, a.id),
                      trailing: accounts.length > 1
                          ? ReorderableDragStartListener(
                              index: i,
                              child: Tooltip(
                                message: s.dragToReorder,
                                child: const SizedBox.square(
                                  dimension: 48,
                                  child: Icon(Icons.drag_handle),
                                ),
                              ),
                            )
                          : const Padding(
                              padding: EdgeInsetsDirectional.only(end: 10),
                              child: Icon(Icons.chevron_right),
                            ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// One account's name, color and password, and the way to remove it.
class EditAccountScreen extends StatefulWidget {
  const EditAccountScreen({super.key, required this.id});

  final String id;

  static Future<void> open(BuildContext context, String id) =>
      showScreenSheet<void>(
        context,
        kind: SheetKind.side,
        builder: (_) => EditAccountScreen(id: id),
      );

  @override
  State<EditAccountScreen> createState() => _EditAccountScreenState();
}

class _EditAccountScreenState extends State<EditAccountScreen> {
  final _form = GlobalKey<FormState>();
  late final ServerAccount _initial = context.read<AppState>().accountById(
    widget.id,
  )!;
  late final _name = TextEditingController(text: _initial.name);
  final _pass = TextEditingController();
  late String _color = _initial.color;
  bool _busy = false;
  String? Function()? _error;

  @override
  void dispose() {
    _name.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final app = context.read<AppState>();
    final s = Strings.of(context);
    final nav = Navigator.of(context);
    final root = Navigator.of(context, rootNavigator: true).context;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_pass.text.isNotEmpty) {
        await app.setAccountPassword(widget.id, _pass.text);
      }
      await app.updateAccount(
        widget.id,
        name: _name.text.trim(),
        color: _color,
      );
      if (!mounted) return;
      nav.pop();
      if (root.mounted) showToast(root, s.accountSaved);
    } catch (e) {
      if (mounted) setState(() => _error = () => AppState.describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    final app = context.read<AppState>();
    final s = Strings.of(context);
    final nav = Navigator.of(context);
    final account = app.accountById(widget.id);
    if (account == null) return;
    final ok = await showConfirmSheet(
      context,
      title: s.removeAccountTitle(account.label),
      message: s.removeAccountBody,
      confirmLabel: s.remove,
      cancelLabel: s.cancel,
      destructive: true,
      icon: Icons.delete_outline,
    );
    if (!ok || !mounted) return;
    final wasActive = account.id == app.activeId;
    // The active account leaves the screen under the sheets: close them all.
    if (wasActive) {
      nav.popUntil((r) => r.isFirst);
    } else {
      nav.pop();
    }
    await app.removeAccount(account.id);
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final theme = flowTheme(context);
    final account = context.select<AppState, ServerAccount?>(
      (a) => a.accountById(widget.id),
    );
    if (account == null) return const SizedBox.shrink();
    final error = _error?.call();
    final preview = account.copyWith(name: _name.text, color: _color);
    return Theme(
      data: theme,
      child: Scaffold(
        appBar: flowAppBar(
          context,
          s.editAccount,
          leading: inSheet(context) ? const CloseButton() : null,
        ),
        bottomNavigationBar: FlowFooter(
          child: FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: _busy ? null : _save,
            child: _busy
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(s.save),
          ),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 550),
            child: Form(
              key: _form,
              onChanged: () => setState(() {}),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  FlowCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(child: AccountBadge(account: preview, size: 64)),
                        const SizedBox(height: 8),
                        Text(
                          preview.label,
                          textAlign: TextAlign.center,
                          style: flowHeadingStyle(theme),
                        ),
                        Text(
                          accountLine(account),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  FlowCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextFormField(
                          controller: _name,
                          decoration: accountField(
                            context,
                            s.accountName,
                            Icons.label_outline,
                            hint: account.host,
                          ),
                          textCapitalization: TextCapitalization.sentences,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          s.accountColor,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 4),
                        AccountColorPicker(
                          value: _color,
                          onChanged: (c) => setState(() => _color = c),
                        ),
                        const SizedBox(height: 16),
                        PasswordField(
                          controller: _pass,
                          label: s.newPassword,
                          helper: s.newPasswordHint,
                          onSubmitted: (_) => _save(),
                        ),
                        if (error != null) ...[
                          const SizedBox(height: 12),
                          FormErrorBox(error),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 32),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      foregroundColor: theme.colorScheme.error,
                      side: BorderSide(color: theme.colorScheme.error),
                    ),
                    onPressed: _busy ? null : _remove,
                    icon: const Icon(Icons.delete_outline),
                    label: Text(s.removeAccount),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
