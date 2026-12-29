# Adding a speech provider

Live Translator is one client for several speech APIs. A provider is one adapter: a folder under `app/lib/providers/` that gives the app three stages. This page is for a vendor or contributor who wants to add one. It describes version 0.8.0, which translates English ↔ Mandarin only.

Adding a provider is a code contribution reviewed by the maintainer. It is not a plug-in, and nothing on this page promises that a given adapter will be merged.

## What an adapter returns

For a live conversation the app calls `liveStages()` in [`app/lib/providers/call_stages.dart`](app/lib/providers/call_stages.dart) and gets one `CallStages` record:

| Field | Type | Contract |
| --- | --- | --- |
| `recognizer` | `Recognizer` | `connect()` opens a streaming connection. The app sends microphone audio as `MicFrame` (16 kHz mono PCM16, each frame with the session index of its first sample). The connection answers with `PartialText`, `FinalSentence` and `ConnectionClosed` events; every sample position in them is a session sample index. `rehear()` recognizes a saved stretch again with the language pinned. |
| `translator` | `Translator` | `translate()` streams one sentence. Each `TranslationUpdate` carries the whole text so far, not a piece. Figures are written as digits. |
| `voice` | `Voice` | `speak()` streams the spoken text as mono PCM16 at 24 kHz, in chunks with an even number of bytes. A text-only adapter returns `SilentVoice`. |
| `prices` | `StagePrices` | The model of each stage, with its list price if you know it. `ModelPrice('model-id')` without a price is valid; the app then shows no cost. |
| `setup` | `Map<String, Object?>` | What the call's journal records at `session_start`: engine, model ids, settings. Never a key. |
| `close` | `void Function()` | Closes every connection the adapter opened. |

The interfaces and event types are in [`app/lib/pipeline/stages.dart`](app/lib/pipeline/stages.dart). An integrated speech-to-speech service can be one object that is the recognizer and hands out the translator and the voice (see `app/lib/providers/alibaba/qwen_live_set.dart`). A service with separate models can return three objects (see `OpenRouterLiveSet` in `app/lib/providers/openrouter/openrouter_set.dart`).

Rules every adapter keeps:

- **Both directions.** The recognizer hears English and Mandarin on one connection or on two; the translator and the voice take either as `Lang`.
- **The network goes through `transport.dart`.** Use `WireHttp` and `SocketOpener` from [`app/lib/providers/transport.dart`](app/lib/providers/transport.dart), which `liveStages()` hands in. Tests replace both, so no test reaches a server.
- **The key goes to its own provider only.** Send it on that provider's requests and nowhere else. No telemetry, no third host.
- **A refused account or key is a `Refusal`.** Report it in `ConnectionClosed(refusal: ...)` or throw it from a stage. The app then stops instead of retrying. Other failures are ordinary errors; the pipeline retries and times out by its own rules.
- **Nothing with a key in it is logged.** The app removes every value of `Keys.secretValues` from the error texts it shows and records, so your key must be in that list (step 3 below). Redact your own error texts in the adapter as well, with `redactSecrets(text, keys: keys.secretValues)`, as the built-in adapters do.

## Registering it

1. **The adapter.** `app/lib/providers/<name>/`, one or more files.
2. **The engine.** In `app/lib/config/settings.dart`: a new entry in `EngineChoice`, its saved id in `EngineChoiceMeta.fromId`, its key check in `EngineKeys.hasKeyFor`. In `call_stages.dart`: its case in `liveStages()`.
3. **The key.** In `app/lib/config/keys.dart`: the field, its JSON name, its `has...Key` getter, and the value in `secretValues`. In `app/lib/ui/keys_tab.dart`: its row on the keys screen.
4. **Tests.** Cover the adapter with the fakes in `app/test/fakes/` (`fake_wire.dart` plays the server). Record a few real answers of your service, remove every key, account id and personal text, and replay them as fixtures, as `app/test/fixtures/alibaba/` does. An existing test counts the engine choices and will need its number changed.

## Limits the test suite enforces

`app/test/size_test.dart` fails the build when a limit is passed:

| Limit | Value |
| --- | --- |
| One line, in `lib`, `tool` and `test` | 120 characters |
| One adapter file in `providers/<name>/` | 400 lines |
| Any file of `lib` | 600 lines |
| One file of `tool` | 300 lines |
| All of `app/lib` | 18,000 lines |

`app/lib` stands at 17,999 lines in 0.8.0. A new adapter therefore does not fit under the present total. Raising `libLimit` is the maintainer's decision: say in the pull request how many lines the adapter adds, and do not raise the limit yourself in the same change unless asked.

## Checking and measuring without a key

```sh
cd app
flutter analyze --no-pub
flutter test --no-pub
```

The suite calls no provider and needs no key.

`tool/replay.dart` runs a recording through the pipeline at real speed, silently, and writes a timing table (the README explains the columns). Two things to know before you spend money with it:

- **Replay through a paid model is wired for the Alibaba stages only.** `app/tool/replay_stages.dart` builds them. To measure your own adapter with replay you have to extend that file; this is open on the roadmap and not built.
- **Run a manifest with every stage fake first.** Without `--live` nothing is sent. Then compare the table with your script: the number of sentences, their order and the `heard_text` column. The stand-in recognizer cuts a sentence wherever the recording is quiet for 400 ms (`--eos-ms`), so a pause inside one clip makes two sentences, and every later clip gets the wrong line of the script; past the end of the script the lines read `Sentence 2.`, `Sentence 3.` and so on. The stand-in translator returns your `reference` only when the sentence it receives equals a `source` of the manifest exactly; otherwise it returns a placeholder. Fix the clips or the manifest until the fake run matches your script. Only then name a model and add `--live`: a paid stage translates or speaks whatever the stages before it hand on, wrong lines included.

## The pull request

Open it with the adapter template: add `?template=provider_adapter.md` to the address of the new pull request page, or copy [`.github/PULL_REQUEST_TEMPLATE/provider_adapter.md`](.github/PULL_REQUEST_TEMPLATE/provider_adapter.md) into the description.

What a mergeable adapter pull request has:

- only your own work, or code whose licence allows MIT redistribution, named in the description;
- no vendor SDK binary and no new native dependency without prior agreement in an issue;
- no key, account id, recording of a real person or private transcript anywhere in the change;
- `flutter analyze` and `flutter test` passing, with the output pasted;
- an honest status line for the README: what you tried, with what (synthetic clips or real conversations), and what you did not try. An adapter that has only been run against fixtures is listed as experimental.

## Names

Provider and model names belong to their owners and are used here only to say what an adapter connects to. Live Translator is an independent open-source project by Noetic Works and is not affiliated with, endorsed by or sponsored by any provider named in this repository.
