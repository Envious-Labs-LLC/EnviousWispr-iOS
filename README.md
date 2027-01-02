# EnviousWispr for iPhone

**Free, open-source (GPLv3), offline voice-to-text keyboard for iPhone (in active pre-release development).**

EnviousWispr puts private dictation right inside your iPhone keyboard so your voice stays on your phone, with no subscription, no account, and no paywalls. Tap or hold the microphone above the keys, speak, and your words land straight at your cursor.

Sister project to [EnviousWispr for macOS](https://github.com/saurabhav88/EnviousWispr), [EnviousWispr for Android](https://github.com/Envious-Labs-LLC/EnviousWispr-Android) (live on Google Play), and [EnviousWispr for Windows](https://github.com/Envious-Labs-LLC/enviouswispr-windows) (in active development).

## Why EnviousWispr for iPhone

- **Built right into the keyboard:** Dictate without leaving the app you are writing in, wherever the EnviousWispr keyboard is available.
- **Your voice stays on your phone:** Speech recognition runs locally on your iPhone using Apple's on-device speech engine (`SpeechTranscriber` where supported, with `DictationTranscriber` as the fallback), without sending audio to Envious Labs.
- **Free forever, no account, no subscription:** Open source under GPLv3, with no ads, no paywalls, and no sign-up required.
- **A complete typing keyboard alongside voice:** Includes letters, numbers, emoji, swipe typing, suggestions, and autocorrect (English), adapted from [Hex](THIRD_PARTY_NOTICES.md). Autocorrect, automatic capitals and the double space period can each be turned off on the app's Typing page, and key vibration, which starts off, can be turned on there.
- **Clean text by default:** Filler words go, and numbers, capitals, and punctuation are put right on your iPhone, before the words are typed. Turn cleanup off on the app's AI polish tab to get your words as your iPhone heard them.
- **Your names, spelled your way:** Add names and words to the dictionary once, for typing and for dictation.
- **Optional AI polish:** Turn what you said into clean writing with EG-1, our own model, which you download once (about 600 MB) and which runs on your iPhone, or with your own OpenAI, Gemini, or Claude key, or a self-hosted Ollama or OpenAI-compatible server. EG-1 polishes what you dictate in the app, or with the widget, the Action button, Control Center, or Shortcuts, and also from the keyboard's own microphone on iPhones with room for it (on other iPhones, the keyboard types tidied words without EG-1). It comes under [its own license](THIRD_PARTY_NOTICES.md).
- **Your words wait for you:** If you switch fields or apps while a recording finishes, the text waits behind an **Insert** button instead of landing in the wrong place. The history keeps what you dictated until you delete it, and a recording that could not become text can be tried again for seven days.
- **Easy to read and hear:** The app follows your text size and is built for VoiceOver, and the keyboard asks VoiceOver to read out what it typed.
- **Works without the keyboard too:** Start from the app, Control Center, or the Action button, and stop from the Dynamic Island or Lock Screen. The words go to the clipboard and wait in the keyboard.
- **Voice notes on the Home Screen:** Put the widget there, tap Record, and talk. Your words show up while you speak, and the tidy note joins your latest ones, to read and copy right there. The app stays closed.

## How it works

1. Open the EnviousWispr app to grant microphone access, enable the keyboard, download your Apple speech language files if needed, and try the built-in practice field.
2. Switch to the EnviousWispr keyboard, tap the microphone key above the letters, speak, and tap finish when you are done. Or hold the key while you speak and let go.
3. The keyboard captures audio in place, turns speech into text locally on your device, cleans it up, then inserts it at your cursor.

## Privacy design

- **Audio stays on your iPhone:** Local transcription runs on-device without sending voice recordings to Envious Labs.
- **Allow Full Access:** EnviousWispr requires **Allow Full Access** to enable dictation from the keyboard, and does not transmit what you type.
- **AI polish is off until you turn it on:** With EG-1, your words stay on your iPhone. With your own OpenAI, Gemini, or Claude key, or a self-hosted Ollama or OpenAI-compatible server, the text of a dictation goes directly from your iPhone to the provider or server address you chose and confirmed, with up to 50 words from your dictionary that look or sound like something in it (and their "Heard as" spellings), under your own API key and terms when applicable, never through an Envious Labs server. Plain HTTP is limited to local network addresses (requiring iOS Local Network permission); remote servers require HTTPS. Audio is never sent, and any API key is kept in the iOS Keychain.
- **Your history is yours:** It is kept on your iPhone and never sent to Envious Labs. Delete one dictation or all of them at any time. A recording's audio is deleted once the finished dictation is in your history. If something goes wrong, it can stay longer. If you back up your iPhone, the backup includes the text and your dictionary. EnviousWispr asks iOS to leave your recordings out.
- **No tracking declared:** Both app and keyboard privacy manifests (`PrivacyInfo.xcprivacy`) declare no tracking and no collected data types.
- **Builds for invited testers are different:** A build we make for people we invite to test sends us the words they dictate, before and after AI polish, with facts about their iPhone, and tells us through Sentry when the app crashes or freezes, without words. It says so on its Help page. We delete the words after 30 days. Audio is never sent. That code is in `Tester/` and `workers/tester-dictations/`, is left out unless the app is built with `TUIST_TESTER=1`, and `scripts/archive.sh` refuses an App Store archive that contains it.
- **Privacy Policy:** See the [iPhone section](https://enviouswispr.com/privacy-policy/#iphoneapp) of the EnviousWispr Privacy Policy.

## Current status (pre-release)

EnviousWispr for iPhone is in active pre-release development and is **not yet available on the App Store**.

- **Simulator and package coverage:** Eight end to end tests (`EnviousWisprUITests`) cover first setup, typing and dictating, cancelling, keeping words when the app is left or closed, ending a dictation from outside the keyboard or the app, deleting only after a yes, text contrast, and the names and touch areas VoiceOver needs. Package tests cover the rest: text cleanup, the dictionary, storage, polish requests and what happens when they fail, conditional keyboard EG-1 headroom gating, swipe typing, suggestions, and autocorrect.
- **Simulator boundary:** The Xcode iOS Simulator uses a synthetic microphone and inserts `SimulatorSpeech` placeholder text because it has no Apple speech engine, and does not enforce real iOS keyboard Jetsam memory limits; macOS package tests for `AppleSpeech` require Apple's speech files to be installed.
- **Measured on one real iPhone (TestFlight builds 119 and 125):** On an iPhone 15 Pro Max running iOS 26.6.2, keyboard microphone capture via the hidden web view worked and the measured keyboard memory limit was 176 MB (14 MB when read and 33 MB peak for one dictation without EG-1).
- **Not yet verified on physical iPhone hardware:** Keyboard memory limits on other iPhone models, EG-1 on a real iPhone (in the app and in the keyboard extension, background download, speed, heat, and Jetsam headroom), the Action button, the Home Screen widget, on-device Apple Neural Engine (ANE) speech performance, and AirPods/Bluetooth audio routing have not been verified on physical iPhones yet.
- **VoiceOver not yet heard:** It does not run in the Simulator, so what it really says has not been checked.
- **AI polish not yet tried with a live key:** Its requests, answers, and failures are covered by package tests with made-up replies.

## Repository layout

| Folder | What is in it |
| --- | --- |
| `App/` | Setup flow (microphone, keyboard enablement, language download, practice field), dictating without the keyboard, the Home tab with the history, the Dictionary, AI polish and Settings tabs, and third-party notices |
| `Keyboard/` | Keyboard extension (`EnviousWisprKeyboard`) joining the typing keys, dictation strip, and cursor insertion |
| `Widgets/` | Voice note widget, Control Center control, and the Live Activity shown while the app records |
| `Shared/` | Colors, wording, and dictation setup used by both the app and the keyboard |
| `Packages/EnviousWisprKeyboardKit/` | Typing keyboard engine, layout, swipe typing, suggestions, autocorrect, and emoji, adapted from [Hex](THIRD_PARTY_NOTICES.md) |
| `Packages/EnviousWisprDictation/` | Dictation session state machine, hidden `WKWebView` microphone capture (`WebMicrophone`), `AppleSpeech`, `SimulatorSpeech`, AI polish, and the history |
| `Packages/EnviousWisprEG1/` | Runs EG-1 Micro, our own polish model, on the iPhone with [MNN](THIRD_PARTY_NOTICES.md). The app offers it on its AI polish tab |
| `Packages/EnviousWisprCore/` | Text cleanup and dictionary matching ported from macOS, the durable store shared by the app and the keyboard, and the AI polish connectors |
| `Tester/` | Only in builds for invited testers: keeps a report of each dictation and sends it to us |
| `workers/tester-dictations/` | The server those reports go to |
| `UITests/` | Eight end to end tests on the Simulator: first setup, typing, dictating, keeping and deleting words, VoiceOver and contrast |

## Build and test

Requires an Apple Silicon Mac, Xcode 27.2 with an iOS Simulator runtime, [mise](https://mise.jdx.dev) (to install Tuist), and CMake (`brew install cmake`). Targets iOS 26.0 or later.

The engine that runs the polish model is built from one pinned commit of MNN, about a minute the first time. `--fetch` lets the script download that commit from GitHub.

```bash
scripts/build-mnn.sh --fetch macos simulator
```

```bash
mise install
tuist generate
```

```bash
scripts/test-packages.sh
scripts/test-keyboard-kit.sh
```

GitHub checks a pull request in a few minutes and starts no Simulator: formatting, the package tests, the typing keys' tests built for the Mac, and that the app, the keyboard, the end to end tests and the store pictures build. What needs a Simulator runs on your own Mac: `scripts/test-keyboard-kit.sh`, which also tests the page the keyboard records in, and the end to end run, eight tests on a Simulator of their own that together take under 10 minutes. Run that once before a build goes to testers, and when a change touches recording, transcribing or typing the words:

```bash
scripts/test-app.sh
```

## License

EnviousWispr for iPhone is open source under the [GNU General Public License v3](LICENSE) (GPLv3). You can read, build, modify, and redistribute the source code under the terms of GPLv3; distributed derivative works must also be licensed under GPLv3 with their source available.

Third-party code and dictionary data attributions are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Copyright (C) 2026 Envious Labs LLC.
