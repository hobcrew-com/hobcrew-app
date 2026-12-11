import 'package:flutter/material.dart';
import 'package:locale_names/resources/names_cs.dart' as cs_names;
import 'package:locale_names/resources/names_en.dart' as en_names;

import '../l10n/strings.dart';
import '../state/chat_voice.dart';
import '../state/hob_voice.dart';
import 'chat_voice_controls.dart';

typedef _VoiceOptions = ({HobVoiceSettings saved, List<SystemVoice> voices});

class HobVoiceSettingsFields extends StatefulWidget {
  const HobVoiceSettingsFields({
    super.key,
    required this.hob,
    required this.draft,
    required this.enabled,
    required this.onChanged,
  });

  final HobVoiceScope hob;
  final HobVoiceSettings? draft;
  final bool enabled;
  final ValueChanged<HobVoiceSettings?> onChanged;

  @override
  State<HobVoiceSettingsFields> createState() => _HobVoiceSettingsFieldsState();
}

class _HobVoiceSettingsFieldsState extends State<HobVoiceSettingsFields>
    with ChatVoiceLifecycle<HobVoiceSettingsFields> {
  final _sample = Object();
  late final Future<_VoiceOptions> _options = _load();
  bool _previewFailed = false;

  Future<_VoiceOptions> _load() async {
    final (saved, voices) = await (
      HobVoiceSettings.load(widget.hob),
      chatVoice.availableVoices().onError((_, _) => []),
    ).wait;
    return (saved: saved, voices: voices);
  }

  @override
  void didUpdateWidget(covariant HobVoiceSettingsFields oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && oldWidget.enabled) stopVoiceAfterBuild();
  }

  void _update(HobVoiceSettings selection, HobVoiceSettings saved) {
    stopVoice();
    setState(() => _previewFailed = false);
    widget.onChanged(
      selection.locale == saved.locale && selection.voiceId == saved.voiceId
          ? null
          : selection,
    );
  }

  Future<void> _preview(String appLanguage, HobVoiceSettings selection) async {
    if (chatVoice.readingMessage(this, _sample)) {
      await chatVoice.cancel(this);
      return;
    }
    final language = SystemVoice.languageOf(selection.locale ?? appLanguage);
    final text = switch (language) {
      'cs' || 'en' => Strings.forLocale(Locale(language)).hobSpeechSample,
      _ => '1, 2, 3. 4, 5, 6.',
    };
    setState(() => _previewFailed = false);
    final issue = await chatVoice.read(
      this,
      text,
      appLanguage,
      message: _sample,
      settings: selection,
    );
    if (mounted && issue != null) setState(() => _previewFailed = true);
  }

  String _localeName(Strings s, String locale) {
    final names = s.code == 'cs' ? cs_names.names : en_names.names;
    final key = locale.replaceAll('-', '_');
    final language = names[SystemVoice.languageOf(locale)];
    return names[key] ?? (language == null ? locale : '$language ($locale)');
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    return voiceScope(
      FutureBuilder<_VoiceOptions>(
        future: _options,
        builder: (context, snapshot) => switch (snapshot) {
          AsyncSnapshot(data: final options?) => ListenableBuilder(
            listenable: chatVoice,
            builder: (context, _) => _fields(s, chatVoice, options),
          ),
          AsyncSnapshot(hasError: true) => Text(s.hobSpeechLoadFailed),
          _ => Semantics(liveRegion: true, child: Text(s.hobSpeechLoading)),
        },
      ),
    );
  }

  Widget _fields(Strings s, ChatVoice voice, _VoiceOptions options) {
    final selection = widget.draft ?? options.saved;
    final labels = {
      for (final voice in options.voices)
        voice.locale: _localeName(s, voice.locale),
    };
    final locale = selection.locale;
    final missingLanguage = locale != null && !labels.containsKey(locale);
    if (missingLanguage) labels[locale] = _localeName(s, locale);
    final locales = labels.keys.toList()
      ..sort((a, b) => labels[a]!.compareTo(labels[b]!));
    final matching = options.voices.where((voice) {
      return voice.matches(locale ?? s.code, exact: locale != null);
    }).toList();
    final nameCounts = <String, int>{};
    for (final voice in matching) {
      nameCounts.update(voice.name, (count) => count + 1, ifAbsent: () => 1);
    }
    final selectedVoice = matching.any((v) => v.id == selection.voiceId)
        ? selection.voiceId
        : null;
    final active = voice.readingMessage(this, _sample);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _picker(
          label: s.hobSpeechLanguage,
          icon: Icons.language_outlined,
          value: locale ?? '',
          entries: {
            '': s.hobSpeechAppLanguage,
            for (final tag in locales) tag: labels[tag]!,
          },
          onChanged: (value) => _update(
            HobVoiceSettings(locale: value.isEmpty ? null : value),
            options.saved,
          ),
        ),
        const SizedBox(height: 12),
        _picker(
          label: s.hobSpeechVoice,
          icon: Icons.record_voice_over_outlined,
          value: selectedVoice ?? '',
          entries: {
            '': s.hobSpeechDefaultVoice,
            for (final (i, voice) in matching.indexed)
              voice.id: _voiceName(
                voice,
                s,
                i,
                repeated: nameCounts[voice.name]! > 1,
              ),
          },
          onChanged: (value) => _update(
            HobVoiceSettings(
              locale: locale,
              voiceId: value.isEmpty ? null : value,
            ),
            options.saved,
          ),
        ),
        if (missingLanguage)
          _feedback(s.hobSpeechMissingLanguage)
        else if (selection.voiceId != null && selectedVoice == null)
          _feedback(s.hobSpeechMissingVoice),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
          onPressed:
              !widget.enabled ||
                  voice.activity(this) == VoiceActivity.stopping ||
                  (voice.busy && !active)
              ? null
              : () => _preview(s.code, selection),
          icon: Icon(active ? Icons.stop_rounded : Icons.play_arrow_rounded),
          label: Text(active ? s.voiceStopReading : s.hobSpeechPreview),
        ),
        if (_previewFailed) _feedback(s.voiceReadingUnavailable),
      ],
    );
  }

  String _voiceName(
    SystemVoice voice,
    Strings s,
    int index, {
    required bool repeated,
  }) {
    // Android engines can return IDs such as "en-us-x-tpf-local" as names.
    final technical = voice.name.toLowerCase().contains('-x-');
    if (technical) return s.hobSpeechVoiceNumber(index + 1);
    return repeated ? '${voice.name} (${index + 1})' : voice.name;
  }

  Widget _picker({
    required String label,
    required IconData icon,
    required String value,
    required Map<String, String> entries,
    required ValueChanged<String> onChanged,
  }) => Semantics(
    label: label,
    child: InputDecorator(
      decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon)),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          isExpanded: true,
          onChanged: !widget.enabled || entries.length == 1
              ? null
              : (value) {
                  if (value != null) onChanged(value);
                },
          items: [
            for (final entry in entries.entries)
              DropdownMenuItem(
                value: entry.key,
                child: Text(entry.value, overflow: TextOverflow.ellipsis),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _feedback(String text) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Semantics(liveRegion: true, child: Text(text)),
  );
}
