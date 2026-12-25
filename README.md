# EnviousWispr for iPhone

Early development (pre-release).

Free, open-source voice-to-text for iPhone: record, transcribe locally, and optionally tidy text with AI. Sister project to [EnviousWispr for macOS](https://github.com/saurabhav88/EnviousWispr), [EnviousWispr for Android](https://github.com/Envious-Labs-LLC/EnviousWispr-Android), and [EnviousWispr for Windows](https://github.com/Envious-Labs-LLC/enviouswispr-windows).

## Goal

EnviousWispr is free forever with no subscription or paywalls. Core dictation works locally on your iPhone, and optional cloud AI polish uses your own API key (BYOK) straight from your device to your chosen provider.

## Privacy design

- **Audio stays on your iPhone.** Local transcription runs on-device without sending voice recordings to Envious Labs.
- **Direct BYOK cloud polish.** If you enable a cloud AI polish provider, selected text goes directly from your iPhone to the provider you configured under your own API key.
- **Content-free diagnostics.** Automatic crash and usage reports exclude dictated text, polished text, audio, and API keys. Voluntary feedback submits only what you choose to send. See the [EnviousWispr Privacy Policy](https://enviouswispr.com/privacy-policy/).

## How it works

EnviousWispr is a full keyboard: letters, numbers, emoji, swipe typing, suggestions and autocorrect, in English for now. It also does the whole dictation, so you never leave the app you are typing in:

1. You tap the microphone key above the letters and speak.
2. The keyboard records, then Apple's on-device speech engine turns the audio into text.
3. The text goes in at your cursor. If you moved to another field or app meanwhile, your words wait behind an **Insert** button instead of landing in the wrong place.

iOS asks for **Allow Full Access** before any third-party keyboard can use the microphone. EnviousWispr needs it for that reason, and the keyboard stores nothing about what you type.

| Folder | What is in it |
| --- | --- |
| `App/` | The app: setup and a place to practise |
| `Keyboard/` | The keyboard: joins the keys, dictation and the field you are in |
| `Shared/` | Small files both of them use |
| `Packages/EnviousWisprKeyboardKit/` | The keys, suggestions, autocorrect and emoji, adapted from [Hex](THIRD_PARTY_NOTICES.md) |
| `Packages/EnviousWisprDictation/` | Recording and speech to text, tested on the Mac |
| `Packages/EnviousWisprCore/` | Safe storage for dictations and text cleanup, not used by the app yet |
| `UITests/` | Tests that set up and use the real keyboard in the Simulator |

## Status

Dictation has only been run in the iOS Simulator, which has a fake microphone and no speech engine. There the keyboard records and inserts placeholder text. The speech engine itself is tested on macOS. Typing has only been run in the Simulator too. Nothing here has been proven on a real iPhone yet.

## Build and test

You need a Mac with Apple Silicon, Xcode 27.2 with its iOS Simulator, and [mise](https://mise.jdx.dev), which installs the right version of Tuist. The app needs iOS 26 or later.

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

The keyboard includes code and data by others, listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Copyright (C) 2026 Envious Labs LLC.
