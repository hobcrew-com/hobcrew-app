import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/hermes_http.dart';
import '../l10n/strings.dart';

const _path = '/api/hobcrew/vibee';

class VibeeConnection extends StatefulWidget {
  const VibeeConnection({
    super.key,
    required this.http,
    required this.profile,
    this.openBrowser = _openBrowser,
  });

  final HermesHttp http;
  final String profile;
  final Future<bool> Function(Uri) openBrowser;

  static Future<bool> _openBrowser(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);

  @override
  State<VibeeConnection> createState() => _VibeeConnectionState();
}

class _VibeeConnectionState extends State<VibeeConnection>
    with WidgetsBindingObserver {
  String? _status;
  bool _requesting = false;
  Timer? _timer;
  Map<String, String> get _query => {'profile': widget.profile};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _status != null) {
      unawaited(_refresh());
    }
  }

  void _update(String? status) {
    if (!mounted) return;
    _timer?.cancel();
    setState(() {
      _status = status;
      _requesting = false;
    });
    if (status == 'pending' || status == 'busy' || status == 'verifying') {
      _timer = Timer(const Duration(seconds: 2), _refresh);
    }
  }

  Future<void> _refresh() async {
    if (_requesting) return;
    _requesting = true;
    try {
      final result = await widget.http.getJson(_path, query: _query);
      _update(result is Map ? result['status'] as String? : null);
    } catch (_) {
      _update(_status == null ? null : 'unavailable');
    }
  }

  Future<void> _connect() async {
    if (_requesting) return;
    setState(() => _requesting = true);
    try {
      final result = await widget.http.postJson(
        _path,
        null,
        query: _query,
        timeout: const Duration(seconds: 45),
      );
      if (!mounted) return;
      final url = result is Map ? result['authorization_url'] : null;
      if (url is String) {
        final uri = Uri.tryParse(url);
        if (uri == null ||
            !uri.isScheme('https') ||
            uri.host != 'vibee.one' ||
            uri.port != 443 ||
            uri.userInfo.isNotEmpty ||
            uri.path != '/oauth/authorize' ||
            !await widget.openBrowser(uri)) {
          _update('retry');
          return;
        }
      }
      _update(result is Map ? result['status'] as String? : 'retry');
    } catch (_) {
      _update('unavailable');
    }
  }

  Future<void> _cancel() async {
    if (_requesting) return;
    setState(() => _requesting = true);
    try {
      final result = await widget.http.deleteJson(_path, query: _query);
      _update(result is Map ? result['status'] as String? : 'retry');
    } catch (_) {
      _update('unavailable');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final (message, action) = switch (_status) {
      'connect' => (s.vibeeConnectHint, s.vibeeConnect),
      'pending' => (s.vibeeWaiting, s.vibeeOpenAgain),
      'busy' => (s.vibeeBusy, null),
      'verifying' => (s.vibeeVerifying, null),
      'connected' => (s.vibeeConnected, null),
      'access_required' => (s.vibeeAccessRequired, s.tryAgain),
      'unavailable' => (s.vibeeUnavailable, s.tryAgain),
      'retry' => (s.vibeeRetry, s.tryAgain),
      _ => (null, null),
    };
    if (message == null) return const SizedBox.shrink();
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Icon(
              _status == 'connected' ? Icons.check_circle_outline : Icons.link,
            ),
            const SizedBox(width: 8),
            Expanded(child: Semantics(liveRegion: true, child: Text(message))),
            if (_status == 'pending')
              IconButton(
                tooltip: MaterialLocalizations.of(context).cancelButtonLabel,
                onPressed: _requesting ? null : _cancel,
                icon: const Icon(Icons.close),
              ),
            if (action != null)
              TextButton(
                onPressed: _requesting
                    ? null
                    : (_status == 'unavailable' ? _refresh : _connect),
                child: Text(action),
              ),
          ],
        ),
      ),
    );
  }
}
