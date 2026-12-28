import 'hermes_http.dart';

typedef PushPreferences = ({String privacy, Map<String, String> hobNames});
typedef CrewPushUpdate = Future<bool> Function(
  HermesHttp,
  String,
  String,
  bool,
  PushPreferences,
);

/// Only the authenticated managed crew may receive this installation ID.
Future<bool> updateCrewPushDevice(
  HermesHttp http,
  String fid,
  String language,
  bool enabled,
  PushPreferences preferences,
) async {
  const domain = String.fromEnvironment(
    'HOBCREW_MANAGED_CREW_DOMAIN',
    defaultValue: 'apps.hobcrew.com',
  );
  final uri = http.baseUrl;
  if (uri.scheme != 'https' || !uri.host.endsWith('.$domain')) return false;
  await http.postJson('/api/hobcrew/push/device', {
    'fid': fid,
    'enabled': enabled,
    'language': language,
    if (enabled) ...{
      'privacy': preferences.privacy,
      'hobNames': preferences.hobNames,
    },
  }, timeout: const Duration(seconds: 3));
  return enabled;
}
