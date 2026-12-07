import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

typedef HobVoiceScope = ({String account, String profile});

class HobVoiceSettings {
  const HobVoiceSettings({this.locale, this.voiceId});

  final String? locale;
  final String? voiceId;

  static String _prefix(String account) => 'hob.voice.${jsonEncode(account)}.';

  static String _key(HobVoiceScope hob) =>
      '${_prefix(hob.account)}${jsonEncode(hob.profile)}';

  static Future<void> forgetAccount(String account) async {
    final prefs = await SharedPreferences.getInstance();
    final prefix = _prefix(account);
    for (final key in prefs.getKeys().where((key) => key.startsWith(prefix))) {
      await prefs.remove(key);
    }
  }

  static Future<HobVoiceSettings> load(HobVoiceScope hob) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_key(hob));
    if (saved == null || saved.length != 2) return const HobVoiceSettings();
    return HobVoiceSettings(
      locale: saved[0].isEmpty ? null : saved[0],
      voiceId: saved[1].isEmpty ? null : saved[1],
    );
  }

  Future<void> save(HobVoiceScope hob) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _key(hob);
    final saved = locale == null && voiceId == null
        ? await prefs.remove(key)
        : await prefs.setStringList(key, [locale ?? '', voiceId ?? '']);
    if (!saved) throw StateError('Could not save hob voice settings');
  }
}

class SystemVoice {
  const SystemVoice({
    required this.name,
    required this.locale,
    this.identifier,
  });

  final String name;
  final String locale;
  final String? identifier;

  String get id => identifier ?? jsonEncode([locale, name]);

  Map<String, String> get platformVoice => {
    'identifier': ?identifier,
    'name': name,
    'locale': locale,
  };

  static String languageOf(String locale) =>
      locale.split('-').first.toLowerCase();

  bool matches(String language, {required bool exact}) => exact
      ? locale.toLowerCase() == language.toLowerCase()
      : languageOf(locale) == languageOf(language);
}
