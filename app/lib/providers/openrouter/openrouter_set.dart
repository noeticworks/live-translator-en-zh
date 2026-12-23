import 'dart:async';

import '../../config/keys.dart';
import '../../pipeline/stages.dart';
import '../../pipeline/translation.dart';
import '../../pipeline/usage.dart';
import '../transport.dart';
import 'openrouter_http.dart';
import 'openrouter_live_stt.dart';
import 'openrouter_models.dart';
import 'openrouter_stt.dart';
import 'openrouter_translate.dart';
import 'openrouter_voice.dart';

class OpenRouterSet {
  OpenRouterSet(Keys keys, {String sttModel = OpenRouterTextModels.defaultSttModel,
      String translatorModel = OpenRouterTextModels.defaultTranslatorModel, WireHttp? http})
      : _http = OpenRouterHttp(keys, http ?? IoHttp()) {
    recognizer = OpenRouterStt(_http, sttModel, deadlines);
    translator = OpenRouterTranslator(_http, translatorModel, deadlines.translate);
  }

  final OpenRouterHttp _http;
  late final OpenRouterStt recognizer;
  late final OpenRouterTranslator translator;
  final voice = const SilentVoice();
  Speedups get speedups => recognizer.speedups;
  final deadlines = const Deadlines(translate: Duration(seconds: 8), firstAudio: Duration(seconds: 2),
      rehear: Duration(seconds: 10), stopGrace: Duration(seconds: 5));

  StagePrices get prices => StagePrices(recognizer: ModelPrice(recognizer.model), rehear: ModelPrice(recognizer.model),
      translator: ModelPrice(translator.model));
  Map<String, Object?> get setup => {'engine': 'openrouter_text', 'stt_model': recognizer.model,
      'translator_model': translator.model, 'text_only': true};
  void close() {
    recognizer.close();
    _http.close();
  }
}

/// The live engine: one model listens, one translates and one speaks, each chosen on its own. The translation starts
/// before the sentence is final, and the voice starts with its first clause.
class OpenRouterLiveSet {
  OpenRouterLiveSet(Keys keys, {required String listener, required String translatorModel, required String voiceModel,
      double voiceSpeed = 1.2, WireHttp? http, SocketOpener? open}) : _http = OpenRouterHttp(keys, http ?? IoHttp()) {
    final model = OpenRouterTextModels.wire(listener);
    translator = OpenRouterTranslator(_http, translatorModel, const Duration(seconds: 6));
    voice = voiceModel == OpenRouterTextModels.noVoice ? const SilentVoice()
        : OpenRouterVoice(_http, voiceModel, speed: voiceSpeed, open: open);
    final spoken = switch (voice) { final OpenRouterVoice v => v, _ => null };
    if (OpenRouterTextModels.isLive(model)) {
      _clips = OpenRouterStt(_http, OpenRouterTextModels.defaultSttModel, deadlines);
      recognizer = OpenRouterLiveStt(_http, _clips, model, deadlines, open: open);
    } else {
      recognizer = _clips = OpenRouterStt(_http, listener, deadlines);
    }
    setup = {'engine': 'openrouter_live', 'stt_model': model, 'translator_model': translator.model,
        'voice_model': spoken?.model ?? OpenRouterTextModels.noVoice, if (spoken != null) 'voice_speed': voiceSpeed};
    prices = StagePrices(recognizer: ModelPrice(model), rehear: ModelPrice(_clips.model),
        translator: ModelPrice(translator.model), voice: spoken == null ? null : ModelPrice(spoken.model));
  }

  final OpenRouterHttp _http;
  late final OpenRouterStt _clips;
  late final TimedRecognizer recognizer;
  late final OpenRouterTranslator translator;
  late final Voice voice;
  final deadlines = const Deadlines(translate: Duration(seconds: 6), firstAudio: Duration(seconds: 6),
      rehear: Duration(seconds: 10), stopGrace: Duration(seconds: 4));
  late final StagePrices prices;
  late final Map<String, Object?> setup;

  void close() {
    if (voice case final OpenRouterVoice spoken) unawaited(spoken.close());
    _clips.close();
    _http.close();
  }
}
