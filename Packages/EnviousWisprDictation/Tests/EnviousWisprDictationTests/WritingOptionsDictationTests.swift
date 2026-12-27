import EnviousWisprCore
import Foundation
import Testing

@testable import EnviousWisprDictation

@MainActor final class WritingOptionsDictationTests {
  let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

  isolated deinit { try? FileManager.default.removeItem(at: folder) }

  private var store: DictationStore { DictationStore(rootURL: folder, staleAfter: 0) }

  @Test("App path and Keyboard path produce byte-for-byte identical output across all PR A options")
  func appAndKeyboardParity() async {
    let settings = CleanupSettings(
      isOn: true, spokenEmoji: true, spokenPunctuation: true, casualMode: true)
    let cleanup = SpeechCleanup(
      ownWords: { [CustomWordEntry(word: "EnviousWispr", aliases: ["envious whisper"])] },
      settings: { settings },
      snippets: {
        SnippetVocabulary(snippets: [
          Snippet(trigger: "my sig", expansion: "Best,\nAlex."),
          Snippet(trigger: "my code", expansion: "XJ-42"),
        ])
      }
    )

    let cases:
      [(locale: String, heard: String, eg1Answer: String?, expected: String, mark: Character?)] = [
        // Casual strips normal trailing period, records "."
        ("en_US", "We use envious whisper every day.", nil, "We use EnviousWispr every day", "."),
        // Spoken period keeps "." even in Casual mode; leftOffMark is nil
        ("en_US", "hello comma envious whisper period", nil, "hello, EnviousWispr.", nil),
        // Non-English start-word spoken punctuation ("Diktiere Punkt" kept)
        ("de_DE", "Hallo Diktiere Punkt", nil, "Hallo.", nil),
        // Spoken emoji pre-polish + EG-1 drops emoji -> EmojiRestorer puts it back + Casual strips "."
        (
          "en_US",
          "Great job thumbs up emoji see you tomorrow.",
          "Great job! See you tomorrow.",
          "Great job! 👍 See you tomorrow",
          "."
        ),
        // Sentence-ending snippet keeps its own period even in Casual mode; leftOffMark is nil
        ("en_US", "Hello there backslash my sig.", nil, "Hello there Best,\nAlex.", nil),
        // Non-sentence-ending snippet strips following period in Casual mode; leftOffMark is "."
        ("en_US", "Use code backslash my code.", nil, "Use code XJ-42", "."),
      ]

    for (localeID, heard, eg1Answer, expected, expectedMark) in cases {
      let appMic = FakeMicrophone()
      let kbMic = FakeMicrophone()
      let appEG1: FakeOnDevice? = eg1Answer.map { FakeOnDevice(answer: $0) }
      let kbEG1: FakeOnDevice? = eg1Answer.map { FakeOnDevice(answer: $0) }
      let appJournal = DictationJournal(store: store, owner: .app)
      let kbJournal = DictationJournal(store: store, owner: .keyboard)

      let appSession = DictationSession(
        microphone: appMic, speech: FakeSpeech(.success(heard)), cleanup: cleanup,
        onDevice: appEG1, journal: appJournal)
      let kbSession = DictationSession(
        microphone: kbMic, speech: FakeSpeech(.success(heard)), cleanup: cleanup,
        onDevice: kbEG1, journal: kbJournal)

      var appDelivered: (String, SnippetPresence, CasualDelivery?)?
      var kbDelivered: (String, SnippetPresence, CasualDelivery?)?
      appSession.deliver = { text, snippets, casual in
        appDelivered = (text, snippets, casual)
        return true
      }
      kbSession.deliver = { text, snippets, casual in
        kbDelivered = (text, snippets, casual)
        return true
      }

      let locale = Locale(identifier: localeID)
      appSession.start(locale: locale)
      appMic.speak()
      appSession.finish()
      appMic.send(.stopped)

      kbSession.start(locale: locale)
      kbMic.speak()
      kbSession.finish()
      kbMic.send(.stopped)

      #expect(await eventually { appSession.phase == .idle && kbSession.phase == .idle })
      #expect(appDelivered?.0 == expected)
      #expect(kbDelivered?.0 == expected)
      #expect(appDelivered?.1 == kbDelivered?.1)
      #expect(appDelivered?.2 == CasualDelivery(leftOffMark: expectedMark))
      #expect(kbDelivered?.2 == CasualDelivery(leftOffMark: expectedMark))
    }
  }

  @Test(
    "EmojiRestorer survives both EG-1 and Cloud polish and omits retracted SpokenTakeBack emoji")
  func emojiSurvivesEG1AndCloudWithTakeBackGuard() async {
    let settings = CleanupSettings(
      isOn: true, spokenEmoji: true, spokenPunctuation: false, casualMode: true)
    let cleanup = SpeechCleanup(settings: { settings })

    // 1. Cloud polish drops emoji from spoken-emoji dictation -> EmojiRestorer restores it + Casual strips period.
    let cloudPolisher = FakePolisher(.claude)
    let cloudMic = FakeMicrophone()
    let cloudSession = DictationSession(
      microphone: cloudMic,
      speech: FakeSpeech(.success("Um, thanks thumbs up emoji, see you soon.")),
      cleanup: cleanup,
      polisher: cloudPolisher,
      journal: DictationJournal(store: store, owner: .keyboard)
    )
    var cloudOut: (String, CasualDelivery?)?
    cloudSession.deliver = { text, _, casual in
      cloudOut = (text, casual)
      return true
    }
    cloudSession.start(locale: Locale(identifier: "en_US"))
    cloudMic.speak()
    cloudSession.finish()
    cloudMic.send(.stopped)
    #expect(await eventually { cloudSession.phase == .polishing })
    #expect(await eventually { cloudPolisher.texts == ["Thanks 👍, see you soon."] })
    cloudPolisher.succeed("Thanks, see you soon.")
    #expect(await eventually { cloudSession.phase == .idle })
    #expect(cloudOut?.0 == "Thanks 👍, see you soon")
    #expect(cloudOut?.1 == CasualDelivery(leftOffMark: "."))

    // 2. SpokenTakeBack retracts emoji before "never mind" -> retracted emoji is NOT restored by EG-1 path.
    let eg1 = FakeOnDevice(answer: "Great news! Let's get today.")
    let eg1Mic = FakeMicrophone()
    let eg1Session = DictationSession(
      microphone: eg1Mic,
      speech: FakeSpeech(
        .success(
          "Great news partying face emoji! Let's get pizza emoji, never mind let's get taco emoji today."
        )),
      cleanup: cleanup,
      onDevice: eg1,
      journal: DictationJournal(store: store, owner: .keyboard)
    )
    var eg1Out: String?
    eg1Session.deliver = { text, _, _ in
      eg1Out = text
      return true
    }
    eg1Session.start(locale: Locale(identifier: "en_US"))
    eg1Mic.speak()
    eg1Session.finish()
    eg1Mic.send(.stopped)
    #expect(await eventually { eg1Session.phase == .idle })
    #expect(eg1Out?.contains("🥳") == true)
    #expect(eg1Out?.contains("🌮") == true)
    #expect(eg1Out?.contains("🍕") == false)
  }

  @Test(
    "PastDictations.writeAgain honors live spoken punctuation, spoken emoji + restorer, and Casual mode"
  )
  func pastDictationsWriteAgainParity() async throws {
    let settings = CleanupSettings(
      isOn: true, spokenEmoji: true, spokenPunctuation: true, casualMode: true)
    let claim = try store.begin(owner: DictationOwner(kind: .keyboard), language: "en_US")
    try store.finishCapture(claim: claim)
    let raw = "Hello comma thanks thumbs up emoji see you Friday period"
    try store.finishDelivery(claim: claim, raw: raw, final: raw)

    // With EG-1 dropping emoji and adding a period -> EmojiRestorer restores 👍, Casual strips "." (because final "." wasn't from "period" since "you Friday." vs spoken period; wait: "see you Friday period" ends with spoken period, so "." stays!).
    let polisher = FakePolisher(nil)
    let eg1 = FakeOnDevice(answer: "Hello, thanks, see you Friday.")
    let pastEG1 = PastDictations(
      history: DictationHistory(store: store),
      speech: FakeSpeech([]),
      cleanup: SpeechCleanup(settings: { settings }),
      polisher: polisher,
      onDevice: eg1
    )
    await pastEG1.refresh()
    let item = try #require(pastEG1.all?.first)
    let rewriteEG1 = await pastEG1.writeAgain(item)
    guard case .newVersion(let versionEG1) = rewriteEG1 else {
      Issue.record(
        "Expected newVersion from EG-1 writeAgain, got \(String(describing: rewriteEG1))")
      return
    }
    #expect(versionEG1.new.contains("👍"))
    #expect(versionEG1.new.hasSuffix("."), "spoken period stays even when Casual mode is on")

    // With normal trailing sentence + Cloud polish dropping emoji -> EmojiRestorer restores 👍 and Casual strips period.
    let claim2 = try store.begin(owner: DictationOwner(kind: .keyboard), language: "en_US")
    try store.finishCapture(claim: claim2)
    let raw2 = "Great news thumbs up emoji see you Friday."
    try store.finishDelivery(claim: claim2, raw: raw2, final: raw2)

    let cloudPolisher = FakePolisher(.claude)
    let pastCloud = PastDictations(
      history: DictationHistory(store: store),
      speech: FakeSpeech([]),
      cleanup: SpeechCleanup(settings: { settings }),
      polisher: cloudPolisher
    )
    await pastCloud.refresh()
    let item2 = try #require(pastCloud.all?.first(where: { $0.id == claim2.recordID }))
    let task = Task { await pastCloud.writeAgain(item2) }
    cloudPolisher.succeed("Great news, see you on Friday.")
    let rewriteCloud = await task.value
    guard case .newVersion(let versionCloud) = rewriteCloud else {
      Issue.record("Expected newVersion from Cloud writeAgain")
      return
    }
    #expect(versionCloud.new.contains("👍"))
    #expect(versionCloud.new.hasSuffix("Friday"))
    #expect(!versionCloud.new.hasSuffix("."))
  }

  @Test("PendingFullStop joins consecutive Casual dictations and respects safety guards")
  func pendingFullStopJoinAndGuards() {
    let field = UUID()
    let otherField = UUID()

    // Dictation 1: "See you soon." -> Casual stripped "." leaving "See you soon".
    let pending = PendingFullStop(
      mark: ".", field: field, before: "", words: "See you soon", after: "", separator: false)
    #expect(pending != nil)

    let unchangedReading = TakeBack.Reading(
      field: field, before: "See you soon", after: "", hasSelection: false)
    #expect(
      pending?.joinMark(
        for: "Bring the keys", in: unchangedReading, snippets: .none, casualModeOn: true) == ".")

    // Guarded off when Casual turned off, leading punctuation, snippet at start, selection, moved cursor, trailing space, or other field.
    #expect(
      pending?.joinMark(
        for: "Bring the keys", in: unchangedReading, snippets: .none, casualModeOn: false) == nil)
    #expect(
      pending?.joinMark(
        for: ", and the keys", in: unchangedReading, snippets: .none, casualModeOn: true) == nil)
    #expect(
      pending?.joinMark(
        for: "alex@example.com",
        in: unchangedReading,
        snippets: SnippetPresence(any: true, atStart: true, atEnd: false),
        casualModeOn: true
      ) == nil)
    #expect(
      pending?.joinMark(
        for: "Bring the keys",
        in: TakeBack.Reading(
          field: otherField, before: "See you soon", after: "", hasSelection: false),
        snippets: .none,
        casualModeOn: true
      ) == nil)
    #expect(
      pending?.joinMark(
        for: "Bring the keys",
        in: TakeBack.Reading(field: field, before: "See you soon ", after: "", hasSelection: false),
        snippets: .none,
        casualModeOn: true
      ) == nil)
    #expect(
      pending?.joinMark(
        for: "Bring the keys",
        in: TakeBack.Reading(field: field, before: "See you soon", after: "!", hasSelection: false),
        snippets: .none,
        casualModeOn: true
      ) == nil)
    #expect(
      pending?.joinMark(
        for: "Bring the keys",
        in: TakeBack.Reading(field: field, before: "See you", after: "", hasSelection: true),
        snippets: .none,
        casualModeOn: true
      ) == nil)

    // Joined words preserve capital in CursorJoint and undo cleanly in a single TakeBack tap.
    let joinedFirst = CursorJoint.text(
      "Bring the keys", before: "See you soon.", after: "", spellings: [], language: "en")
    let inserted = "." + InsertionSpacing.text(joinedFirst, after: "See you soon.")
    #expect(inserted == ". Bring the keys")

    var undoJob = TakeBack(
      words: inserted, separator: false, before: "See you soon", after: "", field: field)
    let afterReading = TakeBack.Reading(
      field: field, before: "See you soon. Bring the keys", after: "", hasSelection: false)
    #expect(undoJob?.isShown(in: afterReading) == true)
    #expect(undoJob?.take(afterReading) == inserted.count)
    #expect(undoJob?.isDone == true)

    // CJK "。" joins without inserting an extra space.
    let cjkPending = PendingFullStop(
      mark: "。", field: field, before: "", words: "また明日", after: "", separator: false)
    let cjkReading = TakeBack.Reading(
      field: field, before: "また明日", after: "", hasSelection: false)
    let cjkMark = cjkPending?.joinMark(
      for: "よろしくお願いします", in: cjkReading, snippets: .none, casualModeOn: true)
    #expect(cjkMark == "。")
    #expect(
      cjkMark.map { String($0) + InsertionSpacing.text("よろしくお願いします", after: "また明日\($0)") }
        == "。よろしくお願いします")

    // Devanagari "।" joins with a space.
    let devPending = PendingFullStop(
      mark: "।", field: field, before: "", words: "नमस्ते", after: "", separator: false)
    let devReading = TakeBack.Reading(
      field: field, before: "नमस्ते", after: "", hasSelection: false)
    let devMark = devPending?.joinMark(
      for: "धन्यवाद", in: devReading, snippets: .none, casualModeOn: true)
    #expect(devMark == "।")
    #expect(
      devMark.map { String($0) + InsertionSpacing.text("धन्यवाद", after: "नमस्ते\($0)") }
        == "। धन्यवाद")
  }
}
