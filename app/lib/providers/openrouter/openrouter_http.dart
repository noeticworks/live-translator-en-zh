import 'dart:async';
import 'dart:convert';
import 'dart:io' show HandshakeException, SocketException, WebSocketException;
import 'dart:typed_data';

import '../../config/keys.dart';
import '../../pipeline/stages.dart';
import '../live_socket.dart';
import '../transport.dart';

/// One HTTP client for the conversation. Each model request has a wall-clock bound, including its body.
class OpenRouterHttp implements RedactingEndpoint {
  OpenRouterHttp(Keys keys, this._http) : _key = keys.openrouterApiKey.trim(), _secrets = keys.secretValues;

  final WireHttp _http;
  final String _key;
  final List<String> _secrets;
  final _active = <void Function()>{};
  TraceEvent? onTrace;
  void fallback(String stage, String selected, String answered) =>
      onTrace?.call('model_fallback', {'stage': stage, 'selected_model': selected, 'answered_model': answered});
  bool _closed = false;
  bool get closed => _closed;

  String clean(Object error) => redactSecrets('$error', keys: _secrets);

  @override
  String redact(Object? text) => clean('$text');

  /// Opens a live connection to [model]. The live service is an alpha at OpenRouter (December 2026): 30 minutes a
  /// connection and 20 new connections a minute.
  Future<WireSocket> dial(String model, Map<String, String> options, SocketOpener? open) {
    if (_closed) throw error('OpenRouter connection closed');
    return openSocket(Uri(scheme: 'wss', host: 'openrouter.ai', path: '/api/alpha/realtime',
        queryParameters: {'model': model, ...options}), {'Authorization': 'Bearer $_key'}, open: open);
  }

  static bool networkDown(Object e) => e is SocketException || e is HandshakeException || e is TimeoutException;

  /// The error of a failed [dial]. Only a refused key ends the conversation. Each live connection reserves $0.50 until
  /// the one before it is settled, so a 402 here can pass; an empty account shows in the backup's own request.
  Exception dialError(Object e) => switch (e is WebSocketException ? e.httpStatusCode : null) {
    null => error(e),
    401 => failure(401, ''),
    final status => ProviderError('OpenRouter did not open the live connection (HTTP $status).', status: status),
  };

  /// The network broke: the next request opens a connection of its own.
  void renew() { if (_http case final RenewableWireHttp http when !_closed) http.renew(); }

  Exception error(Object e) => switch (e) {
    Refusal() => Refusal(clean(e)),
    ProviderError() => ProviderError(clean(e.message), code: e.code, status: e.status),
    _ => ProviderError(clean(e)),
  };

  Exception failure(int status, String body) {
    final safe = clean(asMap(decodeObject(body)?['error'])?['message'] ?? body); // the rest names the account
    if (status == 401) return Refusal(clean('OpenRouter refused the key (HTTP 401). Check it in Settings > Keys.'));
    if (status == 402 || status == 403 && safe.toLowerCase().contains('limit')) {
      return Refusal(clean('OpenRouter credit or the key’s spending limit is exhausted (HTTP $status).'));
    }
    return ProviderError(safe.length > 200 ? '${safe.substring(0, 200)}…' : safe, status: status);
  }

  Future<void> warmUp() async {
    if (_closed) return;
    try {
      await _http.warm(Uri.https('openrouter.ai', '/')).timeout(const Duration(seconds: 8));
    } catch (e) {
      throw error(e);
    }
  }

  Stream<List<int>> post(String path, Map<String, Object?> json, {required Duration timeout, bool sse = false}) {
    final out = StreamController<List<int>>();
    final cancelled = Completer<void>();
    StreamSubscription<List<int>>? body;
    Timer? timer;
    late void Function() abort;
    void end([Object? problem, bool broke = false]) {
      if (out.isClosed) return;
      if (broke) renew();
      _active.remove(abort);
      timer?.cancel();
      cancelled.complete();
      body?.cancel().ignore();
      if (problem != null) out.addError(error(problem));
      unawaited(out.close());
    }

    abort = () => end('OpenRouter request closed');
    out.onListen = () async {
      if (_closed) return abort();
      _active.add(abort);
      timer = Timer(timeout, () => end('OpenRouter request timed out', true));
      try {
        final url = Uri.https('openrouter.ai', '/api/v1/$path'), payload = jsonEncode(json);
        final headers = {
          'Authorization': 'Bearer $_key', 'Content-Type': 'application/json; charset=utf-8',
          if (sse) 'Accept-Encoding': 'identity',
        };
        final client = _http;
        final response = await (client is CancellableWireHttp
            ? client.post(url, headers, payload, cancelled: cancelled.future) : client.post(url, headers, payload));
        if (out.isClosed || response.status == 401 || response.status == 402) {
          response.body.listen(null).cancel().ignore();
          if (!out.isClosed) end(failure(response.status, ''));
          return;
        }
        final failed = response.status < 200 || response.status >= 300;
        final message = BytesBuilder();
        body = response.body.listen((chunk) {
          if (!failed) {
            out.add(chunk);
          } else if (message.length < 8192) {
            message.add(chunk.take(8192 - message.length).toList());
          }
        }, onError: (Object e) => end(e, true), onDone: () {
          body = null;
          end(failed ? failure(response.status, utf8.decode(message.takeBytes(), allowMalformed: true)) : null);
        });
      } catch (e) {
        end(e, true);
      }
    };
    out.onCancel = end;
    return out.stream;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    for (final abort in _active.toList()) { abort(); }
    try {
      _http.close();
    } catch (e) {
      throw error(e);
    }
  }
}
