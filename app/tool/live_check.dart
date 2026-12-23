/// One silent conversation with a live engine, built as the app builds it ([liveStages]): the clips of a manifest go
/// in at real speed, and what comes back is counted, never played. It answers whether the engine works today with
/// this key: connections, sentences in each language, translations, voice, and the times. The exit code is 1 when
/// nothing was translated or the provider refused.
///
/// From `app/`: `dart tool/live_check.dart --live --engine qwen_live|gemini4_live|openrouter_text
/// --manifest CLIPS/manifest.json [--keys FILE] [--out DIR]`. The clips are sent to that provider and cost money.
/// The journal goes to `--out` (by default `sessions/replay`).
library;

import 'dart:io';

import 'package:live_translator/config/settings.dart';
import 'package:live_translator/pipeline/clock.dart';
import 'package:live_translator/pipeline/stages.dart';
import 'package:live_translator/pipeline/translation.dart';
import 'package:live_translator/providers/call_stages.dart';
import 'package:live_translator/store/files.dart';
import 'package:live_translator/store/journal.dart';

import 'replay.dart' show keysOf, timingText;
import 'replay_engine.dart';

const String _usage = 'Usage: see the top of tool/live_check.dart';

/// The engine and the files of [args]; refused without `--live`, as the clips leave the computer.
Map<String, String> parseCheck(List<String> args) {
  final o = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final name = args[i];
    if (!const {'--live', '--engine', '--manifest', '--keys', '--out'}.contains(name)) {
      throw FormatException('unknown option: $name');
    }
    if (name != '--live' && i + 1 >= args.length) throw FormatException('$name needs a value');
    o[name.substring(2)] = name == '--live' ? 'yes' : args[++i];
  }
  final engines = [for (final e in EngineChoice.values) if (e != EngineChoice.offlineDemo) e.id];
  if (!engines.contains(o['engine'])) throw FormatException('--engine takes ${engines.join(', ')}');
  if (o['manifest'] == null) throw const FormatException('--manifest is missing');
  if (o['live'] == null) throw const FormatException('the clips would go to the provider; add --live');
  return o;
}

/// What the journal holds, as counts and states only.
String summary(CallRecord call) {
  int rows(bool Function(Map<String, Object?>) test) => call.sentences.where(test).length;
  final states = <String, int>{};
  for (final s in call.sentences) {
    final state = [s['state'], s['reason']].nonNulls.join(' ');
    states[state] = (states[state] ?? 0) + 1;
  }
  return 'sentences: ${call.sentences.length} (en ${rows((s) => s['lang'] == 'en')}, '
      'zh ${rows((s) => s['lang'] == 'zh')}); '
      'translated: ${rows((s) => '${s['translated_text'] ?? ''}'.isNotEmpty)}; '
      'with voice: ${rows((s) => s['first_audio_mixer_ms'] != null)}; states: $states; '
      'reconnects: ${call.end?['reconnects']}'
      '${call.end?['refusal'] == null ? '' : '; refused: ${call.end?['refusal']}'}';
}

Future<void> main(List<String> args) async {
  final Map<String, String> o;
  try {
    o = parseCheck(args);
    final engine = EngineChoiceMeta.fromId(o['engine']), keys = keysOf(o, Directory.current.parent);
    if (!keys.hasKeyFor(engine)) throw FormatException('no key for ${engine.title} in the keys file');
    final clock = SystemClock(), clips = readManifest(File(o['manifest']!), pausesMs: const [2500]);
    final stages = liveStages(keys, AppSettings(engine: engine));
    final journal = FileJournal.create(Directory(o['out'] ?? joinPath('sessions', 'replay')), clock.wallNow);
    stdout.writeln('${engine.title}: ${clips.script.length} clips, ${clips.pcm.length ~/ 32000} s, without sound...');
    try {
      await replay(clips.pcm, clock: clock, journal: journal, recognizer: stages.recognizer,
          translator: stages.translator, voice: stages.voice, prices: stages.prices, setup: stages.setup,
          speedups: stages.speedups ?? const Speedups(), deadlines: stages.deadlines ?? const Deadlines());
    } finally {
      stages.close();
    }
    final call = CallRecord.read(journal.file);
    stdout.writeln('${summary(call)}\n${timingText(call).split('\n').where((l) => l.contains(': median')).join('\n')}');
    stdout.writeln('Journal: ${journal.file.path}');
    final translated = call.sentences.any((s) => '${s['translated_text'] ?? ''}'.isNotEmpty);
    exit(translated && call.end?['refusal'] == null ? 0 : 1);
  } on FormatException catch (e) {
    stderr.writeln('${e.message}\n$_usage');
    exit(64);
  }
}
