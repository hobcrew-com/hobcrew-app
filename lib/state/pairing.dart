import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../api/hermes_http.dart';
import '../api/server_address.dart';

/// Why a scanned code cannot be used.
enum PairingFailure {
  /// Not a pairing code at all: another QR code, or a damaged one.
  notPairing,

  /// A pairing code in a format newer than this app knows.
  newerVersion,

  /// The server in the QR code needs a secure connection.
  insecureServer,

  /// A HobCrew code expired, was already used, or could not be exchanged.
  unavailable,
}

class PairingException implements Exception {
  const PairingException(this.failure);

  final PairingFailure failure;

  @override
  String toString() => 'PairingException(${failure.name})';
}

/// What a Hermes server's pairing QR code carries: where the server is and
/// how to sign in. hermes-box draws it with `./pair.sh`, as JSON:
///
///     {"v":1,"url":"https://agent.example.com","user":"admin","password":"..."}
class PairingCode {
  const PairingCode({
    required this.serverUrl,
    required this.username,
    required this.password,
    this.crewName = '',
    this.fromHobCrewLink = false,
  });

  /// The format this app reads.
  static const version = 1;

  final String serverUrl;
  final String username;
  final String password;
  final String crewName;
  final bool fromHobCrewLink;

  /// Reads either a HobCrew link or a self-hosted Hermes QR code.
  static Future<PairingCode> fromScan(String raw) async {
    final uri = Uri.tryParse(raw.trim());
    final link = uri == null ? null : MobilePairingLink.tryParse(uri);
    return link == null ? parse(raw) : link.redeem();
  }

  /// Reads the text of a scanned code. Throws a [PairingException] for
  /// anything that is not a complete pairing code.
  static PairingCode parse(String raw) {
    const notPairing = PairingException(PairingFailure.notPairing);
    final Object? decoded;
    try {
      decoded = jsonDecode(raw.trim());
    } on FormatException {
      throw notPairing;
    }
    if (decoded is! Map<String, dynamic>) throw notPairing;
    final v = decoded['v'];
    final url = decoded['url'];
    final user = decoded['user'];
    final password = decoded['password'];
    final crewName = decoded['crewName'];
    if (v is! int || url is! String) throw notPairing;
    if (v > version) throw const PairingException(PairingFailure.newerVersion);
    if (v != version || user is! String || password is! String) {
      throw notPairing;
    }
    if (user.trim().isEmpty || password.isEmpty) throw notPairing;
    try {
      parseServerAddress(url);
    } on ServerAddressProblem catch (problem) {
      if (problem == ServerAddressProblem.insecure) {
        throw const PairingException(PairingFailure.insecureServer);
      }
      throw notPairing;
    }
    return PairingCode(
      serverUrl: url.trim(),
      username: user.trim(),
      password: password,
      crewName: crewName is String ? crewName.trim() : '',
    );
  }
}

/// Only HobCrew's own web origin can exchange the code. The origin setting
/// is a build-time override for local development, never taken from a scan.
class MobilePairingLink {
  MobilePairingLink._(this.token);

  static final _origin = Uri.parse(
    const String.fromEnvironment(
      'HOBCREW_PAIRING_ORIGIN',
      defaultValue: 'https://hobcrew.com',
    ),
  );
  static const _crewDomain = String.fromEnvironment(
    'HOBCREW_PAIRING_APPS_DOMAIN',
    defaultValue: 'apps.hobcrew.com',
  );
  static final _tokenPattern = RegExp(r'^[a-zA-Z0-9_-]{43}$');

  final String token;

  static MobilePairingLink? tryParse(
    Uri uri, {
    bool allowAndroidIntent = false,
  }) {
    if (uri.userInfo.isNotEmpty || uri.hasQuery) return null;
    String? token;
    if (uri.scheme == _origin.scheme &&
        uri.host == _origin.host &&
        uri.port == _origin.port &&
        uri.path == '/pair') {
      token = uri.fragment;
    } else if (allowAndroidIntent &&
        uri.scheme == 'hobcrew' &&
        uri.host == 'pair' &&
        !uri.hasPort &&
        !uri.hasFragment &&
        uri.pathSegments.length == 1) {
      token = uri.pathSegments.single;
    }
    return token != null && _tokenPattern.hasMatch(token)
        ? MobilePairingLink._(token)
        : null;
  }

  Future<PairingCode> redeem() async {
    HermesHttp? http;
    try {
      http = HermesHttp(baseUrl: _origin);
      final response = await http.postJson('/api/mobile-pairing/redeem', {
        'token': token,
      });
      return _parseHostedPairing(response);
    } catch (_) {
      throw const PairingException(PairingFailure.unavailable);
    } finally {
      http?.close();
    }
  }
}

/// A request started on this Mac. Only the hash is shown to the user or web
/// page. The verifier stays in memory and travels only to the exchange API.
class DesktopPairingRequest {
  DesktopPairingRequest() : _verifier = _newVerifier();

  static String _newVerifier() {
    final random = Random.secure();
    return base64Url
        .encode(List.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
  }

  final String _verifier;
  late final String requestCode = sha256
      .convert(utf8.encode(_verifier))
      .toString();

  String get verificationCode => [
    for (
      var start = requestCode.length - 16;
      start < requestCode.length;
      start += 4
    )
      requestCode.substring(start, start + 4),
  ].join('-');

  static Uri get crewsUrl {
    final origin = MobilePairingLink._origin;
    return Uri(
      scheme: origin.scheme,
      host: origin.host,
      port: origin.port,
      path: '/crews',
    );
  }

  /// An unapproved or expired request can be checked again after the user
  /// confirms it in the browser. The server only releases credentials once.
  Future<PairingCode?> check() async {
    HermesHttp? http;
    try {
      http = HermesHttp(baseUrl: MobilePairingLink._origin);
      final response = await http.postJson('/api/mobile-pairing/redeem', {
        'desktopVerifier': _verifier,
      });
      return _parseHostedPairing(response);
    } on HermesHttpException catch (error) {
      if (error.statusCode == 410) return null;
      throw const PairingException(PairingFailure.unavailable);
    } catch (_) {
      throw const PairingException(PairingFailure.unavailable);
    } finally {
      http?.close();
    }
  }
}

PairingCode _parseHostedPairing(Object? response) {
  final result = PairingCode.parse(jsonEncode(response));
  final server = Uri.parse(result.serverUrl);
  if (server.scheme != 'https' ||
      !server.host.endsWith('.${MobilePairingLink._crewDomain}') ||
      server.userInfo.isNotEmpty ||
      server.port != 443 ||
      !(server.path.isEmpty || server.path == '/') ||
      server.hasQuery ||
      server.hasFragment) {
    throw const PairingException(PairingFailure.unavailable);
  }
  return PairingCode(
    serverUrl: result.serverUrl,
    username: result.username,
    password: result.password,
    crewName: result.crewName,
    fromHobCrewLink: true,
  );
}
