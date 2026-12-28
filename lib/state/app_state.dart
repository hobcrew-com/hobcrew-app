import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/crew_push.dart';
import '../api/group_models.dart';
import '../api/hermes_http.dart';
import '../api/hermes_rpc.dart';
import '../api/marketplace_hobs.dart';
import '../api/models.dart';
import '../api/server_address.dart';
import '../api/team_catalog.dart';
import '../demo/demo_hermes.dart';
import '../l10n/strings.dart';
import 'biometrics.dart';
import 'read_sync.dart';
import 'chat_controller.dart';
import 'composer_draft.dart';
import 'credentials_store.dart';
import 'group_chat_controller.dart';
import 'hob_names.dart';
import 'hob_voice.dart';
import 'notifications.dart';
import 'offline_history.dart';

enum AuthPhase { loading, signedOut, signedIn }

typedef _UnreadVersion = ({
  String session,
  String tip,
  int activity,
  int messages,
  int seen,
});

/// One decision, not one conversation. Several questions from the same
/// Hob must still take the user to the overview.
class AttentionRequest {
  AttentionRequest.forHob(
    Hob source,
    this.detail, {
    this.isQuestion = false,
    this.restored = false,
    this.deadline,
  }) : hob = source,
       room = null;

  AttentionRequest.forGroup(GroupRoom source, this.detail)
    : hob = null,
      room = source,
      restored = false,
      deadline = null,
      isQuestion = false;

  final Hob? hob;
  final GroupRoom? room;
  final String detail;
  final bool isQuestion;
  final bool restored;
  final DateTime? deadline;
}

/// One collapsible folder of the hob list.
class HobSection {
  HobSection({required this.key, required this.title, required this.hobs});

  /// `section:<id>` or [unassignedKey].
  final String key;
  final String title;
  final List<Hob> hobs;

  static const unassignedKey = 'section:unassigned';

  /// The group chats' own folder.
  static const groupsKey = 'section:groups';
}

/// App-wide state: login, the hob roster (Hermes profiles with their Bot Chat
/// summaries), local unread/collapse bookkeeping, and one live
/// [ChatController] per hob that survives navigating away from the chat.
class AppState extends ChangeNotifier {
  AppState({
    CredentialsStore? store,
    Biometrics? biometrics,
    Notifier? notifier,
    BackgroundTime? backgroundTime,
    this._updatePushRegistration,
    this._updateCrewPush = updateCrewPushDevice,
    this._offlineHistory,
  }) : _store = store ?? CredentialsStore(),
       _biometrics = biometrics ?? Biometrics(),
       _notifier = notifier ?? LocalNotifier(),
       _backgroundTime = backgroundTime ?? BackgroundTime();

  final CredentialsStore _store;
  final Biometrics _biometrics;
  final Notifier _notifier;
  final BackgroundTime _backgroundTime;
  final Future<void> Function(bool enabled)? _updatePushRegistration;
  Future<void> _pushRegistration = Future.value();
  bool? _pushRegistered;
  String? _pushFid;
  Future<void> _crewPushWork = Future.value();
  (String, String)? _pendingPush;
  (HermesHttp, String, String, DateTime)? _crewPushSubscription;
  final CrewPushUpdate _updateCrewPush;
  final OfflineHistory? _offlineHistory;

  String? get _historyAccount {
    final account = activeAccount;
    return account == null || DemoHermes.isDemo(account.serverUrl)
        ? null
        : account.id;
  }

  StreamSubscription<String>? _tapSub;

  /// The user wants notifications (Settings). On by default; the system
  /// permission is asked for when the first prompt is sent.
  bool notificationsEnabled = true;
  NotificationPrivacy notificationPrivacy = NotificationPrivacy.standard;
  bool privacyPending = false;
  static const _privacyKey = 'notification_privacy';

  Future<void> setNotificationPrivacy(NotificationPrivacy value) async {
    if (value.index < notificationPrivacy.index) unawaited(_notifier.clearAll());
    notificationPrivacy = value;
    notifyListeners();
    _refreshCrewPush();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_privacyKey, value.name);
  }

  /// The system refuses notifications (denied, or turned off for the app).
  bool notificationsBlocked = false;
  bool _permissionAsked = false;

  static const _notificationsKey = 'notifications';
  static const _notificationsAskedKey = 'notifications_asked';

  /// The app is on screen and focused. Notifications for the chat the user
  /// is looking at are pointless; everything else notifies.
  bool appActive = true;

  /// A hob whose notification the user tapped; [takePendingChat] hands it to
  /// the hob list once the app is unlocked and the hob is known.
  String? pendingChat;

  /// A group chat (room id) whose notification the user tapped;
  /// [takePendingGroup] hands it over like [pendingChat].
  String? pendingGroup;

  bool get hasPendingChat =>
      pendingChat != null || pendingGroup != null || _pendingPush != null;

  /// The biometric this device offers right now; null when there is none.
  BiometricKind? biometricKind;

  /// The user wants Face ID / Touch ID / fingerprint before the app opens.
  bool biometricLock = false;

  /// Signed in, but hidden behind the lock screen until the user verifies.
  bool locked = false;

  /// Coming back after at least this long in the background locks again.
  Duration relockAfter = const Duration(minutes: 1);

  DateTime? _hiddenAt;

  /// The system prompt can push the app to the background (Android's PIN
  /// screen), which must not count as leaving the app.
  bool _authenticating = false;

  AuthPhase phase = AuthPhase.loading;
  String serverUrl = '';
  String username = '';

  /// The saved Hermes servers, in the user's order. Only [activeId] is
  /// connected (and notifies); the others wait with their session cookies.
  List<ServerAccount> accounts = [];
  String activeId = '';

  ServerAccount? get activeAccount => accountById(activeId);

  ServerAccount? accountById(String id) {
    for (final a in accounts) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// A switch is in progress; further taps wait for it.
  bool _switching = false;

  /// Remembered password (secure storage); null when not kept.
  String? _password;

  /// Why the user landed on the login screen without asking to (e.g. the
  /// remembered password was rejected). Shown by the login form.
  String? get authError => _authError?.call();

  /// Errors are kept as builders, not text, so a language switch re-words
  /// them.
  String Function()? _authError;

  String? get savedPassword => _password;

  /// Language picked in settings ("cs", "en"); null follows the device.
  String? languageCode;

  static const _languageKey = 'language';

  static const _themeModeKey = 'themeMode';
  ThemeMode _themeMode = ThemeMode.system;
  ThemeMode get themeMode => _themeMode;

  HermesHttp? _http;
  HermesRpc? _rpc;
  StreamSubscription<ConnectionStatus>? _statusSub;
  Timer? _rosterTimer;

  List<Hob> hobs = [];

  /// Hobs the roster hides. They still belong to folders, so a folder rename
  /// has to reach them too.
  List<Hob> _hiddenHobs = [];
  bool loadingHobs = false;

  /// Why the Hob list could not load, in the current language.
  String? get hobsError => _hobsError?.call();
  String Function()? _hobsError;
  final Map<String, ChatController> _chats = {};
  final Map<String, ComposerDraft> _drafts = {};

  /// Group chats of the default profile's gateway (`groups.list`).
  List<GroupRoom> groups = [];

  /// The gateway offers group chats (`groups.capabilities`); null until known.
  bool? groupsSupported;

  /// Profiles the gateway can seat in a group; null when it does not say.
  Set<String>? seatableProfiles;
  final Map<String, GroupChatController> _groupChats = {};
  Map<String, int> _groupSeen = {}; // room id -> last seen log seq
  final _groupUnreadCounts =
      <String, ({int seen, int latest, int? epoch, int count})>{};
  HermesRpc? _groupUnreadRequest;
  StreamSubscription<GatewayEvent>? _groupEvents;
  Timer? _groupsDebounce;
  String? openGroup;

  /// Notifications: the newest log seq of each room already looked at
  /// (alerted or not), so a replay never notifies twice. Seeded with what is
  /// there when a room is first seen in this run.
  final Map<String, int> _groupCursor = {};

  /// Notifications: the room's pending actions already alerted.
  final Map<String, Set<String>> _groupActionsAlerted = {};

  /// Rooms `groups.changed` named since the last look.
  final Set<String> _changedRooms = {};
  bool _peekingGroups = false;

  /// Watchers (re)attach one after another, so many Hobs never mean a burst
  /// of `session.resume` calls.
  _SerialQueue _watchQueue = _SerialQueue();

  // Local, per-device bookkeeping (like the dashboard's own storage).
  Map<String, int> _seen = {}; // hob name -> last seen activity (ms)
  final _unreadCounts = <String, ({_UnreadVersion version, int count})>{};
  HermesHttp? _unreadCountsRequest;
  Set<String> collapsed = {};

  /// Folder keys in the order the user dragged them into. Kept per device,
  /// like the dashboard keeps its own. Folders missing here go last, by name.
  List<String> sectionOrder = [];
  String query = '';
  String? openHob;

  static const _rosterEvery = Duration(seconds: 20);

  HermesRpc? get rpc => _rpc;

  /// Cookie-authenticated REST client (uploads, image thumbnails).
  HermesHttp? get http => _http;
  ConnectionStatus get connection =>
      _rpc?.status ?? ConnectionStatus.disconnected;

  Future<void> init() async {
    await _loadLanguage();
    await _loadThemeMode();
    await _initNotifications();
    biometricLock = await _store.biometricLock();
    biometricKind = await _biometrics.available();
    locked = biometricLock;
    accounts = await _store.accounts();
    var id = await _store.savedActiveId();
    if (accountById(id) == null && accounts.isNotEmpty) id = accounts.first.id;
    activeId = _store.activeId = id;
    await _openActive();
  }

  /// Loads the active account and gets it signed in if it can: its session
  /// cookies, else its remembered password. [chosen] is a sign-in the user
  /// asked for (picked the account), which overrides an earlier sign-out.
  Future<void> _openActive({bool chosen = false}) async {
    final account = activeAccount;
    serverUrl = account?.serverUrl ?? '';
    username = account?.username ?? '';
    if (!await _loadSavedPassword()) {
      phase = AuthPhase.signedOut;
      notifyListeners();
      return;
    }
    await _loadLocal();
    final cookies = await _store.cookies();
    if (cookies.isEmpty || serverUrl.isEmpty) {
      if ((chosen || await _store.autoLogin()) && await _silentLogin()) return;
      phase = AuthPhase.signedOut;
      notifyListeners();
      return;
    }
    _setupClients(await _newHttp(serverUrl, cookies));
    final http = _http!;
    try {
      final check = http.getJson('/api/auth/me');
      if (_historyAccount != null && _offlineHistory != null) {
        await check.timeout(const Duration(seconds: 4));
      } else {
        await check;
      }
      if (_disposed || !identical(http, _http)) return;
      _enterSignedIn();
    } catch (e) {
      if (_disposed || !identical(http, _http)) return;
      if (e is HermesHttpException &&
          (e.isUnauthorized || e.statusCode == 403)) {
        await _teardown(clearCookies: true);
        if (await _silentLogin()) return;
        phase = AuthPhase.signedOut;
      } else {
        // Use the saved session only if the server couldn't be reached.
        if (e is SocketException ||
            e is TimeoutException ||
            (e is HermesHttpException && e.statusCode >= 500)) {
          await _restoreOfflineLists();
        }
        if (_disposed || !identical(http, _http)) return;
        _enterSignedIn();
        _hobsError = () => describeError(e);
      }
      notifyListeners();
    }
  }

  Future<void> _restoreOfflineLists() async {
    final account = _historyAccount;
    final history = _offlineHistory;
    final http = _http;
    if (account == null || history == null) return;
    final results = await Future.wait([
      history.hobs(account),
      history.rooms(account),
    ]);
    if (_disposed || !identical(http, _http) || _historyAccount != account) {
      return;
    }
    final hobs = results[0].cast<Hob>();
    this.hobs = hobs.where((hob) => !hob.hidden).toList();
    _hiddenHobs = hobs.where((hob) => hob.hidden).toList();
    groups = results[1].cast<GroupRoom>();
  }

  /// Signs in with the remembered password, if any. Returns true when signed
  /// in; otherwise leaves the reason in [authError]. A rejected password is
  /// forgotten so it is not retried forever.
  Future<bool> _silentLogin() async {
    final password = _password;
    if (password == null || username.isEmpty) return false;
    try {
      await _passwordLogin(serverUrl, username, password);
      _authError = null;
      await _loadLocal();
      _enterSignedIn();
      return true;
    } catch (e) {
      if (e is HermesHttpException && e.isUnauthorized) {
        _password = null;
        await _store.savePassword(null);
        _authError = () => Strings.current.savedPasswordExpired;
      } else {
        _authError = () => describeError(e);
      }
      return false;
    }
  }

  ReadSync? _reads;

  void _setupClients(HermesHttp http) {
    _reads?.close();
    _reads = ReadSync(http, '$_localKey::pendingReads', _applyReads);
    // Bound to this account: a late response must not write its cookies
    // into the account switched to meanwhile.
    final account = activeId;
    http.onCookiesChanged = (c) => _store.saveCookies(c, account: account);
    final rpc = HermesRpc(http)..onUnauthorized = _onSessionExpired;
    _statusSub = rpc.statusStream.listen((s) {
      if (s == ConnectionStatus.connected) {
        unawaited(refreshHobs(silent: true));
        _refreshCrewPush();
      }
      notifyListeners();
    });
    // A room changed: refresh the roster rows (debounced, rounds are chatty).
    _groupEvents = rpc.events.listen((e) {
      if (e.type != 'groups.changed') return;
      final ids = e.payload['room_ids'];
      if (ids is List) _changedRooms.addAll(ids.map((i) => i.toString()));
      _groupsDebounce?.cancel();
      _groupsDebounce = Timer(
        const Duration(milliseconds: 600),
        () => unawaited(refreshGroups()),
      );
    });
    _http = http;
    _rpc = rpc;
  }

  void _enterSignedIn() {
    phase = AuthPhase.signedIn;
    _refreshCrewPush();
    notifyListeners();
    _rpc!.connect().catchError((_) {});
    unawaited(refreshHobs());
    _rosterTimer?.cancel();
    _rosterTimer = Timer.periodic(_rosterEvery, (_) {
      if (connection == ConnectionStatus.connected) {
        unawaited(refreshHobs(silent: true));
      }
    });
  }

  /// Signs in from the login form. A server and user already saved signs
  /// that account in; a new pair becomes a new account, saved only once
  /// the server takes the password.
  Future<void> login({
    required String serverUrl,
    required String username,
    required String password,
    String crewName = '',
    bool rememberPassword = true,
    bool retryTransient = false,
  }) async {
    final known = _accountFor(serverUrl, username);
    await _signInAs(
      (known ??
              ServerAccount(
                // The first account keeps the original storage keys.
                id: accounts.isEmpty ? '' : CredentialsStore.newId(),
                name: '',
                color: nextAccountColor(),
                serverUrl: serverUrl,
                username: username,
              ))
          .copyWith(name: _pairedAccountName(known, crewName)),
      password,
      rememberPassword: rememberPassword,
      retryTransient: retryTransient,
    );
  }

  /// Signs in to the demo server built into the app ([DemoHermes]), as an
  /// account like any other, also while signed in to another server.
  Future<void> tryDemo() async {
    final known = _accountFor(DemoHermes.url, DemoHermes.username);
    await _signInAs(
      known ??
          ServerAccount(
            id: accounts.isEmpty ? '' : CredentialsStore.newId(),
            name: Strings.current.demoAccountName,
            color: nextAccountColor(),
            serverUrl: DemoHermes.url,
            username: DemoHermes.username,
          ),
      DemoHermes.password,
      rememberPassword: true,
    );
  }

  Future<HermesHttp> _newHttp(
    String serverUrl, [
    Map<String, String>? cookies,
  ]) async => DemoHermes.isDemo(serverUrl)
      ? HermesHttp.demo(
          baseUrl: await DemoHermes.baseUrl(teamCatalog),
          cookies: cookies,
        )
      : HermesHttp(baseUrl: parseServerAddress(serverUrl), cookies: cookies);

  /// Keeps an old account visible so the user can enter a secure address,
  /// without putting its remembered password in the sign-in form.
  Future<bool> _loadSavedPassword() async {
    _password = null;
    try {
      if (serverUrl.isNotEmpty && !DemoHermes.isDemo(serverUrl)) {
        parseServerAddress(serverUrl);
      }
    } on ServerAddressProblem catch (problem) {
      _authError = () => describeError(problem);
      return false;
    }
    _password = await _store.password();
    return true;
  }

  /// Adds a server while signed in to another one, and switches to it once
  /// it signs in. Nothing is saved when the sign-in fails; the current
  /// account stays connected meanwhile.
  Future<void> addAccount({
    required String name,
    required String color,
    required String serverUrl,
    required String username,
    required String password,
    String crewName = '',
    bool rememberPassword = true,
    bool retryTransient = false,
  }) async {
    final known = _accountFor(serverUrl, username);
    await _signInAs(
      (known ??
              ServerAccount(
                id: accounts.isEmpty ? '' : CredentialsStore.newId(),
                name: '',
                color: color,
                serverUrl: serverUrl,
                username: username,
              ))
          .copyWith(
            name: name.isEmpty && crewName.isNotEmpty
                ? _pairedAccountName(known, crewName)
                : name,
            color: color,
          ),
      password,
      rememberPassword: rememberPassword,
      retryTransient: retryTransient,
    );
  }

  String _pairedAccountName(ServerAccount? known, String crewName) {
    final savedName = known?.name ?? '';
    return savedName.trim().isEmpty ? crewName.trim() : savedName;
  }

  /// Signs [account] in with [password] and makes it the active one.
  Future<void> _signInAs(
    ServerAccount account,
    String password, {
    required bool rememberPassword,
    bool retryTransient = false,
  }) async {
    // Checked on the side first: a wrong password leaves the current
    // session untouched.
    final previousAccount = activeId;
    final previousPhase = phase;
    final cookies = await _signIn(
      account.serverUrl,
      account.username,
      password,
      retryTransient: retryTransient,
    );
    if (_disposed ||
        activeId != previousAccount ||
        phase != previousPhase ||
        (phase == AuthPhase.signedIn && locked)) {
      throw StateError(Strings.current.signInInterrupted);
    }
    await _teardown(clearCookies: false);
    if (account.id != activeId) await _leaveAccount();
    final i = accounts.indexWhere((a) => a.id == account.id);
    accounts = [
      for (final a in accounts) a.id == account.id ? account : a,
      if (i < 0) account,
    ];
    await _store.saveAccounts(accounts);
    await _activate(account.id);
    locked = false;
    serverUrl = account.serverUrl;
    username = account.username;
    _password = rememberPassword ? password : null;
    _authError = null;
    _hobsError = null;
    await _store.saveLogin(serverUrl: serverUrl, username: username);
    await _store.savePassword(_password);
    await _store.setAutoLogin(true);
    await _store.saveCookies(cookies);
    _setupClients(await _newHttp(serverUrl, cookies));
    await _loadLocal();
    _enterSignedIn();
  }

  /// POSTs the password login on a client of its own and returns the
  /// session cookies; the app's clients are not touched.
  Future<Map<String, String>> _signIn(
    String serverUrl,
    String username,
    String password, {
    bool retryTransient = false,
  }) async {
    final body = {
      'provider': 'basic',
      'username': username,
      'password': password,
      'next': '',
    };
    const retryDelays = [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 8),
      Duration(seconds: 8),
    ];
    const timeout = Duration(seconds: 40);
    final elapsed = Stopwatch()..start();
    var retry = 0;
    while (true) {
      final http = await _newHttp(serverUrl);
      try {
        final login = http.postJson('/auth/password-login', body);
        await (retryTransient
            ? login.timeout(timeout - elapsed.elapsed)
            : login);
        if (!http.hasSession) {
          throw HermesHttpException(500, Strings.current.errorNoSessionCookie);
        }
        return Map.of(http.cookies);
      } catch (error) {
        final temporary = switch (error) {
          SocketException() || HttpException() || TimeoutException() => true,
          HermesHttpException(statusCode: 502 || 503 || 504) => true,
          _ => false,
        };
        if (!retryTransient ||
            !temporary ||
            retry == retryDelays.length ||
            elapsed.elapsed + retryDelays[retry] >= timeout) {
          rethrow;
        }
      } finally {
        http.close();
      }
      // The crew can restart after its AI settings change. Sign in again
      // with the redeemed credentials while it starts, without reusing the code.
      await Future<void>.delayed(retryDelays[retry++]);
      if (elapsed.elapsed >= timeout) throw TimeoutException('Crew sign-in');
    }
  }

  /// Signs the active account in again with its password, on fresh clients.
  Future<void> _passwordLogin(
    String serverUrl,
    String username,
    String password,
  ) async {
    final cookies = await _signIn(serverUrl, username, password);
    await _teardown(clearCookies: true);
    await _store.saveCookies(cookies);
    _setupClients(await _newHttp(serverUrl, cookies));
  }

  // --- accounts --------------------------------------------------------------

  ServerAccount? _accountFor(String serverUrl, String username) {
    String norm(String u) =>
        u.trim().replaceAll(RegExp(r'/+$'), '').toLowerCase();
    for (final a in accounts) {
      if (norm(a.serverUrl) == norm(serverUrl) &&
          a.username.trim() == username.trim()) {
        return a;
      }
    }
    return null;
  }

  /// The first color no account wears yet.
  String nextAccountColor() {
    for (final c in accountColors) {
      if (!accounts.any((a) => a.color == c)) return c;
    }
    return accountColors[accounts.length % accountColors.length];
  }

  Future<void> _activate(String id) async {
    activeId = id;
    await _store.saveActiveId(id);
  }

  /// What the old account leaves behind on a switch: its notifications
  /// (their taps would open the new account's chats) and pending opens.
  Future<void> _leaveAccount() async {
    pendingChat = null;
    pendingGroup = null;
    _hobsError = null;
    _authError = null;
    await _notifier.clearAll();
  }

  /// Makes [id] the connected account. Signs it in from its cookies or
  /// remembered password; when neither works, the login form opens for it.
  /// [showLoading] trades the current screen for the splash meanwhile; the
  /// login screen keeps itself up and shows its own progress instead.
  Future<void> switchAccount(String id, {bool showLoading = true}) async {
    if (_switching || accountById(id) == null) return;
    if (id == activeId && phase == AuthPhase.signedIn) return;
    _switching = true;
    try {
      if (showLoading) {
        phase = AuthPhase.loading;
        notifyListeners();
      }
      await _teardown(clearCookies: false);
      if (id != activeId) await _leaveAccount();
      await _activate(id);
      await _openActive(chosen: true);
    } finally {
      _switching = false;
    }
  }

  /// Picks an account on the login screen without signing it in, so the
  /// form shows its server and user (and a biometric sign-in, if it can).
  Future<void> selectAccount(String id) async {
    if (accountById(id) == null || id == activeId) return;
    await _leaveAccount();
    await _activate(id);
    final account = activeAccount!;
    serverUrl = account.serverUrl;
    username = account.username;
    await _loadSavedPassword();
    notifyListeners();
  }

  /// Renames or recolors an account.
  Future<void> updateAccount(String id, {String? name, String? color}) async {
    final i = accounts.indexWhere((a) => a.id == id);
    if (i < 0) return;
    accounts = [...accounts]
      ..[i] = accounts[i].copyWith(name: name, color: color);
    await _store.saveAccounts(accounts);
    notifyListeners();
  }

  /// Remembers a new password for an account, once its server takes it.
  Future<void> setAccountPassword(String id, String password) async {
    final account = accountById(id);
    if (account == null) return;
    await _signIn(account.serverUrl, account.username, password);
    await _store.savePassword(password, account: id);
    if (id == activeId) {
      _password = password;
      notifyListeners();
    }
  }

  Future<void> reorderAccounts(int from, int to) async {
    if (from == to) return;
    final list = [...accounts];
    final a = list.removeAt(from);
    list.insert(to.clamp(0, list.length), a);
    accounts = list;
    await _store.saveAccounts(accounts);
    notifyListeners();
  }

  /// Forgets an account on this device: its password, session and local
  /// bookkeeping. Its Hobs on the server stay as they are. Removing the
  /// active account moves to the next one, or to an empty login form.
  Future<void> removeAccount(String id) async {
    final account = accountById(id);
    if (account == null) return;
    if (id == activeId) {
      if (phase == AuthPhase.signedIn) {
        await logout();
      } else {
        await _teardown(clearCookies: true);
      }
    } else {
      await _signOutQuietly(account);
    }
    accounts = [
      for (final a in accounts)
        if (a.id != id) a,
    ];
    await _store.saveAccounts(accounts);
    await _store.forget(id);
    await _forgetLocal(account);
    await _offlineHistory?.erase(id);
    if (id != activeId) {
      notifyListeners();
    } else if (accounts.isNotEmpty) {
      await switchAccount(accounts.first.id);
    } else {
      await _activate('');
      serverUrl = '';
      username = '';
      _password = null;
      phase = AuthPhase.signedOut;
      notifyListeners();
    }
  }

  /// Ends a waiting account's session on its server, if it is reachable.
  Future<void> _signOutQuietly(ServerAccount account) async {
    final cookies = await _store.cookies(account: account.id);
    if (cookies.isEmpty || DemoHermes.isDemo(account.serverUrl)) return;
    HermesHttp? http;
    try {
      http = await _newHttp(account.serverUrl, cookies);
      await http
          .postJson('/auth/logout', null)
          .timeout(const Duration(seconds: 5));
    } catch (_) {
    } finally {
      http?.close();
    }
  }

  Future<void> logout() async {
    phase = AuthPhase.loading;
    notifyListeners();
    final http = _http;
    if (http != null) {
      try {
        await _setCrewPush(http, enabled: false);
        await http
            .postJson('/auth/logout', null)
            .timeout(const Duration(seconds: 3));
      } catch (_) {
        // 302 to /login or network error: cookies are dropped locally anyway.
      }
    }
    await _teardown(clearCookies: true);
    // Keep the password for the login form, but do not sign back in on our own.
    await _store.setAutoLogin(false);
    _authError = null;
    locked = false;
    phase = AuthPhase.signedOut;
    notifyListeners();
  }

  void _onSessionExpired() {
    if (phase != AuthPhase.signedIn) return;
    // Leave signedIn right away so concurrent 401s do not race us here.
    phase = AuthPhase.loading;
    notifyListeners();
    _teardown(clearCookies: true).then((_) async {
      _hobsError = null;
      if (await _silentLogin()) return;
      phase = AuthPhase.signedOut;
      notifyListeners();
    });
  }

  Future<void> _teardown({required bool clearCookies}) async {
    final historyAccount = _historyAccount;
    final http = _http;
    final rpc = _rpc;
    _reads?.close();
    _reads = null;
    _http = null;
    if (!_disposed && http != null) {
      _pendingPush = null;
      await _setCrewPush(http, enabled: false);
    }
    _unreadCountsRequest = null;
    _unreadCounts.clear();
    _rpc = null;
    http?.onCookiesChanged = null;
    loadingHobs = false;
    _loadingGroups = false;
    openHob = null;
    openGroup = null;
    unawaited(_backgroundTime.end());
    _rosterTimer?.cancel();
    _rosterTimer = null;
    for (final c in _chats.values) {
      c.dispose();
    }
    _chats.clear();
    _watchQueue = _SerialQueue();
    _groupCursor.clear();
    _groupUnreadCounts.clear();
    _groupUnreadRequest = null;
    _groupActionsAlerted.clear();
    _groupAttention.clear();
    _changedRooms.clear();
    for (final d in _drafts.values) {
      d.dispose();
    }
    _drafts.clear();
    for (final c in _groupChats.values) {
      c.dispose();
    }
    _groupChats.clear();
    _groupsDebounce?.cancel();
    await _groupEvents?.cancel();
    _groupEvents = null;
    await _statusSub?.cancel();
    _statusSub = null;
    await rpc?.dispose();
    if (clearCookies) {
      http?.clearCookies();
      await _store.saveCookies({});
      if (historyAccount != null) await _offlineHistory?.erase(historyAccount);
    }
    http?.close();
    query = '';
    hobs = [];
    _hiddenHobs = [];
    groups = [];
    groupsSupported = null;
    seatableProfiles = null;
  }

  // --- roster --------------------------------------------------------------

  Future<List<Hob>> _fetchAllHobs() async {
    final http = _http!;
    final rpc = _rpc;
    if (rpc != null) {
      try {
        await rpc.connect();
        final res = await rpc.requestWith('profiles.list', {
          'include_sessions': true,
        }, timeout: const Duration(seconds: 30)) as Map;
        return _parseRoster(res['profiles']);
      } on HermesHttpException {
        rethrow;
      } catch (_) {
        // Socket not ready: fall back to REST (no Bot Chat previews there).
      }
    }
    final res = await http.getJson('/api/profiles') as Map;
    return _parseRoster(res['profiles']);
  }

  static List<Hob> _parseRoster(Object? rows) => (rows as List? ?? const [])
      .whereType<Map>()
      .map((m) => Hob.fromJson(Map<String, dynamic>.from(m)))
      .where((b) => b.name.isNotEmpty)
      .toList();

  Future<void> refreshHobs({bool silent = false}) async {
    final http = _http;
    final account = _historyAccount;
    if (http == null || loadingHobs) return;
    loadingHobs = true;
    if (!silent) {
      _hobsError = null;
      notifyListeners();
    }
    try {
      final all = await _fetchAllHobs();
      if (_disposed || !identical(http, _http)) return;
      _hiddenHobs = all.where((hob) => hob.hidden).toList();
      final list = all.where((hob) => !hob.hidden).toList();
      hobs = list;
      _refreshCrewPush();
      if (account != null) unawaited(_offlineHistory?.saveHobs(account, all));
      _hobsError = null;
      for (final b in list) {
        _chats[b.name]?.updateHob(b);
      }
      // First sight of a hob: everything already there counts as read.
      var seededSeen = false;
      for (final b in list) {
        if (!_seen.containsKey(b.name)) {
          _seen[b.name] = b.canonical?.lastActive?.millisecondsSinceEpoch ?? 0;
          seededSeen = true;
        }
      }
      if (seededSeen) unawaited(_saveSeen());
      _syncWatchers();
      if (openHob != null &&
          appActive &&
          !locked &&
          _chats[openHob]?.ready == true) {
        markSeen(openHob!);
      }
      _applyReads();
      unawaited(_reads?.sync());
      unawaited(_refreshUnreadCounts());
      unawaited(refreshGroups());
    } catch (e) {
      if (_disposed || !identical(http, _http)) return;
      if (e is HermesHttpException &&
          (e.isUnauthorized || e.statusCode == 403)) {
        loadingHobs = false;
        _onSessionExpired();
        return;
      }
      if (!silent || hobs.isEmpty) _hobsError = () => describeError(e);
    } finally {
      if (!_disposed && identical(http, _http)) {
        loadingHobs = false;
        notifyListeners();
      }
    }
  }

  Future<SessionSummary?> _findCanonical(String profile) async {
    final http = _http;
    if (http == null) return null;
    try {
      final all = await _fetchAllHobs();
      if (_disposed || !identical(http, _http)) return null;
      _hiddenHobs = all.where((hob) => hob.hidden).toList();
      final list = all.where((hob) => !hob.hidden).toList();
      hobs = list;
      _refreshCrewPush();
      notifyListeners();
      for (final b in list) {
        if (b.name == profile) return b.canonical;
      }
    } catch (_) {}
    return null;
  }

  // --- derived views -------------------------------------------------------

  _UnreadVersion? _unreadVersion(Hob hob) {
    final session = hob.canonical;
    final activity = session?.lastActive?.millisecondsSinceEpoch ?? 0;
    final seen = _seen[hob.name] ?? 0;
    if (session == null || hob.name == openHob || activity <= seen) return null;
    return (
      session: session.id,
      tip: session.resumeId,
      activity: activity,
      messages: session.messageCount,
      seen: seen,
    );
  }

  /// Null while the history for a changed chat has yet to confirm a count.
  /// Counts are capped at 100, displayed as 99+.
  int? unreadMessageCount(Hob hob) {
    final version = _unreadVersion(hob);
    if (version == null) return 0;
    final known = _unreadCounts[hob.name];
    return known?.version == version ? known?.count : null;
  }

  bool isUnread(Hob hob) => unreadMessageCount(hob) != 0;

  /// Use the same authenticated session snapshot that renders the chat cards.
  /// A disconnected or switched account cannot expose old pending actions.
  ({PendingApproval? approval, List<ClarifyQuestion> questions}) attentionFor(
    Hob hob,
  ) {
    final chat = _chats[hob.name];
    if (locked ||
        connection != ConnectionStatus.connected ||
        chat?.ready != true) {
      return (approval: null, questions: const []);
    }
    return (approval: chat!.approval, questions: chat.clarify ?? const []);
  }

  final _groupAttention = <String, (int?, List<GroupAction>)>{};

  List<GroupAction> attentionForGroup(GroupRoom room) {
    if (locked || connection != ConnectionStatus.connected) return const [];
    final snapshot = _groupAttention[room.roomId];
    return snapshot != null && snapshot.$1 == room.authorityEpoch
        ? snapshot.$2
        : const [];
  }

  /// Use the same live decisions for the bell, conversation and overview.
  Iterable<AttentionRequest> requestsFor(Hob hob) sync* {
    if (phase != AuthPhase.signedIn) return;
    final current = attentionFor(hob);
    if (current.approval case final approval?) {
      yield AttentionRequest.forHob(
        hob,
        approval.description,
        deadline: approval.deadline,
      );
    }
    for (final question in current.questions) {
      yield AttentionRequest.forHob(
        hob,
        question.question,
        isQuestion: true,
        restored: question.restored,
        deadline: question.deadline,
      );
    }
  }

  Iterable<AttentionRequest> requestsForGroup(GroupRoom room) sync* {
    if (phase != AuthPhase.signedIn) return;
    for (final approval in attentionForGroup(room)) {
      yield AttentionRequest.forGroup(room, approval.description);
    }
  }

  List<AttentionRequest> get attentionRequests => [
    for (final hob in hobs) ...requestsFor(hob),
    for (final room in groups) ...requestsForGroup(room),
  ];

  int get attentionCount => attentionRequests.length;

  Future<void> _refreshUnreadCounts() async {
    final http = _http;
    if (http == null || identical(_unreadCountsRequest, http)) return;
    _unreadCountsRequest = http;
    final checked = <(String, _UnreadVersion)>{};
    try {
      while (identical(_http, http)) {
        // Resolve the shortcuts first, then the rest of the roster. Hidden
        // chats only need counts when their rows are shown.
        final pending = [
          for (final hob in [
            ...hobShortcuts,
            ...hobs,
            if (hiddenExpanded || query.isNotEmpty) ...hiddenHobs,
          ])
            if (_unreadVersion(hob) case final version?
                when unreadMessageCount(hob) == null &&
                    checked.add((hob.name, version)))
              (hob.name, version),
        ];
        if (pending.isEmpty) return;
        const batchSize = 4;
        for (var start = 0; start < pending.length; start += batchSize) {
          if (!identical(_http, http)) return;
          await Future.wait([
            for (final (name, version) in pending.skip(start).take(batchSize))
              _loadUnreadCount(http, name, version),
          ]);
          if (identical(_http, http)) notifyListeners();
        }
      }
    } finally {
      if (identical(_unreadCountsRequest, http)) _unreadCountsRequest = null;
    }
  }

  Future<void> _loadUnreadCount(
    HermesHttp http,
    String name,
    _UnreadVersion version,
  ) async {
    final current = hobNamed(name);
    if (current == null || _unreadVersion(current) != version) return;
    if (current.hidden &&
        (!(hiddenExpanded || query.isNotEmpty) || !_matchesQuery(current))) {
      return;
    }
    try {
      final count = await _countUnreadMessages(http, name, version);
      if (!identical(_http, http) || count == null) return;
      final latest = hobNamed(name);
      if (latest != null && _unreadVersion(latest) == version) {
        _unreadCounts[name] = (version: version, count: count);
      }
    } catch (_) {
      // Retry on a later roster refresh if history is unavailable.
    }
  }

  static Future<int?> _countUnreadMessages(
    HermesHttp http,
    String profile,
    _UnreadVersion version,
  ) async {
    const limit = 100;
    var offset = 0;
    String? cursor;
    var count = 0;
    while (true) {
      final response = await http.getJson(
        '/api/sessions/${Uri.encodeComponent(version.session)}/messages',
        query: {
          'profile': profile,
          'limit': '$limit',
          'order': 'latest',
          'include_compacted': 'true',
          'inline_images': 'false',
          if (cursor != null) 'before_cursor': cursor else 'offset': '$offset',
        },
      );
      if (response is! Map || response['messages'] is! List) return null;
      final rows = response['messages'] as List;
      for (final row in rows.reversed.whereType<Map>()) {
        final time = epochToDate(row['timestamp'])?.millisecondsSinceEpoch;
        if (time != null && time <= version.seen) return count;
        if (row['role'] != 'assistant' || row['display_kind'] == 'hidden') {
          continue;
        }
        final content = row['display_content'] ?? row['content'] ?? row['text'];
        final text = content is String ? content.trim() : '';
        if (text.isEmpty || text == '[SILENT]') continue;
        if (time == null) return null;
        if (++count == 100) return count;
      }
      final pagination = response['pagination'];
      final hasMore = pagination is Map ? pagination['has_more'] : null;
      if (rows.isEmpty ||
          hasMore == false ||
          (hasMore == null && rows.length < limit)) {
        return count;
      }
      if (pagination is! Map) return null;
      final next = pagination['next_cursor'];
      if (next is String && next == cursor) return null;
      cursor = next is String ? next : null;
      offset += rows.length;
    }
  }

  bool isWorking(Hob b) => b.workingNow || (_chats[b.name]?.busy ?? false);

  /// Quick access across folders. Recency follows the chat, even if a
  /// background job has been active more recently.
  List<Hob> get hobShortcuts {
    int priority(Hob hob) {
      if (isUnread(hob)) return 0;
      return hob.pinned ? 1 : 2;
    }

    final ordered = [...hobs]
      ..sort((a, b) {
        final byPriority = priority(a).compareTo(priority(b));
        if (byPriority != 0) return byPriority;
        final aChat = a.canonical?.lastActive?.millisecondsSinceEpoch ?? 0;
        final bChat = b.canonical?.lastActive?.millisecondsSinceEpoch ?? 0;
        if (aChat != bChat) return bChat.compareTo(aChat);
        final byName = a.displayName.toLowerCase().compareTo(
          b.displayName.toLowerCase(),
        );
        return byName != 0 ? byName : a.name.compareTo(b.name);
      });
    return ordered.take(4).toList();
  }

  bool _matchesQuery(Hob b) {
    final q = foldHobName(query);
    if (q.isEmpty) return true;
    return foldAccents(b.displayName).contains(q) ||
        foldAccents(b.name).contains(q) ||
        foldAccents(b.description).contains(q);
  }

  /// Hobs grouped into the user's folders (`ui_meta.sectionId/sectionName`),
  /// "Nezařazení" last. Inside a folder: pinned first, then newest activity.
  List<HobSection> get sections => _sections(hobs.where(_matchesQuery));

  List<HobSection> _sections(Iterable<Hob> members) {
    final byKey = <String, HobSection>{};
    for (final b in members) {
      final key = b.sectionId != null
          ? 'section:${b.sectionId}'
          : HobSection.unassignedKey;
      final title = b.sectionId != null
          ? (b.sectionName ?? Strings.current.folderFallback)
          : Strings.current.unassigned;
      byKey
          .putIfAbsent(key, () => HobSection(key: key, title: title, hobs: []))
          .hobs
          .add(b);
    }
    for (final s in byKey.values) {
      s.hobs.sort(_byActivity);
    }
    int rank(HobSection s) {
      final i = sectionOrder.indexOf(s.key);
      return i < 0 ? sectionOrder.length : i;
    }

    final named =
        byKey.values.where((s) => s.key != HobSection.unassignedKey).toList()
          ..sort((a, b) {
            final byRank = rank(a).compareTo(rank(b));
            if (byRank != 0) return byRank;
            return a.title.toLowerCase().compareTo(b.title.toLowerCase());
          });
    final rest = byKey[HobSection.unassignedKey];
    return [...named, ?rest];
  }

  /// The dashboard's roster order: pinned first, then newest activity.
  static int _byActivity(Hob a, Hob b) {
    if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
    final ta = a.lastActive?.millisecondsSinceEpoch ?? 0;
    final tb = b.lastActive?.millisecondsSinceEpoch ?? 0;
    if (ta != tb) return tb.compareTo(ta);
    return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
  }

  /// Hidden hobs that match the search, in roster order. The list
  /// shows them in their own collapsed group at the end, like the dashboard.
  List<Hob> get hiddenHobs =>
      _hiddenHobs.where(_matchesQuery).toList()..sort(_byActivity);

  @visibleForTesting
  set hiddenHobsForTest(List<Hob> list) => _hiddenHobs = list;

  /// Whether the hidden group is open. Not kept: it starts closed.
  bool hiddenExpanded = false;

  void toggleHidden() {
    hiddenExpanded = !hiddenExpanded;
    notifyListeners();
    if (hiddenExpanded) unawaited(_refreshUnreadCounts());
  }

  /// Every folder a hob belongs to (hidden hobs included), in the order the
  /// list shows them. What "Move to folder" offers.
  List<({String id, String name})> get folders {
    final byId = <String, String>{};
    for (final b in [...hobs, ..._hiddenHobs]) {
      final id = b.sectionId;
      if (id == null) continue;
      byId.putIfAbsent(
        id,
        () => b.sectionName ?? Strings.current.folderFallback,
      );
    }
    int rank(String id) {
      final i = sectionOrder.indexOf('section:$id');
      return i < 0 ? sectionOrder.length : i;
    }

    return [for (final e in byId.entries) (id: e.key, name: e.value)]
      ..sort((a, b) {
        final byRank = rank(a.id).compareTo(rank(b.id));
        if (byRank != 0) return byRank;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
  }

  /// True when the server has no user folders at all: draw a flat list.
  bool get hasFolders => hobs.any((b) => b.sectionId != null);

  void setQuery(String q) {
    query = q;
    notifyListeners();
    if (q.isNotEmpty && _hiddenHobs.isNotEmpty) {
      unawaited(_refreshUnreadCounts());
    }
  }

  void toggleSection(String key) {
    if (!collapsed.remove(key)) collapsed.add(key);
    notifyListeners();
    unawaited(_saveLocal());
  }

  /// Moves folder [key] in front of folder [before], or to the end of the
  /// folders when [before] is null. Works on every folder, also the ones the
  /// current search or filter hides.
  void moveSection(String key, {String? before}) {
    if (key == HobSection.unassignedKey || key == before) return;
    final order = [
      for (final s in _sections(hobs))
        if (s.key != HobSection.unassignedKey && s.key != key) s.key,
    ];
    final at = before == null ? -1 : order.indexOf(before);
    order.insert(at < 0 ? order.length : at, key);
    sectionOrder = order;
    notifyListeners();
    unawaited(_saveLocal());
  }

  /// Renames folder [key] the way the dashboard does: the name lives in every
  /// member hob's profile metadata, so each member gets the new name.
  /// Throws when the server refuses a write.
  Future<void> renameSection(String key, String name) async {
    final title = name.trim();
    if (title.isEmpty || _rpc == null || key == HobSection.unassignedKey) {
      return;
    }
    try {
      for (final b in [...hobs, ..._hiddenHobs]) {
        if ('section:${b.sectionId}' != key || b.sectionName == title) continue;
        await _editMeta(
          b,
          (x) => {...x.meta, 'sectionName': title},
          refused: Strings.current.renameFolderFailed,
        );
      }
    } finally {
      await refreshHobs(silent: true);
    }
  }

  // --- hob menu: pin, hide, move to folder ---------------------------------
  //
  // Same keys the dashboard writes. Turning a flag off writes false and
  // leaving a folder writes null rather than dropping the key: the dashboard
  // merges what it reads over what it already has, so a missing key would
  // not clear it there.

  Future<void> setHobPinned(Hob hob, bool pinned) =>
      _editMetaNow(hob, (b) => {...b.meta, 'pinned': pinned});

  Future<void> setHobHidden(Hob hob, bool hidden) =>
      _editMetaNow(hob, (b) => {...b.meta, 'hidden': hidden});

  /// Moves the hob into folder [sectionId] named [sectionName]; a null id
  /// takes it out of its folder.
  Future<void> moveHobToFolder(
    Hob hob,
    String? sectionId,
    String? sectionName,
  ) => _editMetaNow(
    hob,
    (b) => {
      ...b.meta,
      'sectionId': sectionId,
      'sectionName': sectionId == null ? null : sectionName,
    },
  );

  /// Creates folder [name] with the hob as its first member. A folder exists
  /// only through its members, like on the dashboard.
  Future<void> moveHobToNewFolder(Hob hob, String name) {
    final title = name.trim();
    if (title.isEmpty) return Future.value();
    return moveHobToFolder(hob, newFolderId(), title);
  }

  /// A folder id in the dashboard's format (`sec-<time>-<random>`).
  static String newFolderId() {
    final rnd = Random();
    final tail = List.generate(
      5,
      (_) => rnd.nextInt(36).toRadixString(36),
    ).join();
    return 'sec-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}'
        '-$tail';
  }

  /// Shows the edited hob at once, then writes it. Puts the hob back the way
  /// it was and rethrows when the server refuses.
  Future<void> _editMetaNow(
    Hob hob,
    Map<String, dynamic> Function(Hob b) edit,
  ) async {
    final before = hobNamed(hob.name) ?? hob;
    _putHob(before.withMeta(edit(before)));
    try {
      await _editMeta(before, edit, refused: Strings.current.hobChangeFailed);
    } catch (_) {
      _putHob(before);
      rethrow;
    } finally {
      await refreshHobs(silent: true);
    }
  }

  /// Puts [hob] in place of the roster's copy, in the visible or the hidden
  /// list as its flag says.
  void _putHob(Hob hob) {
    hobs = [...hobs.where((b) => b.name != hob.name), if (!hob.hidden) hob];
    _hiddenHobs = [
      ..._hiddenHobs.where((b) => b.name != hob.name),
      if (hob.hidden) hob,
    ];
    _refreshCrewPush();
    notifyListeners();
  }

  /// Rewrites the hob's whole `hermes-bots` block as [edit] makes it from the
  /// current one. When someone else edited the hob meanwhile, rereads it and
  /// retries once. Throws a [StateError] saying [refused] when the server
  /// still refuses.
  Future<void> _editMeta(
    Hob hob,
    Map<String, dynamic> Function(Hob b) edit, {
    required String refused,
  }) async {
    final rpc = _connected;
    if (await _writeMeta(rpc, hob, edit(hob))) return;
    final fresh = (await _fetchAllHobs()).where((x) => x.name == hob.name);
    if (fresh.isEmpty ||
        !await _writeMeta(rpc, fresh.first, edit(fresh.first))) {
      throw StateError(refused);
    }
  }

  /// Replaces the hob's whole `hermes-bots` block. False when the server
  /// refused it, e.g. because someone else edited the hob meanwhile.
  Future<bool> _writeMeta(
    HermesRpc rpc,
    Hob b,
    Map<String, dynamic> meta,
  ) async {
    final res = await rpc.request('profiles.configure', {
      'name': b.name,
      'ui_meta': {Hob.metaKey: meta},
      if (b.metaRevision != null)
        'ui_meta_expected_revisions': {Hob.metaKey: b.metaRevision},
    });
    final applied = res is Map ? res['applied'] : null;
    return applied is Map && applied['ui_meta'] == true;
  }

  // --- hob profile ---------------------------------------------------------

  /// The hob as the roster knows it now (hidden ones included).
  Hob? hobNamed(String name) {
    for (final b in [...hobs, ..._hiddenHobs]) {
      if (b.name == name) return b;
    }
    return null;
  }

  HermesRpc get _connected {
    final rpc = _rpc;
    if (rpc == null) {
      throw RpcException.local(
        RpcLocalFailure.notConnected,
        -1,
        'Not connected',
      );
    }
    return rpc;
  }

  /// The provider, model and SOUL.md the hob's profile is set to.
  Future<HobSetup> hobSetup(Hob hob) async {
    final res = await _connected.requestWith('profiles.describe', {
      'name': hob.name,
    }, timeout: const Duration(seconds: 30));
    if (res is! Map) return const HobSetup();
    final model = res['model'];
    return HobSetup(
      provider: model is Map ? model['provider']?.toString().trim() ?? '' : '',
      model: model is Map ? model['default']?.toString().trim() ?? '' : '',
      soul: res['soul']?.toString() ?? '',
    );
  }

  /// Providers and their models a hob can be switched to.
  Future<List<ModelProvider>> modelProviders() async {
    final res = await _connected.requestWith('model.options', {
      'include_unconfigured': true,
      'explicit_only': false,
    }, timeout: const Duration(seconds: 30));
    return ModelOptions.fromJson(res).providers;
  }

  /// Saves the hob's title and face. A null [shape] or [color] goes back to
  /// the one derived from the hob's name. Throws when the server refuses.
  Future<void> saveHobAppearance(
    Hob hob, {
    required String title,
    required String? shape,
    required String? color,
  }) async {
    Map<String, dynamic> edited(Hob b) {
      final meta = {...b.meta};
      void put(String key, String? value) =>
          value == null ? meta.remove(key) : meta[key] = value;
      final faceChanged = shape != b.shape || color != b.color;
      put('title', title.trim().isEmpty ? null : title.trim());
      put('shape', shape);
      put('color', color);
      // The dashboard's mark for a face the user picked by hand.
      if (faceChanged) meta['custom'] = true;
      return meta;
    }

    await _editMeta(hob, edited, refused: Strings.current.hobSaveRefused);
  }

  /// Saves the hob's description (`hermes profile describe`).
  Future<void> saveHobDescription(Hob hob, String text) async {
    _checkCli(
      await _connected.requestWith('cli.exec', {
        'argv': ['profile', 'describe', hob.name, '--text', text.trim()],
      }, timeout: const Duration(seconds: 30)),
    );
  }

  /// Switches the hob to [provider] and [model]; both empty makes it inherit
  /// the launch profile's model again. Returns the server's question when it
  /// wants the switch confirmed (an expensive model): ask the user and call
  /// again with [confirmed].
  Future<String?> saveHobModel(
    Hob hob, {
    required String provider,
    required String model,
    bool confirmed = false,
  }) async {
    final rpc = _connected;
    if (provider.isEmpty && model.isEmpty) {
      _checkCli(
        await rpc.requestWith('cli.exec', {
          'argv': ['--profile', hob.name, 'config', 'unset', 'model'],
        }, timeout: const Duration(seconds: 30)),
      );
      return null;
    }
    final res = await rpc.requestWith('profiles.configure', {
      'name': hob.name,
      'model': model,
      'provider': provider,
      if (confirmed) 'confirm_expensive_model': true,
    }, timeout: const Duration(seconds: 30));
    if (res is Map && res['confirm_required'] == true && !confirmed) {
      return res['confirm_message']?.toString() ?? '';
    }
    final applied = res is Map ? res['applied'] : null;
    if (applied is! Map || applied['model'] != true) {
      throw StateError(Strings.current.hobSaveRefused);
    }
    return null;
  }

  /// Replaces the hob's SOUL.md. Throws when the server refuses.
  Future<void> saveHobSoul(Hob hob, String soul) async {
    final res = await _connected.requestWith('profiles.configure', {
      'name': hob.name,
      'soul': soul.trim(),
    }, timeout: const Duration(seconds: 30));
    final applied = res is Map ? res['applied'] : null;
    if (applied is! Map || applied['soul'] != true) {
      throw StateError(Strings.current.hobSaveRefused);
    }
  }

  // --- new hob -------------------------------------------------------------

  /// The server's rule for a profile name: lowercase letters, numbers, `-`
  /// or `_`, starting with a letter or number, up to 64 characters.
  static final hobNamePattern = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');

  /// The profile name a Hob called [title] gets: accents dropped, anything
  /// else than a letter or a number turned into a dash ("Účetní Péťa" →
  /// `ucetni-peta`). Empty when nothing usable is left.
  static String hobNameFor(String title) {
    final folded = foldHobName(title)
        .replaceAll(RegExp(r'[^a-z0-9_-]+'), '-')
        .replaceAll(RegExp(r'-{2,}'), '-');
    String trim(String s) => s.replaceAll(RegExp(r'^[-_]+|[-_]+$'), '');
    final slug = trim(folded);
    return slug.length <= 64 ? slug : trim(slug.substring(0, 64));
  }

  /// Whether a Hob named [name] already exists (hidden ones included).
  bool hobNameTaken(String name) => name == 'default' || hobNamed(name) != null;

  /// A handle for a new Hob called [title] that no Hob has yet: the title
  /// without accents, `-2`, `-3`… added when taken. A title with nothing
  /// usable in it ("🙂") falls back to `hob`. Empty only for an empty title.
  /// Names in [reserved] count as taken too (Hobs about to be created).
  String freeHobNameFor(String title, {Set<String> reserved = const {}}) {
    if (title.trim().isEmpty) return '';
    bool taken(String name) => hobNameTaken(name) || reserved.contains(name);
    final base = hobNameFor(title);
    final stem = base.isEmpty ? 'hob' : base;
    if (!taken(stem)) return stem;
    for (var i = 2; ; i++) {
      final suffix = '-$i';
      final room = 64 - suffix.length;
      final cut = stem.length <= room ? stem : stem.substring(0, room);
      final name = '${cut.replaceAll(RegExp(r'[-_]+$'), '')}$suffix';
      if (!taken(name)) return name;
    }
  }

  /// Creates a new Hob the way the dashboard's New Bot dialog does: a profile
  /// cloned from the default one (its config, skills and shared sign-ins),
  /// a SOUL.md introducing it, and its title and face in `ui_meta`. Returns
  /// the new Hob as the roster lists it. Throws when the server refuses.
  Future<Hob> createHob({
    required String name,
    String title = '',
    String description = '',
    String shape = 'blobatar',
  }) async {
    final rpc = _connected;
    final role = title.trim();
    final mission = description.trim();
    final shown = role.isEmpty ? name : role;
    await rpc.requestWith('profiles.create', {
      'name': name,
      'description': ?(mission.isEmpty ? null : mission),
      'clone_from': 'default',
      'share_auth': true,
      'soul': [
        '# $shown',
        '',
        if (role.isNotEmpty) '**Role:** $role',
        if (mission.isNotEmpty) '**Mission:** $mission',
        '',
        'You are $shown, a persistent named agent (profile `$name`) on this '
            'machine.',
        'You keep your own memory, skills, and conversation history across '
            'sessions.',
      ].join('\n'),
    }, timeout: const Duration(seconds: 60));
    // The profile exists now; its look is a nicety the profile screen can
    // still fix, so a refused write does not fail the creation.
    try {
      await rpc.request('profiles.configure', {
        'name': name,
        'ui_meta': {
          Hob.metaKey: {
            'shape': shape,
            'imageKind': 'shape',
            'title': ?(role.isEmpty ? null : role),
            'created': DateTime.now().millisecondsSinceEpoch,
          },
        },
      });
    } catch (_) {}
    await refreshHobs(silent: true);
    return hobNamed(name) ??
        Hob(name: name, displayName: shown, description: mission, shape: shape);
  }

  Hob? installedMarketplaceHob(MarketplaceHob template) {
    for (final hob in hobs.followedBy(_hiddenHobs)) {
      if (hob.meta['marketplaceHob'] == template.id) return hob;
    }
    return null;
  }

  /// A stable profile name lets the server reject concurrent duplicate
  /// creates. If the reply was lost, verify ownership before resuming.
  Future<Hob> addMarketplaceHob(MarketplaceHob template, String lang) async {
    final installed = installedMarketplaceHob(template);
    if (installed != null) return installed;

    final rpc = _connected;
    final name = template.profileName;
    final copy = template.copyFor(lang);
    final title = template.nameFor(lang);
    var existing = hobNamed(name);
    var resumed = existing != null;
    if (existing == null) {
      try {
        await rpc.requestWith('profiles.create', {
          'name': name,
          'description': copy.summary,
          'soul': template.soulFor(lang),
          'mirror_credentials': false,
          'share_auth': false,
          'no_skills': true,
          'no_alias': true,
        }, timeout: const Duration(seconds: 60));
      } on RpcException {
        if (!await _matchesMarketplaceProfile(rpc, template)) rethrow;
        resumed = true;
      }
    } else if (!await _matchesMarketplaceProfile(rpc, template)) {
      throw StateError('The marketplace profile name is already in use.');
    }
    if (!identical(rpc, _rpc)) {
      throw StateError('The active server changed.');
    }
    if (resumed) {
      existing = (await _fetchAllHobs())
          .where((hob) => hob.name == name)
          .firstOrNull;
      if (!identical(rpc, _rpc)) throw StateError('The active server changed.');
      if (existing == null) {
        throw StateError('The marketplace profile could not be found.');
      }
      if (existing.meta['marketplaceHob'] == template.id) {
        await refreshHobs(silent: true);
        return installedMarketplaceHob(template) ?? existing;
      }
    }
    final meta = {
      ...?existing?.meta,
      'title': title,
      'shape': template.shape,
      'color': template.color,
      'imageKind': 'shape',
      'marketplaceHob': template.id,
    };
    if (!await _writeMeta(
      rpc,
      existing ?? Hob(name: name, displayName: title),
      meta,
    )) {
      throw StateError('The marketplace profile could not be configured.');
    }
    if (!identical(rpc, _rpc)) {
      throw StateError('The active server changed.');
    }
    await refreshHobs(silent: true);
    return installedMarketplaceHob(template) ??
        Hob(
          name: name,
          displayName: title,
          description: copy.summary,
          shape: template.shape,
          color: template.color,
          meta: meta,
        );
  }

  Future<bool> _matchesMarketplaceProfile(
    HermesRpc rpc,
    MarketplaceHob template,
  ) async {
    try {
      final result = await rpc.requestWith('profiles.describe', {
        'name': template.profileName,
      }, timeout: const Duration(seconds: 10));
      final soul = result is Map ? result['soul']?.toString().trim() : null;
      return soul == template.soulFor('cs') || soul == template.soulFor('en');
    } on RpcException {
      return false;
    }
  }

  // --- teams from the marketplace -----------------------------------------

  /// Where Hob templates and ready-made teams come from. Tests swap in their own.
  TeamCatalogClient teamCatalog = TeamCatalogClient();

  /// The `ui_meta` key a team member's origin is kept under: its own key, so
  /// the dashboard's writes to `hermes-bots` never drop it.
  static const teamMetaKey = 'hobs-team';

  /// Creates one member of a team: a profile cloned from the default one
  /// with [soul] (and [provider]/[model] when given), then its title, face,
  /// folder and origin in `ui_meta`. Throws when the profile cannot be
  /// created. Returns false when only the look was refused: the Hob exists,
  /// its profile screen can still fix it.
  Future<bool> createTeamHob({
    required String name,
    required String title,
    required String description,
    required String soul,
    required String? shape,
    required String? color,
    required String folderId,
    required String folderName,
    required Map<String, dynamic> origin,
    String? provider,
    String? model,
  }) async {
    final rpc = _connected;
    await rpc.requestWith('profiles.create', {
      'name': name,
      'description': ?(description.trim().isEmpty ? null : description.trim()),
      'clone_from': 'default',
      'share_auth': true,
      'soul': soul,
      if (provider != null && model != null) ...{
        'provider': provider,
        'model': model,
      },
    }, timeout: const Duration(seconds: 60));
    try {
      final res = await rpc.request('profiles.configure', {
        'name': name,
        'ui_meta': {
          Hob.metaKey: {
            'shape': shape ?? 'blobatar',
            'imageKind': 'shape',
            'color': ?color,
            'title': title,
            'sectionId': folderId,
            'sectionName': folderName,
            'created': DateTime.now().millisecondsSinceEpoch,
          },
          teamMetaKey: origin,
        },
      });
      final applied = res is Map ? res['applied'] : null;
      return applied is Map && applied['ui_meta'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Adds a scheduled job for Hob [profile] the way [createCron] does, then
  /// pauses it: a team's jobs wait until the user switches them on. Throws
  /// when the job cannot be added. Returns false when it was added but
  /// could not be paused, so it runs on its schedule.
  Future<bool> addPausedTeamJob(
    String profile, {
    required String name,
    required String schedule,
    required String prompt,
    int? repeat,
    bool continuity = false,
    bool toChat = true,
  }) async {
    final rpc = _connected;
    final res = await rpc.requestWith('cron.manage', {
      'action': 'add',
      'name': '[bot:$profile] ${name.trim()}',
      'schedule': schedule.trim(),
      'prompt': prompt.trim(),
      'profile': profile,
      'repeat': ?repeat,
      if (continuity) 'continuity': true,
      if (toChat) 'deliver': 'bot-chat',
    }, timeout: const Duration(seconds: 30));
    if (res is! Map || res['success'] == false) {
      throw Exception(
        (res is Map ? res['error'] ?? res['message'] : null)?.toString() ??
            Strings.current.jobCreateFailed,
      );
    }
    final jobId = res['job_id']?.toString() ?? '';
    if (jobId.isEmpty) return false;
    try {
      final paused = await rpc.requestWith('cron.manage', {
        'action': 'pause',
        'name': jobId,
        'profile': profile,
      }, timeout: const Duration(seconds: 30));
      return paused is! Map || paused['success'] != false;
    } catch (_) {
      return false;
    }
  }

  /// Copies [source] into a new Hob, like the dashboard's Duplicate: the
  /// first free `<name>-2`, `<name>-3`, … cloned from it (its config,
  /// skills and SOUL.md), with its description and its look, titled
  /// "`<name>` (copy)". Returns the copy.
  Future<Hob> duplicateHob(Hob source) async {
    final rpc = _connected;
    String? name;
    for (var i = 2; i < 100; i++) {
      final suffix = '-$i';
      final room = 64 - suffix.length;
      final stem = source.name.length <= room
          ? source.name
          : source.name.substring(0, room);
      final candidate = '$stem$suffix';
      if (!hobNameTaken(candidate)) {
        name = candidate;
        break;
      }
    }
    if (name == null) throw StateError(Strings.current.hobDuplicateNoName);
    await rpc.requestWith('profiles.create', {
      'name': name,
      'clone_from': source.name,
      'description': source.description,
    }, timeout: const Duration(seconds: 60));
    final title = Strings.current.hobCopyTitle(source.displayName);
    // As with a new Hob, the look is a nicety: a refused write leaves the
    // copy as it is.
    try {
      await rpc.request('profiles.configure', {
        'name': name,
        'ui_meta': {
          Hob.metaKey: {
            for (final e in source.meta.entries)
              if (e.key != 'chat' && e.key != 'created') e.key: e.value,
            'title': title,
            'created': DateTime.now().millisecondsSinceEpoch,
          },
        },
      });
    } catch (_) {}
    await refreshHobs(silent: true);
    return hobNamed(name) ??
        Hob(name: name, displayName: title, description: source.description);
  }

  /// The group chats [hob] has a seat in.
  List<GroupRoom> groupsOf(Hob hob) => [
    for (final r in groups)
      if (r.members.any((m) => m.profile == hob.name)) r,
  ];

  static void _checkCli(Object? res) {
    if (res is! Map) return;
    final code = res['code'];
    if (res['blocked'] == true || (code is num && code != 0)) {
      final err = (res['stderr'] ?? res['error'] ?? '').toString().trim();
      throw StateError(err.isEmpty ? Strings.current.hobSaveRefused : err);
    }
  }

  /// Deletes [hob] for good, like the dashboard's Delete: the server stops
  /// its gateway and removes the profile with its config, memory, skills and
  /// conversations. Throws when the server refuses; the roster is then
  /// unchanged.
  Future<void> deleteHob(Hob hob) async {
    final http = _http;
    if (http == null) {
      throw RpcException.local(
        RpcLocalFailure.notConnected,
        -1,
        'Not connected',
      );
    }
    await http.deleteJson('/api/profiles/${Uri.encodeComponent(hob.name)}');
    hobs = [
      for (final b in hobs)
        if (b.name != hob.name) b,
    ];
    // A chat still on screen lets go of its controller in the next frame.
    final chat = _chats.remove(hob.name);
    if (chat != null) {
      SchedulerBinding.instance
        ..addPostFrameCallback((_) => chat.dispose())
        ..scheduleFrame();
    }
    notifyListeners();
    unawaited(refreshHobs(silent: true));
  }

  // --- chats ---------------------------------------------------------------

  /// Returns the live chat for [hob], creating and opening it on first use.
  /// A Hob watched for notifications turns into a full chat.
  ChatController chatFor(Hob hob) {
    final existing = _chats[hob.name];
    if (existing != null) {
      if (existing.watchOnly) unawaited(existing.promote());
      return existing;
    }
    final c = _newChat(hob);
    _chats[hob.name] = c;
    unawaited(c.start());
    return c;
  }

  ChatController _newChat(Hob hob, {bool watchOnly = false}) {
    final account = _historyAccount;
    final history = _offlineHistory;
    final chat = ChatController(
      rpc: _rpc!,
      hob: hob,
      findCanonical: _findCanonical,
      roster: () => hobs,
      onTurnSettled: (b) {
        if (openHob == b.name) markSeen(b.name);
        unawaited(refreshHobs(silent: true));
        _releaseBackgroundTime();
      },
      onAlert: _onAlert,
      onPromptSent: () => unawaited(_askNotificationPermissionOnce()),
      externalTurn: _externalTurn,
      watchOnly: watchOnly,
      queue: _watchQueue.run,
      loadHistory: account == null || history == null
          ? null
          : () => history.chat(account, hob.name),
      saveHistory: account == null || history == null
          ? null
          : (messages) => history.saveChat(account, hob.name, messages),
    );
    var previous = (chat.ready, chat.approval, chat.clarify);
    chat.addListener(() {
      final current = (chat.ready, chat.approval, chat.clarify);
      if (previous == current) return;
      previous = current;
      // Opening the chat can synchronously promote a watcher during build.
      scheduleMicrotask(() {
        if (!_disposed && identical(_chats[hob.name], chat)) notifyListeners();
      });
    });
    return chat;
  }

  /// Attaches visible Bot Chats without history so the overview can show
  /// active requests even when system notifications are turned off.
  void _syncWatchers() {
    if (_rpc == null || phase != AuthPhase.signedIn) {
      _stopWatchers();
      return;
    }
    final visible = {for (final b in hobs) b.name};
    for (final name in [..._chats.keys]) {
      final c = _chats[name]!;
      if (c.watchOnly && !visible.contains(name)) {
        _chats.remove(name)!.dispose();
      }
    }
    for (final b in hobs) {
      if (b.canonical == null) continue;
      final c = _chats[b.name] ??= _newChat(b, watchOnly: true);
      if (c.watchOnly && !c.ready) unawaited(_watchQueue.run(c.watch));
    }
  }

  void _stopWatchers() {
    for (final name in [..._chats.keys]) {
      if (_chats[name]!.watchOnly) _chats.remove(name)!.dispose();
    }
  }

  @visibleForTesting
  Set<String> get watchedHobs => {
    for (final e in _chats.entries)
      if (e.value.watchOnly) e.key,
  };

  /// The composer attachments (and shared text) waiting for [hob]'s chat.
  ComposerDraft draftFor(Hob hob) {
    final http = _http;
    final uploader = http == null ? null : AttachmentUploader(http, hob.name);
    return (_drafts[hob.name] ??= ComposerDraft(uploader))..uploader = uploader;
  }

  void setOpenHob(String? name) {
    final prev = openHob;
    openHob = name;
    if (name != null) {
      markSeen(name, opened: true);
      unawaited(_notifier.clear(NotifyTarget.hob(name).key));
    }
    if (prev != null && prev != name) markSeen(prev);
    Future.microtask(notifyListeners);
  }

  String _hobKey(Hob hob) => ReadSync.key('hob', hob.name, hob.canonical?.id);
  String _roomKey(GroupRoom room) =>
      ReadSync.key('group', room.roomId, room.authorityEpoch);

  void _applyReads() {
    final reads = _reads;
    if (_disposed || reads == null) return;
    var direct = false;
    var grouped = false;
    for (final hob in [...hobs, ..._hiddenHobs]) {
      final latest = hob.canonical?.lastActive?.millisecondsSinceEpoch ?? 0;
      final cursor = min(latest, reads.cursor(_hobKey(hob)));
      if (cursor <= (_seen[hob.name] ?? 0)) continue;
      _seen[hob.name] = cursor;
      direct = true;
      if (cursor == latest && requestsFor(hob).isEmpty) {
        unawaited(_notifier.clear(NotifyTarget.hob(hob.name).key));
      }
    }
    for (final room in groups) {
      final id = room.roomId;
      final latest = _latestSeq(room);
      final cursor = min(latest, reads.cursor(_roomKey(room)));
      if (cursor <= (_groupSeen[id] ?? 0)) continue;
      _groupSeen[id] = cursor;
      grouped = true;
      _groupCursor[id] = max(_groupCursor[id] ?? 0, cursor);
      if (cursor == latest && requestsForGroup(room).isEmpty) {
        unawaited(_notifier.clear(NotifyTarget.group(id).key));
      }
    }
    if (direct) {
      unawaited(_saveSeen());
      unawaited(_refreshUnreadCounts());
    }
    if (grouped) {
      unawaited(_saveGroupSeen());
      unawaited(_refreshGroupUnreadCounts());
    }
    if (direct || grouped) notifyListeners();
  }

  void _recordHob(Hob hob) {
    final activity = hob.canonical?.lastActive?.millisecondsSinceEpoch ?? 0;
    if (activity <= 0) return;
    _seen[hob.name] = max(_seen[hob.name] ?? 0, activity);
    _reads?.mark(_hobKey(hob), activity);
  }

  // An explicit open can arrive before macOS reports window focus.
  // Passive turn updates must still respect background and lock state.
  void markSeen(String name, {bool opened = false}) {
    final hob = hobNamed(name);
    if (hob == null || locked || (!appActive && !opened)) return;
    _recordHob(hob);
    unawaited(_saveSeen());
  }

  /// Some Hob (hidden ones too) or group chat has something unread.
  bool get hasUnread =>
      hobs.any(isUnread) ||
      _hiddenHobs.any(isUnread) ||
      groups.any(isGroupUnread);

  /// Every Hob (hidden ones too) and every group chat counts as read.
  /// The app's notifications go away.
  void markAllRead() {
    for (final b in [...hobs, ..._hiddenHobs]) {
      _recordHob(b);
    }
    for (final r in groups) {
      _groupSeen[r.roomId] = _latestSeq(r);
      _reads?.mark(_roomKey(r), _groupSeen[r.roomId]!);
    }
    unawaited(_saveSeen());
    unawaited(_saveGroupSeen());
    unawaited(_notifier.clearAll());
    notifyListeners();
  }

  // --- group chats ---------------------------------------------------------

  /// The profile whose gateway holds the group chats: the default one, like
  /// the dashboard opened on its launch profile.
  String get groupProfile {
    for (final b in [...hobs, ..._hiddenHobs]) {
      if (b.isDefault) return b.name;
    }
    return 'default';
  }

  bool _loadingGroups = false;

  /// Re-reads the rooms (`groups.list`, paged). A gateway without group chats
  /// leaves the list empty and hides "new group chat".
  Future<void> refreshGroups() async {
    final rpc = _rpc;
    final account = _historyAccount;
    if (rpc == null || _loadingGroups) return;
    _loadingGroups = true;
    try {
      await rpc.connect();
      final profile = groupProfile;
      if (groupsSupported == null) {
        try {
          final cap = await rpc.request('groups.capabilities', {
            'profile': profile,
          });
          if (!identical(rpc, _rpc)) return;
          final methods = cap is Map ? cap['methods'] : null;
          groupsSupported =
              cap is Map &&
              cap['driver'] == true &&
              (methods is! List || methods.contains('groups.create'));
          final seatable = cap is Map ? cap['seatable_profiles'] : null;
          seatableProfiles = seatable is List
              ? seatable.map((e) => e.toString()).toSet()
              : null;
        } on RpcException {
          if (!identical(rpc, _rpc)) return;
          groupsSupported = false;
        }
      }
      if (groupsSupported != true) return;
      final rooms = <GroupRoom>[];
      var offset = 0;
      for (var page = 0; page < 50; page++) {
        final res = await rpc.request('groups.list', {
          'profile': profile,
          'limit': 100,
          'offset': offset,
        });
        if (res is! Map || res['rooms'] is! List) return;
        rooms.addAll(
          (res['rooms'] as List? ?? const []).map(GroupRoom.fromJson).nonNulls,
        );
        final next = res['next_offset'];
        if (next is! int || next <= offset) break;
        offset = next;
      }
      if (_disposed || !identical(rpc, _rpc)) return;
      groups = rooms;
      final roomIds = rooms.map((room) => room.roomId).toSet();
      _groupAttention.removeWhere((id, _) => !roomIds.contains(id));
      if (account != null) {
        unawaited(_offlineHistory?.saveRooms(account, rooms));
      }
      // First sight of a room: what is already there counts as read.
      var seeded = false;
      for (final r in rooms) {
        if (!_groupSeen.containsKey(r.roomId)) {
          _groupSeen[r.roomId] = r.latestSeq;
          seeded = true;
        }
      }
      if (seeded) unawaited(_saveGroupSeen());
      _applyReads();
      unawaited(_refreshGroupUnreadCounts());
      for (final r in rooms) {
        final cursor = _groupCursor[r.roomId];
        if (cursor == null || r.latestSeq < cursor) {
          // First sight (or a log that started over): nothing to tell.
          _groupCursor[r.roomId] = r.latestSeq;
        }
      }
      unawaited(_peekGroups());
      for (final id in [..._groupChats.keys]) {
        if (!rooms.any((r) => r.roomId == id)) {
          // Disbanded elsewhere: the open chat says so itself.
          unawaited(_groupChats[id]!.refresh());
        }
      }
    } catch (_) {
      // Group chats are extra: the Hob roster carries the error, if any.
    } finally {
      if (!_disposed && identical(rpc, _rpc)) {
        _loadingGroups = false;
        notifyListeners();
      }
    }
  }

  GroupRoom? groupById(String roomId) {
    for (final r in groups) {
      if (r.roomId == roomId) return r;
    }
    return _groupChats[roomId]?.room;
  }

  /// The Hob behind a seat; a stand-in when the roster does not know it.
  Hob memberHob(GroupMember m) =>
      hobNamed(m.profile) ??
      Hob(
        name: m.profile,
        displayName: m.displayName.isNotEmpty ? m.displayName : m.handle,
      );

  /// What the member is called in this app: the Hob's title.
  String memberName(GroupMember m) => memberHob(m).displayName;

  int _latestSeq(GroupRoom r) {
    final live = _groupChats[r.roomId];
    if (r.authorityEpoch != null &&
        live?.room.authorityEpoch != r.authorityEpoch) {
      return r.latestSeq;
    }
    return max(live?.lastSeq ?? 0, r.latestSeq);
  }

  /// The sequence is a cursor through all group events, so the count comes
  /// from the member messages in that log. Null means history is pending.
  int? groupUnreadMessageCount(GroupRoom room) {
    final id = room.roomId;
    final seen = _groupSeen[id] ?? 0;
    final latest = _latestSeq(room);
    if (id == openGroup || latest <= seen) return 0;
    final cached = _groupUnreadCounts[id];
    if (cached == null ||
        cached.seen != seen ||
        cached.epoch != room.authorityEpoch ||
        cached.latest > latest) {
      return null;
    }
    return cached.latest == latest || cached.count >= 100 ? cached.count : null;
  }

  bool isGroupUnread(GroupRoom r) => groupUnreadMessageCount(r) != 0;

  Future<void> _refreshGroupUnreadCounts() async {
    final rpc = _rpc;
    if (rpc == null || identical(_groupUnreadRequest, rpc)) return;
    _groupUnreadRequest = rpc;
    final checked = <(String, int, int, int?)>{};
    try {
      while (identical(_rpc, rpc) && !_disposed) {
        var attempted = false;
        for (final room in [...groups]) {
          if (!identical(_rpc, rpc) || _disposed) return;
          final id = room.roomId;
          final seen = _groupSeen[id] ?? 0;
          final latest = _latestSeq(room);
          if (groupUnreadMessageCount(room) != null ||
              !checked.add((id, seen, latest, room.authorityEpoch))) {
            continue;
          }
          attempted = true;
          try {
            final count = await _countUnreadGroupMessages(
              rpc,
              room,
              seen,
              latest,
            );
            if (!identical(_rpc, rpc) || _disposed) return;
            final current = groupById(id);
            if (count != null &&
                current != null &&
                current.authorityEpoch == room.authorityEpoch &&
                _latestSeq(current) >= latest &&
                (_groupSeen[id] ?? 0) == seen) {
              _groupUnreadCounts[id] = (
                seen: seen,
                latest: latest,
                epoch: room.authorityEpoch,
                count: count,
              );
              notifyListeners();
            }
          } catch (_) {
            // A later roster refresh retries rooms whose log is unavailable.
          }
        }
        if (!attempted) return;
      }
    } finally {
      if (identical(_groupUnreadRequest, rpc)) _groupUnreadRequest = null;
    }
  }

  Future<int?> _countUnreadGroupMessages(
    HermesRpc rpc,
    GroupRoom room,
    int seen,
    int latest,
  ) async {
    final cached = _groupUnreadCounts[room.roomId];
    final canContinue =
        cached != null &&
        cached.seen == seen &&
        cached.epoch == room.authorityEpoch &&
        cached.latest < latest;
    var cursor = canContinue ? cached.latest : seen;
    var count = canContinue ? cached.count : 0;
    final live = _groupChats[room.roomId];
    if (live != null &&
        live.room.authorityEpoch == room.authorityEpoch &&
        live.lastSeq >= latest &&
        live.log.first.seq <= cursor + 1) {
      return min(
        100,
        count +
            live.log
                .where(
                  (event) =>
                      event.seq > cursor &&
                      event.seq <= latest &&
                      _isGroupReply(event),
                )
                .length,
      );
    }
    final profile = groupProfile;
    while (cursor < latest) {
      if (openGroup == room.roomId || (_groupSeen[room.roomId] ?? 0) != seen) {
        return null;
      }
      final response = await rpc.request('groups.log', {
        'profile': profile,
        'room_id': room.roomId,
        'since_seq': cursor,
        'limit': 200,
      });
      if (!identical(_rpc, rpc) ||
          response is! Map ||
          response['events'] is! List) {
        return null;
      }
      final events =
          (response['events'] as List)
              .map(GroupEvent.fromJson)
              .nonNulls
              .where((event) => event.seq > cursor)
              .toList()
            ..sort((a, b) => a.seq.compareTo(b.seq));
      if (events.isEmpty) return null;
      for (final event in events) {
        if (event.seq != cursor + 1) return null;
        cursor = event.seq;
        if (_isGroupReply(event)) count++;
        if (cursor == latest || count == 100) return count;
      }
    }
    return count;
  }

  static bool _isGroupReply(GroupEvent event) =>
      event.isMemberMessage &&
      (event.text.trim().isNotEmpty || event.attachments.isNotEmpty);

  bool isGroupWorking(GroupRoom r) => _groupChats[r.roomId]?.busy ?? false;

  /// Newest message of a room the app has open; null before it is loaded.
  String? groupPreview(GroupRoom r) {
    final p = _groupChats[r.roomId]?.preview ?? '';
    return p.isEmpty ? null : p;
  }

  DateTime? groupLastActive(GroupRoom r) =>
      _groupChats[r.roomId]?.lastActive ?? r.updatedAt ?? r.createdAt;

  bool _groupMatches(GroupRoom r) {
    final q = foldHobName(query);
    if (q.isEmpty) return true;
    return foldAccents(r.name).contains(q) ||
        r.members.any(
          (m) =>
              foldAccents(m.handle).contains(q) ||
              foldAccents(memberName(m)).contains(q),
        );
  }

  /// Rooms that match the search, newest activity first.
  List<GroupRoom> get visibleGroups {
    final list = groups.where(_groupMatches).toList()
      ..sort((a, b) {
        final ta = groupLastActive(a)?.millisecondsSinceEpoch ?? 0;
        final tb = groupLastActive(b)?.millisecondsSinceEpoch ?? 0;
        return tb.compareTo(ta);
      });
    return list;
  }

  /// Returns the live chat for [room], loading it on first use.
  GroupChatController groupChatFor(GroupRoom room) {
    final existing = _groupChats[room.roomId];
    if (existing != null) return existing;
    final account = _historyAccount;
    final history = _offlineHistory;
    final c = GroupChatController(
      rpc: _rpc!,
      loadHistory: account == null || history == null
          ? null
          : () => history.group(account, room.roomId),
      saveHistory: account == null || history == null
          ? null
          : (log) => history.saveGroup(account, room.roomId, log),
      profile: groupProfile,
      room: room,
      onChanged: (chat) {
        final i = groups.indexWhere((r) => r.roomId == chat.roomId);
        if (i >= 0) {
          final previous = groups[i];
          groups[i] = chat.room.copyWith(latestSeq: chat.lastSeq);
          if (account != null &&
              (previous.name != chat.room.name ||
                  !listEquals(
                    previous.members.map((member) => member.memberId).toList(),
                    chat.room.members.map((member) => member.memberId).toList(),
                  ))) {
            unawaited(history?.saveRooms(account, groups));
          }
        }
        if (openGroup == chat.roomId) markGroupSeen(chat.roomId);
        unawaited(_refreshGroupUnreadCounts());
        notifyListeners();
      },
      onLoaded: (chat) {
        _onGroupActivity(chat.room, chat.log, chat.driver);
        if (!chat.busy) _releaseBackgroundTime();
      },
      onSent: () => unawaited(_askNotificationPermissionOnce()),
    );
    _groupChats[room.roomId] = c;
    unawaited(c.start());
    return c;
  }

  void setOpenGroup(String? roomId) {
    final prev = openGroup;
    openGroup = roomId;
    if (roomId != null) {
      markGroupSeen(roomId, opened: true);
      unawaited(_notifier.clear(NotifyTarget.group(roomId).key));
    }
    if (prev != null && prev != roomId) markGroupSeen(prev);
    Future.microtask(notifyListeners);
  }

  void markGroupSeen(String roomId, {bool opened = false}) {
    final r = groupById(roomId);
    if (r == null || locked || (!appActive && !opened)) return;
    _groupSeen[roomId] = _latestSeq(r);
    _reads?.mark(_roomKey(r), _groupSeen[roomId]!);
    unawaited(_saveGroupSeen());
  }

  /// Name for a new room: the members' titles, made unique among the rooms.
  String groupNameFor(List<Hob> members) {
    final base = members.map((b) => b.displayName).join(', ');
    final taken = groups.map((r) => r.name).toSet();
    if (!taken.contains(base)) return base;
    for (var i = 2; ; i++) {
      final name = '$base ($i)';
      if (!taken.contains(name)) return name;
    }
  }

  /// Seats [members] (two to six Hobs) in a new room.
  Future<GroupRoom> createGroup(List<Hob> members, {String? name}) async {
    final rpc = _connected;
    final res = await rpc.requestWith('groups.create', {
      'profile': groupProfile,
      'room_id': uuidV4(),
      'name': (name?.trim().isNotEmpty ?? false)
          ? name!.trim()
          : groupNameFor(members),
      'members': [for (final b in members) GroupMember.localSeat(b.name)],
    }, timeout: const Duration(seconds: 30));
    final room = res is Map ? GroupRoom.fromJson(res['room']) : null;
    if (room == null) throw StateError(Strings.current.groupCreateFailed);
    if (_disposed || !identical(rpc, _rpc)) {
      throw StateError(Strings.current.groupCreateFailed);
    }
    groups = [room, ...groups.where((r) => r.roomId != room.roomId)];
    final account = _historyAccount;
    if (account != null) unawaited(_offlineHistory?.saveRooms(account, groups));
    _groupSeen[room.roomId] = room.latestSeq;
    _groupCursor[room.roomId] = room.latestSeq;
    unawaited(_saveGroupSeen());
    notifyListeners();
    return room;
  }

  /// Drops a disbanded room from the list.
  void forgetGroup(String roomId) {
    groups = groups.where((r) => r.roomId != roomId).toList();
    final account = _historyAccount;
    if (account != null) unawaited(_offlineHistory?.saveRooms(account, groups));
    _groupChats.remove(roomId)?.dispose();
    _groupSeen.remove(roomId);
    _groupUnreadCounts.remove(roomId);
    _groupCursor.remove(roomId);
    _groupActionsAlerted.remove(roomId);
    unawaited(_saveGroupSeen());
    if (openGroup == roomId) openGroup = null;
    notifyListeners();
  }

  // --- scheduled jobs ---------------------------------------------------
  // The dashboard's REST routes (`/api/cron/...`) read and change jobs; a new
  // job is created over the socket with `cron.manage add`, the way the
  // dashboard's bot rail does it.

  /// The Hob's jobs, paused ones included. Servers without the REST routes
  /// answer through `cron.manage list`.
  Future<List<CronJob>> cronJobs(Hob hob) async {
    final http = _http;
    if (http == null) return [];
    try {
      final res = await http.getJson(
        '/api/cron/jobs',
        query: {'profile': hob.name},
      );
      final rows = res is List ? res : (res is Map ? res['jobs'] : null);
      if (rows is List) {
        return rows
            .whereType<Map>()
            .where((j) => j['profile'] == null || j['profile'] == hob.name)
            .map(
              (j) => CronJob.fromJson(
                Map<String, dynamic>.from(j),
                profile: hob.name,
              ),
            )
            .toList();
      }
    } on HermesHttpException catch (e) {
      if (e.statusCode != 404 && e.statusCode != 405) rethrow;
    }
    return _cronJobsOverRpc(hob);
  }

  Future<List<CronJob>> _cronJobsOverRpc(Hob hob) async {
    final rpc = _rpc;
    if (rpc == null) return [];
    await rpc.connect();
    final res = await rpc.requestWith('cron.manage', {
      'action': 'list',
      'profile': hob.name,
      'include_disabled': true,
    }, timeout: const Duration(seconds: 30));
    if (res is! Map) return [];
    if (res['success'] == false && res['error'] != null) {
      throw Exception(res['error'].toString());
    }
    final jobs = res['jobs'];
    if (jobs is! List) return [];
    return jobs
        .whereType<Map>()
        .map((j) => CronJob.fromJson(Map<String, dynamic>.from(j)))
        .toList();
  }

  String _cronPath(CronJob job, [String action = '']) =>
      '/api/cron/jobs/${Uri.encodeComponent(job.id)}$action';

  /// True means the request was accepted. Only a later ledger read can
  /// confirm cancellation. Never retry this POST: Hermes targets the job's
  /// current execution, which may have changed since the confirmation.
  Future<bool> stopCron(
    Hob hob,
    CronJob job, {
    required String accountId,
  }) async {
    final http = _http;
    bool validSession() =>
        !_disposed &&
        !locked &&
        phase == AuthPhase.signedIn &&
        identical(http, _http) &&
        activeId == accountId;
    if (http == null ||
        !validSession() ||
        !job.canStop ||
        job.profile != hob.name ||
        hob.name.trim().isEmpty ||
        hob.name.toLowerCase() == 'all' ||
        job.id.isEmpty ||
        job.id == '.' ||
        job.id == '..') {
      throw StateError(Strings.current.chatNotReady);
    }
    final jobs = await cronJobs(hob);
    if (!validSession()) throw StateError(Strings.current.chatNotReady);
    final current = jobs.where((j) => j.id == job.id).singleOrNull;
    if (current == null ||
        !current.canStop ||
        current.executionId != job.executionId) {
      return false;
    }
    final result = await http.postJson(
      _cronPath(job, '/cancel'),
      null,
      query: {'profile': hob.name},
      timeout: const Duration(seconds: 10),
    );
    if (!validSession() ||
        result is! Map ||
        result['success'] != true ||
        result['job_id'] != job.id ||
        result['cancelled'] is! bool ||
        (result['profile'] != null && result['profile'] != hob.name) ||
        (result['cancelled'] == true &&
            result['execution_id'] != job.executionId)) {
      throw StateError(Strings.current.cronUnknown);
    }
    return result['cancelled'] == true;
  }

  /// Pauses a job or lets it run on its schedule again.
  Future<void> setCronEnabled(CronJob job, bool enabled) async {
    final http = _http;
    if (http == null) throw StateError(Strings.current.chatNotReady);
    await http.postJson(
      _cronPath(job, enabled ? '/resume' : '/pause'),
      null,
      query: {'profile': ?job.profile},
    );
  }

  /// Runs a job now, besides its schedule. The server answers only once the
  /// run is over, which can take minutes: this returns as soon as the run
  /// is under way and leaves the request to finish on its own. Errors that
  /// come back at once (an unknown job) are thrown.
  Future<void> triggerCron(CronJob job) async {
    final http = _http;
    if (http == null) throw StateError(Strings.current.chatNotReady);
    final run = http.postJson(
      _cronPath(job, '/trigger'),
      null,
      query: {'profile': ?job.profile},
      timeout: const Duration(hours: 24),
    );
    final quick = await Future.any<Object?>([
      run.then<Object?>((_) => null),
      Future<Object?>.delayed(const Duration(seconds: 3), () => _stillRunning),
    ]);
    if (identical(quick, _stillRunning)) {
      // A late failure has no one to tell; the run history shows it.
      unawaited(run.then<void>((_) {}, onError: (_) {}));
    }
  }

  static const _stillRunning = Object();

  Future<void> deleteCron(CronJob job) async {
    final http = _http;
    if (http == null) throw StateError(Strings.current.chatNotReady);
    await http.deleteJson(_cronPath(job), query: {'profile': ?job.profile});
  }

  /// The job's latest runs, newest first.
  Future<List<CronRun>> cronRuns(CronJob job, {int limit = 20}) async {
    final http = _http;
    if (http == null) return [];
    final res = await http.getJson(
      _cronPath(job, '/runs'),
      query: {'limit': '$limit', 'profile': ?job.profile},
    );
    final rows = res is Map ? res['runs'] : res;
    if (rows is! List) return [];
    final runs = rows
        .whereType<Map>()
        .where(
          (r) =>
              (job.profile == null ||
                  r['profile'] == null ||
                  r['profile'] == job.profile) &&
              (r['cron_job_id'] == null || r['cron_job_id'] == job.id),
        )
        .map((r) => CronRun.fromJson(Map<String, dynamic>.from(r)))
        .toList();
    runs.sort(
      (a, b) =>
          (b.startedAt ?? DateTime(0)).compareTo(a.startedAt ?? DateTime(0)),
    );
    return runs;
  }

  /// Schedules a new job for [hob] the way the dashboard's bot rail does:
  /// tagged `[bot:<profile>]`, run by that profile, its output kept in the
  /// run history or sent to the Hob's chat ([toChat]), which answers it.
  /// [repeat] stops it after that many runs; [continuity] shows each run
  /// the previous one's output.
  Future<void> createCron(
    Hob hob, {
    required String name,
    required String schedule,
    required String prompt,
    int? repeat,
    bool continuity = false,
    bool toChat = false,
  }) async {
    final rpc = _rpc;
    if (rpc == null) throw StateError(Strings.current.chatNotReady);
    await rpc.connect();
    final res = await rpc.requestWith('cron.manage', {
      'action': 'add',
      'name': '[bot:${hob.name}] ${name.trim()}',
      'schedule': schedule.trim(),
      'prompt': prompt.trim(),
      'profile': hob.name,
      'repeat': ?repeat,
      if (continuity) 'continuity': true,
      if (toChat) 'deliver': 'bot-chat',
    }, timeout: const Duration(seconds: 30));
    if (res is Map && res['success'] == false) {
      throw Exception(
        (res['error'] ?? res['message'] ?? Strings.current.jobCreateFailed)
            .toString(),
      );
    }
  }

  void onAppResumed() {
    final hiddenAt = _hiddenAt;
    _hiddenAt = null;
    setAppActive(true);
    unawaited(_backgroundTime.end());
    unawaited(_refreshNotificationPermission());
    if (biometricLock &&
        phase == AuthPhase.signedIn &&
        hiddenAt != null &&
        DateTime.now().difference(hiddenAt) >= relockAfter) {
      locked = true;
      notifyListeners();
    }
    unawaited(_refreshBiometricKind());
    reconnect();
  }

  /// Reconnects the socket now (skipping its backoff) and refreshes the
  /// lists: after the app returns to the screen or the network comes back.
  void reconnect() {
    for (final chat in _chats.values) {
      chat.checkPromptExpiry();
    }
    _rpc?.reconnectNow();
    if (phase == AuthPhase.signedIn) unawaited(refreshHobs(silent: true));
    for (final c in _groupChats.values) {
      unawaited(c.refresh());
    }
  }

  /// The app left the screen (backgrounded, minimized).
  void onAppHidden() {
    if (_authenticating) return;
    _hiddenAt ??= DateTime.now();
    setAppActive(false);
    // A reply still streaming (in a chat, a watched Hob or a group) gets
    // iOS's short grace period to finish and notify; there is no keep-alive
    // beyond that.
    if (_anyBusy) unawaited(_backgroundTime.begin());
  }

  bool get _anyBusy =>
      _chats.values.any((c) => c.busy) || _groupChats.values.any((c) => c.busy);

  /// Whether the app is on screen and focused (macOS: the window is key).
  void setAppActive(bool value) {
    if (_authenticating && !value) return;
    if (appActive == value) return;
    appActive = value;
    if (value && openHob != null) {
      unawaited(_notifier.clear(NotifyTarget.hob(openHob!).key));
    }
    if (value && openGroup != null) {
      markGroupSeen(openGroup!);
      unawaited(_notifier.clear(NotifyTarget.group(openGroup!).key));
    }
  }

  void _releaseBackgroundTime() {
    if (_anyBusy) return;
    unawaited(_backgroundTime.end());
  }

  // --- notifications -------------------------------------------------------

  Future<void> _initNotifications() async {
    try {
      final p = await SharedPreferences.getInstance();
      final saved = p.getString(_privacyKey);
      notificationPrivacy = NotificationPrivacy.values
          .where((mode) => mode.name == saved).firstOrNull ??
          (saved == null ? NotificationPrivacy.standard : NotificationPrivacy.private);
      notificationsEnabled = p.getBool(_notificationsKey) ?? true;
      _permissionAsked = p.getBool(_notificationsAskedKey) ?? false;
    } catch (_) {}
    _tapSub ??= _notifier.taps.listen(openChatFromNotification);
    final launchedFor = await _notifier.init();
    if (launchedFor != null) _setPending(launchedFor);
    if (_permissionAsked) await _refreshNotificationPermission();
  }

  /// Whether a notification for [hob] would tell the user anything new: not
  /// when they are looking at that chat right now.
  bool _chatVisible(String hob) => appActive && !locked && openHob == hob;

  /// A stream can omit the inbound prompt. The stored turn distinguishes
  /// a private reply to another Hob from a scheduled result for the user.
  Future<ExternalTurn> _externalTurn(Hob hob, String storedId) async {
    final http = _http;
    if (http == null) return ExternalTurn.other;
    final res = await http.getJson(
      '/api/sessions/${Uri.encodeComponent(storedId)}/messages',
      query: {'profile': hob.name, 'limit': '40', 'order': 'latest'},
    );
    final rows = res is Map ? res['messages'] : null;
    if (rows is! List) return ExternalTurn.other;
    for (final r in rows.reversed.whereType<Map>()) {
      if (r['role'] != 'user') continue;
      final text = (r['content'] ?? r['text'])?.toString() ?? '';
      if (r['display_kind'] != 'hidden' &&
          ScheduledOutput.parse(text) != null) {
        return ExternalTurn.scheduled;
      }
      final turn = SystemTurn.parse(
        text,
        kind: r['display_kind']?.toString(),
        meta: r['display_metadata'],
      );
      return turn?.turn.kind == SystemTurnKind.agentMessage
          ? ExternalTurn.hob
          : ExternalTurn.other;
    }
    return ExternalTurn.other;
  }

  void _onAlert(Hob hob, HobAlert alert) {
    if (!notificationsEnabled || _chatVisible(hob.name)) return;
    unawaited(_showAlert(hob, alert));
  }

  Future<void> _showAlert(Hob hob, HobAlert alert) async {
    // Firebase presents background alerts for subscribed mobile devices.
    // Scheduled results only travel over the chat connection.
    final mobile =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    if (!appActive &&
        alert.kind != AlertKind.scheduledReply &&
        (mobile || alert.kind == AlertKind.approval)) {
      final http = _http;
      await _crewPushWork;
      if (_disposed ||
          !identical(http, _http) ||
          !notificationsEnabled ||
          _chatVisible(hob.name)) {
        return;
      }
      final push = _crewPushSubscription;
      if (push != null &&
          identical(push.$1, http) &&
          push.$2 == _pushFid &&
          DateTime.now().difference(push.$4) < const Duration(days: 30)) {
        return;
      }
    }
    if (!alert.blocking) _releaseBackgroundTime();
    final content = notificationContent(
      privacy: notificationPrivacy,
      name: hob.displayName,
      text: alert.text,
      label: switch (alert.kind) {
        AlertKind.approval => Strings.current.notifyApprovalNeeded,
        AlertKind.clarify => Strings.current.notifyQuestion,
        AlertKind.reply => Strings.current.notifyReplyDone,
        AlertKind.scheduledReply => Strings.current.notifyScheduled,
      },
    );
    await _notifier.show(
      key: NotifyTarget.hob(hob.name).key,
      title: content.title,
      body: content.body,
      blocking: alert.blocking,
    );
  }

  bool _groupVisible(String roomId) =>
      appActive && !locked && openGroup == roomId;

  /// Looks at rooms the app has no live chat for, when their log grew past
  /// what was already looked at or `groups.changed` named them:
  /// `groups.state` (pending actions) and `groups.log` from the cursor.
  /// One room after another; rooms with a live chat report themselves.
  Future<void> _peekGroups() async {
    final rpc = _rpc;
    if (rpc == null || _peekingGroups) return;
    _peekingGroups = true;
    final checked = <String>{};
    try {
      while (true) {
        final due = groups.where(
          (r) =>
              !_groupChats.containsKey(r.roomId) &&
              !checked.contains(r.roomId) &&
              (_groupAttention[r.roomId] == null ||
                  _groupAttention[r.roomId]?.$1 != r.authorityEpoch ||
                  _changedRooms.contains(r.roomId) ||
                  r.latestSeq > (_groupCursor[r.roomId] ?? r.latestSeq)),
        );
        if (due.isEmpty) break;
        final room = due.first;
        checked.add(room.roomId);
        _changedRooms.remove(room.roomId);
        try {
          await _peekGroup(rpc, room);
        } catch (_) {
          // Best effort: the next roster refresh looks again.
          _groupCursor[room.roomId] = room.latestSeq;
        }
        if (!identical(rpc, _rpc) || _disposed) return;
      }
    } finally {
      _peekingGroups = false;
    }
  }

  Future<void> _peekGroup(HermesRpc rpc, GroupRoom room) async {
    final params = {'profile': groupProfile, 'room_id': room.roomId};
    final state = await rpc.request('groups.state', params);
    if (_disposed || !identical(rpc, _rpc) || state is! Map) return;
    final current = GroupRoom.fromJson(state['room']) ?? room;
    final driver = GroupDriver.fromJson(state['driver_status']);
    final cursor = _groupCursor[room.roomId] ?? current.latestSeq;
    var events = const <GroupEvent>[];
    if (current.latestSeq > cursor) {
      // Only the newest few matter for one notification.
      final since = max(cursor, current.latestSeq - 50);
      final res = await rpc.request('groups.log', {
        ...params,
        'since_seq': since,
        'limit': 50,
      });
      if (res is Map) {
        events = (res['events'] as List? ?? const [])
            .map(GroupEvent.fromJson)
            .nonNulls
            .toList();
      }
    }
    if (_disposed || !identical(rpc, _rpc)) return;
    _onGroupActivity(current, events, driver);
    // The log is in; the cursor never stays behind the room.
    if ((_groupCursor[room.roomId] ?? 0) < current.latestSeq) {
      _groupCursor[room.roomId] = current.latestSeq;
    }
  }

  /// Notifies about a room's new member messages ([events] after the
  /// cursor) and its new pending actions, unless the room is on screen.
  /// Everything passed in counts as looked at, shown or not.
  void _onGroupActivity(
    GroupRoom room,
    Iterable<GroupEvent> events,
    GroupDriver? driver,
  ) {
    final id = room.roomId;
    var newest = 0;
    for (final e in events) {
      if (e.seq > newest) newest = e.seq;
    }
    final cursor = _groupCursor[id];
    final fresh = cursor == null
        ? const <GroupEvent>[]
        : [
            for (final e in events)
              if (e.seq > cursor &&
                  e.isMemberMessage &&
                  e.text.trim().isNotEmpty)
                e,
          ];
    if (cursor == null || newest > cursor) {
      _groupCursor[id] = max(newest, cursor == null ? room.latestSeq : 0);
    }
    final actions = [
      for (final a in driver?.actions ?? const <GroupAction>[])
        if (a.kind == 'approval' || a.kind == 'retry') a,
    ];
    final approvals = actions
        .where((action) => action.kind == 'approval')
        .toList();
    String actionKey(GroupAction a) =>
        '${a.kind}:${a.memberId}:${a.taskId}:${a.generation}:${a.requestId}';
    // A room looked at before in this run has no actions alerted yet.
    final known =
        _groupActionsAlerted[id] ?? (cursor == null ? null : <String>{});
    final previous = _groupAttention[id];
    _groupAttention[id] = (room.authorityEpoch, approvals);
    if (previous?.$1 != room.authorityEpoch ||
        !listEquals(
          previous?.$2.map(actionKey).toList(),
          approvals.map(actionKey).toList(),
        )) {
      notifyListeners();
    }
    final keys = {for (final a in actions) actionKey(a)};
    final newActions = known == null
        ? const <GroupAction>[]
        : [
            for (final a in actions)
              if (!known.contains(actionKey(a))) a,
          ];
    // Only what is still pending stays known: an answered action is gone.
    _groupActionsAlerted[id] = keys;
    if (cursor == null && known == null) return; // first sight: seed only
    if (fresh.isEmpty && newActions.isEmpty) return;
    if (!notificationsEnabled || _groupVisible(id)) return;
    final action = newActions.where((a) => a.kind == 'approval').firstOrNull ??
        newActions.firstOrNull;
    final memberId = action?.memberId ?? fresh.last.actorId;
    final member = room.members.where((m) => m.memberId == memberId).firstOrNull;
    final content = notificationContent(
      privacy: notificationPrivacy,
      name: member == null ? room.name : '${memberName(member)} · ${room.name}',
      text: action?.description ?? fresh.last.text,
      label: switch (action?.kind) {
        'approval' => Strings.current.notifyGroupApproval,
        null => Strings.current.notifyGroupMessage,
        _ => Strings.current.notifyGroupFailed,
      },
    );
    unawaited(
      _notifier.show(
        key: NotifyTarget.group(id).key,
        title: content.title,
        body: content.body,
        blocking: newActions.isNotEmpty,
      ),
    );
  }

  /// The first prompt the user sends is when a notification starts to make
  /// sense ("tell me when it's done"), so that is when the system asks.
  Future<void> _askNotificationPermissionOnce() async {
    if (_permissionAsked || !notificationsEnabled) return;
    _permissionAsked = true;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_notificationsAskedKey, true);
    } catch (_) {}
    final granted = await _notifier.requestPermission();
    _syncPushRegistration(granted);
    if (notificationsBlocked != !granted) {
      notificationsBlocked = !granted;
      notifyListeners();
    }
  }

  Future<void> _refreshNotificationPermission() async {
    if (!_permissionAsked) return;
    final ok = await _notifier.permitted();
    if (ok != null) {
      _syncPushRegistration(ok);
      final http = _http;
      if (!ok && http != null) unawaited(_setCrewPush(http, enabled: false));
    }
    if (ok == null) return;
    if (notificationsBlocked == !ok) {
      if (ok) _refreshCrewPush();
      return;
    }
    notificationsBlocked = !ok;
    if (ok) _refreshCrewPush();
    notifyListeners();
  }

  /// Settings switch. Turning it on asks the system for permission; the
  /// switch stays on even when the system refuses, and [notificationsBlocked]
  /// tells the user where to fix it.
  Future<void> setNotificationsEnabled(bool value) async {
    notificationsEnabled = value;
    if (!value) {
      final http = _http;
      if (http != null) unawaited(_setCrewPush(http, enabled: false));
      _syncPushRegistration(false);
    }
    notifyListeners();
    if (value) {
      // What happened while they were off is not news.
      for (final r in groups) {
        _groupCursor[r.roomId] = _latestSeq(r);
      }
    }
    _syncWatchers();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_notificationsKey, value);
      if (value) await p.setBool(_notificationsAskedKey, true);
    } catch (_) {}
    if (!value) return;
    _permissionAsked = true;
    final granted = await _notifier.requestPermission();
    _syncPushRegistration(granted);
    notificationsBlocked = !granted;
    notifyListeners();
  }

  void _syncPushRegistration(bool permitted) {
    final update = _updatePushRegistration;
    if (update == null || !_permissionAsked) return;
    final enabled = notificationsEnabled && permitted;
    _pushRegistration = _pushRegistration.then((_) async {
      if (_pushRegistered == enabled) return;
      try {
        await update(enabled);
        _pushRegistered = enabled;
        if (enabled) _refreshCrewPush();
      } catch (_) {
        // A failed network operation can be retried on the next resume.
        _pushRegistered = null;
        debugPrint('Could not update push notification registration.');
      }
    });
  }

  void setPushInstallation(String fid) {
    _pushFid = fid;
    _refreshCrewPush();
  }

  void _refreshCrewPush() {
    final http = _http;
    if (!_disposed &&
        http != null &&
        phase == AuthPhase.signedIn &&
        notificationsEnabled &&
        _permissionAsked &&
        !notificationsBlocked) {
      unawaited(_setCrewPush(http, enabled: true));
    }
  }

  Future<void> _setCrewPush(HermesHttp http, {required bool enabled}) {
    final fid = _pushFid;
    if (fid == null) return Future.value();
    final code =
        languageCode ??
        Strings.resolve(PlatformDispatcher.instance.locales).languageCode;
    final language = code == 'cs' ? 'cs' : 'en';
    _crewPushWork = _crewPushWork.then((_) async {
      final preferences = (
        privacy: notificationPrivacy.name,
        hobNames: <String, String>{
          if (enabled && notificationPrivacy != NotificationPrivacy.private)
            for (final hob in hobs)
              if (RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$').hasMatch(hob.name))
                hob.name: String.fromCharCodes(hob.displayName.runes.take(80)),
        },
      );
      final signature = jsonEncode([language, preferences.privacy, preferences.hobNames]);
      final current = _crewPushSubscription;
      if (enabled &&
          current != null &&
          identical(current.$1, http) &&
          current.$2 == fid &&
          !privacyPending && current.$3 == signature &&
          DateTime.now().difference(current.$4) < const Duration(hours: 6)) {
        return;
      }
      if (!enabled && identical(current?.$1, http)) {
        _crewPushSubscription = null;
      }
      if (enabled &&
          (!identical(_http, http) ||
              !notificationsEnabled ||
              notificationsBlocked ||
              phase != AuthPhase.signedIn ||
              _disposed)) {
        return;
      }
      try {
        final subscribed = await _updateCrewPush(http, fid, language, enabled, preferences);
        if (subscribed &&
            enabled &&
            identical(_http, http) &&
            fid == _pushFid) {
          _crewPushSubscription = (http, fid, signature, DateTime.now());
          if (privacyPending && !_disposed) {
            privacyPending = false;
            notifyListeners();
          }
        }
      } catch (_) {
        if (enabled && identical(_http, http) && !_disposed) {
          privacyPending = true;
          notifyListeners();
        }
      }
    });
    return _crewPushWork;
  }

  static String _pushTag(String value) =>
      sha256.convert(utf8.encode(value)).toString();

  void openPushActivity(Map<String, dynamic> data) {
    final crew = data['crew'];
    final hob = data['hob'];
    final tag = RegExp(r'^[a-f0-9]{64}$');
    if (!notificationsEnabled ||
        !const {'hob_approval', 'hob_activity'}.contains(data['kind']) ||
        crew is! String ||
        !tag.hasMatch(crew) ||
        hob is! String ||
        !tag.hasMatch(hob)) {
      return;
    }
    _pendingPush = (crew, hob);
    notifyListeners();
  }

  /// The user tapped a notification ([NotifyTarget.key]): open that Hob's
  /// or group's chat as soon as the app is unlocked.
  void openChatFromNotification(String payload) {
    _setPending(payload.split('#').first);
    notifyListeners();
  }

  void _setPending(String payload) {
    final target = NotifyTarget.parse(payload);
    if (target == null) return;
    pendingChat = target.isGroup ? null : target.id;
    pendingGroup = target.isGroup ? target.id : null;
  }

  /// The hob to open for a tapped notification, once it can be shown: the
  /// app is signed in and unlocked and the roster knows the hob. Consumes it.
  Hob? takePendingChat() {
    if (phase != AuthPhase.signedIn || locked) return null;
    final push = _pendingPush;
    final host = _http?.baseUrl.host;
    if (push != null && host != null) {
      if (_pushTag(host) != push.$1) {
        _pendingPush = null;
      } else {
        for (final hob in hobs) {
          if (_pushTag('$host\x00${hob.name}') == push.$2) {
            _pendingPush = null;
            pendingChat = null;
            return hob;
          }
        }
        if (hobs.isNotEmpty && !loadingHobs) _pendingPush = null;
      }
    }
    final name = pendingChat;
    if (name == null) return null;
    final hob = hobNamed(name);
    if (hob == null) {
      // Not in the roster (yet): wait for it, unless it is gone for good.
      if (hobs.isNotEmpty && !loadingHobs) pendingChat = null;
      return null;
    }
    pendingChat = null;
    return hob;
  }

  /// The group to open for a tapped notification, once it can be shown:
  /// signed in, unlocked and the room is listed. Consumes it.
  GroupRoom? takePendingGroup() {
    final id = pendingGroup;
    if (id == null || phase != AuthPhase.signedIn || locked) return null;
    final room = groupById(id);
    if (room == null) {
      // Rooms not loaded yet: wait; otherwise it is gone (or unsupported).
      if (groupsSupported == false ||
          (groupsSupported == true && !_loadingGroups)) {
        pendingGroup = null;
      }
      return null;
    }
    pendingGroup = null;
    return room;
  }

  // --- biometrics ----------------------------------------------------------

  /// The user may have enrolled or removed a face/finger in the meantime.
  Future<void> _refreshBiometricKind() async {
    final kind = await _biometrics.available();
    if (kind == biometricKind) return;
    biometricKind = kind;
    notifyListeners();
  }

  /// Runs the system prompt; throws [BiometricException] when it does not
  /// let the user in.
  Future<void> _verify() async {
    _authenticating = true;
    try {
      await _biometrics.authenticate(Strings.current.biometricReason);
    } finally {
      _authenticating = false;
    }
  }

  /// Lifts the lock screen once the user is verified.
  Future<void> unlock() async {
    await _verify();
    locked = false;
    _hiddenAt = null;
    notifyListeners();
  }

  /// Turning the lock on asks for the biometric first, so nobody enables
  /// something their device then refuses.
  Future<void> setBiometricLock(bool value) async {
    if (value == biometricLock) return;
    if (value) await _verify();
    biometricLock = value;
    await _store.setBiometricLock(value);
    notifyListeners();
  }

  /// The login screen can sign in with a biometric instead of the password:
  /// the lock is on and the password is remembered.
  bool get canBiometricSignIn =>
      biometricLock &&
      biometricKind != null &&
      _password != null &&
      username.isNotEmpty;

  /// Verifies the user, then signs in with the remembered password.
  Future<void> biometricSignIn() async {
    final password = _password;
    if (password == null) return;
    await _verify();
    try {
      await login(serverUrl: serverUrl, username: username, password: password);
    } catch (e) {
      if (e is HermesHttpException && e.isUnauthorized) {
        // The server no longer takes it; do not offer it again.
        _password = null;
        await _store.savePassword(null);
        notifyListeners();
      }
      rethrow;
    }
  }

  // --- language ------------------------------------------------------------

  Future<void> _loadLanguage() async {
    try {
      final p = await SharedPreferences.getInstance();
      _applyLanguage(p.getString(_languageKey));
    } catch (_) {}
  }

  /// Switches the app language; null goes back to following the device.
  Future<void> setLanguage(String? code) async {
    if (code == languageCode) return;
    _applyLanguage(code);
    _refreshCrewPush();
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      if (code == null) {
        await p.remove(_languageKey);
      } else {
        await p.setString(_languageKey, code);
      }
    } catch (_) {}
  }

  void _applyLanguage(String? code) {
    final known = Strings.supportedLocales.any((l) => l.languageCode == code);
    languageCode = known ? code : null;
    Strings.current = Strings.forLocale(
      languageCode != null
          ? Locale(languageCode!)
          : Strings.resolve(PlatformDispatcher.instance.locales),
    );
  }

  // --- appearance ----------------------------------------------------------

  Future<void> _loadThemeMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final mode = switch (prefs.getString(_themeModeKey)) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
      if (_disposed || mode == _themeMode) return;
      _themeMode = mode;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (mode == _themeMode) return;
    _themeMode = mode;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mode == _themeMode) {
        await prefs.setString(_themeModeKey, mode.name);
      }
    } catch (_) {}
  }

  // --- local persistence ---------------------------------------------------

  String get _localKey => 'local::$serverUrl::$username';

  Future<void> _forgetLocal(ServerAccount account) async {
    try {
      await HobVoiceSettings.forgetAccount(account.id);
    } catch (_) {}
    try {
      final p = await SharedPreferences.getInstance();
      final prefix = 'local::${account.serverUrl}::${account.username}::';
      for (final k in p.getKeys().where((k) => k.startsWith(prefix)).toList()) {
        await p.remove(k);
      }
    } catch (_) {}
  }

  Future<void> _loadLocal() async {
    try {
      final p = await SharedPreferences.getInstance();
      final seen = p.getString('$_localKey::seen');
      _seen = seen == null
          ? {}
          : Map<String, int>.from(jsonDecode(seen) as Map);
      collapsed = (p.getStringList('$_localKey::collapsed') ?? const [])
          .toSet();
      sectionOrder = p.getStringList('$_localKey::sectionOrder') ?? [];
      final groupSeen = p.getString('$_localKey::groupSeen');
      _groupSeen = groupSeen == null
          ? {}
          : Map<String, int>.from(jsonDecode(groupSeen) as Map);
    } catch (_) {
      _groupSeen = {};
      _seen = {};
      collapsed = {};
      sectionOrder = [];
    }
  }

  Future<void> _saveSeen() async {
    try {
      final key = '$_localKey::seen';
      final value = jsonEncode(_seen);
      final p = await SharedPreferences.getInstance();
      await p.setString(key, value);
    } catch (_) {}
  }

  Future<void> _saveGroupSeen() async {
    try {
      final key = '$_localKey::groupSeen';
      final value = jsonEncode(_groupSeen);
      final p = await SharedPreferences.getInstance();
      await p.setString(key, value);
    } catch (_) {}
  }

  Future<void> _saveLocal() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList('$_localKey::collapsed', collapsed.toList());
      await p.setStringList('$_localKey::sectionOrder', sectionOrder);
    } catch (_) {}
  }

  static String describeError(Object e) {
    final s = Strings.current;
    if (e is HermesHttpException) {
      switch (e.statusCode) {
        case 401:
          return s.errorBadCredentials;
        case 404:
          return s.errorNoPasswordLogin;
        case 429:
          return s.errorTooManyAttempts;
        case 503:
          return s.errorServerDown;
      }
      return s.errorServer(e.message);
    }
    if (e is SocketException) return s.errorUnreachable(e.message);
    if (e is HandshakeException) return s.errorTls(e.message);
    if (e is TimeoutException) return s.errorTimeout;
    if (e == ServerAddressProblem.insecure) return s.serverRequiresHttps;
    if (e == ServerAddressProblem.invalid || e is FormatException) {
      return s.errorBadServerUrl;
    }
    if (e is StateError) return e.message;
    if (e is RpcException) {
      return switch (e.local) {
        RpcLocalFailure.notConnected => s.errorNotConnected,
        RpcLocalFailure.connectionClosed => s.errorConnectionClosed,
        RpcLocalFailure.timedOut => s.errorTimeout,
        null => e.message,
      };
    }
    return e.toString();
  }

  bool _disposed = false;

  /// Async work (a roster refresh, a reconnect) may finish after sign-out
  /// tore the state down; its last repaint is then a no-op.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _tapSub?.cancel();
    _teardown(clearCookies: false);
    super.dispose();
  }
}

/// Runs jobs one after another, with a short pause between them.
class _SerialQueue {
  Future<void> _tail = Future.value();

  static const _gap = Duration(milliseconds: 50);

  Future<void> run(Future<void> Function() job) {
    final next = _tail.then((_) async {
      try {
        await job();
      } catch (_) {
        // A failed job must not stop the ones after it.
      }
      await Future<void>.delayed(_gap);
    });
    _tail = next;
    return next;
  }
}
