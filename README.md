# Live Translator (by Noetic Works)

> **Product Page & BYOK Cost Estimator:** [homershub.com/live-translator/](https://homershub.com/live-translator/) · **Setup Guide:** [BYOK EN–Mandarin Guide](https://homershub.com/live-translator/guides/byok-english-mandarin-voice-translator/)

**One open client, any speech API.** Live Translator is an open-source (MIT) client for live two-way voice translation on **Windows** and **Android**, built with Flutter and a lightweight native C++ audio mixer (`miniaudio` / WASAPI / AAudio). The app handles the microphone, one language per ear, turn-taking, the figure check and the history. The speech model comes from a provider you choose, with your own API key (BYOK).

**Scope of 0.8.0:** English ↔ Mandarin, with three providers built in (Alibaba Qwen, Google Gemini, OpenRouter). "Any speech API" is how the client is built, not a list of everything that already works: more provider adapters and more language pairs are open on the [roadmap](#roadmap), with no dates.

Designed for long, natural conversations that do not stall or silently drop turns: try the built-in **Offline Demo** with zero keys, bring your own key, or build from source.

## Can I try it without an API key?

Yes. Open **Settings → Models**, choose **Offline Demo**, then return to the main screen and select **Start Offline Demo**. The demo shows a scripted exchange of ten lines as text: two greetings and a short order for a trade fair, each line with its translation. It uses no microphone, network, provider key or spoken audio. It cannot translate new speech offline.

The lines are in the [demo script](app/lib/demo/demo.dart). They were written in advance and show the interface, not a live translation.

## What changes in live mode?

Choose an engine in **Settings → Models** and enter your own API key in **Settings → Keys**. Live translation requires an internet connection. The app saves your key as plain text in a local JSON file; keep this file private. The selected provider receives speech or text and may charge for use. Ask the other speaker for permission before starting. See [Configuration, Privacy & Consent](#configuration-privacy--consent) for transcript and audio storage.

---

## Highlights

- **Multi-engine BYOK architecture (no backend server required):**
  - **Qwen 3.8 LiveTranslate** (Alibaba Model Studio — default; low-latency direct speech-to-speech, works directly inside mainland China on `cn-beijing` / `dashscope.aliyuncs.com` without a VPN, or internationally on `ap-southeast-1` / `dashscope-intl.aliyuncs.com`).
  - **Gemini 4 Live Translate** (Google AI Studio — **experimental**: it opens two live connections and needs a steady upload of about 100 KB/s to Google; on a slow route many sentences time out).
  - **OpenRouter Live** (one key, three models that you choose separately: a live listener, a translator and a fast voice; any other OpenRouter model id can be typed in. **Experimental**: OpenRouter's live connection is an alpha service, and this engine has only been tried with synthetic clips).
  - **OpenRouter Transcription** (text-only mode with configurable STT and translation models).
  - **Offline Demo** (silent scripted conversation — works out of the box with no API key or microphone).
- **Conversation-first audio routing:**
  - **One language per ear (stereo split):** Mandarin in your left ear, English in your right (swappable) for headsets.
  - **Loudspeaker mode with Echo Guard** to prevent translating the app's own voice (**experimental**: covered by automated tests, not yet tried in real conversations; headphones are recommended).
  - **Both / You / Them** speaker direction and **Pace / Pause / Instant** playback modes.
  - **Native C++ audio engine (`local_audio_stream`):** owned Windows WASAPI capture with hardware endpoint detection and Android AAudio reroute safety.
- **Built for real-world calls:**
  - **On-device figure check** flags possible differences in numbers, prices and times. Confirm important figures with the other speaker.
  - **On-device multi-speaker voice ID** (`Speaker A / B / ...`, editable labels, overlap indicator `2+ voices`) — local acoustic features only, never used for voice cloning.
  - **Live read-only History & search**, Markdown export, and custom **Glossary** for names and domain terms.
  - **Compact & thoroughly tested:** ~18k lines of Dart across `app/lib`, backed by 1,400+ deterministic fake-clock tests and native C++ mixer property tests.

---

## One Client, Any Speech API

A provider is one adapter. For a live conversation the app asks the selected adapter for three stages and runs the same pipeline around them, whichever provider is behind them:

| Stage | Interface | What it does |
| --- | --- | --- |
| Recognizer | `Recognizer` | Streams speech in and returns the sentences it heard, in both languages. |
| Translator | `Translator` | Translates one sentence as a stream of text, with figures written as digits. |
| Voice | `Voice` | Speaks the translated text as audio (mono PCM16, 24 kHz). A text-only adapter uses `SilentVoice`. |

The three travel together as one record, `CallStages` ([`app/lib/providers/call_stages.dart`](app/lib/providers/call_stages.dart)), with the adapter's prices, its setup record and a `close` function. The interfaces are in [`app/lib/pipeline/stages.dart`](app/lib/pipeline/stages.dart). Everything else, from the microphone to the history, does not know which provider is in use.

| Built-in adapter | Folder | Engines in Settings |
| --- | --- | --- |
| Alibaba Model Studio | `app/lib/providers/alibaba/` | Qwen 3.8 LiveTranslate (default) |
| Google AI Studio | `app/lib/providers/google/` | Gemini 4 Live Translate (experimental) |
| OpenRouter | `app/lib/providers/openrouter/` | OpenRouter Live (experimental), OpenRouter Transcription (text only) |

In an integrated speech-to-speech adapter (Qwen LiveTranslate, Gemini Live) one object is the recognizer and also hands out the translator and the voice, however many connections it opens behind them. OpenRouter Live lets you choose a listener, a translator and a voice model separately. OpenRouter Transcription uses a transcription model and a translator, with no spoken output.

**Adding a provider today** is a code contribution, not a plug-in you drop in:

1. Write the adapter under `app/lib/providers/<name>/` so that it returns a recognizer, a translator and a voice.
2. Add its case to `liveStages()` in `app/lib/providers/call_stages.dart`. In `app/lib/config/settings.dart` add its entry to `EngineChoice`, its saved id to `EngineChoiceMeta.fromId` and its key check to `EngineKeys.hasKeyFor`.
3. Add its key to `app/lib/config/keys.dart` and to the keys screen (`app/lib/ui/keys_tab.dart`).
4. Cover it with tests that use the fakes in `app/test/fakes/`: the test suite calls no provider.

The contract of each stage, the size limits the test suite enforces and the pull-request template for an adapter are in [PROVIDERS.md](PROVIDERS.md).

**Measure a model without making a sound.** `tool/replay.dart` feeds a 16 kHz recording through a chosen set of stages at real speed, silently. It writes the call's journal and a timing table: for each sentence, how many milliseconds after the end of speech the final heard text, the first translated text and the first audio arrived, next to the heard text, the sentence's state and its cost. The translated text itself is not a column of the table.

```sh
cd app
dart tool/replay.dart --wav RECORDING.wav
```

Run like this, every stage is a fake: nothing is sent and nothing is charged. The fake recognizer only marks where speech starts and stops and names the sentences `Sentence 1.`, `Sentence 2.` and so on. This run checks the pipeline and the output files on your recording. It does not measure a model.

For scripted sentences, replay a manifest: a JSON file beside its clips (16 kHz PCM16 WAV) that gives, for each turn, the clip, its text and language (`en` or `zh`), the expected translation and the sample, counted from the start of the clip, where its speech ends.

```json
{
  "turns": [
    {
      "file": "clip01.wav",
      "source": "I would like to order 200 units.",
      "source_language": "en",
      "reference": "EXPECTED TRANSLATION",
      "speech_end_frame": 41600
    }
  ]
}
```

```sh
dart tool/replay.dart --manifest CLIPS/manifest.json
```

The fake stages then replay those sentences and their expected translations, which shows the pipeline's own timing around your pauses. The repository ships no clips: record your own.

Check this fake run against your script before any paid run: the number of sentences, their order and the `heard_text` column. The stand-in recognizer ends a sentence wherever the recording is quiet for 400 ms (`--eos-ms`), so a pause inside one clip makes two sentences and moves every later clip to the wrong line of the script; a sentence past the end of the script is named by its number, so after the one-line script above the next sentences read `Sentence 2.`, `Sentence 3.` and so on. The stand-in translator returns your `reference` only when the sentence it receives equals a `source` of the manifest exactly; otherwise it returns a placeholder. A paid stage translates or speaks whatever the stages before it hand on, wrong lines included.

To measure a model, name it with `--recognizer`, `--translator` or `--voice` and add `--live`; a model id is refused without it. `--live` switches on only the stages you name; every other stage stays a fake. So a live translator behind the fake recognizer on a plain recording is paid to translate `Sentence 1.`, and a live voice behind the fake translator speaks a stand-in text. To measure translation or voice on real sentences, use a manifest (the fake recognizer then hands on its sentences) or make the stages before it live as well. A live run is wired for the Alibaba stages today: it calls Model Studio with your key and costs money. Replay through the other adapters is not built yet. The options are listed at the top of [`app/tool/replay.dart`](app/tool/replay.dart).

---

## Roadmap

No dates are promised. What is open:

- **More provider adapters.** Three are built in. The client is built to take others; none is built in yet.
- **More language pairs.** 0.8.0 translates English ↔ Mandarin only. The part that decides which language a sentence is in ([`app/lib/pipeline/language.dart`](app/lib/pipeline/language.dart)) is written for this pair; another pair needs that logic extended and tested on real conversations.
- **Replay for every adapter**, so that a new model from any built-in provider can be measured the same way.
- **Room for a fourth adapter.** The test suite holds `app/lib` to 18,000 lines and 0.8.0 uses 17,999 of them ([PROVIDERS.md](PROVIDERS.md)); the limit has to be raised, or code moved out, before another adapter fits.

---

## Download Ready Builds

[Release 0.8.0](https://github.com/noeticworks/live-translator-en-zh/releases/tag/v0.8.0) includes the Android arm64 APK, the Windows x64 portable ZIP and `SHA256SUMS.txt`. Compare your package with the checksum for its exact filename.

1. **Windows:** Unzip the release archive and run `live_translator.exe`. If Windows reports a missing `MSVCP140.dll` or `VCRUNTIME140.dll`, install the Microsoft Visual C++ Redistributable (x64) first.
2. **Android:** Install the arm64 APK. Try **Offline Demo** first. When you choose live speech, review the microphone and notification requests and enter your provider key in **Settings → Keys**.

> **Note:** This is an as-is open-source MIT project. There is no hosted cloud service, subscription, or SLA — you connect directly to the model provider(s) using your own API keys and pay their standard usage rates.

---

## Build From Source

Requires **Flutter** (with **Dart 3.12.2+** in the 3.x series).

```sh
cd app
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter run
```

- **Windows builds** require Visual Studio C++ Desktop Development tools and CMake (for `app/packages/local_audio_stream`).
- **Android builds** require the Android SDK and the NDK version pinned in `app/android/app/build.gradle.kts`.

A fork that should install next to this app sets its own id and name, for example `flutter build apk -P appId=org.example.translator -P "appLabel=My Translator"`.

### Android Release Signing (Opt-in)

Local contributors can run `flutter build apk --release` without any keystore — Gradle automatically falls back to the Android debug key when `app/android/key.properties` is absent.

For signed release builds, create a gitignored `app/android/key.properties` file:

```properties
storeFile=/absolute/or/relative/path/to/release.jks
storePassword=your-store-password
keyAlias=your-key-alias
keyPassword=your-key-password
```

If `app/android/key.properties` is present (including a symlink), Gradle validates all four fields and fails the build rather than silently producing a debug-signed APK.

> **Upgrading from a debug build:** A release-signed APK cannot install directly over a debug-signed APK on Android (`INSTALL_FAILED_UPDATE_INCOMPATIBLE`). Back up any saved sessions before uninstalling a debug build.

---

## Configuration, Privacy & Consent

- **Local key storage:** Keys are saved as plain text in a local file and are sent only to the provider they belong to. Enter keys inside **Settings → Keys** or copy `keys.example.json` to `keys.local.json` (gitignored). Do **not** use Alibaba Token Plan keys (`sk-sp-...`); use a standard pay-as-you-go Model Studio key matching your selected region (`cn-beijing` for mainland China vs `ap-southeast-1` internationally — keys are region-bound and not interchangeable). To use a keys file in another folder, let `keys.local.json` hold only `{"keys_file": "C:/folder/keys.local.json"}`; the app only reads that file.
- **No telemetry:** The app only talks to the live translation provider you select while a conversation is active. Live translation sends speech or text to that provider, which may charge for use — **obtain permission from other speakers before translating or enabling voice copying**.
- **Microphone recording is OFF by default on fresh installs.** Text transcripts remain locally in History until you delete them. Saved audio (translated voice clips and optional 16 kHz microphone recordings) is automatically pruned after **14 days or 1.5 GB** (keeping the latest call).
- **Voice cloning guardrails:** Partner voice copying is off by default and requires explicit per-conversation consent; revoking consent stops it immediately.
- **Keep private files out of Git:** `keys.local.json`, `settings.local.json`, `glossary.json`, `sessions/`, `recordings/`, `app/android/key.properties`, and `*.jks` / `*.keystore` are all gitignored.

---

## License

Released under the [MIT License](LICENSE).
