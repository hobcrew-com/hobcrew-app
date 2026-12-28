import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'package:flutter_localizations/flutter_localizations.dart';

import 'api/hermes_http.dart';
import 'l10n/strings.dart';
import 'state/app_state.dart';
import 'state/network_status.dart';
import 'state/offline_history.dart';
import 'state/pairing.dart';
import 'state/push_notifications.dart';
import 'state/share_inbox.dart';
import 'ui/hobs_screen.dart';
import 'ui/keyboard.dart';
import 'ui/lock_screen.dart';
import 'ui/offline_bar.dart';
import 'ui/login_screen.dart';
import 'ui/pairing_confirmation.dart';
import 'ui/splash_screen.dart';
import 'ui/theme.dart';

void main() {
  // The bundled fonts' license, listed with the packages' in Settings.
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'Geist',
      'Geist Mono',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
    yield LicenseEntryWithLineBreaks(const [
      'Fraunces',
    ], await rootBundle.loadString('assets/fonts/Fraunces-OFL.txt'));
    yield LicenseEntryWithLineBreaks(const [
      'Instrument Sans',
    ], await rootBundle.loadString('assets/fonts/InstrumentSans-OFL.txt'));
  });
  final binding = WidgetsFlutterBinding.ensureInitialized();
  // Verified pairing links open the app on a phone. Android also accepts the
  // browser's package-targeted intent. On Mac, pairing starts inside the app.
  final appLinks =
      defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS
      ? AppLinks().uriLinkStream
      : null;
  Strings.current = Strings.forLocale(
    Strings.resolve(binding.platformDispatcher.locales),
  );
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) {
            late final AppState app;
            app = AppState(
              offlineHistory: OfflineHistory(),
              updatePushRegistration: firebasePushRegistration(
                onInstallation: (fid) => app.setPushInstallation(fid),
                onTap: (data) => app.openPushActivity(data),
              ),
            )..init();
            return app;
          },
        ),
        // Shares from other apps wait here for the Hob list (see HobsScreen).
        ChangeNotifierProvider(create: (_) => ShareInbox()..start()),
        // No internet: a bar asks to turn it on (see OfflineGate). When it
        // comes back, reconnect right away instead of waiting out a backoff.
        ChangeNotifierProvider(
          create: (context) {
            final app = context.read<AppState>();
            return NetworkStatus(
              host: () => Uri.tryParse(app.serverUrl)?.host ?? '',
              onRestored: app.reconnect,
            )..start();
          },
        ),
      ],
      child: HobsApp(pairingLinks: appLinks),
    ),
  );
}

class HobsApp extends StatefulWidget {
  const HobsApp({super.key, this.pairingLinks, this.redeemPairingLink});

  final Stream<Uri>? pairingLinks;
  final Future<PairingCode> Function(MobilePairingLink)? redeemPairingLink;

  @override
  State<HobsApp> createState() => _HobsAppState();
}

class _HobsAppState extends State<HobsApp> with WidgetsBindingObserver {
  final _keyboard = KeyboardNavigationObserver();
  final _navigator = GlobalKey<NavigatorState>();
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  late final AppState _app;
  late AuthPhase _lastPhase;
  bool _resettingRoutes = false;
  StreamSubscription<Uri>? _links;
  MobilePairingLink? _pendingPairing;
  String? _openedPairingToken;
  bool _pairing = false;
  bool _showPairingProgress = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _app = context.read<AppState>();
    _lastPhase = _app.phase;
    _app.addListener(_onAppChanged);
    _links = widget.pairingLinks?.listen((uri) {
      final link = MobilePairingLink.tryParse(
        uri,
        allowAndroidIntent: defaultTargetPlatform == TargetPlatform.android,
      );
      if (link == null || link.token == _openedPairingToken) return;
      _pendingPairing = link;
      _schedulePairing();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _app.removeListener(_onAppChanged);
    unawaited(_links?.cancel());
    super.dispose();
  }

  void _onAppChanged() {
    final phase = _app.phase;
    final leftSession =
        _lastPhase == AuthPhase.signedIn && phase != AuthPhase.signedIn;
    _lastPhase = phase;
    if (leftSession && !_resettingRoutes) {
      // Hide the old routes on the first frame, even when logout is still
      // waiting for the server or a previous route is animating out.
      setState(() => _resettingRoutes = true);
      WidgetsBinding.instance.addPostFrameCallback(_replaceAuthRoutes);
    }
    _schedulePairing();
  }

  void _replaceAuthRoutes(Duration _) {
    if (!mounted) return;
    final navigator = _navigator.currentState;
    if (navigator != null) {
      // Keep the navigator alive so removed dialogs and other routes can
      // resolve their result futures. A biometric unlock never resets it.
      unawaited(
        navigator.pushAndRemoveUntil<void>(
          PageRouteBuilder<void>(
            settings: const RouteSettings(name: Navigator.defaultRouteName),
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
            pageBuilder: (_, _, _) => const _AuthHome(),
          ),
          (_) => false,
        ),
      );
    }
    setState(() => _resettingRoutes = false);
    _schedulePairing();
  }

  void _schedulePairing() {
    if (_pendingPairing == null || _pairing || _resettingRoutes) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_resettingRoutes) _openPairing();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _openPairing() async {
    final link = _pendingPairing;
    final nav = _navigator.currentState;
    final confirmation = PairingConfirmation(_app);
    if (!mounted ||
        link == null ||
        nav == null ||
        _pairing ||
        !confirmation.canContinue) {
      return;
    }
    _pendingPairing = null;
    _pairing = true;
    final previouslyOpenedToken = _openedPairingToken;
    _openedPairingToken = link.token;
    var redeemed = false;
    Timer? progressDelay;
    String? errorMessage;
    try {
      final code =
          await (widget.redeemPairingLink?.call(link) ?? link.redeem());
      redeemed = true;
      if (!mounted || !nav.mounted) return;
      final accepted = await confirmation.confirm(nav.context, code);
      if (!accepted || !mounted || !confirmation.canContinue) return;
      progressDelay = Timer(const Duration(seconds: 1), () {
        if (mounted) setState(() => _showPairingProgress = true);
      });
      await _app.login(
        serverUrl: code.serverUrl,
        username: code.username,
        password: code.password,
        crewName: code.crewName,
        rememberPassword: true,
        retryTransient: true,
      );
      // Existing nested screens belong to the previous account.
      _navigator.currentState?.popUntil((route) => route.isFirst);
    } catch (error) {
      final strings = Strings.current;
      errorMessage = switch (error) {
        _ when !redeemed => strings.mobilePairingUnavailable,
        HermesHttpException(isUnauthorized: true) =>
          strings.errorBadCredentials,
        _ => strings.mobilePairingSignInFailed,
      };
    } finally {
      progressDelay?.cancel();
      if (mounted && _showPairingProgress) {
        setState(() => _showPairingProgress = false);
      }
      if (mounted && confirmation.canContinue && errorMessage != null) {
        _messenger.currentState?.showSnackBar(
          SnackBar(content: Text(errorMessage)),
        );
      }
      // A delivered link can arrive twice, including after a successful login.
      // Only a failed exchange can be retried with the same link.
      if (!redeemed) _openedPairingToken = previouslyOpenedToken;
      _pairing = false;
      if (mounted) _schedulePairing();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final app = context.read<AppState>();
    if (state == AppLifecycleState.hidden) app.onAppHidden();
    if (state == AppLifecycleState.resumed) {
      app.onAppResumed();
      _schedulePairing();
      // Network settings may have changed while the app was away.
      context.read<NetworkStatus>().recheck(quiet: true);
    }
    // On macOS a window behind other apps is "inactive" but still running:
    // the user isn't looking, so it should notify. On phones "inactive" is
    // a brief overlay (control center, app switcher) and doesn't count.
    if (state == AppLifecycleState.inactive &&
        defaultTargetPlatform == TargetPlatform.macOS) {
      app.setAppActive(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final language = context.select<AppState, String?>((s) => s.languageCode);
    final themeMode = context.select<AppState, ThemeMode>((s) => s.themeMode);
    final locked = context.select<AppState, bool>(
      (s) => s.locked && s.phase == AuthPhase.signedIn,
    );
    final resettingRoutes = _resettingRoutes;
    final obscured = locked || resettingRoutes;
    return MaterialApp(
      title: 'HobCrew',
      navigatorKey: _navigator,
      navigatorObservers: [_keyboard],
      scaffoldMessengerKey: _messenger,
      debugShowCheckedModeBanner: false,
      // No explicit locale: follow the device's preferred languages.
      locale: language == null ? null : Locale(language),
      supportedLocales: Strings.supportedLocales,
      localizationsDelegates: const [
        Strings.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      localeListResolutionCallback: (locales, _) => Strings.resolve(locales),
      theme: HobsTheme.lightTheme(),
      darkTheme: HobsTheme.darkTheme(),
      themeMode: themeMode,
      // The lock sits above the navigator, so it also covers pushed routes
      // (an open chat, settings) and they are still there after unlocking.
      builder: (context, child) => OfflineGate(
        child: Stack(
          fit: StackFit.expand,
          children: [
            ExcludeFocus(
              excluding: obscured,
              child: ExcludeSemantics(
                excluding: obscured,
                child: Column(
                  children: [
                    if (_showPairingProgress && !obscured)
                      Material(
                        color: Theme.of(context).colorScheme.surfaceContainer,
                        child: SafeArea(
                          bottom: false,
                          child: Semantics(
                            liveRegion: true,
                            child: ListTile(
                              dense: true,
                              leading: const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              title: Text(Strings.of(context).connecting),
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      child: Offstage(
                        offstage: resettingRoutes,
                        child: KeyboardRegion(child: child!),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (resettingRoutes)
              const SplashScreen()
            else if (locked)
              const LockScreen(),
          ],
        ),
      ),
      home: const _AuthHome(),
    );
  }
}

class _AuthHome extends StatelessWidget {
  const _AuthHome();

  @override
  Widget build(BuildContext context) {
    final phase = context.select<AppState, AuthPhase>((s) => s.phase);
    return KeyboardRegion(
      child: switch (phase) {
        AuthPhase.loading => const SplashScreen(),
        AuthPhase.signedOut => const LoginScreen(),
        AuthPhase.signedIn => const HobsScreen(),
      },
    );
  }
}
