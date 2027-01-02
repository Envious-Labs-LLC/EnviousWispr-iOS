import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("SupportDiagnostics")
struct SupportDiagnosticsTests {
  @Test("formats non-PII summary cleanly with zero dashes and omits zero crash count")
  func formatsSummaryWithoutDashesOrZeroCrashCount() {
    let diagnostics = SupportDiagnostics(
      appVersion: "0.1.0",
      appBuild: "1",
      iosVersion: "26.2",
      deviceModel: "iPhone18,3",
      microphonePermission: .allowed,
      keyboardUsedBefore: true,
      speechLanguageCode: "en-GB",
      polishRoute: .onDeviceEG1(isReady: true),
      autoStopDelay: .threeSeconds,
      eg1KeyboardCrashCount: 0
    )

    let summary = diagnostics.formattedSummary
    #expect(summary.contains("App: EnviousWispr 0.1.0 (1)"))
    #expect(summary.contains("iOS: 26.2"))
    #expect(summary.contains("Device: iPhone18,3"))
    #expect(summary.contains("Microphone: Allowed"))
    #expect(summary.contains("Keyboard used: Yes"))
    #expect(summary.contains("Speech language: en-GB"))
    #expect(summary.contains("AI polish: On-device (EG-1)"))
    #expect(summary.contains("Auto-stop on silence: 3 seconds"))
    #expect(!summary.contains("EG-1 keyboard resets"))
    #expect(!summary.contains("\u{2013}"))
    #expect(!summary.contains("\u{2014}"))
  }

  @Test("preserves three-valued Keychain state, EG-1 waiting fallback, and non-zero crash count")
  func preservesThreeValuedKeychainStateAndCrashCount() {
    let cases: [(SupportDiagnostics.PolishRoute, String)] = [
      (.off(), "AI polish: Off"),
      (.off(eg1Waiting: true), "AI polish: On-device (EG-1, preparing)"),
      (.offSavedKey(), "AI polish: Off (key saved)"),
      (.offSavedKey(eg1Waiting: true), "AI polish: Off (key saved; EG-1 preparing)"),
      (.offKeychainUnavailable(), "AI polish: Off (Keychain unavailable)"),
      (
        .offKeychainUnavailable(eg1Waiting: true),
        "AI polish: Off (Keychain unavailable; EG-1 preparing)"
      ),
      (.onDeviceEG1(isReady: false), "AI polish: On-device (EG-1, preparing)"),
      (
        .cloud(provider: .openAI, keyPresence: nil, isSetupComplete: false),
        "AI polish: Cloud (OpenAI, checking key)"
      ),
      (
        .cloud(
          provider: .gemini, keyPresence: .unreadable(.interactionNotAllowed), isSetupComplete: true
        ),
        "AI polish: Cloud (Gemini, Keychain unavailable)"
      ),
      (
        .cloud(provider: .claude, keyPresence: .absent, isSetupComplete: false),
        "AI polish: Cloud (Claude, no key)"
      ),
      (
        .cloud(provider: .selfHosted, keyPresence: .absent, isSetupComplete: true),
        "AI polish: Cloud (Self-hosted)"
      ),
      (
        .cloud(provider: .selfHosted, keyPresence: .absent, isSetupComplete: false),
        "AI polish: Cloud (Self-hosted, setup incomplete)"
      ),
      (
        .cloud(provider: .openAI, keyPresence: .present, isSetupComplete: false),
        "AI polish: Cloud (OpenAI, setup incomplete)"
      ),
      (
        .cloud(provider: .claude, keyPresence: .present, isSetupComplete: true),
        "AI polish: Cloud (Claude)"
      ),
      (
        .cloud(
          provider: .openAI, keyPresence: .present, isSetupComplete: true, eg1Waiting: true),
        "AI polish: Cloud (OpenAI; EG-1 preparing)"
      ),
      (
        .cloud(
          provider: .openAI, keyPresence: .present, isSetupComplete: false, eg1Waiting: true),
        "AI polish: Cloud (OpenAI, setup incomplete; EG-1 preparing)"
      ),
      (
        .cloud(
          provider: .gemini, keyPresence: .unreadable(.missingEntitlement),
          isSetupComplete: false, eg1Waiting: true
        ),
        "AI polish: Cloud (Gemini, Keychain unavailable; EG-1 preparing)"
      ),
    ]

    for (route, expectedLine) in cases {
      let diagnostics = SupportDiagnostics(
        appVersion: "0.1.0",
        appBuild: "42",
        iosVersion: "26.2",
        deviceModel: "iPhone14,6",
        microphonePermission: .notAsked,
        keyboardUsedBefore: false,
        speechLanguageCode: "en-US",
        polishRoute: route,
        autoStopDelay: .off,
        eg1KeyboardCrashCount: 2
      )
      let summary = diagnostics.formattedSummary
      #expect(summary.contains(expectedLine))
      #expect(summary.contains("EG-1 keyboard resets: 2"))
      #expect(!summary.contains("\u{2013}"))
      #expect(!summary.contains("\u{2014}"))
    }
  }

  @Test("mailto URL encodes subject and body losslessly and rejects empty recipient")
  func mailtoURLEncodesSubjectAndBody() throws {
    let diagnostics = SupportDiagnostics(
      appVersion: "0.1.0",
      appBuild: "1",
      iosVersion: "26.2",
      deviceModel: "iPhone18,3",
      microphonePermission: .denied,
      keyboardUsedBefore: false,
      speechLanguageCode: "es-ES",
      polishRoute: .cloud(provider: .openAI, keyPresence: .present, isSetupComplete: true),
      autoStopDelay: .fiveSeconds
    )

    #expect(diagnostics.mailtoURL(to: "   ") == nil)

    let url = try #require(diagnostics.mailtoURL(to: "hello@enviouswispr.com"))
    #expect(url.scheme == "mailto")
    #expect(!url.absoluteString.contains(" "))
    #expect(!url.absoluteString.contains("\n"))

    let parsed = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    #expect(parsed.path == "hello@enviouswispr.com")
    let items = Dictionary(
      uniqueKeysWithValues: (parsed.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    #expect(items["subject"] == "EnviousWispr iPhone 0.1.0 (1)")
    #expect(items["body"] == diagnostics.mailBody)
    #expect(try #require(items["body"]).contains("Speech language: es-ES"))
    #expect(try #require(items["body"]).contains("AI polish: Cloud (OpenAI)"))
    #expect(try #require(items["body"]).contains("Auto-stop on silence: 5 seconds"))
  }

  @Test("excludes secrets, custom words, and dictated text and sanitizes malformed language codes")
  func excludesSensitiveStringsAndSanitizesLanguageCode() throws {
    let secretKey = "sk-live-secret-api-key-123456"
    let customWord = "SaurabhCustomWord"
    let historyText = "Private dictated sentence about bank account"

    let diagnostics = SupportDiagnostics(
      appVersion: "0.1.0",
      appBuild: "1",
      iosVersion: "26.2",
      deviceModel: "iPhone18,3",
      microphonePermission: .allowed,
      keyboardUsedBefore: true,
      speechLanguageCode: "en-US \(secretKey) \(historyText)",
      polishRoute: .cloud(provider: .openAI, keyPresence: .present, isSetupComplete: true),
      autoStopDelay: .twoSeconds
    )

    let summary = diagnostics.formattedSummary
    let mailtoString = try #require(diagnostics.mailtoURL(to: "hello@enviouswispr.com"))
      .absoluteString

    for text in [summary, mailtoString] {
      #expect(!text.contains(secretKey))
      #expect(!text.contains(customWord))
      #expect(!text.contains(historyText))
      #expect(!text.contains("sk-"))
    }
    #expect(summary.contains("Speech language: Unknown"))
    #expect(mailtoString.contains("Speech%20language:%20Unknown"))
  }
}
