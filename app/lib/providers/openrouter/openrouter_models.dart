import '../../pipeline/language.dart';

/// One model that the OpenRouter engines can use.
class OpenRouterTextModel {
  final String id;
  final String label;

  /// How the model did in one small test, in plain words. Times depend on the connection and the day.
  final String note;

  /// OpenRouter refuses the model while the account's privacy setting demands zero data
  /// retention. The setting is the account owner's; the app only says so.
  final bool needsZdrOff;

  /// OpenRouter's `reasoning` field for a translator; null sends none. Most new models think before they answer
  /// unless told not to, which delays the first word, can end in an empty answer (DeepSeek, 2 of 12 on 23 Dec) and
  /// can put the thinking in the translation (MiMo, 1 of 12). Where thinking cannot be switched off, the least of it.
  final Map<String, Object>? reasoning;

  const OpenRouterTextModel({
    required this.id,
    required this.label,
    required this.note,
    this.needsZdrOff = false,
    this.reasoning,
  });
}

/// The three jobs of the live engine. Each has its own model.
enum OpenRouterPart { listen, translate, speak }

/// The models offered for the two OpenRouter engines; any other id can be typed in ([typed]). The text-only engine
/// uses [stt] and [translators]. The notes come from a few synthetic clips and sentences of December 2026.
class OpenRouterTextModels {
  static const String defaultSttModel = 'mistralai/voxtral-small-transcribe-3-1';
  static const String defaultTranslatorModel = 'deepseek/deepseek-v4.1-flash-1214';
  static const _luna = 'openai/gpt-6-luna';
  static const String defaultListener = 'elevenlabs/scribe-v3-live';
  static const String defaultVoice = 'inworld/inworld-tts-2-realtime';
  static const String noVoice = 'none';
  static const _noThinking = {'enabled': false};

  /// A saved choice moves to the newer version of the same model.
  static const _renamed = {
    'mistralai/voxtral-small-transcribe-3-0': defaultSttModel,
    'deepseek/deepseek-v4.1-flash-1017': defaultTranslatorModel,
  };

  static const List<OpenRouterTextModel> stt = [
    OpenRouterTextModel(id: defaultSttModel, label: 'Mistral Voxtral Small Transcribe 3.1',
        note: 'Default. English and Mandarin clips correct, about 3 s.'),
    OpenRouterTextModel(id: 'inworld/inworld-stt-1.5', label: 'Inworld STT 1.5',
        note: 'As correct as the default in the test clips, about 3 s, at less than half the price.'),
    OpenRouterTextModel(id: 'microsoft/mai-transcribe-2.5', label: 'Microsoft MAI-Transcribe 2.5',
        note: 'Correct in 2.5 s, but often refused requests as too many.'),
    OpenRouterTextModel(id: 'elevenlabs/scribe-v2', label: 'ElevenLabs Scribe v2',
        note: '1.8 s. One Mandarin word wrong in the test clip.'),
    OpenRouterTextModel(id: 'qwen/qwen3-asr-1.7b', label: 'Qwen3 ASR 1.7B',
        note: '1.7 s and correct, with one answer that took 37 s.'),
    OpenRouterTextModel(id: 'fish-audio/transcribe-2-pro:free', label: 'Fish Audio Transcribe 2 Pro (free)',
        note: 'Not measured.', needsZdrOff: true),
    OpenRouterTextModel(id: 'openai/gpt-transcribe', label: 'OpenAI GPT Transcribe', note: 'Not measured.',
        needsZdrOff: true),
    OpenRouterTextModel(id: 'google/gemini-3.5-transcribe', label: 'Google Gemini 3.5 Transcribe',
        note: 'Not measured.', needsZdrOff: true),
    OpenRouterTextModel(id: 'x-ai/grok-stt-2.0', label: 'xAI Grok STT 2.0', note: 'Not measured.', needsZdrOff: true),
  ];

  static const List<OpenRouterTextModel> translators = [
    OpenRouterTextModel(id: defaultTranslatorModel, label: 'DeepSeek v4.1 Flash',
        note: 'Default. First word in about 1.2 s, and every number right in the tests. Cheap, a little literal.',
        reasoning: _noThinking),
    OpenRouterTextModel(id: _luna, label: 'GPT-6 Luna',
        note: 'Natural wording, first word in 1.2 to 3 s. Got "five hundredths of a millimetre" wrong 3 times in 8.',
        reasoning: _noThinking),
    OpenRouterTextModel(id: 'google/gemini-helium', label: 'Gemini Helium',
        note: 'First word in 2 to 3 s. No mistake in 32 test translations. About 15 times the price of the default.',
        reasoning: {'effort': 'minimal'}),
    OpenRouterTextModel(id: 'anthropic/claude-sonnet-5.6', label: 'Claude Sonnet 5.6',
        note: 'First word in 2.5 to 3.4 s. No mistake in 32 tests. About 28 times the price of the default.',
        reasoning: {'effort': 'low'}),
    OpenRouterTextModel(id: 'xiaomi/mimo-v2.6-flash', label: 'Xiaomi MiMo v2.6 Flash',
        note: 'Often the fastest: first word in 0.7 to 1.3 s, at times 4 s. Garbled one percentage in the tests.',
        reasoning: _noThinking),
    OpenRouterTextModel(id: 'anthropic/claude-haiku-5.5', label: 'Claude Haiku 5.5',
        note: 'First word in 1.7 to 2.5 s. Got "five hundredths of a millimetre" wrong in both tries.'),
  ];

  /// Listeners for the live engine. The last one hears each sentence only after it ends.
  static const List<OpenRouterTextModel> listeners = [
    OpenRouterTextModel(id: defaultListener, label: 'ElevenLabs Scribe v3 Live',
        note: 'Default. Words show while the person speaks, new ones about every 0.3 s.'),
    OpenRouterTextModel(id: 'elevenlabs/scribe-v2-realtime', label: 'ElevenLabs Scribe v2 Realtime',
        note: 'Live words about every second. A little weaker in Mandarin than v3 in the test clips.'),
    OpenRouterTextModel(id: 'inworld/inworld-stt-1.5-realtime', label: 'Inworld STT 1.5 Realtime',
        note: 'Live words about every second. Keeps long sentences whole, and finishes them about a second later.'),
    OpenRouterTextModel(id: 'inworld/inworld-stt-1.5-realtime:free', label: 'Inworld STT 1.5 Realtime (free)',
        note: 'The same model without cost, with OpenRouter’s limits for free models. Not measured.'),
    OpenRouterTextModel(id: defaultSttModel, label: 'Mistral Voxtral Small Transcribe 3.1 (after each sentence)',
        note: 'No live words. Each sentence is written about 3 s after it ends.'),
  ];

  static const List<OpenRouterTextModel> voices = [
    OpenRouterTextModel(id: defaultVoice, label: 'Inworld TTS 2 Realtime',
        note: 'Default. Sounds after about 0.5 s. A recognizer understood every test sentence, numbers included.'),
    OpenRouterTextModel(id: 'inworld/inworld-tts-2-flash-realtime', label: 'Inworld TTS 2 Flash Realtime',
        note: 'As fast and as clear in the tests, at a lower price.'),
    OpenRouterTextModel(id: 'inworld/inworld-tts-2-flash-realtime:free', label: 'Inworld TTS 2 Flash Realtime (free)',
        note: 'Without cost, with OpenRouter’s limits. While its line is down, the paid model reads.'),
    OpenRouterTextModel(id: 'elevenlabs/eleven-turbo-v2.5', label: 'ElevenLabs Turbo v2.5',
        note: 'Sounds after 1 to 2 s.'),
    OpenRouterTextModel(id: 'microsoft/mai-voice-2.1-flash', label: 'Microsoft MAI Voice 2.1 Flash',
        note: 'Sounds after 1.3 to 3 s.'),
    OpenRouterTextModel(id: 'google/gemini-3.8-flash-lite-tts', label: 'Gemini 3.8 Flash Lite TTS',
        note: 'Sounds after 1.5 to 2 s. It has no reading speed.'),
    OpenRouterTextModel(id: noVoice, label: 'No voice', note: 'Live captions and translations only.'),
  ];

  /// The names of the voices that read English and Mandarin.
  static const _names = {
    'inworld/': (en: 'Ashley', zh: 'Yichen'),
    'elevenlabs/': (en: 'sarah', zh: 'adam'),
    'microsoft/mai-voice-2.1-flash': (en: 'en-US-Olivia:MAI-Voice-2.1-Flash', zh: 'zh-CN-Wei:MAI-Voice-2.1-Flash'),
    'google/': (en: 'Kore', zh: 'Puck'),
    'qwen/': (en: 'serena', zh: 'uncle_fu'),
  };

  /// Before an id that the user typed. It tells the id apart from one that was taken off the lists.
  static const _typed = 'custom:';
  static final _typedForm = RegExp(r'^[\w.-]+/[\w.-]+(:[\w-]+)?( \S{1,60}){0,2}$');
  static final _live = RegExp(r'-(realtime|live)(:[\w-]+)?$');

  /// What Settings keeps for a typed "vendor/model"; null when it is not one, or is a live model whose connection the
  /// app does not speak. For a voice, the names of its English and its Mandarin voice can follow the id.
  static String? typed(OpenRouterPart part, String text) {
    final t = text.trim().replaceFirst(_typed, '').replaceAll(RegExp(r'\s+'), ' ');
    if (!_typedForm.hasMatch(t) || part != OpenRouterPart.speak && t.contains(' ')) return null;
    final id = t.split(' ').first;
    final known = switch (part) {
      OpenRouterPart.listen => id.contains('scribe') || id.startsWith('inworld/inworld-stt'),
      OpenRouterPart.speak => id.startsWith('inworld/inworld-tts'),
      OpenRouterPart.translate => false,
    };
    return isLive(id) && !known ? null : '$_typed$t';
  }

  static bool isTyped(String choice) => choice.startsWith(_typed);
  static bool isLive(String id) => _live.hasMatch(id);

  /// The text of the field for a typed model.
  static String typedText(String choice) => isTyped(choice) ? choice.substring(_typed.length) : '';

  /// The id that goes to OpenRouter.
  static String wire(String choice) => (isTyped(choice) ? typedText(choice) : choice).split(' ').first;

  static String voiceFor(String choice, Lang lang) {
    final names = typedText(choice).split(' ').skip(1).toList();
    if (names.isNotEmpty) return lang == Lang.en ? names.first : names.last;
    final id = wire(choice);
    for (final MapEntry(:key, :value) in _names.entries) {
      if (id.startsWith(key)) return lang == Lang.en ? value.en : value.zh;
    }
    return 'alloy';
  }

  static List<OpenRouterTextModel> offered(OpenRouterPart part) => switch (part) {
    OpenRouterPart.listen => listeners, OpenRouterPart.translate => translators, OpenRouterPart.speak => voices,
  };

  static String listenerOrDefault(String? saved) => _known(listeners, saved, OpenRouterPart.listen) ?? defaultListener;
  static String voiceOrDefault(String? saved) => _known(voices, saved, OpenRouterPart.speak) ?? defaultVoice;

  /// The saved id when the list still holds it, otherwise the default: a model that was taken
  /// off the list is never sent.
  static String sttOrDefault(String? saved) => _known(stt, saved) ?? defaultSttModel;

  static String translatorOrDefault(String? saved) => 
      _known(translators, saved, OpenRouterPart.translate) ?? defaultTranslatorModel;

  static OpenRouterTextModel sttInfo(String id) => stt.firstWhere((m) => m.id == id, orElse: () => stt.first);

  static OpenRouterTextModel translatorInfo(String id) => info(OpenRouterPart.translate, id);

  static OpenRouterTextModel info(OpenRouterPart part, String choice) => isTyped(choice)
      ? OpenRouterTextModel(id: choice, label: typedText(choice), note: 'Your own choice. Not measured.')
      : offered(part).firstWhere((m) => m.id == choice, orElse: () => offered(part).first);

  /// What a translator gets in OpenRouter's `reasoning` field: a model of the list what it needs, any other none.
  static Map<String, Object>? reasoningFor(String id) {
    for (final m in translators) {
      if (m.id == id) return m.reasoning;
    }
    return _noThinking;
  }

  /// The model tried once when the chosen one fails for a sentence.
  static String sttFallbackFor(String chosen) => chosen == defaultSttModel ? 'elevenlabs/scribe-v2' : defaultSttModel;

  static String translatorFallbackFor(String chosen) =>
      chosen == defaultTranslatorModel ? _luna : defaultTranslatorModel;

  static String? _known(List<OpenRouterTextModel> list, String? saved, [OpenRouterPart? part]) {
    if (part != null && saved != null && isTyped(saved.trim())) return typed(part, saved);
    final asked = (saved ?? '').trim(), id = _renamed[asked] ?? asked;
    for (final m in list) {
      if (m.id == id) return id;
    }
    return null;
  }
}
