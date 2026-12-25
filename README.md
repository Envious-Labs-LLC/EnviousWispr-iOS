# EnviousWispr for iPhone

Early development (pre-release).

Free, open-source voice-to-text for iPhone: record, transcribe locally, and optionally tidy text with AI. Sister project to [EnviousWispr for macOS](https://github.com/saurabhav88/EnviousWispr), [EnviousWispr for Android](https://github.com/Envious-Labs-LLC/EnviousWispr-Android), and [EnviousWispr for Windows](https://github.com/Envious-Labs-LLC/enviouswispr-windows).

## Goal

EnviousWispr is free forever with no subscription or paywalls. Core dictation works locally on your iPhone, and optional cloud AI polish uses your own API key (BYOK) straight from your device to your chosen provider.

## Privacy design

- **Audio stays on your iPhone.** Local transcription runs on-device without sending voice recordings to Envious Labs.
- **Direct BYOK cloud polish.** If you enable a cloud AI polish provider, selected text goes directly from your iPhone to the provider you configured under your own API key.
- **Content-free diagnostics.** Automatic crash and usage reports exclude dictated text, polished text, audio, and API keys. Voluntary feedback submits only what you choose to send. See the [EnviousWispr Privacy Policy](https://enviouswispr.com/privacy-policy/).

## Planned architecture

Because iOS sandboxes third-party keyboard extensions (blocking direct microphone access and enforcing strict ~30 to 50 MB memory limits), EnviousWispr for iPhone is designed around a split architecture:

1. **Containing iOS app:** Owns microphone capture, local speech-to-text, optional AI polish, settings, dictionary, history, and background audio session handoff.
2. **Custom Keyboard Extension (`UIInputViewController`):** Lightweight input surface that triggers dictation and inserts finished text at the cursor via a shared App Group container.
3. **Live Activity indicator:** Shows active recording state on the Dynamic Island and Lock Screen during background capture.

See [docs/](docs/README.md) as architecture specs and build documentation are added.

## Prerequisites (planned)

- macOS on Apple Silicon
- Xcode with an iOS Simulator runtime installed

## License

EnviousWispr for iPhone is open source under the [GNU General Public License v3](LICENSE) (GPLv3). You can read, build, modify, and redistribute the source code under the terms of GPLv3; distributed derivative works must also be licensed under GPLv3 with their source available.

Copyright (C) 2026 Envious Labs LLC.
