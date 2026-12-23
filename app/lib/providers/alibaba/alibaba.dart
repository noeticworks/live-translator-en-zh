/// What the Alibaba Cloud Model Studio (DashScope) adapters share: regional endpoints and their
/// headers, errors and the streamed chat completion.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../../pipeline/language.dart';
import '../../pipeline/stages.dart';
import '../live_socket.dart';
import '../transport.dart';

export '../live_socket.dart';
export '../transport.dart' show WholeSamples;
export 'qwen_items.dart';

/// Where the adapters connect and how they sign requests. The default region is Beijing.
class AlibabaEndpoint implements RedactingEndpoint {
  const AlibabaEndpoint(this.apiKey, {this.workspaceId = '', this.workspaceHost = false, this.host = '',
      this.region = 'cn-beijing', this.profileSecrets = const []});

  final String apiKey;
  final String workspaceId;
  final String region;
  final List<String> profileSecrets;

  /// Use the workspace's regional host when an ID is available.
  /// The classic endpoints use separate hosts for mainland China and Singapore.
  final bool workspaceHost;

  /// A host given by hand; it overrides both.
  final String host;

  String get hostName {
    if (host.isNotEmpty) return host;
    final ws = workspaceId.trim();
    final r = region.trim().isEmpty ? 'cn-beijing' : region.trim();
    if (workspaceHost && ws.isNotEmpty) return '$ws.$r.maas.aliyuncs.com';
    return r.toLowerCase() == 'ap-southeast-1' ? 'dashscope-intl.aliyuncs.com' : 'dashscope.aliyuncs.com';
  }

  /// The list prices in the adapters are those of the Beijing region.
  bool get hasListPrices => region.trim().isEmpty || region.trim().toLowerCase() == 'cn-beijing';

  Uri https(String path) => Uri(scheme: 'https', host: hostName, path: path);

  Uri wss(String path, {String? model}) =>
      Uri(scheme: 'wss', host: hostName, path: path, queryParameters: model == null ? null : {'model': model});

  /// [stream]: the answer streams, so it must not be compressed.
  Map<String, String> headers({bool json = false, bool stream = false, bool dashscopeSse = false}) => {
        'Authorization': 'Bearer ${apiKey.trim()}',
        if (json) 'Content-Type': 'application/json; charset=utf-8',
        if (stream) 'Accept-Encoding': 'identity',
        if (dashscopeSse) 'X-DashScope-SSE': 'enable',
        if (workspaceId.trim().isNotEmpty) 'X-DashScope-WorkSpace': workspaceId.trim(),
      };

  /// [e] as text without the key and without the workspace id (the workspace host's name begins with it).
  @override
  String redact(Object? e) => redactSecrets('$e', keys: [apiKey, workspaceId, ...profileSecrets]);

  /// The vendor's [code] and [message] (after an HTTP [status]) as a [Refusal] when the code is one that Alibaba's
  /// error-code page (help.aliyun.com/zh/model-studio/error-code, read 7 Dec 2026) gives for a refused account or key.
  Refusal? refusal(String code, String message, {int? status}) => const {'Arrearage', 'InvalidApiKey',
        'invalid_api_key', 'NOT AUTHORIZED', 'AccessDenied', 'access_denied', 'AccessDenied.Unpurchased',
        'Model.AccessDenied', 'Workspace.AccessDenied', 'PrepaidBillOverdue', 'PostpaidBillOverdue',
        'CommodityNotPurchased', 'BudgetLimitExceeded', 'AllocationQuota.FreeTierOnly'}.contains(code)
      ? Refusal(redact('${status == null ? '' : 'HTTP $status: '}$code: $message'))
      : null;
}

/// The error of an HTTP answer of 400 or more: its body's first 64 KiB as read until it ends or fails, 5 s at most.
/// A body of server-sent events is read by its first `data:` line. A refusal comes as a [Refusal].
Future<Exception> httpError(AlibabaEndpoint endpoint, WireResponse res) async {
  final bytes = BytesBuilder(copy: false), read = Completer<void>();
  void end([Object? _]) => read.isCompleted ? null : read.complete();
  final reading = res.body.listen((b) => bytes.add(b.take(65536 - bytes.length).toList()), onError: end, onDone: end);
  await read.future.timeout(const Duration(seconds: 5), onTimeout: () {});
  reading.cancel().ignore(); // not waited for: a body may never take its cancel
  final body = utf8.decode(bytes.takeBytes(), allowMalformed: true);
  final m = decodeObject(body) ?? decodeObject(RegExp('^data:(.*)', multiLine: true).firstMatch(body)?[1] ?? '');
  final err = asMap(m?['error']) ?? m;
  final code = asText(err?['code']);
  final message = asText(err?['message']);
  final text = message.isNotEmpty ? message : (body.length > 200 ? body.substring(0, 200) : body);
  return endpoint.refusal(code, text, status: res.status) ??
      ProviderError(endpoint.redact(text), code: code.isEmpty ? null : endpoint.redact(code), status: res.status);
}

/// A stage that sends its requests over the call's HTTP client. Start opens its connection to
/// the host with a request that carries no key and calls no model, so the first sentence does not
/// pay for the set-up (speedup 4). The client keeps the connection and its owner closes it after
/// the call, so there is nothing to close here.
abstract class WarmHttp implements WarmStage {
  WarmHttp(this.endpoint, this.http);

  final AlibabaEndpoint endpoint;
  final WireHttp http;

  @override
  Future<void> warmUp() => http.warm(endpoint.https('/'));

  @override
  Future<void> close() async {}
}

/// An OpenAI-compatible chat completion, streamed: each update holds the text so far, and the update of the chunk that
/// reports the tokens carries them, once. The answer is whole at its stop chunk, whose update says so (`whole`); the
/// stream ends at `[DONE]`, and the rest of the body is then read to its end without holding the answer up, as the
/// client keeps a connection for the next sentence only if its answer was read out; no timer ends that reading. An
/// answer whose consumer leaves before its end (an early translation dropped, the losing try of a run) is read out
/// behind it too, for [readOut] at most; then its connection is closed. An answer that fails is closed at once.
Stream<TranslationUpdate> streamChat(WireHttp http, AlibabaEndpoint endpoint, Map<String, Object?> body,
    {Duration readOut = const Duration(seconds: 3)}) {
  final out = StreamController<TranslationUpdate>();
  final text = StringBuffer();
  StreamSubscription<SseEvent>? sub;
  Timer? bound;

  // The body is over or has failed: a consumer still waiting gets [error], the connection is given up.
  void end(Object error) {
    bound?.cancel();
    sub?.cancel().ignore();
    if (!out.isClosed) {
      out.addError(error);
      unawaited(out.close());
    }
  }

  void onEvent(SseEvent e) {
    if (out.isClosed || !out.hasListener) return; // whole, or abandoned: the rest is only read out
    if (e.data.trim() == '[DONE]') return unawaited(out.close());
    final chunk = decodeObject(e.data);
    if (chunk == null) return;
    if (asMap(chunk['error']) case final err?) {
      final (code, text) = (asText(err['code']), endpoint.redact(asText(err['message'])));
      return end(endpoint.refusal(code, text) ?? ProviderError(text, code: endpoint.redact(code)));
    }
    final choices = chunk['choices'], u = asMap(chunk['usage']);
    final choice = choices is List<Object?> && choices.isNotEmpty ? asMap(choices.first) : null;
    final usage = u == null ? null : Usage(inputTokens: asInt(u['prompt_tokens']) ?? 0,
        outputTokens: asInt(u['completion_tokens']) ?? 0); // given to the run at its own chunk, not held to `[DONE]`
    final delta = asText(asMap(choice?['delta'])?['content']);
    final stop = asText(choice?['finish_reason']); // "stop": the answer is whole, before `[DONE]`
    if (delta.isNotEmpty || stop == 'stop' || usage != null) {
      out.add(TranslationUpdate((text..write(delta)).toString(), usage: usage, whole: stop == 'stop'));
    }
    if (stop == 'length') return end(ProviderError('answer cut short'));
  }

  out.onListen = () async {
    try {
      final url = endpoint.https('/compatible-mode/v1/chat/completions');
      final res = await http.post(url, endpoint.headers(json: true, stream: true), jsonEncode(body));
      if (bound?.isActive == false) return res.body.listen(null).cancel().ignore(); // abandoned over [readOut] ago
      if (res.status >= 400) return end(await httpError(endpoint, res));
      sub = readSse(res.body)
          .listen(onEvent, onError: end, onDone: () => end(ProviderError('the answer stopped before its end')));
    } catch (e) {
      end(e);
    }
  };
  out.onCancel = () {
    if (!out.isClosed) bound = Timer(readOut, () => sub?.cancel().ignore());
  };
  return out.stream;
}

/// The glossary entries whose term is in the sentence, as (source, target) in its direction.
List<(String, String)> termsFor(TranslationRequest r) {
  final lower = r.text.toLowerCase();
  return [
    for (final MapEntry(key: en, value: zh) in r.glossary.entries)
      if (en.trim().isNotEmpty && zh.trim().isNotEmpty)
        if (r.from == Lang.en ? lower.contains(en.trim().toLowerCase()) : r.text.contains(zh.trim()))
          r.from == Lang.en ? (en.trim(), zh.trim()) : (zh.trim(), en.trim()),
  ];
}

/// The voice to speak each output language, and the language type the voice models take: Ethan
/// for Chinese, Cherry for English.
String voiceFor(Lang output) => output == Lang.zh ? 'Ethan' : 'Cherry';

String languageType(Lang output) => output == Lang.zh ? 'Chinese' : 'English';
