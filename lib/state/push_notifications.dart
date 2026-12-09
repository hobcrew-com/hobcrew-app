import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

/// Uses the native Firebase configuration on supported, provisioned builds.
Future<void> Function(bool)? firebasePushRegistration({
  required void Function(String) onInstallation,
  required void Function(Map<String, dynamic>) onTap,
}) {
  final platform = defaultTargetPlatform;
  final usesApns =
      platform == TargetPlatform.iOS ||
      (platform == TargetPlatform.macOS &&
          const bool.fromEnvironment('HOBCREW_MACOS_PUSH'));
  if (kIsWeb || (platform != TargetPlatform.android && !usesApns)) return null;

  // A notification can open the Mac app before sign-in or permission checks finish.
  FirebaseMessaging.onMessageOpenedApp.listen((message) => onTap(message.data));
  Future<FirebaseMessaging>? ready;
  return (enabled) async {
    final messaging = await (ready ??=
        _initializeMessaging(onInstallation, onTap).onError((
          Object error,
          StackTrace stack,
        ) {
          ready = null;
          Error.throwWithStackTrace(error, stack);
        }));
    // On Apple platforms, auto-init starts APNs registration.
    await messaging.setAutoInitEnabled(enabled);
    if (!enabled) {
      await messaging.unregister();
    } else {
      if (usesApns) {
        for (var attempt = 0; attempt < 10; attempt++) {
          if (await messaging.getAPNSToken() != null) break;
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
      }
      await messaging.register();
    }
  };
}

Future<FirebaseMessaging> _initializeMessaging(
  void Function(String) onInstallation,
  void Function(Map<String, dynamic>) onTap,
) async {
  await Firebase.initializeApp();
  final messaging = FirebaseMessaging.instance;
  messaging.onRegistered.listen((id) {
    onInstallation(id);
    if (const bool.fromEnvironment('HOBCREW_FCM_TEST')) {
      debugPrint('HobCrew Firebase test installation ID: $id');
    }
  }, onError: (Object _) => debugPrint('Firebase push registration failed.'));
  final initial = await messaging.getInitialMessage();
  if (initial != null) onTap(initial.data);
  return messaging;
}
