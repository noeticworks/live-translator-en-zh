import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../../pipeline/language.dart';
import '../../pipeline/stages.dart';
import '../transport.dart';
import 'openrouter_http.dart';
import 'openrouter_models.dart';

/// Speaks each clause of a translation with an OpenRouter voice model.
///
/// A live model (Inworld TTS) keeps one connection open, with two speakers for each language, and a clause sounds
/// about half a second after it is sent. Every other model answers a request for each clause, in one to two seconds.
/// While the live connection is down the same voice answers by request, and the connection opens again behind it.
class OpenRouterVoice implements Voice, WarmStage {
  OpenRouterVoice(this._api, this.choice, {this.speed = 1.2, this.open});

  final OpenRouterHttp _api;
  final String choice; // the model as Settings holds it, with the voice's name when the user typed one
  final double speed; // 1.0 for normal
  final SocketOpener? open;

  String get model => OpenRouterTextModels.wire(choice);
  bool get isLive => OpenRouterTextModels.isLive(model);
  String get _byRequest => model.replaceFirst(RegExp(r'-realtime(:free)?$'), ''); // the free one has no such service
  bool _fixedSpeed = false, _closed = false, _reported = false;
  Future<_Line>? _opening;
  _Line? _line;
  int _failures = 0;
  Timer? _wait; // after a failed try; longer once three have failed

  @override
  Future<void> warmUp() => isLive ? _connect().then((_) {}) : _api.warmUp();

  @override
  Future<void> close() async {
    _closed = true;
    _wait?.cancel();
    _line?.shut('the voice was closed');
  }

  @override
  Stream<Uint8List> speak(String text, Lang lang) {
    if (_line case final line? when !line._dead) return line.speak(text, lang);
    if (isLive) _open();
    return _request(text, lang);
  }

  void _failed() {
    if (!_closed) _wait = Timer(Duration(seconds: ++_failures < 3 ? 2 : 60), () {});
  }

  void _open() {
    if (!_closed && !(_wait?.isActive ?? false)) unawaited(_connect().then((_) {}, onError: (Object _) {}));
  }

  Future<_Line> _connect() => _opening ??= _dial().whenComplete(() => _opening = null);

  Future<_Line> _dial() async {
    try {
      final socket = await _api.dial(model, const {}, open);
      if (!_closed) return _line = _Line(this, socket);
      unawaited(socket.close());
      throw _api.error('the voice was closed');
    } catch (e) {
      _failed();
      throw _api.dialError(e);
    }
  }

  /// The connection ended. One that had lived (OpenRouter closes it after 5 quiet minutes) opens again at once, and the
  /// next sentence finds it ready.
  void _lost(_Line line, {required bool lived}) {
    if (!identical(_line, line)) return;
    _line = null;
    lived ? _failures = 0 : _failed();
    _open();
  }

  Stream<Uint8List> _request(String text, Lang lang) {
    final samples = WholeSamples(), out = StreamController<Uint8List>();
    StreamSubscription<List<int>>? body;
    if (isLive && !_reported) {
      _reported = true;
      _api.fallback('voice', model, _byRequest);
    }
    void ask() {
      final withSpeed = !_fixedSpeed && speed != 1;
      body = _api.post('audio/speech', {'model': _byRequest, 'input': text, 'response_format': 'pcm',
          'voice': OpenRouterTextModels.voiceFor(choice, lang), if (withSpeed) 'speed': speed,
      }, timeout: const Duration(seconds: 20)).listen((bytes) {
        final pcm = samples.take(Uint8List.fromList(bytes));
        if (pcm.isNotEmpty) out.add(pcm);
      }, onError: (Object e) {
        body?.cancel().ignore();
        // Some voices refuse a reading speed, or this one. They then read at their own.
        if (withSpeed && e is ProviderError && e.status == 400 && e.message.contains('speed')) {
          _fixedSpeed = true;
          return ask();
        }
        out.addError(e);
        unawaited(out.close());
      }, onDone: () => unawaited(out.close()));
    }
    out..onListen = ask..onPause = (() => body?.pause())..onResume = (() => body?.resume())
        ..onCancel = (() => body?.cancel());
    return out.stream;
  }
}

class _Clause {
  _Clause(this.text);
  final String text;
  final samples = WholeSamples();
  late final StreamController<Uint8List> out;
  bool ended = false;
}

/// One speaker on the connection. It reads one clause at a time; the others wait behind it.
class _Speaker {
  _Speaker(this.lang, this.id);
  final Lang lang;
  String id;
  final queue = <_Clause>[];
  _Clause? active;
  Timer? stall;
  int get load => queue.length + (active == null ? 0 : 1);
}

class _Line {
  _Line(this.voice, this.socket) {
    _sub = socket.messages.listen(_onMessage, onError: (Object e) => shut('$e'),
        onDone: () => shut(socketCloseReason(socket)));
    _renewal = Timer(const Duration(minutes: 27), () => voice._connect().then<void>((_) {
      _old = true;
      _rest();
    }, onError: (Object _) {}));
    for (final s in speakers) { _create(s); }
  }

  final OpenRouterVoice voice;
  final WireSocket socket;
  late final StreamSubscription<Object?> _sub;
  final speakers = [for (var i = 0; i < 4; i++) _Speaker(i.isEven ? Lang.en : Lang.zh, 'v$i')];
  int _ids = 4;
  final _age = Stopwatch()..start();
  bool _dead = false, _spoke = false, _old = false;

  static const _stallAfter = Duration(seconds: 3); // without any sound: the connection is dead

  /// OpenRouter ends a connection after 30 minutes. Before that a new one opens, and this one ends at its next pause.
  late final Timer _renewal;

  void _rest() {
    if (_old && speakers.every((s) => s.load == 0)) shut('renewed');
  }

  void _send(Map<String, Object?> event) {
    if (_dead) return;
    try { socket.sendText(jsonEncode(event)); } catch (e) { shut('$e'); }
  }

  void _create(_Speaker s) => _send({'contextId': s.id, 'create': {
    'voiceId': OpenRouterTextModels.voiceFor(voice.choice, s.lang), 'language': s.lang == Lang.en ? 'en-US' : 'zh-CN',
    'audioConfig': {'audioEncoding': 'PCM', 'sampleRateHertz': voiceSampleRate, 'speakingRate': voice.speed},
  }});

  Stream<Uint8List> speak(String text, Lang lang) {
    final clause = _Clause(text);
    late final _Speaker s;
    clause.out = StreamController<Uint8List>(onListen: () {
      s = speakers.where((s) => s.lang == lang).reduce((a, b) => b.load < a.load ? b : a);
      s.queue.add(clause);
      _next(s);
    }, onCancel: () => _finish(s, clause, cancelled: true));
    return clause.out.stream;
  }

  void _next(_Speaker s) {
    if (_dead || s.active != null || s.queue.isEmpty) return;
    final clause = s.active = s.queue.removeAt(0);
    _send({'contextId': s.id, 'sendText': {'text': clause.text}});
    _send({'contextId': s.id, 'flushContext': <String, Object?>{}});
    if (clause.ended) return;
    _watch(s);
    clause.out.add(clauseSent);
  }

  void _watch(_Speaker s) {
    s.stall?.cancel();
    s.stall = Timer(_stallAfter, () => shut('the voice gave no sound'));
  }

  /// A clause that failed here is read out by request, from its start: a repeated word is better than a missing one.
  void _finish(_Speaker s, _Clause clause, {bool failed = false, bool cancelled = false}) {
    if (clause.ended) return;
    clause.ended = true;
    if (failed && !voice._closed) {
      clause.out.add(clauseSent);
      unawaited(clause.out.addStream(voice._request(clause.text, s.lang)).then((_) => clause.out.close()));
    } else if (!cancelled) {
      if (failed) clause.out.addError(voice._api.error('the voice was closed'));
      unawaited(clause.out.close());
    }
    s.queue.remove(clause);
    if (!identical(s.active, clause)) return;
    s.active = null;
    s.stall?.cancel();
    if (_dead) return;
    if (cancelled || failed) { // it is still being read out: a new speaker takes the place
      _send({'contextId': s.id, 'cancelContext': <String, Object?>{}});
      s.id = 'v${_ids++}';
      _create(s);
    }
    _next(s);
    _rest();
  }

  void _onMessage(Object? message) {
    final e = message is String ? decodeObject(message) : null;
    if (e == null || _dead) return;
    final result = asMap(e['result']), id = asText(result?['contextId'] ?? e['contextId']);
    final s = speakers.where((s) => s.id == id).firstOrNull;
    final problem = e['error'] ?? switch (asMap(result?['status'])) {
      final status? when (asInt(status['code']) ?? 0) != 0 => status['message'] ?? 'refused',
      _ => null,
    };
    if (problem != null) {
      final text = asText(asMap(problem)?['message'] ?? problem);
      if (s?.active case final clause?) {
        _finish(s!, clause, failed: true);
      } else if (id.isEmpty) {
        shut(text);
      }
      return;
    }
    final clause = s?.active;
    if (s == null || clause == null || result == null) return;
    if (asMap(result['audioChunk']) case final chunk?) {
      _watch(s);
      _spoke = true;
      final pcm = clause.samples.take(base64Decode(asText(chunk['audioContent'])));
      if (pcm.isNotEmpty) clause.out.add(pcm);
      for (final waiting in s.queue) { waiting.out.add(Uint8List(0)); }
    }
    if (result.containsKey('flushCompleted')) _finish(s, clause);
  }

  void shut(String reason) {
    if (_dead) return;
    _dead = true;
    _renewal.cancel();
    unawaited(_sub.cancel());
    socket.close().ignore();
    if (!_old) voice._api.renew();
    voice._api.onTrace?.call('voice_connection', {'state': 'closed', 'reason': voice._api.clean(reason)});
    for (final s in speakers) {
      for (final clause in [?s.active, ...s.queue]) { _finish(s, clause, failed: true); }
    }
    voice._lost(this, lived: _spoke || _age.elapsed > const Duration(minutes: 1));
  }
}
