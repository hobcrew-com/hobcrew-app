import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobs/state/chat_voice.dart';
import 'package:hobs/state/hob_voice.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'voice settings are optional and scoped to account and profile',
    () async {
      SharedPreferences.setMockInitialValues({});
      const first = (account: 'account/a', profile: 'cto');
      const otherAccount = (account: 'account/b', profile: 'cto');
      const otherProfile = (account: 'account/a', profile: 'writer');

      expect((await HobVoiceSettings.load(first)).locale, isNull);
      await const HobVoiceSettings(
        locale: 'de-DE',
        voiceId: 'voice-a',
      ).save(first);
      await const HobVoiceSettings(voiceId: 'voice-b').save(otherProfile);
      expect((await HobVoiceSettings.load(first)).locale, 'de-DE');
      expect((await HobVoiceSettings.load(first)).voiceId, 'voice-a');
      expect((await HobVoiceSettings.load(otherAccount)).voiceId, isNull);
      expect((await HobVoiceSettings.load(otherProfile)).voiceId, 'voice-b');

      await const HobVoiceSettings().save(first);
      expect((await HobVoiceSettings.load(first)).locale, isNull);
      expect((await HobVoiceSettings.load(first)).voiceId, isNull);
      expect((await HobVoiceSettings.load(otherProfile)).voiceId, 'voice-b');
    },
  );

  test(
    'forgetting the first account removes only its voice settings',
    () async {
      SharedPreferences.setMockInitialValues({});
      const first = (account: '', profile: 'cto');
      const second = (account: 'another-account', profile: 'cto');
      await const HobVoiceSettings(voiceId: 'voice-a').save(first);
      await const HobVoiceSettings(voiceId: 'voice-b').save(second);
      await HobVoiceSettings.forgetAccount(first.account);
      expect((await HobVoiceSettings.load(first)).voiceId, isNull);
      expect((await HobVoiceSettings.load(second)).voiceId, 'voice-b');
    },
  );

  test(
    'device playback resets the voice and falls back when choices disappear',
    () async {
      const channel = MethodChannel('flutter_tts');
      const codec = StandardMethodCodec();
      final messenger = binding.defaultBinaryMessenger;
      var catalog = <Map<String, String>>[
        {'name': 'Alice', 'locale': 'en-US', 'identifier': 'alice'},
        {'name': 'Zora', 'locale': 'cs-CZ'},
        {'name': 'Network voice', 'locale': 'cs-CZ', 'network_required': '1'},
        {
          'name': 'Missing voice',
          'locale': 'de-DE',
          'features': 'notInstalled',
        },
      ];
      var rejectVoice = false;
      String? selectedLocale;
      String? selectedVoice;
      final utterances = <(String?, String?)>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'getVoices':
            return catalog;
          case 'isLanguageAvailable':
            return call.arguments != 'de-DE';
          case 'setLanguage':
            selectedLocale = call.arguments as String;
            selectedVoice = null;
            return 1;
          case 'setVoice':
            if (rejectVoice) return 0;
            final voice = call.arguments as Map;
            selectedLocale = voice['locale'] as String;
            selectedVoice = (voice['identifier'] ?? voice['name']) as String;
            return 1;
          case 'speak':
            utterances.add((selectedLocale, selectedVoice));
            await messenger.handlePlatformMessage(
              channel.name,
              codec.encodeMethodCall(const MethodCall('speak.onComplete')),
              (_) {},
            );
            return 1;
          default:
            throw MissingPluginException(call.method);
        }
      });
      final voice = ChatVoice.device();
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        voice.dispose();
      });
      final voices = await voice.availableVoices();
      expect(voices.map((voice) => voice.name), ['Zora', 'Alice']);

      Future<void> read([HobVoiceSettings? settings]) async {
        expect(
          await voice.read(
            Object(),
            'Hello!',
            'cs',
            message: 1,
            settings: settings,
          ),
          isNull,
        );
      }

      await read(const HobVoiceSettings(locale: 'en-US', voiceId: 'alice'));
      await read(HobVoiceSettings(voiceId: voices.first.id));
      await read();
      rejectVoice = true;
      await read(const HobVoiceSettings(locale: 'en-US', voiceId: 'alice'));
      catalog = [];
      await read(const HobVoiceSettings(locale: 'en-US', voiceId: 'alice'));
      await read(const HobVoiceSettings(locale: 'de-DE'));
      expect(utterances, [
        ('en-US', 'alice'),
        ('cs-CZ', 'Zora'),
        ('cs-CZ', null),
        ('en-US', null),
        ('en-US', null),
        ('cs-CZ', null),
      ]);
    },
  );
}
