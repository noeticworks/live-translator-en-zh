# Live Translator (by Noetic Works)

> **Product Page & BYOK Cost Estimator:** [homershub.com/live-translator/](https://homershub.com/live-translator/) · **简体中文介绍与百炼配置:** [homershub.com/live-translator/zh/](https://homershub.com/live-translator/zh/) · **Setup Guide:** [BYOK EN–Mandarin Guide](https://homershub.com/live-translator/guides/byok-english-mandarin-voice-translator/)

Real-time bidirectional **English ↔ Mandarin** speech translator for **Windows** and **Android**, built with Flutter and a lightweight native C++ audio mixer (`miniaudio` / WASAPI / AAudio).

Designed for long, natural conversations that do not stall or silently drop turns: bring your own API keys (BYOK), try the built-in **Offline Demo** with zero keys, or build from source.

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
  - **On-device figure check** catches mismatched numbers/prices/times between heard speech and translation.
  - **On-device multi-speaker voice ID** (`Speaker A / B / ...`, editable labels, overlap indicator `2+ voices`) — local acoustic features only, never used for voice cloning.
  - **Live read-only History & search**, Markdown export, and custom **Glossary** for names and domain terms.
  - **Compact & thoroughly tested:** ~18k lines of Dart across `app/lib`, backed by 1,400+ deterministic fake-clock tests and native C++ mixer property tests.

---

## Download Ready Builds

Prebuilt **Android (`arm64-v8a` APK)** and **Windows (`x64` portable `.zip`)** builds, when available, are on the repository's **Releases** page.

1. **Windows:** Unzip the release archive and run `live_translator.exe`. If Windows reports a missing `MSVCP140.dll` or `VCRUNTIME140.dll`, install the Microsoft Visual C++ Redistributable (x64) first.
2. **Android:** Install the release APK (`arm64-v8a`), grant microphone and notification permissions, and enter your provider API key in **Settings → Keys** (or try **Offline Demo** first).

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

- **Keys stay on your device:** Enter keys inside **Settings → Keys** or copy `keys.example.json` to `keys.local.json` (gitignored). Do **not** use Alibaba Token Plan keys (`sk-sp-...`); use a standard pay-as-you-go Model Studio key matching your selected region (`cn-beijing` for mainland China vs `ap-southeast-1` internationally — keys are region-bound and not interchangeable). To use a keys file in another folder, let `keys.local.json` hold only `{"keys_file": "C:/folder/keys.local.json"}`; the app only reads that file.
- **No telemetry:** The app only talks to the live translation provider you select while a conversation is active. Live translation sends speech or text to that provider — **obtain permission from other speakers before translating or enabling voice copying**.
- **Microphone recording is OFF by default on fresh installs.** Text transcripts remain locally in History until you delete them. Saved audio (translated voice clips and optional 16 kHz microphone recordings) is automatically pruned after **14 days or 1.5 GB** (keeping the latest call).
- **Voice cloning guardrails:** Partner voice copying is off by default and requires explicit per-conversation consent; revoking consent stops it immediately.
- **Keep private files out of Git:** `keys.local.json`, `settings.local.json`, `glossary.json`, `sessions/`, `recordings/`, `app/android/key.properties`, and `*.jks` / `*.keystore` are all gitignored.

---

## License

Released under the [MIT License](LICENSE).
