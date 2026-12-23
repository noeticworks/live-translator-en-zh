import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../pipeline/clock.dart';
import '../../pipeline/fallback.dart';
import '../../pipeline/language.dart';
import '../../pipeline/stages.dart';
import '../../pipeline/translation.dart';
import '../live_socket.dart';
import '../transport.dart';
import 'openrouter_http.dart';
import 'openrouter_stt.dart';

final RegExp _han = RegExp(r'[㐀-䶿一-鿿]');
final RegExp _filler = RegExp(r'^(嗯|啊|呃|哦|um+|uh+|hm+)[。.，,…—\s]*$', caseSensitive: false);
const _wide = {'，': ', ', '。': '. ', '？': '? ', '！': '! ', '；': '; ', '：': ': '};

/// A sentence without Chinese characters gets Latin punctuation: after a Mandarin sentence the listener can keep
/// writing full-width marks in English ("20 to 6，so").
String tidyHeard(String raw) {
  final text = raw.trim();
  if (_han.hasMatch(text)) return text;
  return text.replaceAllMapped(RegExp('[${_wide.keys.join()}]'), (m) => _wide[m[0]]!)
      .replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// A live OpenRouter listener: the words show while the person speaks, and the sentence is final about half a second
/// after its end. [_clips] hears a sentence again when asked, and takes over when OpenRouter keeps refusing the live
/// connection, which is still an alpha service.
class OpenRouterLiveStt implements TimedRecognizer, ModelFallbackStage, ReportingStage, AutoRehearer {
  OpenRouterLiveStt(this._api, this._clips, this.model, this.deadlines,
      {this.open, this.renewAfter = const Duration(minutes: 27)});

  final OpenRouterHttp _api;
  final OpenRouterStt _clips;
  final String model;
  final SocketOpener? open;
  final Duration renewAfter; // between two sentences, before OpenRouter ends the connection at 30 minutes
  static const _maxRefused = 3;
  static const standIn = Duration(minutes: 3); // for the clips, before the live one is tried again
  int _refused = 0;

  @override
  final Deadlines deadlines;
  @override
  // New words come every 0.2 to 0.4 s: a sentence pauses often, and only the translation of its last words saves time.
  Speedups get speedups => const Speedups(stableMs: 200, maxEarlyPerSentence: 8);
  @override
  set onTrace(TraceEvent trace) => _clips.onTrace = trace;

  @override
  Future<RecognizerConnection> connect({required int firstSample}) async {
    if (_refused >= _maxRefused) {
      _api.fallback('listening', model, _clips.model);
      _refused = _maxRefused - 1;
      return _clips.connect(firstSample: firstSample, standIn: standIn);
    }
    try {
      final scribe = model.contains('scribe');
      final socket = await _api.dial(model, scribe ? _Scribe.options : const {}, open);
      final conn = scribe ? _Scribe(this, socket, firstSample) : _Inworld(this, socket, firstSample);
      await conn.open();
      return conn..opened();
    } catch (e) {
      final problem = _api.dialError(e);
      // Without a network the clip recognizer would fail as well, so only OpenRouter's own refusals count.
      if (problem is! Refusal && !OpenRouterHttp.networkDown(e)) _refused++;
      throw problem;
    }
  }

  @override
  Future<String> rehear(Uint8List pcm16, {required Lang pinned, Future<void>? cancelled}) =>
      _clips.rehear(pcm16, pinned: pinned, cancelled: cancelled);

  @override
  Future<String> rehearAuto(Uint8List pcm16, {Future<void>? cancelled}) =>
      _clips.rehearAuto(pcm16, cancelled: cancelled);

  void close() => _clips.close();
}

/// What the two protocols share: where a sentence starts and ends, and the renewal.
abstract class _LiveListener extends AsrSocketConnection<OpenRouterHttp> {
  _LiveListener(this.owner, WireSocket socket, int firstSample)
      : _lastEnd = firstSample, super(socket, owner._api, firstSample);

  final OpenRouterLiveStt owner;
  final _age = Stopwatch();
  Timer? _renewal;
  bool _due = false, _heard = false;
  int? _start;
  int _lastEnd;
  final _waiting = BytesBuilder();

  static const _pieceBytes = micSampleRate ~/ 10 * 2; // 100 ms
  void sendPiece(Uint8List pcm16);

  @override
  int get endSilenceMs => 1000;

  @override
  void sendAudio(Uint8List pcm16) {
    _waiting.add(pcm16);
    if (_waiting.length >= _pieceBytes) sendPiece(_waiting.takeBytes());
  }

  void opened() {
    if (closed) return;
    _age.start();
    _renewal = Timer(owner.renewAfter, () { _due = true; _renew(); });
  }

  void partial(String raw, {int? start, String? label}) {
    final text = tidyHeard(owner._api.clean(raw));
    // In a silence the listener can guess a filler word. As a whole sentence it still counts ("嗯" is a yes).
    if (text.isEmpty || _start == null && _filler.hasMatch(text)) return;
    emit(PartialText(text, startSample: _start ??= _from(start), label: label));
  }

  void sentence(String raw, {int? start, int? end, String? label}) {
    _heard = true;
    owner._refused = 0;
    final text = tidyHeard(owner._api.clean(raw)), open = _start;
    if (text.isEmpty && open == null) return;
    final from = start == null ? open ?? _from(null) : _from(start);
    // It ends after the place its first words were given, or they would stay on the screen beside it.
    final to = math.max(math.max(from, open ?? 0) + 1, math.min(end ?? timeline.end, timeline.end));
    _start = null;
    _lastEnd = to;
    emit(FinalSentence(text, startSample: from, endSample: to, label: label));
    if (open != null && open < from) emit(SpeechIndicator(startSample: open, listening: false)); // clears its live line
    _renew();
  }

  /// Without the listener's own time, a sentence began up to 2.5 s before its first words showed. In the first 20 s a
  /// replay may still be on its way to the listener, and then it began anywhere after the last sentence.
  int _from(int? start) => math.max(_lastEnd, start ?? (timeline.end - timeline.first < 20 * micSampleRate
      ? _lastEnd : timeline.end - micSampleRate * 5 ~/ 2));

  void _renew() {
    if (_due && _start == null) lost('renewed before the 30-minute limit');
  }

  @override
  void lost(Object reason, {bool skipReplay = false}) {
    _renewal?.cancel();
    if (!closed && !_due) endpoint.renew();
    // A connection that opens and closes at once is refused too.
    if (!closed && _age.isRunning && !_heard && _age.elapsed < const Duration(seconds: 20)) owner._refused++;
    super.lost(reason, skipReplay: skipReplay);
  }

  @override
  Future<void> close() {
    _renewal?.cancel();
    return super.close();
  }
}

/// ElevenLabs Scribe: new words about every 0.3 s, and the server finds the end of each sentence.
class _Scribe extends _LiveListener {
  _Scribe(super.owner, super.socket, super.firstSample);

  static const options = {'audio_format': 'pcm_$micSampleRate', 'commit_strategy': 'vad',
      'vad_silence_threshold_secs': '0.5', 'include_timestamps': 'true', 'include_language_detection': 'true'};

  /// Each sentence comes twice, with its times and without, in either order. [_plain]: without them so far; after
  /// 400 ms it is taken as it is. [_took] and [_timed]: given already, so the other half of the pair is dropped.
  final _plain = <String, Timer>{};
  String? _took, _timed;

  void _forget() => _plain..forEach((_, t) => t.cancel())..clear();

  @override
  void begin() {} // it speaks first: session_started

  @override
  void sendPiece(Uint8List pcm16) => sendJson({'message_type': 'input_audio_chunk',
      'audio_base_64': base64Encode(pcm16), 'commit': false, 'sample_rate': micSampleRate});

  @override
  void sendFinish() {
    _forget();
    socket.close().ignore();
  }

  @override
  void lost(Object reason, {bool skipReplay = false}) {
    _forget();
    super.lost(reason, skipReplay: skipReplay);
  }

  @override
  void onEvent(Map<String, Object?> e) {
    final text = asText(e['text']), label = asText(e['language_code']);
    switch (asText(e['message_type'] ?? e['type'])) {
      case 'session_started':
        ready();
      case 'partial_transcript':
        partial(text, label: label.isEmpty ? null : label);
      case 'committed_transcript_with_timestamps':
        final waiting = _plain.remove(text)?..cancel();
        if (waiting == null && text == _took) return _took = null;
        if (waiting == null) _timed = text;
        final words = [for (final w in e['words'] is List<Object?> ? e['words'] as List<Object?> : const [])
          if (asMap(w) case final word? when asText(word['type']) != 'spacing') word];
        sentence(text, start: words.isEmpty ? null : _at(words.first['start']),
            end: words.isEmpty ? null : _at(words.last['end'], end: true), label: label.isEmpty ? null : label);
      case 'committed_transcript':
        if (text == _timed) return _timed = null;
        _plain[text] ??= Timer(const Duration(milliseconds: 400), () {
          _plain.remove(_took = text);
          sentence(text);
        });
      case 'commit_throttled' || 'insufficient_audio_activity' || 'openrouter.keepalive' || '':
        break;
      case final kind when e['error'] != null || kind.contains('error') || kind.contains('exceeded'):
        lost('$kind: ${asText(asMap(e['error'])?['message'] ?? e['error'] ?? e['message'])}');
    }
  }

  int? _at(Object? seconds, {bool end = false}) =>
      seconds is num ? timeline.at((seconds * 1000).round(), endBoundary: end) : null;
}

/// Inworld STT: new words about every second. It gives no language label, so the script decides.
class _Inworld extends _LiveListener {
  _Inworld(super.owner, super.socket, super.firstSample);
  int? _spoke;

  @override
  void begin() {
    sendJson({'audioProtocol': 'JSON', 'transcribeConfig': {'audioEncoding': 'LINEAR16',
        'sampleRateHertz': micSampleRate, 'numberOfChannels': 1, 'includeWordTimestamps': true}});
    ready(); // it answers only when it hears speech
  }

  @override
  void sendPiece(Uint8List pcm16) => sendJson({'audioChunk': {'content': base64Encode(pcm16)}});

  @override
  void sendFinish() => sendJson({'closeStream': <String, Object?>{}});

  @override
  void onEvent(Map<String, Object?> e) {
    if (e['error'] case final error?) return lost(asText(asMap(error)?['message'] ?? error));
    final result = asMap(e['result']);
    if (asMap(result?['speechStarted']) case final started?) {
      final ms = asInt(started['startTimeMs']) ?? 0;
      if (ms > 0) _spoke = timeline.at(ms);
    }
    final heard = asMap(result?['transcription']);
    if (heard == null) return;
    final text = asText(heard['transcript']);
    if (heard['isFinal'] != true) return partial(text, start: _spoke);
    final words = heard['wordTimestamps'], last = words is List<Object?> && words.isNotEmpty ? asMap(words.last) : null;
    final ms = asInt(last?['endTimeMs']);
    sentence(text, start: _spoke, end: ms == null || ms <= 0 ? null : timeline.at(ms, endBoundary: true));
    _spoke = null;
  }
}
