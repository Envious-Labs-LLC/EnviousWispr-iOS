import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("FeedbackHelpMatcher")
struct FeedbackHelpMatcherTests {
  @Test("Matches keyboard missing and Full Access issues for bug and general feedback")
  func matchesKeyboardMissing() throws {
    for category in [FeedbackCategory.bug, FeedbackCategory.general] {
      let results = FeedbackHelpMatcher.match(
        message: "The keyboard does not show up and full access is missing",
        category: category
      )
      let first = try #require(results.first)
      #expect(first.id == "keyboard-missing")
      #expect(first.action == .openSettings)
      #expect(first.action?.buttonTitle == "Open iOS Settings")
    }
  }

  @Test("Matches all five curated iOS self-help topics with expected actions")
  func matchesAllFiveTopics() throws {
    let cases:
      [(
        message: String, expectedID: String, expectedAction: FeedbackHelpAction,
        expectedLabel: String
      )] = [
        (
          "I held the globe key and allowed full access but keyboard is missing",
          "keyboard-missing",
          .openSettings,
          "Open iOS Settings"
        ),
        (
          "The microphone key does nothing and stays silent when I record",
          "mic-inactive",
          .openSetupCheck,
          "Check setup"
        ),
        (
          "My Bluetooth AirPods earbuds cut off when I start dictating",
          "bluetooth-routing",
          .openBluetoothGuide,
          "Using Bluetooth earbuds"
        ),
        (
          "Spanish speech language download is stalled while offline",
          "language-download",
          .openSetupCheck,
          "Check setup"
        ),
        (
          "EG-1 polish fails with a Keychain and Ollama api key error",
          "polish-and-keys",
          .openSetupCheck,
          "Check setup"
        ),
      ]

    for item in cases {
      let results = FeedbackHelpMatcher.match(message: item.message, category: .bug)
      let first = try #require(results.first, "Expected match for: \(item.message)")
      #expect(first.id == item.expectedID)
      #expect(first.action == item.expectedAction)
      #expect(first.action?.buttonTitle == item.expectedLabel)
    }
  }

  @Test("Returns empty for feature requests, short drafts, and API-key drafts")
  func guardrailsSuppressNonQualifyingDrafts() {
    #expect(
      FeedbackHelpMatcher.match(
        message: "Please add more keyboard themes and Bluetooth earbud options",
        category: .feature
      ).isEmpty
    )

    // 11 trimmed chars (and whitespace-padded 11 chars) must not trigger help.
    #expect(FeedbackHelpMatcher.match(message: "my airpods!", category: .bug).isEmpty)
    #expect(FeedbackHelpMatcher.match(message: "   my airpods!   ", category: .bug).isEmpty)

    // Exactly 12 trimmed chars qualifies.
    #expect(
      FeedbackHelpMatcher.match(message: "my airpods!!", category: .bug).map(\.id)
        == ["bluetooth-routing"]
    )

    // API key prefixes suppress suggestions cleanly.
    for draft in [
      "EG-1 polish fails when I enter sk-proj-1234567890",
      "Keychain error with sk-ant-api03-123456",
      "Gemini polish broken with AIzaSyDummyKey123456",
    ] {
      #expect(FeedbackHelpMatcher.match(message: draft, category: .bug).isEmpty)
    }
  }

  @Test("Avoids false substring matches and generic secondary-only noise")
  func avoidsFalseSubstringsAndNoise() {
    for unrelated in [
      "I wrote a comic strip about my morning walk",
      "Swallow the extra whitespace in exported history",
      "Nothing changes when I tap clear on dark mode",
      "A timestamp is missing in my exported transcript",
      "Please allow custom theme colors in settings",
      "Dark mode won't allow me to switch back to light mode.",
      "Please allow switching themes in settings",
      "Nothing happens after I deny Contacts permission.",
    ] {
      #expect(
        FeedbackHelpMatcher.match(message: unrelated, category: .bug).isEmpty,
        "Did not expect match for: \(unrelated)"
      )
    }
  }

  @Test("Requires language signal for download matches so EG-1 downloads do not cross-match")
  func separatesEG1DownloadsFromSpeechLanguageDownloads() {
    #expect(
      FeedbackHelpMatcher.match(
        message: "EG-1 download is stuck while offline.",
        category: .bug
      ).map(\.id) == ["polish-and-keys"]
    )

    #expect(
      FeedbackHelpMatcher.match(
        message: "Spanish offline speech download is stuck",
        category: .bug
      ).map(\.id) == ["language-download"]
    )

    #expect(
      FeedbackHelpMatcher.match(
        message: "Speech download is stuck offline",
        category: .bug
      ).map(\.id) == ["language-download"]
    )
  }

  @Test("Prevents duplicate-word gaming and caps output at 2 ranked suggestions")
  func preventsDuplicateGamingAndCapsAtTwo() {
    let repeatedKeyboardVsBluetooth = FeedbackHelpMatcher.match(
      message: "keyboard keyboard keyboard keyboard keyboard bluetooth airpods earbuds",
      category: .bug
    )
    #expect(repeatedKeyboardVsBluetooth.map(\.id) == ["bluetooth-routing", "keyboard-missing"])

    let allFive = FeedbackHelpMatcher.match(
      message: "keyboard mic bluetooth language polish all seem broken",
      category: .general
    )
    #expect(allFive.count == 2)
  }

  @Test("Breaks score ties deterministically")
  func breaksTiesDeterministically() {
    let firstRun = FeedbackHelpMatcher.match(
      message: "EG1 and AirPods both stopped working today",
      category: .bug
    )
    for _ in 0..<5 {
      let repeated = FeedbackHelpMatcher.match(
        message: "EG1 and AirPods both stopped working today",
        category: .bug
      )
      #expect(repeated == firstRun)
    }
    #expect(firstRun.map(\.id) == ["bluetooth-routing", "polish-and-keys"])
  }

  @Test("Suggestion copy is concise and contains zero em or en dashes")
  func copyHasNoDashesAndIsConcise() throws {
    let prompts = [
      "keyboard full access missing",
      "microphone key does nothing silent",
      "bluetooth airpods earbuds headset",
      "french german spanish language download offline",
      "eg1 eg-1 polish keychain api key ollama",
    ]
    let suggestions = prompts.flatMap {
      FeedbackHelpMatcher.match(message: $0, category: .bug)
    }
    #expect(Set(suggestions.map(\.id)).count == 5)

    for suggestion in suggestions {
      for text in [suggestion.title, suggestion.shortAnswer, suggestion.action?.buttonTitle ?? ""] {
        #expect(!text.contains("\u{2013}"))
        #expect(!text.contains("\u{2014}"))
        #expect(!text.contains("\n"))
      }
      #expect(suggestion.shortAnswer.count <= 140)
    }
  }
}
