import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/state/push_notifications.dart';

void main() {
  test('macOS push is enabled only in provisioned release builds', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    final register = firebasePushRegistration(
      onInstallation: (_) {},
      onTap: (_) {},
    );

    expect(register != null, const bool.fromEnvironment('HOBCREW_MACOS_PUSH'));
  });

  test('Windows does not initialize Firebase push', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    expect(
      firebasePushRegistration(onInstallation: (_) {}, onTap: (_) {}),
      isNull,
    );
  });
}
