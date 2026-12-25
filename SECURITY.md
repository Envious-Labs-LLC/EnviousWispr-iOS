# Security policy

## Supported versions

EnviousWispr for iPhone is pre-release. Once builds are published, active TestFlight and App Store releases will receive security fixes; local experiments and superseded builds are not supported releases. A stable supported-version table will be published before public release.

## Report a vulnerability privately

Use [GitHub private vulnerability reporting](https://github.com/Envious-Labs-LLC/EnviousWispr-iOS/security/advisories/new).
Do not open a public issue for a suspected vulnerability. Include the affected version or build, iOS version, device model, affected component, impact, and sanitized reproduction steps.

Do not include dictated or polished text, audio clips, credentials, API keys, private file paths, device identifiers, raw diagnostics, or crash dumps. If the maintainer needs a sensitive artifact, agree on a private minimum-data transfer method first. Never test against another person's account, device, data, or service without authorization.

## Security boundaries

- Voice audio must remain local on the device.
- Cloud AI polish is direct BYOK and may send text only after explicit provider selection by the user.
- API keys and sensitive secrets belong in the iOS Keychain, never in `UserDefaults`, shared App Group files, or logs.
- Telemetry must be consented, content-free, and strictly schema allowlisted.
- The keyboard records only through the system web view, only after a tap on its microphone key, and always shows that it is recording. It never sends audio anywhere. While you speak it saves the audio on the iPhone, so that your words survive if iOS closes the keyboard, and deletes it once the words are delivered. A recording that could not be turned into text is kept so that you can try it again, and is cleared the next time the keyboard or the history opens after 7 days.
- The keyboard stores nothing about what people type, and never opens other apps.

This file is a reporting and engineering policy, not a warranty or response-time SLA.
