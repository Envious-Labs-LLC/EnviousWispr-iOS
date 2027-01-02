import EnviousWisprCore
import Foundation
import Synchronization
import Testing

@testable import EnviousWisprDictation

@MainActor struct SpeechCleanupTests {
  private func cleaned(_ heard: String, _ language: String = "en_US") async -> String {
    await SpeechCleanup().clean(heard, locale: Locale(identifier: language)).text
  }

  @Test(arguments: [
    ("I said, um, hello.", "I said, hello."),
    ("Um, we left.", "We left."),
    ("Uh, iPhone sales rose.", "iPhone sales rose."),
    ("um we left", "we left"),
    ("Meet at three thirty pm.", "Meet at 3:30 PM."),
    ("It costs twenty five dollars.", "It costs $25."),
    ("The grace period expires.", "The grace period expires."),
    ("New line.", "New line."),
    ("Um.", ""),
  ])
  func tidies(heard: String, written: String) async {
    #expect(await cleaned(heard) == written)
  }

  @Test(arguments: [
    ("I use envious whisper daily.", "I use EnviousWispr daily."),
    ("Um, kube control runs.", "kubectl runs."),
    ("Um, we left.", "We left."),
    ("Zephyrlee is here.", "Zephyrly is here."),
    ("Um, flex time helps.", "flex time helps."),
    ("Um, flexibility helps.", "Flexibility helps."),
  ])
  func spellsTheirOwnWordsTheirWay(heard: String, written: String) async {
    let own = [
      CustomWordEntry(word: "EnviousWispr", aliases: ["envious whisper"]),
      CustomWordEntry(word: "kubectl", aliases: ["kube control"]),
      CustomWordEntry(word: "Zephyrly"), CustomWordEntry(word: "flex"),
    ]
    let words = await SpeechCleanup { own }.clean(heard, locale: Locale(identifier: "en_US"))
    #expect(
      words == Transcript(heard: heard, text: written, tidied: written, languageCode: "en_US"))
  }

  @Test(arguments: ["Please send this to Christine.", "Daniel is here.", "March is cold."])
  func leavesOtherNamesAndWordsAlone(heard: String) async {
    let own = ["Christina", "Danielle", "Marc"].map { CustomWordEntry(word: $0) }
    let words = await SpeechCleanup { own }.clean(heard, locale: Locale(identifier: "en_US"))
    #expect(words.text == heard)
  }

  /// What cleanup keeps for the next words is gone after each dictation.
  @Test func writesTheSameHoweverReadyItIs() async {
    let cleanup = SpeechCleanup()
    let locale = Locale(identifier: "en_US")
    let heard = "Um, it costs twenty five dollars at three thirty pm."
    let written = "It costs $25 at 3:30 PM."
    #expect(await cleanup.clean(heard, locale: locale).text == written)
    cleanup.rest()
    #expect(await cleanup.clean(heard, locale: locale).text == written)
    cleanup.rest()
    async let preparing: Void = cleanup.prepare(for: locale)
    #expect(await cleanup.clean(heard, locale: locale).text == written)
    await preparing
    #expect(await cleanup.clean(heard, locale: locale).text == written)
  }

  @Test func leavesWordsOfOtherLanguagesAlone() async {
    #expect(await cleaned("Um dia de sol.", "pt_BR") == "Um dia de sol.")
    #expect(await cleaned("Er kommt um acht.", "de_DE") == "Er kommt um acht.")
  }

  @Test(arguments: [
    ("Um, meet at three thirty pm.", "en_US"),
    ("It costs twenty five dollars.", "en_US"),
    ("Er, um, wir treffen uns um acht.", "de_DE"),
    ("Um.", "en_US"),
  ])
  func offLeavesTheWordsAsTheyWereHeard(heard: String, language: String) async {
    let cleanup = SpeechCleanup(isOn: { false })
    #expect(await cleanup.clean(heard, locale: Locale(identifier: language)).text == heard)
  }

  @Test func offStillSpellsTheirOwnWordsTheirWay() async {
    let cleanup = SpeechCleanup(
      ownWords: { [CustomWordEntry(word: "kubectl", aliases: ["kube control"])] },
      isOn: { false })
    let words = await cleanup.clean("Um, kube control runs.", locale: Locale(identifier: "en_US"))
    #expect(words.text == "Um, kubectl runs.")
  }

  @Test func theSwitchIsAskedForEachDictation() async {
    let isOn = Mutex(true)
    let cleanup = SpeechCleanup(isOn: { isOn.withLock { $0 } })
    let locale = Locale(identifier: "en_US")
    #expect(await cleanup.clean("Um, we left.", locale: locale).text == "We left.")
    isOn.withLock { $0 = false }
    #expect(await cleanup.clean("Um, we left.", locale: locale).text == "Um, we left.")
  }

  /// What Apple's engine wrote for Czech while English was chosen.
  @Test(arguments: [", , , , ,", ".", "…", " "], [true, false])
  func marksWithoutAWordAreNothing(heard: String, isOn: Bool) async {
    let words = await SpeechCleanup(isOn: { isOn }).clean(
      heard, locale: Locale(identifier: "en_US"))
    #expect(words.text.isEmpty)
  }

  @Test(arguments: ["7", "はい", "نعم", "हाँ"])
  func aWordInAnyScriptStays(heard: String) async {
    let words = await SpeechCleanup().clean(heard, locale: Locale(identifier: "ja_JP"))
    #expect(words.text == heard)
  }

  @Test(arguments: ["Um.", ", , , , ,"])
  func aRecordingWithoutAWordIsNothingHeard(heard: String) async {
    let microphone = FakeMicrophone()
    let session = DictationSession(microphone: microphone, speech: FakeSpeech(.success(heard)))
    session.start(locale: Locale(identifier: "en_US"))
    microphone.speak()
    session.finish()
    microphone.send(.stopped)
    #expect(await eventually { session.phase == .failed(.nothingHeard) })
  }

  @Test func spokenPunctuationAndCasualModeSettingsApplyAndRespectMainCleanupSwitch() async {
    let settings = Mutex(CleanupSettings(isOn: true, spokenPunctuation: true, casualMode: true))
    let cleanup = SpeechCleanup(cleanupSettings: { settings.withLock { $0 } })
    let locale = Locale(identifier: "en_US")

    // Spoken comma + recognizer period: Casual mode drops the non-spoken trailing period.
    let commaAndAutoPeriod = await cleanup.clean("hello comma world.", locale: locale)
    #expect(commaAndAutoPeriod.text == "hello, world")
    let autoPeriodPolished = commaAndAutoPeriod.resolvingPolish(
      CloudPolishResult(text: "Hello, world.", didPolish: true)
    )
    #expect(autoPeriodPolished.text == "Hello, world")
    let autoPeriodFallback = commaAndAutoPeriod.resolvingPolish(
      CloudPolishResult(text: "hello, world.", didPolish: false, fallbackReason: .timedOut)
    )
    #expect(autoPeriodFallback.text == "hello, world")

    // Explicit spoken period is preserved even when Casual mode is on, across polish and fallback.
    let explicitPeriod = await cleanup.clean("hello comma world period", locale: locale)
    #expect(explicitPeriod.text == "hello, world.")
    let explicitPeriodPolished = explicitPeriod.resolvingPolish(
      CloudPolishResult(text: "Hello, world.", didPolish: true)
    )
    #expect(explicitPeriodPolished.text == "Hello, world.")

    // Question mark stays intact under Casual mode.
    let question = await cleanup.clean("how are you question mark", locale: locale)
    #expect(question.text == "how are you?")

    // Turning main cleanup off disables both spoken punctuation and Casual mode.
    settings.withLock { $0.isOn = false }
    let disabled = await cleanup.clean("Um, hello comma world.", locale: locale)
    #expect(disabled.text == "Um, hello comma world.")
  }

  @Test func spokenEmojiSettingAppliesAndRespectsMainCleanupSwitch() async {
    let settings = Mutex(CleanupSettings(isOn: true, spokenEmoji: true))
    let cleanup = SpeechCleanup(cleanupSettings: { settings.withLock { $0 } })
    let locale = Locale(identifier: "en_US")

    #expect(
      await cleanup.clean("I approve thumbs up emoji.", locale: locale).text == "I approve 👍."
    )

    settings.withLock { $0.spokenEmoji = false }
    #expect(
      await cleanup.clean("I approve thumbs up emoji.", locale: locale).text
        == "I approve thumbs up emoji.")

    settings.withLock {
      $0.spokenEmoji = true
      $0.isOn = false
    }
    #expect(
      await cleanup.clean("I approve thumbs up emoji.", locale: locale).text
        == "I approve thumbs up emoji.")
  }

  @Test func casualModeAppliesAcrossPolishedAndFallbackOutputsWithoutTouchingEndSnippets()
    async throws
  {
    let vocab = SnippetVocabulary(
      snippets: [
        Snippet(trigger: "my email", expansion: "alex@example.com"),
        Snippet(trigger: "sign off", expansion: "Best regards."),
      ],
      keyword: "backslash"
    )
    let cleanup = SpeechCleanup(
      cleanupSettings: { CleanupSettings(isOn: true, spokenPunctuation: true, casualMode: true) },
      snippets: { vocab },
      now: { .current() }
    )
    let locale = Locale(identifier: "en_US")

    // 1. Snippet in the middle: deterministic, polished, and fallback outputs drop trailing dot,
    // while maskedText sent to AI keeps its sentinel intact.
    let midTranscript = await cleanup.clean(
      "Hello backslash my email today.",
      locale: locale
    )
    let midSentinel = try #require(midTranscript.snippetRecords.first).sentinel
    #expect(midTranscript.maskedText == "Hello \(midSentinel) today.")
    #expect(midTranscript.text == "Hello alex@example.com today")

    let midPolished = midTranscript.resolvingPolish(
      CloudPolishResult(text: "Hello, \(midSentinel) today.", didPolish: true)
    )
    #expect(midPolished.didPolish)
    #expect(midPolished.text == "Hello, alex@example.com today")

    let midFallback = midTranscript.resolvingPolish(
      CloudPolishResult(
        text: midTranscript.textForPolish,
        didPolish: false,
        fallbackReason: .timedOut
      )
    )
    #expect(!midFallback.didPolish)
    #expect(midFallback.text == "Hello alex@example.com today")

    // 2. Snippet at the end: snippets.atEnd keeps the snippet's own final period.
    let endTranscript = await cleanup.clean(
      "See you soon backslash sign off",
      locale: locale
    )
    let endSentinel = try #require(endTranscript.snippetRecords.first).sentinel
    #expect(endTranscript.snippets.atEnd)
    #expect(endTranscript.text == "See you soon Best regards.")

    let endPolished = endTranscript.resolvingPolish(
      CloudPolishResult(text: "See you soon, \(endSentinel)", didPolish: true)
    )
    #expect(endPolished.text == "See you soon, Best regards.")

    let endFallback = endTranscript.resolvingPolish(
      CloudPolishResult(
        text: endTranscript.textForPolish,
        didPolish: false,
        fallbackReason: .timedOut
      )
    )
    #expect(endFallback.text == "See you soon Best regards.")
  }

  @Test func spokenPunctuationAfterPeriodEndingSnippetIsPreservedAcrossPolishAndFallback()
    async throws
  {
    let vocab = SnippetVocabulary(
      snippets: [
        Snippet(trigger: "company name", expansion: "Acme Inc."),
        Snippet(trigger: "my email", expansion: "alex@example.com"),
      ],
      keyword: "backslash"
    )
    let cleanup = SpeechCleanup(
      cleanupSettings: { CleanupSettings(isOn: true, spokenPunctuation: true, casualMode: true) },
      snippets: { vocab },
      now: { .current() }
    )
    let locale = Locale(identifier: "en_US")

    // Spoken "?" immediately after period-ending snippet stays across deterministic, polish, and fallback.
    let question = await cleanup.clean(
      "Did the invoice come from backslash company name question mark?",
      locale: locale
    )
    let qSentinel = try #require(question.snippetRecords.first).sentinel
    #expect(question.text == "Did the invoice come from Acme Inc.?")
    #expect(
      question.resolvingPolish(
        CloudPolishResult(text: "Did the invoice come from \(qSentinel)?", didPolish: true)
      ).text == "Did the invoice come from Acme Inc.?"
    )
    #expect(
      question.resolvingPolish(
        CloudPolishResult(
          text: question.textForPolish, didPolish: false, fallbackReason: .timedOut)
      ).text == "Did the invoice come from Acme Inc.?"
    )

    // Spoken "!" immediately after period-ending snippet stays too.
    let exclamation = await cleanup.clean(
      "We signed with backslash company name exclamation point!",
      locale: locale
    )
    let eSentinel = try #require(exclamation.snippetRecords.first).sentinel
    #expect(exclamation.text == "We signed with Acme Inc.!")
    #expect(
      exclamation.resolvingPolish(
        CloudPolishResult(text: "We signed with \(eSentinel)!", didPolish: true)
      ).text == "We signed with Acme Inc.!"
    )
    #expect(
      exclamation.resolvingPolish(
        CloudPolishResult(
          text: exclamation.textForPolish, didPolish: false, fallbackReason: .timedOut)
      ).text == "We signed with Acme Inc.!"
    )

    // Spoken "." after period-ending snippet never doubles into "..".
    let spokenPeriod = await cleanup.clean(
      "I work at backslash company name period",
      locale: locale
    )
    #expect(spokenPeriod.text == "I work at Acme Inc.")

    // Spoken "." after whole-dictation non-period snippet keeps its explicit period even in Casual mode.
    let emailWithSpokenPeriod = await cleanup.clean(
      "backslash my email period",
      locale: locale
    )
    let mSentinel = try #require(emailWithSpokenPeriod.snippetRecords.first).sentinel
    #expect(emailWithSpokenPeriod.text == "alex@example.com.")
    #expect(
      emailWithSpokenPeriod.resolvingPolish(
        CloudPolishResult(text: "\(mSentinel).", didPolish: true)
      ).text == "alex@example.com."
    )
  }

  @Test(arguments: ["um uh", "hmm", "uh...", "mm, um", ", , ,"])
  func bareFillersAndMarksRouteToNothingHeardAndNeverPaste(heard: String) async {
    let cleanedText = await cleaned(heard)
    #expect(cleanedText.isEmpty)

    let microphone = FakeMicrophone()
    let session = DictationSession(microphone: microphone, speech: FakeSpeech(.success(heard)))
    var delivered: [String] = []
    session.deliver = { text, _ in
      delivered.append(text)
      return true
    }

    session.start(locale: Locale(identifier: "en_US"))
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)

    #expect(await eventually { session.phase == .failed(.nothingHeard) })
    #expect(delivered.isEmpty)
  }

  @Test func explicitUnmappedLanguageProtectsForeignFillersWhileEnglishDoesNot() async {
    #expect(await cleaned("er", "und") == "er")
    #expect(await cleaned("um", "und") == "um")
    #expect(await cleaned("uh hmm", "und").isEmpty)
    #expect(await cleaned("er", "en_US").isEmpty)
    #expect(await cleaned("um uh", "en_US").isEmpty)
  }

  @Test func snippetExpansionResolvesSentinelsBeforeEmptyOutputFloor() async throws {
    let vocab = SnippetVocabulary(
      snippets: [Snippet(trigger: "my email", expansion: "alex@example.com")],
      keyword: "backslash"
    )
    let cleanup = SpeechCleanup(
      cleanupSettings: { CleanupSettings(isOn: true, spokenPunctuation: true, casualMode: true) },
      snippets: { vocab },
      now: { .current() }
    )
    let transcript = await cleanup.clean(
      "Um backslash my email",
      locale: Locale(identifier: "en_US")
    )
    #expect(transcript.text == "alex@example.com")
    #expect(!transcript.text.contains("EWSNIP"))
  }

  @Test(arguments: [
    ("New line", "en_US"),
    ("new paragraph", "en_US"),
    ("Place nouvelle ligne", "fr_FR"),
  ])
  func standaloneSpokenLineBreaksRouteToNothingHeardInsteadOfPastingCommand(
    heard: String, language: String
  ) async {
    let cleanup = SpeechCleanup(
      cleanupSettings: { CleanupSettings(isOn: true, spokenPunctuation: true) }
    )
    let locale = Locale(identifier: language)
    let transcript = await cleanup.clean(heard, locale: locale)
    #expect(transcript.text.isEmpty)

    let microphone = FakeMicrophone()
    let session = DictationSession(
      microphone: microphone,
      speech: FakeSpeech(.success(heard)),
      cleanup: cleanup
    )
    var delivered: [String] = []
    session.deliver = { text, _ in
      delivered.append(text)
      return true
    }

    session.start(locale: locale)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)

    #expect(await eventually { session.phase == .failed(.nothingHeard) })
    #expect(delivered.isEmpty)
  }

  @Test func inlineSpokenLineBreaksKeepSurroundingWordsAcrossEnglishAndFrench() async {
    let cleanup = SpeechCleanup(
      cleanupSettings: { CleanupSettings(isOn: true, spokenPunctuation: true) }
    )
    #expect(
      await cleanup.clean("hello new line world", locale: Locale(identifier: "en_US")).text
        == "hello\nworld")
    #expect(
      await cleanup.clean(
        "Bonjour Place nouvelle ligne monde", locale: Locale(identifier: "fr_FR")
      ).text == "Bonjour\nMonde")
  }

  @Test(arguments: ["new line.", "new line, new paragraph"])
  func standalonePunctuatedSpokenLineBreaksDoNotLeakPunctuation(heard: String) async {
    let cleanup = SpeechCleanup(
      cleanupSettings: { CleanupSettings(isOn: true, spokenPunctuation: true) }
    )
    let locale = Locale(identifier: "en_US")
    let transcript = await cleanup.clean(heard, locale: locale)
    #expect(transcript.text.isEmpty)

    let microphone = FakeMicrophone()
    let session = DictationSession(
      microphone: microphone,
      speech: FakeSpeech(.success(heard)),
      cleanup: cleanup
    )
    var delivered: [String] = []
    session.deliver = { text, _ in
      delivered.append(text)
      return true
    }

    session.start(locale: locale)
    microphone.speak()
    session.finish(atOnce: true)
    microphone.send(.stopped)

    #expect(await eventually { session.phase == .failed(.nothingHeard) })
    #expect(delivered.isEmpty)
  }
}
