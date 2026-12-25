# EnviousWispr for iPhone

**Free, open-source (GPLv3), offline voice-to-text keyboard for iPhone (in active pre-release development).**

EnviousWispr puts private dictation right inside your iPhone keyboard so your voice stays on your phone, with no subscription, no account, and no paywalls. Tap the microphone above the keys, speak, and your words land straight at your cursor.

Sister project to [EnviousWispr for macOS](https://github.com/saurabhav88/EnviousWispr), [EnviousWispr for Android](https://github.com/Envious-Labs-LLC/EnviousWispr-Android) (live on Google Play), and [EnviousWispr for Windows](https://github.com/Envious-Labs-LLC/enviouswispr-windows) (in active development).

## Why EnviousWispr for iPhone

- **Built right into the keyboard:** Dictate without leaving the app you are writing in, wherever the EnviousWispr keyboard is available.
- **Your voice stays on your phone:** Speech recognition runs locally on your iPhone using Apple's on-device speech engine (`SpeechTranscriber` where supported, with `DictationTranscriber` as the fallback), without sending audio to Envious Labs.
- **Free forever, no account, no subscription:** Open source under GPLv3, with no ads, no paywalls, and no sign-up required.
- **A complete typing keyboard alongside voice:** Includes letters, numbers, emoji, swipe typing, suggestions, and autocorrect (English), adapted from [Hex](THIRD_PARTY_NOTICES.md).
- **Pick up where you left off:** If you switch fields or apps while a recording finishes, completed text waits behind an **Insert** button instead of landing in the wrong place.

## How it works

1. Open the EnviousWispr app to grant microphone access, enable the keyboard, download your Apple speech language files if needed, and try the built-in practice field.
2. Switch to the EnviousWispr keyboard, tap the microphone key above the letters, speak, and tap finish when you are done.
3. The keyboard captures audio in place and turns speech into text locally on your device, then inserts it at your cursor.

## Privacy design

- **Audio stays on your iPhone:** Local transcription runs on-device without sending voice recordings to Envious Labs.
- **Allow Full Access:** EnviousWispr requires **Allow Full Access** to enable dictation from the keyboard, and does not transmit what you type.
- **No tracking declared:** Both app and keyboard privacy manifests (`PrivacyInfo.xcprivacy`) declare no tracking and no collected data types.
- **Planned BYOK cloud polish:** Optional AI text cleanup using your own API key (straight from your device to your chosen provider, never through an Envious Labs server) is in active development and not yet wired into the keyboard on `main`.
- **Privacy Policy:** See the general [EnviousWispr Privacy Policy](https://enviouswispr.com/privacy-policy/) (covers shipping Mac and Android apps; an iPhone section will be added before release).

## Current status (pre-release)

EnviousWispr for iPhone is in active pre-release development and is **not yet available on the App Store**.

- **Simulator and package coverage:** Simulator UI tests (`EnviousWisprUITests`) cover setup, typing, autocorrect, recording, cancellation, and delayed **Insert**. Keyboard package tests cover swipe typing, suggestions, and autocorrect.
- **Simulator boundary:** The Xcode iOS Simulator uses a synthetic microphone and inserts `SimulatorSpeech` placeholder text because it has no Apple speech engine; macOS package tests for `AppleSpeech` require Apple's speech files to be installed.
- **Not yet tested on a physical iPhone:** Real-device microphone capture inside a keyboard extension, iOS Jetsam memory headroom, and on-device Neural Engine speech performance have not been verified on physical iPhone hardware yet.

## Repository layout

| Folder | What is in it |
| --- | --- |
| `App/` | Setup flow (microphone, keyboard enablement, language download, practice field) and third-party notices |
| `Keyboard/` | Keyboard extension (`EnviousWisprKeyboard`) joining the typing keys, dictation strip, and cursor insertion |
| `Shared/` | Shared color palette used across the app and keyboard targets |
| `Packages/EnviousWisprKeyboardKit/` | Typing keyboard engine, layout, swipe typing, suggestions, autocorrect, and emoji, adapted from [Hex](THIRD_PARTY_NOTICES.md) |
| `Packages/EnviousWisprDictation/` | Dictation session state machine, hidden `WKWebView` microphone capture (`WebMicrophone`), `AppleSpeech`, and `SimulatorSpeech` |
| `Packages/EnviousWisprCore/` | Ported deterministic `TextCleanup` pipeline from macOS and durable `DictationStore` package (not yet wired into the app or keyboard) |
| `UITests/` | Simulator UI tests exercising setup, autocorrect, dictation flow, cancellation, and delayed **Insert** |

## Build and test

Requires an Apple Silicon Mac, Xcode 27.2 with an iOS Simulator runtime, and [mise](https://mise.jdx.dev) (to install Tuist). Targets iOS 26.0 or later.

```bash
mise install
tuist generate
```

```bash
scripts/test-packages.sh
scripts/test-keyboard-kit.sh
scripts/test-app.sh
```

## License

EnviousWispr for iPhone is open source under the [GNU General Public License v3](LICENSE) (GPLv3). You can read, build, modify, and redistribute the source code under the terms of GPLv3; distributed derivative works must also be licensed under GPLv3 with their source available.

Third-party code and dictionary data attributions are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Copyright (C) 2026 Envious Labs LLC.
