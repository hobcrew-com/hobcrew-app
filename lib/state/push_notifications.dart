import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

/// Uses the native Firebase configuration only on the two mobile platforms.
Future<void> Function(bool)? mobilePushRegistration({
  required void Function(String) onInstallation,
  required void Function(Map<String, dynamic>) onTap,
}) {
  if (kIsWeb ||
      (defaultTargetPlatform != TargetPlatform.android &&
          defaultTargetPlatform != TargetPlatform.iOS)) {
    return null;
  }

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
    // On iOS auto-init also starts APNs registration and waits for its token.
    await messaging.setAutoInitEnabled(enabled);
    if (!enabled) {
      await messaging.unregister();
    } else {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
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
  FirebaseMessaging.onMessageOpenedApp.listen((message) => onTap(message.data));
  final initial = await messaging.getInitialMessage();
  if (initial != null) onTap(initial.data);
  return messaging;
}
