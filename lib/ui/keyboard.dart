import 'package:flutter/widgets.dart';

FocusNode? get _activeEditor {
  final focus = FocusManager.instance.primaryFocus;
  final context = focus?.context;
  if (context == null || !context.mounted) return null;
  return context.findAncestorWidgetOfExactType<EditableText>() == null
      ? null
      : focus;
}

/// Prevent a route from restoring an old text input when it becomes visible
/// again. Keep keyboard navigation on buttons and other controls intact.
class KeyboardNavigationObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null && route.requestFocus) {
      _activeEditor?.unfocus();
    }
  }
}

/// Applied above the navigator to ignore late keyboard metrics after dismissal.
/// Also used inside pages to keep a covering dialog's keyboard out of the
/// underlying page. A scope with autofocus alone isn't a text input.
class KeyboardRegion extends StatelessWidget {
  const KeyboardRegion({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: FocusManager.instance,
    child: child,
    builder: (context, child) {
      final current = ModalRoute.isCurrentOf(context) ?? true;
      return MediaQuery.removeViewInsets(
        context: context,
        removeBottom:
            !current ||
            (MediaQuery.viewInsetsOf(context).bottom > 0 &&
                _activeEditor == null),
        child: child!,
      );
    },
  );
}
