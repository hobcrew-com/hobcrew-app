import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class ChatSendShortcut extends StatelessWidget {
  const ChatSendShortcut({
    super.key,
    required this.onSend,
    required this.child,
  });

  final VoidCallback onSend;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final platform = defaultTargetPlatform;
    final useCommand = platform == TargetPlatform.macOS;
    final useControl =
        platform == TargetPlatform.windows || platform == TargetPlatform.linux;
    if (!useCommand && !useControl) return child;

    return CallbackShortcuts(
      bindings: {
        for (final key in [
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.numpadEnter,
        ])
          SingleActivator(
            key,
            meta: useCommand,
            control: useControl,
            includeRepeats: false,
          ): onSend,
      },
      child: child,
    );
  }
}
