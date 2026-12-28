import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/strings.dart';
import '../state/app_state.dart';
import '../state/biometrics.dart';
import '../state/notifications.dart';
import 'accounts_ui.dart';
import 'format.dart';
import 'lock_screen.dart';
import 'sheets.dart';
import 'theme.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, this.accountActions});

  final Widget? accountActions;

  /// A side sheet on wide screens, a tall bottom sheet on phones. Every
  /// switch saves at once, so it closes like any sheet.
  static Future<void> open(BuildContext context) => showScreenSheet<void>(
    context,
    kind: SheetKind.side,
    builder: (_) => const SettingsScreen(),
  );

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = Strings.of(context);
    final device = Strings.forLocale(
      Strings.resolve(View.of(context).platformDispatcher.locales),
    );
    if (accountActions case final actions?) {
      return _AccountPage(app: app, device: device, accountActions: actions);
    }
    return Scaffold(
      appBar: AppBar(
        leading: inSheet(context) ? const CloseButton() : null,
        title: Text(s.settings),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          _Group(
            title: s.accounts,
            children: [
              if (app.activeAccount case final active?)
                ListTile(
                  leading: AccountBadge(account: active),
                  title: Text(active.label, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    accountLine(active),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.manage_accounts_outlined),
                title: Text(s.manageAccounts),
                trailing: Text(
                  '${app.accounts.length}',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                onTap: () => AccountsScreen.open(context),
              ),
            ],
          ),
          // Shown while it is on even without a biometric, so it can be
          // turned off after the face or finger was removed.
          if (app.biometricKind != null || app.biometricLock)
            _Group(title: s.security, children: const [_BiometricTile()]),
          _Group(
            title: s.notifications,
            children: _notificationTiles(context, app, s),
          ),
          _Group(
            title: s.language,
            children: _optionTiles(_languageChoices(app, s, device)),
          ),
          _Group(
            title: s.appearance,
            children: _optionTiles(_appearanceChoices(app, s)),
          ),
          _Group(
            title: s.about,
            children: [_About(app: app)],
          ),
        ],
      ),
    );
  }
}

class _AccountPage extends StatelessWidget {
  const _AccountPage({
    required this.app,
    required this.device,
    required this.accountActions,
  });

  final AppState app;
  final Strings device;
  final Widget accountActions;

  @override
  Widget build(BuildContext context) {
    final inherited = Theme.of(context);
    final theme = inherited.copyWith(
      textTheme: inherited.textTheme.apply(fontFamily: 'Instrument Sans'),
      listTileTheme: inherited.listTileTheme.copyWith(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        iconColor: inherited.colorScheme.primary,
      ),
    );
    final s = Strings.of(context);
    return Theme(
      data: theme,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            s.account,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontFamily: 'Fraunces',
              fontSize: 26,
              height: 32 / 26,
              letterSpacing: -0.25,
              fontWeight: FontWeight.w500,
            ),
          ),
          centerTitle: false,
          titleSpacing: 20,
          toolbarHeight: textBarHeight(context, text: 32, rest: 30),
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 28),
                children: [
                  _AccountCard(
                    children: [
                      _AccountIdentity(
                        app: app,
                        accountActions: accountActions,
                      ),
                      ListTile(
                        leading: const Icon(Icons.manage_accounts_outlined),
                        title: Text(s.manageAccounts),
                        trailing: const _DisclosureIcon(),
                        onTap: () => AccountsScreen.open(context),
                      ),
                    ],
                  ),
                  _AccountHeading(s.settings),
                  _AccountCard(
                    children: [
                      ..._notificationTiles(context, app, s),
                      if (app.biometricKind != null || app.biometricLock)
                        const _BiometricTile(),
                      _ChoiceTile(
                        icon: Icons.language_outlined,
                        title: s.language,
                        choices: _languageChoices(app, s, device),
                      ),
                      _ChoiceTile(
                        icon: Icons.brightness_6_outlined,
                        title: s.appearance,
                        choices: _appearanceChoices(app, s),
                      ),
                    ],
                  ),
                  _AccountHeading(s.about),
                  _AccountCard(children: [_About(app: app, accountPage: true)]),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AccountIdentity extends StatelessWidget {
  const _AccountIdentity({required this.app, required this.accountActions});

  final AppState app;
  final Widget accountActions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final account = displayedAccount(app);
    final line = accountLine(account);
    final (color, connection) = accountConnection(context, app.connection);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Row(
        children: [
          Stack(
            children: [
              AccountBadge(account: account, size: 52),
              Positioned(
                right: 0,
                bottom: 0,
                child: ExcludeSemantics(
                  child: AnimatedContainer(
                    key: const ValueKey('connection-dot'),
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 200),
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _accountSurface(theme.colorScheme),
                        width: 2,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (account.label.isNotEmpty)
                  Text(
                    account.label,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                if (line.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    line,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  connection,
                  style: theme.textTheme.labelMedium?.copyWith(color: color),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          accountActions,
        ],
      ),
    );
  }
}

Color _accountSurface(ColorScheme colors) =>
    colors.brightness == Brightness.dark
    ? colors.surfaceContainer
    : colors.surfaceContainerLowest;

List<Widget> _withDividers(List<Widget> children) => [
  for (final (index, child) in children.indexed) ...[
    if (index > 0) const Divider(height: 1, thickness: 1),
    child,
  ],
];

class _AccountCard extends StatelessWidget {
  const _AccountCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: _accountSurface(colors),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: _withDividers(children)),
    );
  }
}

class _AccountHeading extends StatelessWidget {
  const _AccountHeading(
    this.title, {
    this.padding = const EdgeInsets.only(top: 24, bottom: 8),
  });

  final String title;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleLarge
            ?.copyWith(fontFamily: 'Fraunces', fontWeight: FontWeight.w500),
      ),
    ),
  );
}

class _DisclosureIcon extends StatelessWidget {
  const _DisclosureIcon();

  @override
  Widget build(BuildContext context) => Icon(
    Icons.chevron_right,
    size: 20,
    color: Theme.of(context).colorScheme.onSurfaceVariant,
  );
}

List<Widget> _notificationTiles(BuildContext context, AppState app, Strings s) => [
  _NotificationTile(app: app),
  if (app.notificationsEnabled)
    _ChoiceTile(
      icon: Icons.visibility_outlined,
      title: s.notificationPrivacy,
      summary: switch (app.notificationPrivacy) {
        NotificationPrivacy.private => s.privateHint,
        NotificationPrivacy.standard => s.standardHint,
        NotificationPrivacy.detailed => s.detailedSummary,
      },
      choices: [
        for (final (mode, title, hint) in [
          (NotificationPrivacy.private, s.privacyPrivate, s.notifyPrivate),
          (NotificationPrivacy.standard, s.privacyStandard, s.standardHint),
          (
            NotificationPrivacy.detailed,
            s.privacyDetailed,
            '${s.detailedSummary}. ${s.detailedHint}',
          ),
        ])
          (
            title: title,
            subtitle: hint,
            selected: app.notificationPrivacy == mode,
            onTap: () => app.setNotificationPrivacy(mode),
          ),
      ],
    ),
  if (app.notificationsEnabled && app.privacyPending)
    ListTile(
      leading: const Icon(Icons.sync_problem_outlined),
      title: Text(s.privacyPending),
      subtitle: Text(
        s.retry,
        style: TextStyle(color: Theme.of(context).colorScheme.primary),
      ),
      onTap: () => app.setNotificationPrivacy(app.notificationPrivacy),
    ),
];

class _NotificationTile extends StatelessWidget {
  const _NotificationTile({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    return SwitchListTile(
      secondary: const Icon(Icons.notifications_outlined),
      title: Text(s.notificationsSetting),
      subtitle: Text(
        app.notificationsEnabled && app.notificationsBlocked
            ? s.notificationsBlocked
            : s.notificationsHint,
      ),
      value: app.notificationsEnabled,
      onChanged: app.setNotificationsEnabled,
    );
  }
}

typedef _SettingChoice = ({
  String title,
  String? subtitle,
  bool selected,
  VoidCallback onTap,
});

List<_SettingChoice> _languageChoices(
  AppState app,
  Strings s,
  Strings device,
) => [
  (
    title: s.languageSystem,
    subtitle: s.languageSystemNow(device.languageName),
    selected: app.languageCode == null,
    onTap: () => app.setLanguage(null),
  ),
  // Each language uses its own name so it can be found from any locale.
  for (final locale in Strings.supportedLocales)
    (
      title: Strings.forLocale(locale).languageName,
      subtitle: null,
      selected: app.languageCode == locale.languageCode,
      onTap: () => app.setLanguage(locale.languageCode),
    ),
];

List<_SettingChoice> _appearanceChoices(AppState app, Strings s) => [
  for (final (mode, title) in [
    (ThemeMode.system, s.appearanceSystem),
    (ThemeMode.light, s.appearanceLight),
    (ThemeMode.dark, s.appearanceDark),
  ])
    (
      title: title,
      subtitle: null,
      selected: app.themeMode == mode,
      onTap: () => app.setThemeMode(mode),
    ),
];

List<Widget> _optionTiles(
  List<_SettingChoice> choices, {
  VoidCallback? close,
}) => [
  for (final choice in choices)
    _SettingOptionTile(
      title: choice.title,
      subtitle: choice.subtitle,
      selected: choice.selected,
      onTap: () {
        close?.call();
        choice.onTap();
      },
    ),
];

class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.icon,
    required this.title,
    required this.choices,
    this.summary,
  });

  final String? summary;
  final IconData icon;
  final String title;
  final List<_SettingChoice> choices;

  @override
  Widget build(BuildContext context) {
    final current =
        choices.where((choice) => choice.selected).firstOrNull ?? choices.first;
    final theme = Theme.of(context);
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(summary ?? current.title),
      trailing: const _DisclosureIcon(),
      onTap: () => showContentSheet<void>(
        context,
        kind: SheetKind.bottom,
        builder: (context) => Theme(
          data: theme,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              isWideWindow(context) ? 20 : sheetHandleGap,
              20,
              20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _AccountHeading(
                  title,
                  padding: const EdgeInsets.only(bottom: 12),
                ),
                _AccountCard(
                  children: _optionTiles(
                    choices,
                    close: Navigator.of(context).pop,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One part of the settings: a title over a soft card of rows.
class _Group extends StatelessWidget {
  const _Group({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(title),
        Material(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: Column(children: children),
        ),
      ],
    );
  }
}

/// The commit and time a build was made from, set by
/// tool/install_android.sh; empty for a plain `flutter run`.
const _gitSha = String.fromEnvironment('GIT_SHA');
const _buildTime = String.fromEnvironment('BUILD_TIME');

/// Who makes the app, its version, where it is signed in, and the licenses.
class _About extends StatelessWidget {
  const _About({required this.app, this.accountPage = false});

  final AppState app;
  final bool accountPage;

  static Future<void> _openTechnologyLink(
    BuildContext context,
    String path,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = Strings.of(context).linkOpenFailed;
    try {
      final opened = await launchUrl(
        Uri.https('github.com', '/NousResearch/hermes-agent$path'),
        mode: LaunchMode.externalApplication,
      );
      if (opened) return;
    } catch (_) {}
    if (messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    }
  }

  /// "a1b2c3d · 21. 11. 18:47", or null when the build carries neither.
  static String? _buildLine() {
    final when = DateTime.tryParse(_buildTime);
    final parts = [
      if (_gitSha.isNotEmpty) _gitSha,
      if (when != null) dayTime(when),
    ];
    return parts.isEmpty ? null : parts.join('  ·  ');
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final host = Uri.tryParse(app.serverUrl)?.host ?? '';
    return FutureBuilder<PackageInfo>(
      future: PackageInfo.fromPlatform(),
      builder: (context, snap) {
        final info = snap.data;
        final version = info == null
            ? ''
            : info.buildNumber.isEmpty
            ? info.version
            : '${info.version} (${info.buildNumber})';
        final rows = [
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text(s.appVersion),
            subtitle: _buildLine() == null ? null : Text(_buildLine()!),
            trailing: Text(version),
          ),
          if (!accountPage && host.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.dns_outlined),
              title: Text(s.serverLabel),
              subtitle: Text(host),
            ),
          if (!accountPage && app.username.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text(s.signedInAs),
              subtitle: Text(app.username),
            ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(s.licenses),
            subtitle: Text(s.licensesHint),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'HobCrew',
              applicationVersion: version,
              applicationLegalese: s.hermesAttribution,
            ),
          ),
          ListTile(
            leading: const Icon(Icons.code_outlined),
            title: Text(s.technologies),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.hermesAttribution),
                Wrap(
                  children: [
                    TextButton(
                      onPressed: () => _openTechnologyLink(context, ''),
                      child: Text(s.hermesProjectLink),
                    ),
                    TextButton(
                      onPressed: () =>
                          _openTechnologyLink(context, '/blob/main/LICENSE'),
                      child: Text(s.hermesLicenseLink),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ];
        return Column(children: accountPage ? _withDividers(rows) : rows);
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
      child: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _BiometricTile extends StatefulWidget {
  const _BiometricTile();

  @override
  State<_BiometricTile> createState() => _BiometricTileState();
}

class _BiometricTileState extends State<_BiometricTile> {
  bool _busy = false;

  Future<void> _toggle(bool value) async {
    final app = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await app.setBiometricLock(value);
    } on BiometricException catch (e) {
      final message = describeBiometricFailure(e);
      if (message != null) {
        messenger.showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = Strings.of(context);
    final kind = app.biometricKind;
    return SwitchListTile(
      secondary: Icon(biometricIcon(kind)),
      title: Text(s.biometricSetting(kind ?? BiometricKind.generic)),
      subtitle: Text(s.biometricSettingHint),
      value: app.biometricLock,
      // Turning it on needs a working biometric; turning it off never does.
      onChanged: _busy || (kind == null && !app.biometricLock) ? null : _toggle,
    );
  }
}

class _SettingOptionTile extends StatelessWidget {
  const _SettingOptionTile({
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListTile(
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      selected: selected,
      trailing: selected ? Icon(Icons.check, color: cs.primary) : null,
      onTap: onTap,
    );
  }
}
