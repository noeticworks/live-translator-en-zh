import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_translator/config/keys.dart';
import 'package:live_translator/config/paths.dart';
import 'package:live_translator/config/settings.dart';
import 'package:live_translator/pipeline/language.dart';
import 'package:live_translator/pipeline/stages.dart';
import 'package:live_translator/pipeline/translation.dart';
import 'package:live_translator/pipeline/turns.dart';
import 'package:live_translator/providers/openrouter/openrouter_http.dart';
import 'package:live_translator/providers/openrouter/openrouter_live_stt.dart';
import 'package:live_translator/providers/openrouter/openrouter_models.dart';
import 'package:live_translator/providers/openrouter/openrouter_set.dart';
import 'package:live_translator/providers/openrouter/openrouter_stt.dart';
import 'package:live_translator/providers/transport.dart';
import 'package:live_translator/store/files.dart';
import 'package:live_translator/ui/app.dart';
import 'package:live_translator/ui/controller.dart';
import 'package:live_translator/ui/typed_model_field.dart';

import 'fakes/fake_wire.dart';
import 'call_state_widget_test.dart' show TesterClock;
import 'fakes/harness.dart' show FakeAudio, FakeClock, FakeMic;
import 'part1_ui_skins_test.dart' show keyed;
import 'part3_bubbles_split_test.dart' show screen;
import 'part5_voice_keys_test.dart' show press;

const _key = 'fixture/router+key', _keys = Keys(openrouterApiKey: _key);
const _scribe = OpenRouterTextModels.defaultListener, _tts = OpenRouterTextModels.defaultVoice;
const _mt = OpenRouterTextModels.defaultTranslatorModel, _inworld = 'inworld/inworld-stt-1.5-realtime';

Map<String, Object?> _obj(Object? v) => v as Map<String, Object?>;
Uint8List _quiet(int ms) => Uint8List(ms * 32);
Uint8List _loud(int ms) => Uint8List.fromList([for (var i = 0; i < ms * 16; i++) ...const [0x98, 0x08]]);
String _word(String text, {String? finish}) => 'data: ${jsonEncode({'choices': [
  {'delta': {'content': text}, 'finish_reason': finish},
]})}\n\n';
FakeHttp _translator(String text) => FakeHttp((_) => answer(200, [_word(text, finish: 'stop'), 'data: [DONE]\n\n']));

/// Plays Scribe and the Inworld voice: a listener greets, a voice answers each flush with [pcm].
void _serve(FakeSocket s, {List<int> pcm = const [1, 0, 2, 0]}) {
  if ('${s.url.queryParameters['model']}'.contains('scribe')) return s.serve({'message_type': 'session_started'});
  s.onJson = (s, m) {
    if (!m.containsKey('flushContext')) return;
    s..serve({'result': {'contextId': m['contextId'], 'audioChunk': {'audioContent': base64Encode(pcm)}}})
      ..serve({'result': {'contextId': m['contextId'], 'flushCompleted': <String, Object?>{}}});
  };
}

OpenRouterLiveSet _set({FakeHttp? http, FakeSockets? sockets, SocketOpener? open, String listener = _scribe,
    String voice = _tts, String mt = _mt}) => OpenRouterLiveSet(_keys, listener: listener, translatorModel: mt,
        voiceModel: voice, http: http ?? _translator('好'), open: open ?? sockets!.open);

class _Renewing extends FakeHttp implements RenewableWireHttp {
  _Renewing(super.handler);
  int renewed = 0;
  @override
  void renew() => renewed++;
}

class _Mic implements MicSource {
  _Mic(this.frames);
  final StreamController<Uint8List> frames;
  @override
  Future<Stream<Uint8List>> start() async => frames.stream;
  @override
  Future<void> stop() async {} // after a second without audio the app starts it again
}

void main() {
  test('the live engine keeps one choice for each job, typed models included, and forgets retired ones', () {
    const engine = EngineChoice.openrouterLive;
    expect(AppSettings.fromJson({'engine': 'openrouter_live'}).engine, engine);
    expect(_keys.hasKeyFor(engine) && !const Keys(apiKey: 'x').hasKeyFor(engine), isTrue);
    const fresh = AppSettings();
    expect((fresh.openrouterListener, fresh.openrouterVoice, fresh.openrouterVoiceSpeed), (_scribe, _tts, 120));
    final old = AppSettings.fromJson({'openrouter_listener': 'gone/model', 'openrouter_voice': 7,
        'openrouter_voice_speed': 500});
    expect((old.openrouterListener, old.openrouterVoice, old.openrouterVoiceSpeed), (_scribe, _tts, 120));

    String? listen(String id) => OpenRouterTextModels.typed(OpenRouterPart.listen, id);
    String? speak(String id) => OpenRouterTextModels.typed(OpenRouterPart.speak, id);
    expect(listen(' vendor/new-stt:free '), 'custom:vendor/new-stt:free');
    for (final bad in ['', 'no-slash', 'a/b c', 'assemblyai/stt-3-7-realtime', 'openai/gpt-realtime']) {
      expect(listen(bad), isNull, reason: bad);
    }
    expect((speak('x/y-live'), OpenRouterTextModels.typed(OpenRouterPart.translate, 'google/gemini-3.8-live')),
        (null, null));
    final voice = speak('vendor/tts  anna  li')!;
    final kept = AppSettings.fromJson(const AppSettings().copyWith(openrouterVoice: voice,
        openrouterTranslatorModel: 'custom:vendor/mt', openrouterVoiceSpeed: 135).toJson());
    expect((kept.openrouterVoice, kept.openrouterTranslatorModel, kept.openrouterVoiceSpeed),
        ('custom:vendor/tts anna li', 'custom:vendor/mt', 135));
    expect(OpenRouterTextModels.wire(voice), 'vendor/tts');
    expect([for (final l in Lang.values) OpenRouterTextModels.voiceFor(voice, l)], unorderedEquals(['anna', 'li']));
    expect(OpenRouterTextModels.voiceFor(speak('vendor/tts anna')!, Lang.zh), 'anna');
    expect(OpenRouterTextModels.voiceFor(_tts, Lang.zh), 'Yichen');
    for (final part in OpenRouterPart.values) {
      final ids = OpenRouterTextModels.offered(part).map((m) => m.id);
      expect(ids.toSet(), hasLength(ids.length));
    }
  });

  test('English loses the full-width marks of a Mandarin context, and Mandarin keeps them', () {
    expect(tidyHeard('My flight lands at 20 to 6，so don\'t leave。'), "My flight lands at 20 to 6, so don't leave.");
    expect(tidyHeard(' OK，never mind。 '), 'OK, never mind.');
    expect(tidyHeard('好的，没问题。'), '好的，没问题。');
  });

  test('Scribe shows live words and gives each sentence once, at its place in the microphone audio', () async {
    final sockets = FakeSockets()..onOpen = _serve, set = _set(sockets: sockets);
    final conn = await set.recognizer.connect(firstSample: 8000), socket = sockets.last;
    expect(socket.url.toString(), startsWith('wss://openrouter.ai/api/alpha/realtime?model='));
    expect(socket.url.queryParameters, containsPair('model', _scribe));
    expect(socket.url.queryParameters, containsPair('commit_strategy', 'vad'));
    expect(socket.headers['Authorization'], 'Bearer $_key');
    final events = <RecognizerEvent>[];
    conn.events.listen(events.add);
    for (var i = 0; i < 60; i++) { conn.send(MicFrame(_quiet(50), 8000 + i * 800)); }
    final sent = [for (final m in socket.sentJson) base64Decode('${m['audio_base_64']}').length];
    expect(sent, List.filled(30, 3200));
    socket..serve({'message_type': 'partial_transcript', 'text': '嗯。'}) // a guess in the silence
      ..serve({'message_type': 'partial_transcript', 'text': 'Meet'})
      ..serve({'message_type': 'partial_transcript', 'text': 'Meet me'})
      ..serve({'message_type': 'committed_transcript', 'text': 'Meet me.'})
      ..serve({'message_type': 'committed_transcript_with_timestamps', 'text': 'Meet me.', 'language_code': 'en',
          'words': [{'text': 'Meet', 'start': 0.5, 'end': 0.8, 'type': 'word'},
            {'text': 'me.', 'start': 0.9, 'end': 1.25, 'type': 'word'}]});
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(events.last, isA<SpeechIndicator>().having((e) => (e.text, e.startSample), 'clears', ('', 8000)));
    final words = events.whereType<PartialText>().where((e) => e is! SpeechIndicator).toList();
    final finals = events.whereType<FinalSentence>().toList();
    expect(words.map((p) => p.text), ['Meet', 'Meet me']);
    expect(words.map((p) => p.startSample).toSet(), hasLength(1));
    final f = finals.single;
    expect((f.text, f.label, f.startSample, f.endSample), ('Meet me.', 'en', 8000 + 8000, 8000 + 20000));
    // A sentence that comes without its times still counts.
    socket..serve({'message_type': 'partial_transcript', 'text': '好'})
      ..serve({'message_type': 'committed_transcript', 'text': '好。'});
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(events.whereType<FinalSentence>().last.text, '好。');
    await conn.close();
    expect(socket.closedByClient, isTrue);
    set.close();
  });

  test('Inworld is told the audio format, and its word times place the sentence', () async {
    final sockets = FakeSockets(), set = _set(sockets: sockets, listener: _inworld);
    final conn = await set.recognizer.connect(firstSample: 0), socket = sockets.last;
    expect(_obj(socket.sentJson.single['transcribeConfig'])['sampleRateHertz'], 16000);
    final events = <RecognizerEvent>[];
    conn.events.listen(events.add);
    conn.send(MicFrame(_quiet(3000), 0));
    socket..serve({'result': {'speechStarted': {'startTimeMs': 400}}})
      ..serve({'result': {'transcription': {'transcript': '好的', 'isFinal': false}}})
      ..serve({'result': {'transcription': {'transcript': '好的。', 'isFinal': true,
          'wordTimestamps': [{'word': '好的', 'startTimeMs': 420, 'endTimeMs': 900}]}}});
    await Future<void>.delayed(Duration.zero);
    final f = events.whereType<FinalSentence>().single;
    expect((f.text, f.startSample, f.endSample), ('好的。', 6400, 14400));
    socket.onJson = (s, m) { if (m.containsKey('closeStream')) s.drop(code: 1000); };
    await conn.close();
    set.close();
  });

  test('a connection is renewed before the 30-minute limit, but never inside a sentence', () {
    fakeAsync((a) {
      final sockets = FakeSockets()..onOpen = _serve, set = _set(sockets: sockets);
      late RecognizerConnection conn;
      unawaited(set.recognizer.connect(firstSample: 0).then((c) => conn = c));
      a.flushMicrotasks();
      final events = <RecognizerEvent>[];
      conn.events.listen(events.add);
      conn.send(MicFrame(_quiet(2000), 0));
      a.elapse(const Duration(minutes: 26));
      sockets.last.serve({'message_type': 'partial_transcript', 'text': 'Wait'});
      a.elapse(const Duration(minutes: 2));
      expect(events.whereType<ConnectionClosed>(), isEmpty);
      sockets.last.serve({'message_type': 'committed_transcript_with_timestamps', 'text': 'Wait.', 'words': []});
      a.flushMicrotasks();
      expect(events.whereType<FinalSentence>().single.text, 'Wait.');
      expect(events.whereType<ConnectionClosed>().single.refusal, isNull);
      set.close();
      a.flushMicrotasks();
      expect(a.pendingTimers, isEmpty);
    });
  });

  test('three refused live connections hand over to the clip recognizer; a lost network does not', () async {
    Object problem = const SocketException('no route');
    final set = _set(open: (_, _) => throw problem), traces = <String>[];
    (set.recognizer as OpenRouterLiveStt).onTrace = (event, fields) => traces.add('$event ${fields['stage']}');
    Future<Object> connect() => set.recognizer.connect(firstSample: 0).then<Object>((c) => c, onError: (Object e) => e);
    for (var i = 0; i < 5; i++) { expect(await connect(), isA<ProviderError>()); }
    problem = const WebSocketException('not upgraded', 503);
    for (var i = 0; i < 3; i++) { expect(await connect(), isA<ProviderError>()); }
    final conn = await connect();
    expect(conn, isA<DrainingRecognizerConnection>());
    expect(traces, ['model_fallback listening']);
    await (conn as RecognizerConnection).close();
    expect(await connect(), isA<ProviderError>()); // the live one again; one more refusal brings the stand-in back
    expect(await connect(), isA<DrainingRecognizerConnection>());
    set.close();
    final refused = _set(open: (_, _) => throw const WebSocketException('not upgraded', 401));
    await expectLater(refused.recognizer.connect(firstSample: 0), throwsA(isA<Refusal>()));
    refused.close();
  });

  test('credit that is only reserved does not end the conversation, and an empty account does', () async {
    final http = FakeHttp((_) => answer(402, ['no credit'])), sockets = FakeSockets()..onOpen = _serve;
    var refused = false;
    final set = _set(http: http, open: (url, headers) =>
        refused ? throw const WebSocketException('not upgraded', 402) : sockets.open(url, headers));
    final conn = await set.recognizer.connect(firstSample: 0);
    final closed = conn.events.where((e) => e is ConnectionClosed).cast<ConnectionClosed>().first;
    sockets.last.drop(code: 1008, reason: 'budget_exhausted');
    expect((await closed).refusal, isNull);
    refused = true;
    for (var i = 0; i < 2; i++) { // the drop above was the first of the three
      await expectLater(set.recognizer.connect(firstSample: 0), throwsA(isA<ProviderError>()));
    }
    final clips = await set.recognizer.connect(firstSample: 0);
    final last = clips.events.where((e) => e is ConnectionClosed).cast<ConnectionClosed>().first;
    clips.send(MicFrame(_loud(300), 0));
    clips.commit();
    expect('${(await last).refusal}', contains('402'));
    set.close();
  });

  test('the stand-in steps aside after 3 minutes, but not while somebody speaks', () {
    fakeAsync((a) {
      final set = _set(http: FakeHttp((_) => answer(200, ['{"text":"Hi","language":"en"}'])),
          open: (_, _) => throw const WebSocketException('busy', 503)), events = <RecognizerEvent>[];
      RecognizerConnection? standIn;
      for (var i = 0; i < 4; i++) {
        set.recognizer.connect(firstSample: 0).then((c) => standIn = c, onError: (_) => standIn = null).ignore();
        a.flushMicrotasks();
        expect(standIn != null, i == 3);
      }
      standIn!..events.listen(events.add)..send(MicFrame(_loud(300), 0));
      a.elapse(const Duration(minutes: 4));
      expect(events.whereType<ConnectionClosed>(), isEmpty);
      standIn!.send(MicFrame(_quiet(700), 4800));
      a.flushMicrotasks();
      expect(events.whereType<FinalSentence>().single.text, 'Hi');
      expect(events.whereType<ConnectionClosed>().single.refusal, isNull);
      set.close();
      a.elapse(const Duration(seconds: 5));
      expect(a.pendingTimers, isEmpty);
    });
  });

  test('a sentence whose two halves come far apart, or in the other order, is still given once', () {
    fakeAsync((a) {
      final sockets = FakeSockets()..onOpen = _serve, set = _set(sockets: sockets), heard = <String>[];
      set.recognizer.connect(firstSample: 0).then((c) {
        c.events.listen((e) { if (e is FinalSentence) heard.add(e.text); });
        c.send(MicFrame(_quiet(30000), 0));
      }).ignore();
      a.flushMicrotasks();
      void plain(String text) => sockets.last.serve({'message_type': 'committed_transcript', 'text': text});
      void timed(String text) => sockets.last.serve({'message_type': 'committed_transcript_with_timestamps',
          'text': text, 'words': <Object?>[]});
      plain('One.');
      a.elapse(const Duration(milliseconds: 1360));
      timed('One.');
      a.flushMicrotasks();
      expect(heard, ['One.']);
      timed('Two.');
      plain('Two.');
      a.elapse(const Duration(seconds: 1));
      expect(heard, ['One.', 'Two.']);
      for (var i = 0; i < 2; i++) { // said twice, it counts twice
        plain('Two.');
        a.elapse(const Duration(milliseconds: 100));
        timed('Two.');
        a.flushMicrotasks();
      }
      plain('Three.'); // the second sentence comes before the first one's times
      plain('Four.');
      timed('Three.');
      timed('Four.');
      a.elapse(const Duration(seconds: 1));
      expect(heard, ['One.', 'Two.', 'Two.', 'Two.', 'Three.', 'Four.']);
      sockets.last.serve({'message_type': 'partial_transcript', 'text': '嗯'}); // no live word, but a whole answer
      plain('嗯。');
      a.elapse(const Duration(seconds: 1));
      expect(heard.last, '嗯。');
      set.close();
      a.flushMicrotasks();
    });
  });

  test('without times a sentence starts early enough for a replay, and after a drop where the replay began', () async {
    final sockets = FakeSockets()..onOpen = _serve, set = _set(sockets: sockets);
    final conn = await set.recognizer.connect(firstSample: 16000), starts = <int>[];
    conn.events.listen((e) { if (e is PartialText && e is! SpeechIndicator) starts.add(e.startSample); });
    void word(String text) => sockets.last.serve({'message_type': 'partial_transcript', 'text': text});
    conn.send(MicFrame(_quiet(15000), 16000));
    word('Replayed');
    await Future<void>.delayed(Duration.zero);
    sockets.last.serve({'message_type': 'committed_transcript_with_timestamps', 'text': 'Replayed.',
        'words': [{'start': 1.0, 'end': 2.0, 'type': 'word'}]});
    word('Still replayed');
    await Future<void>.delayed(Duration.zero);
    sockets.last.serve({'message_type': 'committed_transcript_with_timestamps', 'text': 'Still replayed.',
        'words': [{'start': 3.0, 'end': 4.0, 'type': 'word'}]});
    conn.send(MicFrame(_quiet(15000), 256000));
    word('Now');
    await Future<void>.delayed(Duration.zero);
    expect(starts, [16000, 16000 + 32000, 16000 + 480000 - 40000]);
    set.close();
  });

  group('the live voice', () {
    test('has two speakers for each language, reads side by side and replaces one that was cut off', () async {
      final sockets = FakeSockets(), set = _set(sockets: sockets), voice = set.voice;
      await (voice as WarmStage).warmUp();
      final socket = sockets.last;
      final made = [for (final m in socket.sentJson) _obj(m['create'])];
      expect(made.map((c) => (c['voiceId'], c['language'])), [('Ashley', 'en-US'), ('Yichen', 'zh-CN'),
          ('Ashley', 'en-US'), ('Yichen', 'zh-CN')]);
      expect(_obj(made.first['audioConfig']), {'audioEncoding': 'PCM', 'sampleRateHertz': 24000, 'speakingRate': 1.2});
      socket.sentJson.clear();
      final first = <Uint8List>[], second = <Uint8List>[];
      final one = voice.speak('一', Lang.zh).listen(first.add);
      voice.speak('二', Lang.zh).listen(second.add);
      final texts = {for (final m in socket.sentJson) if (m['sendText'] != null) m['contextId']: m['sendText']};
      expect(texts, {'v1': {'text': '一'}, 'v3': {'text': '二'}});
      socket.sentJson.clear();
      await one.cancel();
      expect(socket.sentJson.map((m) => (m['contextId'], m.keys.last)), [('v1', 'cancelContext'), ('v4', 'create')]);
      // An odd byte waits for the next piece, and a late chunk of the cut speaker is dropped.
      for (final (id, bytes) in [('v1', [9, 9]), ('v3', [1, 0, 2]), ('v3', [0])]) {
        socket.serve({'result': {'contextId': id, 'audioChunk': {'audioContent': base64Encode(bytes)}}});
      }
      socket.serve({'result': {'contextId': 'v3', 'flushCompleted': <String, Object?>{}}});
      await Future<void>.delayed(Duration.zero);
      expect(first.where((c) => c.isNotEmpty), isEmpty);
      expect(second.expand((c) => c), [1, 0, 2, 0]);
      set.close();
      expect(socket.closed, isTrue);
    });

    test('answers by request while its connection is down, and opens it again', () async {
      final http = FakeHttp((_) => WireResponse(200, Stream.value(const [5, 0, 6, 0])));
      final sockets = FakeSockets()..onOpen = _serve, set = _set(http: http, sockets: sockets);
      await (set.voice as WarmStage).warmUp();
      Future<List<int>> say() async => [await for (final c in set.voice.speak('Hello', Lang.en)) ...c];
      expect(await say(), [1, 0, 2, 0]);
      sockets.last.drop(code: 1000, reason: 'max_session_duration');
      await Future<void>.delayed(Duration.zero);
      expect(sockets.opened, hasLength(2)); // it had spoken, so it opens again before anyone asks
      expect(await say(), [1, 0, 2, 0]);
      expect(http.requests, isEmpty);
      sockets.failNext = 9;
      sockets.last.drop();
      await Future<void>.delayed(Duration.zero);
      expect(await say(), [5, 0, 6, 0]);
      expect(http.requests.single.url.path, '/api/v1/audio/speech');
      expect(http.requests.single.json, {'model': 'inworld/inworld-tts-2', 'input': 'Hello',
          'response_format': 'pcm', 'voice': 'Ashley', 'speed': 1.2});
      set.close();
    });

    test('a line that dies goes on by request, from the start of the clause that was cut', () async {
      final http = _Renewing((_) => WireResponse(200, Stream.value(const [5, 0, 6, 0])));
      final sockets = FakeSockets(), set = _set(http: http, sockets: sockets);
      await (set.voice as WarmStage).warmUp();
      Future<List<int>> say(String text) async => [await for (final c in set.voice.speak(text, Lang.en)) ...c];
      final read = say('Cut here'), waiting = say('Not begun');
      await Future<void>.delayed(Duration.zero);
      sockets.last.serve({'result': {'contextId': 'v0', 'audioChunk': {'audioContent': base64Encode([1, 0])}}});
      await Future<void>.delayed(Duration.zero);
      expect(http.renewed, 0);
      sockets.last.drop();
      expect(await Future.wait([read, waiting]), [[1, 0, 5, 0, 6, 0], [5, 0, 6, 0]]);
      expect(http.requests.map((r) => r.json['input']), ['Cut here', 'Not begun']);
      expect(http.renewed, 1); // the other connections broke with it
      set.close();
    });

    test('before the 30-minute limit a new line opens, and the old one ends at its next pause', () {
      fakeAsync((a) {
        final sockets = FakeSockets(), set = _set(sockets: sockets), heard = <Uint8List>[];
        unawaited((set.voice as WarmStage).warmUp());
        a.flushMicrotasks();
        final old = sockets.last;
        a.elapse(const Duration(minutes: 27) - const Duration(seconds: 1));
        set.voice.speak('Long', Lang.en).listen(heard.add);
        a.elapse(const Duration(seconds: 1));
        expect((sockets.opened.length, old.closed), (2, false));
        old..serve({'result': {'contextId': 'v0', 'audioChunk': {'audioContent': base64Encode([1, 0])}}})
          ..serve({'result': {'contextId': 'v0', 'flushCompleted': <String, Object?>{}}});
        a.flushMicrotasks();
        expect(heard.last, [1, 0]);
        expect((old.closed, sockets.last.closed), (true, false));
        set.voice.speak('Next', Lang.en).listen((_) {}, onError: (_) {});
        expect(sockets.last.sentJson.last, {'contextId': 'v0', 'flushContext': <String, Object?>{}});
        set.close();
        a.flushMicrotasks();
        expect(a.pendingTimers, isEmpty);
      });
    });

    test('while its connection is refused it does not try again at every clause', () {
      fakeAsync((a) {
        final http = FakeHttp((_) => WireResponse(200, Stream.value(const [5, 0])));
        var dials = 0;
        final set = _set(http: http, open: (_, _) { dials++; throw const WebSocketException('busy', 503); });
        for (var i = 0; i < 60; i++) {
          set.voice.speak('Hi', Lang.en).drain<void>().ignore();
          a.elapse(const Duration(seconds: 1));
        }
        expect(dials, inInclusiveRange(3, 5));
        expect(http.requests, hasLength(60));
        set.close();
        a.flushMicrotasks();
        expect(a.pendingTimers, isEmpty);
      });
    });

    test('a clause without sound for 3 seconds, or one the voice refused, is read by request', () {
      fakeAsync((a) {
        final http = FakeHttp((_) => WireResponse(200, Stream.value(const [5, 0])));
        final sockets = FakeSockets(), set = _set(http: http, sockets: sockets), sent = <Uint8List>[];
        unawaited((set.voice as WarmStage).warmUp());
        a.flushMicrotasks();
        set.voice.speak('One', Lang.en).listen(sent.add);
        set.voice.speak('Two', Lang.en).listen((_) {});
        sockets.last.serve({'result': {'contextId': 'v2', 'status': {'code': 3, 'message': 'bad text'}}});
        a.flushMicrotasks();
        expect((http.requests.single.json['input'], sockets.last.closed), ('Two', false));
        a.elapse(const Duration(seconds: 3));
        expect(http.requests.map((r) => r.json['input']), ['Two', 'One']);
        expect(sockets.opened.first.closed, isTrue);
        expect(sent.last, [5, 0]);
        expect(sent.where((c) => identical(c, clauseSent)), hasLength(2)); // its wait starts again with the request
        set.close();
        a.flushMicrotasks();
        expect(a.pendingTimers, isEmpty);
      });
    });

    test('the free voice has a paid stand-in, and an error does not name the account', () async {
      final http = FakeHttp((_) => answer(404,
          ['{"error":{"message":"No endpoints found.","code":404},"user_id":"u_1"}']));
      final set = _set(http: http, sockets: FakeSockets()..failNext = 9,
          voice: 'inworld/inworld-tts-2-flash-realtime:free');
      await expectLater(set.voice.speak('Hi', Lang.en).drain<void>(), throwsA(isA<ProviderError>()
          .having((e) => e.message, 'message', 'No endpoints found.').having((e) => e.status, 'status', 404)));
      expect(http.requests.single.json['model'], 'inworld/inworld-tts-2-flash');
      set.close();
    });

    test('a voice that refuses the reading speed is asked again without it, once', () async {
      final http = FakeHttp((r) => r.json.containsKey('speed')
          ? answer(400, ['{"error":{"message":"speed must be between 0.7 and 1.2"}}'])
          : WireResponse(200, Stream.value(const [5, 0])));
      final set = _set(http: http, sockets: FakeSockets(), voice: 'custom:vendor/tts anna li');
      for (final lang in Lang.values) { await set.voice.speak('Hi', lang).drain<void>(); }
      expect(http.requests.map((r) => (r.json['voice'], r.json.containsKey('speed'))),
          [(OpenRouterTextModels.voiceFor('custom:vendor/tts anna li', Lang.values.first), true),
            (OpenRouterTextModels.voiceFor('custom:vendor/tts anna li', Lang.values.first), false),
            (OpenRouterTextModels.voiceFor('custom:vendor/tts anna li', Lang.values.last), false)]);
      set.close();
    });
  });

  group('the translator', () {
    const request = TranslationRequest(text: 'Good', from: Lang.en, context: [], glossary: {});

    test('asks for the fastest host and keeps its connection for the next sentence', () async {
      final http = _translator('好'), set = _set(http: http, sockets: FakeSockets());
      for (var i = 0; i < 3; i++) {
        expect((await set.translator.translate(request).last).text, '好');
        await Future<void>.delayed(Duration.zero);
      }
      // A dropped early translation is read to its end too.
      await set.translator.translate(request).listen((_) {}).cancel();
      await Future<void>.delayed(Duration.zero);
      expect((http.opened, http.abandoned), (1, 0));
      expect(http.requests.first.json, containsPair('provider', {'sort': 'latency'}));
      expect(http.requests.first.json['model'], _mt);
      set.close();
    });

    test('after a try without an answer the backup asks over a new connection', () {
      fakeAsync((a) {
        final dead = StreamController<List<int>>();
        final http = _Renewing((r) => r.json['model'] == _mt ? WireResponse(200, dead.stream)
            : answer(200, [_word('好', finish: 'stop'), 'data: [DONE]\n\n']));
        final set = _set(http: http, sockets: FakeSockets());
        TranslationUpdate? last;
        set.translator.translate(request).listen((u) => last = u);
        a.elapse(const Duration(milliseconds: 1900));
        expect((http.renewed, last), (0, null));
        a.elapse(const Duration(milliseconds: 200));
        expect((http.renewed, last?.text), (1, '好'));
        set.close();
        a.elapse(const Duration(seconds: 20));
      });
    });

    test('of two models asked, the first to answer is used alone, and one failure waits for the other', () {
      fakeAsync((a) {
        final slow = StreamController<List<int>>(), backup = StreamController<List<int>>();
        final http = FakeHttp((r) => WireResponse(200, r.json['model'] == _mt ? slow.stream : backup.stream));
        final set = _set(http: http, sockets: FakeSockets()), texts = <String>[], errors = <Object>[];
        set.translator.translate(request).listen((u) => texts.add(u.text), onError: errors.add);
        a.elapse(const Duration(seconds: 3));
        slow.add(utf8.encode(_word('好')));
        a.flushMicrotasks();
        backup.add(utf8.encode(_word('不', finish: 'stop')));
        a.flushMicrotasks();
        slow.add(utf8.encode(_word('的', finish: 'stop')));
        a.elapse(const Duration(seconds: 2));
        expect((texts.last, errors.length, texts.any((t) => t.contains('不'))), ('好的', 0, false));

        final late_ = StreamController<List<int>>();
        http.handler = (r) => r.json['model'] == _mt ? WireResponse(200, late_.stream) : answer(500, ['busy']);
        set.translator.translate(request).listen((u) => texts.add(u.text), onError: errors.add);
        a.elapse(const Duration(seconds: 4)); // the backup has failed by now
        late_.add(utf8.encode(_word('行', finish: 'stop')));
        a.elapse(const Duration(seconds: 2));
        expect((texts.last, errors.length), ('行', 0));
        set.close();
        a.elapse(const Duration(seconds: 20));
      });
    });

    test('a typed model that must think is asked for the least of it from then on', () async {
      final http = FakeHttp((r) => _obj(r.json['reasoning'])['enabled'] == false
          ? answer(400, ['{"error":{"message":"Reasoning is mandatory for this endpoint"}}'])
          : answer(200, [_word('好', finish: 'stop'), 'data: [DONE]\n\n']));
      final set = _set(http: http, sockets: FakeSockets(), mt: 'custom:vendor/thinker');
      for (var i = 0; i < 2; i++) { await set.translator.translate(request).drain<void>(); }
      expect(http.requests.map((r) => (r.json['model'], _obj(r.json['reasoning']).keys.single)),
          [('vendor/thinker', 'enabled'), ('vendor/thinker', 'effort'), ('vendor/thinker', 'effort')]);
      set.close();
    });

    test('an early translation survives a moved comma, but not where a comma can change a figure or a no', () {
      for (final (live, last, kept) in [
        ('他说下个月再谈', '他说，下个月再谈。', true), ('Meet me', 'Meet me.', true), ('要35个', '要35个。', true),
        ('你来', '你来？', false), ('No, more', 'No more.', false), ('不，要', '不要。', false),
        ("Don't stop", "Don't, stop.", false), ('It costs 5 yuan', 'It costs .5 yuan.', false),
        ('They are nowhere', 'They are now here.', false),
        ('10, 20 yuan', '1020 yuan.', false), ('买3，5个', '买35个。', false),
        ('要35个', '要3、5个。', false), ('三五个人', '三、五个人。', false),
        ('It costs 3.5', 'It costs 35.', false), ('3,850 yuan', '3850 yuan', false),
      ]) {
        fakeAsync((a) {
          final early = EarlyTranslations(const Speedups(stableMs: 200), trace: (_, _) {}, start: (_) => TranslationRun(
              () => StreamController<TranslationUpdate>().stream, const Duration(seconds: 1), FakeClock(a),
              cutClauses: false));
          early.onPartial(LivePartial(live, Lang.zh, 0));
          a.elapse(const Duration(milliseconds: 199));
          expect(early.take(last, Lang.zh), isNull);
          early.onPartial(LivePartial(live, Lang.zh, 0));
          a.elapse(const Duration(milliseconds: 200));
          expect(early.take(last, Lang.zh) != null, kept, reason: '$live / $last');
          a.elapse(const Duration(seconds: 5));
        });
      }
    });
  });

  test('a whole conversation: live words, a translation and a voice, with three models on one key', () {
    fakeAsync((a) {
      final dir = Directory.systemTemp.createTempSync('lt2_router_live_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File file(String name) => File(joinPath(dir.path, name));
      final clock = FakeClock(a), sockets = FakeSockets(), http = _translator('明天见。');
      sockets.onOpen = (s) => _serve(s, pcm: Uint8List(9600));
      final mic = StreamController<Uint8List>.broadcast();
      final c = AppController(paths: AppPaths(settings: file('s.json'), ownKeys: file('k.json'),
          glossary: file('g.json'), sessionsDir: Directory(joinPath(dir.path, 'out'))), clock: clock,
          backend: FakeAudio(clock), mic: (_) => _Mic(mic),
          stages: (k, s) => liveStages(k, s, http: http, open: sockets.open));
      expect(c.saveKeys((k) => k.saveProfile(openrouterApiKey: _key)), isNull);
      c.setEngine(EngineChoice.openrouterLive);
      expect(c.engineInfo.detail, '$_scribe + $_mt + $_tts');
      final saved = c.settings;
      c.saveSettings(saved.copyWith(engine: EngineChoice.openrouterText, openrouterTranslatorModel: 'custom:a/b'));
      expect(c.engineInfo.detail, endsWith(' + a/b · text only'));
      c.saveSettings(saved);
      unawaited(c.start());
      a.elapse(const Duration(milliseconds: 200));
      final listener = sockets.forModel(_scribe).single;
      for (var i = 0; i < 10; i++) {
        mic.add(_quiet(100));
        a.elapse(const Duration(milliseconds: 100));
      }
      listener.serve({'message_type': 'partial_transcript', 'text': 'See you'});
      a.flushMicrotasks();
      expect(c.session!.book.partial?.text, 'See you');
      listener.serve({'message_type': 'committed_transcript_with_timestamps', 'text': 'See you tomorrow.',
          'language_code': 'en', 'words': [{'start': 0.4, 'end': 0.8, 'type': 'word'}]});
      a.elapse(const Duration(seconds: 1));
      expect(c.session!.book.partial, isNull); // the live words were placed before the sentence
      final card = c.session!.book.turns.single.sentences.single;
      expect((card.heard, card.translation), ('See you tomorrow.', '明天见。'));
      expect(sockets.forModel(_tts).single.sentJson.map((m) => m['sendText']).nonNulls, [{'text': '明天见。'}]);
      for (var i = 0; i < 220; i++) {
        mic.add(_quiet(100));
        a.elapse(const Duration(milliseconds: 100));
      }
      listener.serve({'message_type': 'partial_transcript', 'text': 'Thanks'});
      a.flushMicrotasks();
      expect(c.session!.book.partial?.text, 'Thanks');
      listener.serve({'message_type': 'committed_transcript_with_timestamps', 'text': 'Thanks.',
          'language_code': 'en', 'words': [{'start': 18.0, 'end': 19.0, 'type': 'word'}]});
      a.elapse(const Duration(seconds: 1));
      expect(c.session!.book.partial, isNull); // and here after it
      unawaited(c.stop());
      a.elapse(const Duration(seconds: 6));
      final row = c.loadCall(c.listCalls().single.id)!.sentences.first;
      expect(row['first_audio_mixer_ms'], isNotNull);
      expect(sockets.opened.every((s) => s.closed), isTrue);
      c.dispose();
    });
  });

  testWidgets('a typed model is checked before it is used', (tester) async {
    final chosen = <String>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TypedModelField(part: OpenRouterPart.speak,
        choice: 'custom:vendor/tts anna', onChosen: chosen.add))));
    expect(find.text('vendor/tts anna'), findsOneWidget);
    for (final (text, problem) in [('nonsense', 'Type it as on openrouter.ai: vendor/model'),
        ('openai/gpt-realtime', 'The app cannot use this live model here.')]) {
      await tester.enterText(find.byType(TextField), text);
      await tester.tap(find.byTooltip('Use this model'));
      await tester.pump();
      expect(find.text(problem), findsOneWidget);
    }
    await tester.enterText(find.byType(TextField), 'other/tts');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(chosen, ['custom:other/tts']);
  });

  for (final (size, scale) in [(const Size(360, 640), 1.0), (const Size(320, 568), 2.0),
      (const Size(1280, 800), 1.0)]) {
    testWidgets('each of the three models is chosen and kept at $size × $scale', (tester) async {
      screen(tester, size, scale: scale);
      final dir = Directory.systemTemp.createTempSync('lt2_router_card_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File file(String name) => File(joinPath(dir.path, name));
      final clock = TesterClock(tester), paths = AppPaths(settings: file('s.json'), ownKeys: file('k.json'),
          glossary: file('g.json'), sessionsDir: Directory(joinPath(dir.path, 'out')));
      AppController load() => AppController(paths: paths, clock: clock, backend: FakeAudio(clock),
          mic: (_) => FakeMic()..away = true, windows: true);
      final c = load()..setEngine(EngineChoice.openrouterLive);
      addTearDown(c.dispose);
      await tester.pumpWidget(LiveTranslatorApp(controller: c));
      await press(tester, find.byTooltip('Settings'));
      expect(find.text('OpenRouter Live (three models)'), findsOneWidget);
      expect(find.text('Voice Cloning & Consent'), findsNothing);
      Future<void> pick(String key, String label) async {
        await press(tester, keyed(key));
        final option = find.text(label);
        if (option.hitTestable().evaluate().isEmpty) {
          await tester.dragUntilVisible(option, find.byType(ListView).last, const Offset(0, -80));
        }
        await press(tester, option.last);
      }

      await pick('live-listener-picker', 'Inworld STT 1.5 Realtime');
      await pick('transcribe-translator-picker', 'Another OpenRouter model…');
      expect(c.settings.openrouterTranslatorModel, _mt); // nothing changes until an id is typed
      await tester.enterText(find.descendant(of: find.byType(TypedModelField), matching: find.byType(TextField)),
          'vendor/new-translator');
      await press(tester, find.byTooltip('Use this model'));
      await press(tester, find.text('Very fast'));
      final kept = load();
      addTearDown(kept.dispose);
      expect((kept.settings.openrouterListener, kept.settings.openrouterTranslatorModel,
          kept.settings.openrouterVoiceSpeed), (_inworld, 'custom:vendor/new-translator', 135));
      await pick('transcribe-translator-picker', 'DeepSeek v4.1 Flash');
      expect(find.byType(TypedModelField), findsNothing);
      await pick('live-voice-picker', 'No voice');
      expect(keyed('live-voice-speed'), findsNothing);
      expect((c.settings.openrouterTranslatorModel, c.settings.openrouterVoice), (_mt, OpenRouterTextModels.noVoice));
      await press(tester, find.text('Add the OpenRouter key'));
      expect(keyed('openrouter-key-field'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  test('a typed listener that is not live writes each sentence after its end', () {
    final set = _set(sockets: FakeSockets(), listener: 'custom:vendor/clips');
    expect(set.recognizer, isA<OpenRouterStt>());
    expect(set.setup['stt_model'], 'vendor/clips');
    expect(OpenRouterHttp.networkDown(TimeoutException('x')), isTrue);
    set.close();
  });
}
