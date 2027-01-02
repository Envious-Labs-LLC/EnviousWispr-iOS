import EnviousWisprCore
import Foundation
import Synchronization
import Testing

@testable import EnviousWisprDictation

private final class UKPolishStub: TextPolishing {
  private let model = CloudPolishModel.choices(for: .claude).first
  private let prompts = Mutex<[String]>([])
  private let responder: @Sendable (String, Locale) -> CloudPolishResult

  var chosenModel: CloudPolishModel? { model }
  var sentPrompts: [String] { prompts.withLock { $0 } }

  init(responder: @escaping @Sendable (String, Locale) -> CloudPolishResult) {
    self.responder = responder
  }

  func polish(
    _ text: String, with model: CloudPolishModel, locale: Locale
  ) async -> CloudPolishResult {
    prompts.withLock { $0.append(text) }
    return responder(text, locale)
  }
}

@Suite("BritishSpellingDictation")
@MainActor struct BritishSpellingDictationTests {
  @Test("Pass 1 applies British spelling on en-GB even when CleanupSettings.isOn is false")
  func passOneAppliesEvenWhenCleanupOff() async {
    let isOn = Mutex(true)
    let cleanup = SpeechCleanup(
      ownWords: {
        [
          CustomWordEntry(word: "Colorize"),
          CustomWordEntry(word: "Kennedy Center"),
        ]
      },
      packWords: {
        [CustomWordEntry(word: "offense")]
      },
      cleanupSettings: {
        CleanupSettings(isOn: isOn.withLock { $0 }, spokenPunctuation: true)
      }
    )

    let active = await cleanup.clean(
      "Um, five kilometers from the center for an offense using Colorize and favorite color period",
      locale: Locale(identifier: "en-GB")
    )
    #expect(
      active.text
        == "5 kilometres from the center for an offence using Colorize and favourite colour."
    )
    #expect(active.tidied == active.text)

    isOn.withLock { $0 = false }
    let disabled = await cleanup.clean(
      "Um, five kilometers from the center for an offense using Colorize and favorite color.",
      locale: Locale(identifier: "en_GB")
    )
    #expect(
      disabled.text
        == "Um, five kilometres from the center for an offence using Colorize and favourite colour."
    )
    #expect(
      disabled.tidied
        == "5 kilometres from the center for an offence using Colorize and favourite colour."
    )
  }

  @Test("Non-UK English locales and other languages keep American spelling")
  func nonUKLocalesUnchanged() async {
    let cleanup = SpeechCleanup()
    let heard = "The organization should prioritize the color center."
    for identifier in ["en-US", "en_US", "en-AU", "en-CA", "en", "fr-FR"] {
      let transcript = await cleanup.clean(heard, locale: Locale(identifier: identifier))
      #expect(transcript.text == heard)
    }
  }

  @Test("Pass 2 re-applies British spelling after polish while protecting user words and snippets")
  func passTwoReappliesAfterPolishProtectingUserWordsAndSnippets() async throws {
    let vocab = SnippetVocabulary(
      snippets: [
        Snippet(trigger: "company", expansion: "Color Street Center")
      ],
      keyword: "backslash"
    )
    let own = [
      CustomWordEntry(word: "Colorize"),
      CustomWordEntry(word: "Kennedy Center"),
    ]
    let cleanup = SpeechCleanup(
      ownWords: { own },
      packWords: { [CustomWordEntry(word: "offense")] },
      cleanupSettings: { CleanupSettings(isOn: true, casualMode: true, spokenEmoji: true) },
      snippets: { vocab },
      now: { .current() }
    )

    let transcript = await cleanup.clean(
      "The organization analyzed favorite color thumbs up emoji at the center for an offense with Colorize at backslash company today.",
      locale: Locale(identifier: "en-GB")
    )
    let firstRecord = try #require(transcript.snippetRecords.first)
    let sentinel = firstRecord.sentinel
    #expect(
      transcript.maskedText
        == "The organisation analysed favourite colour 👍 at the center for an offence with Colorize at \(sentinel) today."
    )
    #expect(
      transcript.text
        == "The organisation analysed favourite colour 👍 at the center for an offence with Colorize at Color Street Center today"
    )

    // Polish model reverts several words back to American spelling and drops the emoji.
    let polished = transcript.resolvingPolish(
      CloudPolishResult(
        text:
          "The organization analyzed favorite color at the center for an offense with Colorize at \(sentinel) today.",
        didPolish: true
      )
    )
    #expect(polished.didPolish)
    #expect(
      polished.text
        == "The organisation analysed favourite colour 👍 at the center for an offence with Colorize at Color Street Center today"
    )

    // Fallback keeps Pass 1 British spelling and Casual mode behavior.
    let fallback = transcript.resolvingPolish(
      CloudPolishResult(
        text: transcript.textForPolish,
        didPolish: false,
        fallbackReason: .timedOut
      )
    )
    #expect(!fallback.didPolish)
    #expect(
      fallback.text
        == "The organisation analysed favourite colour 👍 at the center for an offence with Colorize at Color Street Center today"
    )
  }

  @Test("Pass 2 uses Transcript languageCode and userProtectedWords directly")
  func resolvingPolishUsesTranscriptLocaleAndCustomWords() {
    let british = Transcript(
      heard: "color center",
      text: "colour centre",
      tidied: "colour centre",
      languageCode: "en-GB",
      userProtectedWords: [CustomWordEntry(word: "Center")]
    )
    let converted = british.resolvingPolish(
      CloudPolishResult(text: "The color at the center.", didPolish: true)
    )
    #expect(converted.text == "The colour at the center.")

    let american = Transcript(
      heard: "color center",
      text: "color center",
      tidied: "color center",
      languageCode: "en-US"
    ).resolvingPolish(
      CloudPolishResult(text: "The color at the center.", didPolish: true)
    )
    #expect(american.text == "The color at the center.")
  }

  @Test("Shared SpeechCleanup.applyingUKSpellingIfNeeded helper converts only en-GB")
  func sharedFilePolishHelper() {
    let custom = [CustomWordEntry(word: "Colorize")]
    #expect(
      SpeechCleanup.applyingUKSpellingIfNeeded(
        "The color of Colorize at the center.",
        locale: Locale(identifier: "en-GB"),
        customWords: custom
      ) == "The colour of Colorize at the centre."
    )
    #expect(
      SpeechCleanup.applyingUKSpellingIfNeeded(
        "The color of Colorize at the center.",
        locale: Locale(identifier: "en-US"),
        customWords: custom
      ) == "The color of Colorize at the center."
    )
  }

  @Test("DictationSession delivers British spelling across polish reversion and fallback")
  func dictationSessionEndToEnd() async {
    let microphone = FakeMicrophone()
    let speech = FakeSpeech(
      .success(
        "I realized my favorite color is gray at the organization center today."
      )
    )
    let polisher = UKPolishStub { prompt, _ in
      // Model sees British input from Pass 1, then reverts to American output.
      #expect(prompt.contains("realised"))
      #expect(prompt.contains("favourite colour"))
      return CloudPolishResult(
        text: "I realized my favorite color is gray at the organization center today.",
        didPolish: true
      )
    }
    let cleanup = SpeechCleanup(
      ownWords: { [CustomWordEntry(word: "Center")] }
    )
    var delivered: [String] = []
    let session = DictationSession(
      microphone: microphone,
      speech: speech,
      cleanup: cleanup,
      polisher: polisher
    )
    session.deliver = { text, _ in
      delivered.append(text)
      return true
    }

    session.start(locale: Locale(identifier: "en_GB"))
    microphone.speak()
    session.finish()
    microphone.send(.stopped)

    #expect(await eventually { session.phase == .idle })
    #expect(
      delivered == [
        "I realised my favourite colour is grey at the organisation center today."
      ]
    )
    #expect(polisher.sentPrompts.count == 1)

    cleanup.rest()
  }

  @Test("PastDictations writeAgain preserves UK spelling after polish reversion")
  func pastDictationsWriteAgain() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "ew-uk-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let store = DictationStore(rootURL: folder, staleAfter: 0)
    let claim = try store.begin(owner: DictationOwner(kind: .keyboard), language: "en_GB")
    try store.finishCapture(claim: claim)
    try store.finishDelivery(
      claim: claim,
      raw: "the organization analyzed the favorite color at the center today",
      final: "the organization analyzed the favorite color at the center today"
    )

    let polisher = UKPolishStub { _, _ in
      CloudPolishResult(
        text: "The organization analyzed the favorite color at the center today.",
        didPolish: true
      )
    }
    let past = PastDictations(
      history: DictationHistory(store: store),
      speech: FakeSpeech([]),
      cleanup: SpeechCleanup(),
      polisher: polisher
    )
    await past.refresh()
    let item = try #require(past.all?.first)
    let rewrite = await past.writeAgain(item)
    guard case .newVersion(let version) = rewrite else {
      Issue.record("Expected newVersion rewrite, got \(String(describing: rewrite))")
      return
    }
    #expect(version.new == "The organisation analysed the favourite colour at the centre today.")
  }

  @Test(
    "Pass 1 and Pass 2 protect URLs, emails, paths, Custom Word inflections, and title surnames"
  )
  func passOneAndTwoProtectUrlsInflectionsAndTitles() async {
    let own = [CustomWordEntry(word: "Color")]
    let cleanup = SpeechCleanup(ownWords: { own })
    let heard =
      "I spoke with Mr. Gray at https://example.com/new-color-preview and jane-color-news@example.com about /tmp/new-color-preview.txt, Color\u{2019}s Colors, and my favorite flavor."
    let transcript = await cleanup.clean(heard, locale: Locale(identifier: "en-GB"))
    let expected =
      "I spoke with Mr. Gray at https://example.com/new-color-preview and jane-color-news@example.com about /tmp/new-color-preview.txt, Color\u{2019}s Colors, and my favourite flavour."
    #expect(transcript.text == expected)

    let polished = transcript.resolvingPolish(
      CloudPolishResult(
        text:
          "Dr. Gray emailed jane-color-news@example.com from https://example.com/new-color-preview with /tmp/new-color-preview.txt about Color\u{2019}s Colors. Gray clouds stayed favorite.",
        didPolish: true
      )
    )
    #expect(
      polished.text
        == "Dr. Gray emailed jane-color-news@example.com from https://example.com/new-color-preview with /tmp/new-color-preview.txt about Color\u{2019}s Colors. Grey clouds stayed favourite."
    )
  }
}
