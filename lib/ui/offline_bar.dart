import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../demo/demo_hermes.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import '../state/network_status.dart';

/// Whether the current account needs an internet connection and the device
/// has lost it. The demo runs entirely on this device.
bool isOffline(BuildContext context, {bool listen = true}) {
  final demo = listen
      ? context.select<AppState?, bool>(
          (app) => DemoHermes.isDemo(app?.serverUrl ?? ''),
        )
      : DemoHermes.isDemo(context.read<AppState?>()?.serverUrl ?? '');
  final network = listen
      ? context.watch<NetworkStatus?>()
      : context.read<NetworkStatus?>();
  return !demo && (network?.offline ?? false);
}

/// Puts an offline bar above [child] while the device has no internet.
///
/// The bar takes over the status-bar area: as it slides in, [child]'s top
/// padding shrinks by the same amount, so nothing jumps and the app bar below
/// keeps its place. Sits above the navigator, so every screen (sign-in, lock,
/// an open chat) gets the same bar.
class OfflineGate extends StatefulWidget {
  const OfflineGate({super.key, required this.child});

  final Widget child;

  @override
  State<OfflineGate> createState() => _OfflineGateState();
}

class _OfflineGateState extends State<OfflineGate> {
  static const _duration = Duration(milliseconds: 280);
  bool _wasOffline = false;
  bool _collapsed = false;
  int _outage = 0;

  void _collapse() {
    if (_wasOffline && !_collapsed) setState(() => _collapsed = true);
  }

  @override
  Widget build(BuildContext context) {
    final offline = isOffline(context);
    if (offline && !_wasOffline) {
      _collapsed = false;
      _outage++;
    }
    _wasOffline = offline;
    final mq = MediaQuery.of(context);
    final top = mq.padding.top;
    final duration = mq.disableAnimations ? Duration.zero : _duration;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: offline ? 1 : 0),
      duration: duration,
      curve: Curves.easeOutCubic,
      child: widget.child,
      builder: (context, t, child) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The slot stays in the tree (empty when hidden) so [child] keeps
          // its place in the Column and never loses its state.
          if (t > 0)
            ClipRect(
              child: Align(
                alignment: Alignment.bottomCenter,
                heightFactor: t,
                child: _OfflineBar(
                  statusBarHeight: top,
                  duration: duration,
                  content: _collapsed
                      ? const _OfflineText()
                      : Semantics(
                          container: true,
                          liveRegion: true,
                          onDismiss: _collapse,
                          child: Dismissible(
                            key: ValueKey(_outage),
                            direction: DismissDirection.horizontal,
                            movementDuration: duration,
                            resizeDuration: null,
                            onDismissed: (_) => _collapse(),
                            child: const _OfflineNotice(),
                          ),
                        ),
                ),
              ),
            )
          else
            const SizedBox.shrink(),
          Expanded(
            child: MediaQuery(
              data: mq.copyWith(
                padding: mq.padding.copyWith(top: top * (1 - t)),
                viewPadding: mq.viewPadding.copyWith(
                  top: mq.viewPadding.top * (1 - t),
                ),
              ),
              child: child!,
            ),
          ),
        ],
      ),
    );
  }
}

class _OfflineBar extends StatelessWidget {
  const _OfflineBar({
    required this.statusBarHeight,
    required this.duration,
    required this.content,
  });

  final double statusBarHeight;
  final Duration duration;
  final Widget content;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final barIsDark =
        ThemeData.estimateBrightnessForColor(cs.inverseSurface) ==
        Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: barIsDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Material(
        color: cs.inverseSurface,
        child: Padding(
          padding: EdgeInsets.only(top: statusBarHeight),
          child: AnimatedSize(
            alignment: Alignment.topCenter,
            duration: duration,
            curve: Curves.easeOutCubic,
            child: content,
          ),
        ),
      ),
    );
  }
}

class _OfflineText extends StatelessWidget {
  const _OfflineText();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
        child: SizedBox(
          width: double.infinity,
          child: Text(
            Strings.of(context).offlineShort,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onInverseSurface,
            ),
          ),
        ),
      ),
    );
  }
}

class _OfflineNotice extends StatelessWidget {
  const _OfflineNotice();

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final net = context.watch<NetworkStatus?>();
    final checking = net?.checking ?? false;
    final phone =
        defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android;
    final fg = cs.onInverseSurface;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
      child: Row(
        children: [
          Icon(Icons.wifi_off_rounded, color: fg, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  s.offlineTitle,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  s.offlineHint(phone: phone),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: fg.withValues(alpha: 0.82),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: cs.inversePrimary,
              disabledForegroundColor: fg.withValues(alpha: 0.6),
            ),
            onPressed: checking || net == null ? null : net.recheck,
            child: Text(checking ? s.offlineChecking : s.offlineRetry),
          ),
        ],
      ),
    );
  }
}
