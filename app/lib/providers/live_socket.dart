/// What the live recognizers share: one WebSocket connection and the audio timeline behind its events.
/// Nothing here knows a provider.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../pipeline/clock.dart';
import '../pipeline/stages.dart';
import 'transport.dart';

/// An endpoint that takes its own keys and ids out of an error's text.
abstract interface class RedactingEndpoint {
  String redact(Object? text);
}

/// Server times of one recognizer connection as session samples. Every frame sent says where it
/// lies in the session, so audio that begins later than the connection was opened for (the ring
/// had moved on) keeps its place. Silence the adapter added to end a sentence by hand is not
/// session audio: it takes time on the server's clock and no session samples.
class AudioTimeline {
  AudioTimeline(this.first) : _end = first;

  /// The session sample the connection was opened for: the place of its events before any audio.
  final int first;
  int _sent = 0;
  int _end;

  /// Where each unbroken stretch began: samples sent before it, its session sample, audio or not.
  final List<(int, int, bool)> _runs = [];

  /// A frame of [samples] that starts at session sample [firstSample].
  void audio(int firstSample, int samples) {
    if (_runs.isEmpty || !_runs.last.$3 || firstSample != _end) _runs.add((_sent, firstSample, true));
    _sent += samples;
    _end = firstSample + samples;
  }

  void silence(int samples) {
    _runs.add((_sent, _end, false));
    _sent += samples;
  }

  /// The session sample at the end of the audio sent so far.
  int get end => _end;

  /// The session sample at [ms] on the server clock. At a skipped interval an exclusive end belongs
  /// to the preceding stretch, while the next start belongs to the following stretch.
  int at(int ms, {bool endBoundary = false}) {
    final p = math.min(math.max(0, ms) * micSampleRate ~/ 1000, _sent);
    if (p == _sent) return _end;
    final inside = endBoundary && p > 0 ? p - 1 : p;
    for (var i = _runs.length - 1; i >= 0; i--) {
      final (sent, sample, isAudio) = _runs[i];
      if (sent <= inside) return isAudio ? sample + p - sent : sample;
    }
    return first;
  }
}

/// A live recognizer connection over one WebSocket. The subclass speaks the protocol: the opening
/// message, the audio framing, the events, and the finish. A sentence is ended by hand with
/// silence, since the documented commit does not work while the server detects sentence ends.
abstract class AsrSocketConnection<E extends RedactingEndpoint> implements RecognizerConnection {
  AsrSocketConnection(this.socket, this.endpoint, int firstSample) : timeline = AudioTimeline(firstSample);

  final WireSocket socket;
  final E endpoint;
  final AudioTimeline timeline;
  final StreamController<RecognizerEvent> _events = StreamController<RecognizerEvent>();
  final Completer<void> _ready = Completer<void>();
  final Completer<void> _gone = Completer<void>();
  StreamSubscription<Object?>? _sub;
  bool closed = false;
  bool _finishing = false;

  /// Silence that makes the server end the sentence: its end-of-sentence wait and a margin.
  int get endSilenceMs;

  @override
  Stream<RecognizerEvent> get events => _events.stream;

  /// Sends the opening message.
  void begin();
  void onEvent(Map<String, Object?> e);
  void sendAudio(Uint8List pcm16);
  void sendSilence(Uint8List pcm16) => sendAudio(pcm16);

  /// Asks the server to finish; it answers what is pending and closes.
  void sendFinish();

  /// Listens, opens, and waits until the server has taken the opening message.
  Future<void> open({Duration timeout = const Duration(seconds: 10)}) async {
    _sub = socket.messages.listen(_onMessage, onError: (Object e) => _onGone('$e'),
        onDone: () => _onGone(socketCloseReason(socket)));
    begin();
    try {
      await _ready.future.timeout(timeout);
    } catch (e) {
      _shut();
      if (e is ProviderError || e is Refusal) rethrow;
      throw ProviderError(e is TimeoutException ? 'no answer to the opening message' : endpoint.redact(e));
    }
  }

  void ready() {
    if (!_ready.isCompleted) _ready.complete();
  }

  /// The server has ended the session: after the finish, Stop need not wait for it to close.
  void finished() => _onGone('finished by the server');

  void sendJson(Map<String, Object?> event) {
    if (closed) return;
    try {
      socket.sendText(jsonEncode(event));
    } catch (e) {
      lost('$e');
    }
  }

  void emit(RecognizerEvent e) {
    if (!closed) _events.add(e);
  }

  /// The connection failed: before it was ready, [open] fails; after, the session reconnects and
  /// replays the audio not yet confirmed, unless [reason] is a [Refusal].
  void lost(Object reason, {bool skipReplay = false}) {
    if (closed) return;
    if (_finishing) return _onGone('$reason'); // the finish failed or was refused: closed as asked, not lost
    final error = reason is Refusal ? reason : ProviderError(endpoint.redact(reason));
    if (!_ready.isCompleted) {
      _ready.completeError(error);
    } else {
      _events.add(ConnectionClosed('$error', refusal: reason is Refusal ? reason : null, skipReplay: skipReplay));
    }
    _shut();
  }

  void _onMessage(Object? message) {
    if (closed || message is! String) return;
    final e = decodeObject(message);
    if (e != null) onEvent(e);
  }

  void _onGone(String reason) {
    if (!_gone.isCompleted) _gone.complete();
    if (_finishing) {
      _shut();
    } else {
      lost(reason);
    }
  }

  @override
  void send(MicFrame frame) {
    if (closed) return;
    timeline.audio(frame.firstSample, frame.sampleCount);
    sendAudio(frame.pcm16);
  }

  @override
  void commit() {
    if (closed) return;
    final ms = endSilenceMs;
    timeline.silence(ms * micSampleRate ~/ 1000);
    for (var left = ms; left > 0; left -= 100) {
      sendSilence(Uint8List(math.min(100, left) * micSampleRate ~/ 1000 * 2));
    }
  }

  /// Sends the finish and closes once the server has, or after 2 s.
  @override
  Future<void> close() async {
    if (closed || _finishing) return;
    _finishing = true;
    sendFinish();
    await _gone.future.timeout(const Duration(seconds: 2), onTimeout: () {});
    _shut();
  }

  void _shut() {
    if (closed) return;
    closed = true;
    unawaited(_sub?.cancel());
    unawaited(_events.close());
    socket.close().ignore();
  }
}
