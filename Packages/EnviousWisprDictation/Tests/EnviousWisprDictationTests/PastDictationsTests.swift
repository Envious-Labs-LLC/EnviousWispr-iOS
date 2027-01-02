import EnviousWisprCore
import Foundation
import Synchronization
import Testing

@testable import EnviousWisprDictation

@MainActor private final class FakeReadyOnDevice: OnDevicePolishing {
  var isChosen: Bool
  var isReady: Bool
  nonisolated let answer: String?
  nonisolated let refusal: CloudPolishFallbackReason
  nonisolated private let asked = Mutex<[String]>([])
  nonisolated var askedTexts: [String] { asked.withLock { $0 } }

  init(
    isChosen: Bool = false, isReady: Bool = true, answer: String? = "Polished on iPhone.",
    refusal: CloudPolishFallbackReason = .modelUnavailable
  ) {
    self.isChosen = isChosen
    self.isReady = isReady
    self.answer = answer
    self.refusal = refusal
  }

  nonisolated func polish(_ text: String, locale: Locale) async -> CloudPolishResult {
    asked.withLock { $0.append(text) }
    guard let answer else {
      return CloudPolishResult(text: text, didPolish: false, fallbackReason: refusal)
    }
    return CloudPolishResult(text: answer, didPolish: true)
  }
}

private final class RecordingModelPolisher: TextPolishing {
  private let chosen: Mutex<CloudPolishModel?>
  private let calls = Mutex<[(text: String, model: CloudPolishModel)]>([])
  private let answer: @Sendable (String, CloudPolishModel) -> CloudPolishResult

  var chosenModel: CloudPolishModel? { chosen.withLock { $0 } }
  var recorded: [(text: String, model: CloudPolishModel)] { calls.withLock { $0 } }

  init(
    chosen: CloudPolishModel? = nil,
    answer: @escaping @Sendable (String, CloudPolishModel) -> CloudPolishResult
  ) {
    self.chosen = Mutex(chosen)
    self.answer = answer
  }

  func polish(
    _ text: String, with model: CloudPolishModel, locale: Locale
  ) async -> CloudPolishResult {
    calls.withLock { $0.append((text, model)) }
    return answer(text, model)
  }
}

@MainActor final class PastDictationsTests {
  let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  let polisher = FakePolisher()

  isolated deinit {
    lockFolders(false)
    try? FileManager.default.removeItem(at: folder)
  }

  var store: DictationStore { DictationStore(rootURL: folder, staleAfter: 0) }

  func past(
    _ answers: Result<String, SpeechFailure>..., ownWords: [CustomWordEntry] = []
  ) async -> PastDictations {
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech(answers),
      cleanup: SpeechCleanup { ownWords }, polisher: polisher)
    await past.refresh()
    return past
  }

  func dictated(_ heard: String, _ text: String) throws {
    let claim = try store.begin(owner: DictationOwner(kind: .keyboard), language: "en_US")
    try store.finishCapture(claim: claim)
    try store.finishDelivery(claim: claim, raw: heard, final: text)
  }

  func failed() throws {
    let claim = try store.begin(owner: DictationOwner(kind: .keyboard), language: "en_GB")
    try store.appendAudio(Data(count: 64_000), claim: claim)
    try store.finishCapture(claim: claim)
    try store.fail(reason: "transcriptionFailed", claim: claim)
  }

  /// Writes again and says yes to the new version. Returns what is wrong.
  func writeAndKeep(
    _ item: DictationHistoryItem, in past: PastDictations
  ) async -> PastDictations.Problem? {
    switch await past.writeAgain(item) {
    case .newVersion(let version): await past.keep(version)
    case .problem(let problem): problem
    case .same, nil: nil
    }
  }

  /// Locked folders stand in for an iPhone that is full.
  func lockFolders(_ isLocked: Bool) {
    let folders = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    for name in folders {
      try? FileManager.default.setAttributes(
        [.immutable: isLocked], ofItemAtPath: folder.appending(path: name).path)
    }
  }

  @Test func findsWordsWhateverTheirCapitalsAndAccents() async throws {
    try dictated("lunch at the cafe", "Lunch at the café.")
    try dictated("see you there", "See you there.")
    let past = await past()
    #expect(past.matching("").map(\.displayText) == ["See you there.", "Lunch at the café."])
    #expect(past.matching(" CAFE ").map(\.displayText) == ["Lunch at the café."])
    #expect(past.matching("dinner").isEmpty)
  }

  @Test func aFailedRecordingBecomesWordsWithoutBeingSent() async throws {
    try failed()
    let past = await past(.failure(.languageNotInstalled), .success("Um, we all met on tuesday."))
    let item = try #require(past.all?.first)
    #expect(item.displayText.isEmpty)
    #expect(await past.tryAgain(item) == .speech(.languageNotReady))
    #expect(past.all?.map(\.status) == [.failed])
    #expect(await past.tryAgain(item) == nil)
    #expect(past.all?.map(\.status) == [.delivered])
    #expect(past.all?.map(\.displayText) == ["We all met on tuesday."])
    #expect(past.all?.map(\.hasSavedAudio) == [false])
    #expect(polisher.texts.isEmpty)
    #expect(past.writing.isEmpty)
  }

  @Test func polishingAgainGivesUpWhenItIsStuck() async throws {
    try dictated("we all met tuesday", "We all met tuesday.")
    let stuck = StuckPolisher()
    let pause = ManualPause()
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup { [] }, polisher: stuck, pause: { try await pause($0) })
    await past.refresh()
    let item = try #require(past.all?.first)
    pause.elapse(DictationSession.Limits().polish)
    #expect(
      await past.writeAgain(item)
        == .problem(.polish(PolishProblem(provider: .claude, reason: .timedOut))))
    #expect(past.writing.isEmpty)
    #expect(past.all?.map(\.displayText) == ["We all met tuesday."])
    await stuck.letGo()
  }

  @Test func aFailedRecordingWithNoWordsIsNotDeletedUnasked() async throws {
    try failed()
    let past = await past(.success("Um."))
    let item = try #require(past.all?.first)
    #expect(await past.tryAgain(item) == .speech(.nothingHeard))
    #expect(past.all?.map(\.hasSavedAudio) == [true])
  }

  @Test func writingAgainUsesTheDictionaryOfToday() async throws {
    polisher.choose(nil)
    try dictated("um I use envious whisper daily", "I use envious whisper daily.")
    let past = await past(
      ownWords: [CustomWordEntry(word: "EnviousWispr", aliases: ["envious whisper"])])
    let item = try #require(past.all?.first)
    #expect(await writeAndKeep(item, in: past) == nil)
    #expect(past.all?.map(\.displayText) == ["I use EnviousWispr daily"])
    #expect(past.all?.map(\.status) == [.delivered])
  }

  @Test func writingAgainWithCleanupOffGivesWhatWasHeard() async throws {
    polisher.choose(nil)
    try dictated("um we all met tuesday", "We all met Tuesday.")
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup(isOn: { false }), polisher: polisher)
    await past.refresh()
    let item = try #require(past.all?.first)
    #expect(await writeAndKeep(item, in: past) == nil)
    #expect(past.all?.map(\.displayText) == ["um we all met tuesday"])
  }

  /// The switch never changes which dictations are sent.
  @Test(
    arguments: [true, false], ["Um, call me tomorrow.", "It costs twenty five dollars."])
  func writingAgainSendsNothingThatIsTooShort(isCleanupOn: Bool, heard: String) async throws {
    try dictated(heard, heard)
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup(isOn: { isCleanupOn }), polisher: polisher)
    await past.refresh()
    let item = try #require(past.all?.first)
    _ = await past.writeAgain(item)
    #expect(polisher.texts.isEmpty)
  }

  @Test func writingAgainPolishesWhatWasHeard() async throws {
    try dictated("um we all met tuesday", "We all met.")
    let past = await past()
    let item = try #require(past.all?.first)
    polisher.succeed("We met on Tuesday.")
    #expect(await writeAndKeep(item, in: past) == nil)
    #expect(past.all?.map(\.displayText) == ["We met on Tuesday."])
    #expect(polisher.texts == ["we all met tuesday"])
  }

  @Test func nothingIsReplacedBeforeTheYes() async throws {
    try dictated("um we all met tuesday", "We all met.")
    let past = await past()
    let item = try #require(past.all?.first)
    let before = try store.record(id: item.id)
    polisher.succeed("We met on Tuesday.")
    let version = PastDictations.NewVersion(
      id: item.id, current: "We all met.", new: "We met on Tuesday.")
    #expect(await past.writeAgain(item) == .newVersion(version))
    #expect(try store.record(id: item.id) == before)
    #expect(past.all?.map(\.displayText) == ["We all met."])
    #expect(past.writing.isEmpty)
    #expect(await past.keep(version) == nil)
    #expect(past.all?.map(\.displayText) == ["We met on Tuesday."])
  }

  @Test func aYesToWordsThatChangedSinceReplacesNothing() async throws {
    try dictated("um we all met tuesday", "We all met.")
    let past = await past()
    let item = try #require(past.all?.first)
    polisher.succeed("We met on Tuesday.")
    guard case .newVersion(let older) = await past.writeAgain(item) else {
      Issue.record("no new version")
      return
    }
    polisher.succeed("We met.", time: 1)
    #expect(await writeAndKeep(item, in: past) == nil)
    #expect(await past.keep(older) == .changed)
    #expect(past.all?.map(\.displayText) == ["We met."])
  }

  @Test func aNewVersionThatCouldNotBeSavedCanBeKeptLater() async throws {
    try dictated("um we all met tuesday", "We all met.")
    let past = await past()
    let item = try #require(past.all?.first)
    polisher.succeed("We met on Tuesday.")
    guard case .newVersion(let version) = await past.writeAgain(item) else {
      Issue.record("no new version")
      return
    }
    lockFolders(true)
    #expect(await past.keep(version) == .notSaved)
    #expect(past.all?.map(\.displayText) == ["We all met."])
    lockFolders(false)
    #expect(await past.keep(version) == nil)
    #expect(past.all?.map(\.displayText) == ["We met on Tuesday."])
  }

  @Test(arguments: [CloudPolishFallbackReason.timedOut, .outputRejected])
  func whenPolishFailsTheWordsStayAsTheyWere(reason: CloudPolishFallbackReason) async throws {
    try dictated("um we all met tuesday", "We met on Tuesday.")
    let past = await past()
    let item = try #require(past.all?.first)
    polisher.fail(reason)
    let problem = PolishProblem(provider: .claude, reason: reason)
    #expect(await past.writeAgain(item) == .problem(.polish(problem)))
    #expect(past.all?.map(\.displayText) == ["We met on Tuesday."])
  }

  @Test func deletedOnesAreGone() async throws {
    for text in ["One.", "Two.", "Three."] { try dictated(text, text) }
    let past = await past()
    let two = try #require(past.matching("two").first)
    #expect(await past.delete([two.id]))
    #expect(past.all?.map(\.displayText) == ["Three.", "One."])
    #expect(await self.past().all?.count == 2)
  }

  /// The widget looks at the files each time these have been read.
  @Test func theFileOfADeletedOneIsGoneWhenTheyHaveBeenReadAgain() async throws {
    try dictated("One.", "One.")
    let past = await past()
    let one = try #require(past.all?.first)
    let before = past.timesRead
    let store = store
    let looks = Task { @MainActor in
      for await times in Observations({ past.timesRead }) where times > before {
        return try store.record(id: one.id) == nil
      }
      return false
    }
    #expect(await past.delete([one.id]))
    #expect(try await looks.value)
  }

  @Test func wordsThatWaitInTheKeyboardAreLeftToIt() async throws {
    let claim = try store.begin(owner: DictationOwner(kind: .keyboard), language: "en_US")
    try store.finishCapture(claim: claim)
    try store.saveText(raw: "um we all met tuesday", final: "We all met tuesday.", claim: claim)
    let before = try store.record(id: claim.recordID)
    let past = await past()
    let item = try #require(past.all?.first)
    #expect(!item.canBeWrittenAgain)
    #expect(await past.writeAgain(item) == nil)
    #expect(try store.record(id: claim.recordID) == before)
    #expect(polisher.texts.isEmpty)
  }

  @Test func aFullIPhoneIsToldAndLosesNothing() async throws {
    polisher.choose(nil)
    try dictated("um we all met tuesday", "We met.")
    try failed()
    let past = await past(.success("Never asked for."))
    let before = past.all
    let recording = try #require(before?.first)
    let words = try #require(before?.last)
    lockFolders(true)
    #expect(await past.tryAgain(recording) == .notSaved)
    #expect(await writeAndKeep(words, in: past) == .notSaved)
    #expect(await !past.delete([recording.id, words.id]))
    #expect(past.all == before)
  }

  @Test func writingAgainWithOffOverrideSkipsPolishWithoutChangingSettings() async throws {
    try dictated("um we all met tuesday", "We met on Tuesday.")
    let onDevice = FakeReadyOnDevice(isChosen: true, isReady: true)
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup { [] }, polisher: polisher, onDevice: onDevice)
    await past.refresh()
    let item = try #require(past.all?.first)

    let rewrite = await past.writeAgain(item, using: .off)
    #expect(
      rewrite
        == .newVersion(
          PastDictations.NewVersion(
            id: item.id, current: "We met on Tuesday.", new: "we all met tuesday")))
    #expect(polisher.texts.isEmpty)
    #expect(onDevice.askedTexts.isEmpty)
    #expect(onDevice.isChosen)
    #expect(polisher.chosenModel?.provider == .claude)
  }

  @Test func writingAgainWithOffOverrideForcesCleanupEvenWhenGlobalCleanupIsOff() async throws {
    try dictated("um we all met tuesday", "um we all met tuesday")
    let onDevice = FakeReadyOnDevice(isChosen: true, isReady: true)
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup(isOn: { false }), polisher: polisher, onDevice: onDevice)
    await past.refresh()
    let item = try #require(past.all?.first)

    let rewrite = await past.writeAgain(item, using: .off)
    #expect(
      rewrite
        == .newVersion(
          PastDictations.NewVersion(
            id: item.id, current: "um we all met tuesday", new: "we all met tuesday")))
    #expect(polisher.texts.isEmpty)
    #expect(onDevice.askedTexts.isEmpty)
  }

  @Test func writingAgainWithExplicitAIChoiceFailsOnShortAndSnippetOnlyDictations() async throws {
    let snippet = Snippet(trigger: "my email", expansion: "alex.rivera@example.com")
    let vocabulary = SnippetVocabulary(snippets: [snippet])
    let geminiModel = try #require(CloudPolishModel.choices(for: .gemini).first)
    let onDevice = FakeReadyOnDevice(isChosen: false, isReady: true)

    try dictated("Call me tomorrow.", "Call me tomorrow.")
    try dictated("Backslash my email.", "alex.rivera@example.com")

    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup(snippets: { vocabulary }), polisher: polisher, onDevice: onDevice)
    await past.refresh()
    let shortItem = try #require(past.all?.first { $0.record.rawText == "Call me tomorrow." })
    let snippetOnlyItem = try #require(
      past.all?.first { $0.record.rawText == "Backslash my email." })

    #expect(await past.writeAgain(shortItem, using: .onDevice) == .problem(.notEligibleForPolish))
    #expect(
      await past.writeAgain(shortItem, using: .cloud(geminiModel))
        == .problem(.notEligibleForPolish))
    #expect(await past.writeAgain(shortItem, using: .current) == .same)
    #expect(await past.writeAgain(shortItem, using: .off) == .same)

    #expect(
      await past.writeAgain(snippetOnlyItem, using: .onDevice) == .problem(.notEligibleForPolish))
    #expect(
      await past.writeAgain(snippetOnlyItem, using: .cloud(geminiModel))
        == .problem(.notEligibleForPolish))
    #expect(await past.writeAgain(snippetOnlyItem, using: .current) == .same)
    #expect(await past.writeAgain(snippetOnlyItem, using: .off) == .same)

    #expect(onDevice.askedTexts.isEmpty)
    #expect(polisher.texts.isEmpty)
  }

  @Test func writingAgainWithOnDeviceOverrideUsesReadyModelEvenWhenNotChosen() async throws {
    try dictated("um we all met tuesday", "We all met tuesday.")
    let onDevice = FakeReadyOnDevice(
      isChosen: false, isReady: true, answer: "Polished on this iPhone.")
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup { [] }, polisher: polisher, onDevice: onDevice)
    await past.refresh()
    let item = try #require(past.all?.first)

    let rewrite = await past.writeAgain(item, using: .onDevice)
    #expect(
      rewrite
        == .newVersion(
          PastDictations.NewVersion(
            id: item.id, current: "We all met tuesday.", new: "Polished on this iPhone.")))
    #expect(onDevice.askedTexts == ["we all met tuesday"])
    #expect(polisher.texts.isEmpty)
    #expect(!onDevice.isChosen)
  }

  @Test func writingAgainWithOnDeviceOverrideFailsClosedWhenNotReady() async throws {
    try dictated("um we all met tuesday", "We all met tuesday.")
    let unready = FakeReadyOnDevice(isChosen: false, isReady: false)
    let withUnready = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup { [] }, polisher: polisher, onDevice: unready)
    await withUnready.refresh()
    let item = try #require(withUnready.all?.first)

    #expect(
      await withUnready.writeAgain(item, using: .onDevice)
        == .problem(.polish(PolishProblem(source: .thisIPhone, reason: .modelUnavailable))))
    #expect(unready.askedTexts.isEmpty)
    #expect(polisher.texts.isEmpty)

    let withoutOnDevice = await past()
    let item2 = try #require(withoutOnDevice.all?.first)
    #expect(
      await withoutOnDevice.writeAgain(item2, using: .onDevice)
        == .problem(.polish(PolishProblem(source: .thisIPhone, reason: .modelUnavailable))))
    #expect(polisher.texts.isEmpty)
  }

  @Test func writingAgainWithCloudOverrideDoesNotMutateSettings() async throws {
    let suiteName = "past-override-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let openAIModel = try #require(CloudPolishModel.choices(for: .openAI).first)
    let geminiModel = try #require(CloudPolishModel.choices(for: .gemini).first)
    let settings = PolishSettings(defaults: defaults)
    settings.provider = .openAI
    settings.choose(openAIModel, for: .openAI)
    settings.allow(true, for: .openAI)

    try dictated("um we all met tuesday", "We all met tuesday.")
    let recordingPolisher = RecordingModelPolisher(chosen: openAIModel) { text, model in
      CloudPolishResult(text: "\(model.id): \(text)", didPolish: true)
    }
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup { [] }, polisher: recordingPolisher)
    await past.refresh()
    let item = try #require(past.all?.first)

    let rewrite = await past.writeAgain(item, using: .cloud(geminiModel))
    #expect(
      rewrite
        == .newVersion(
          PastDictations.NewVersion(
            id: item.id, current: "We all met tuesday.",
            new: "\(geminiModel.id): we all met tuesday")))
    #expect(recordingPolisher.recorded.count == 1)
    #expect(recordingPolisher.recorded.first?.model == geminiModel)
    #expect(settings.provider == .openAI)
    #expect(settings.chosenModel == openAIModel)
  }

  @Test func writingAgainWithCloudOverrideObeysConsentInAIPolish() async throws {
    try dictated("um we all met tuesday", "We all met tuesday.")
    let openAIModel = try #require(CloudPolishModel.choices(for: .openAI).first)
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup { [] }, polisher: AIPolish(appGroup: "polish-\(UUID().uuidString)"))
    await past.refresh()
    let item = try #require(past.all?.first)

    #expect(
      await past.writeAgain(item, using: .cloud(openAIModel))
        == .problem(.polish(PolishProblem(provider: .openAI, reason: .cancelled))))
  }

  @Test func writingAgainOverridesPreserveSnippets() async throws {
    let snippet = Snippet(trigger: "my email", expansion: "alex.rivera@example.com")
    let vocabulary = SnippetVocabulary(snippets: [snippet])
    let geminiModel = try #require(CloudPolishModel.choices(for: .gemini).first)
    let recordingPolisher = RecordingModelPolisher { masked, _ in
      CloudPolishResult(
        text: masked.replacingOccurrences(of: "Send this to", with: "Please send this to"),
        didPolish: true)
    }
    try dictated("Um, send this to backslash my email tomorrow.", "Old text")
    let past = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup(snippets: { vocabulary }), polisher: recordingPolisher)
    await past.refresh()
    let item = try #require(past.all?.first)

    let offRewrite = await past.writeAgain(item, using: .off)
    #expect(
      offRewrite
        == .newVersion(
          PastDictations.NewVersion(
            id: item.id, current: "Old text",
            new: "Send this to alex.rivera@example.com tomorrow.",
            snippets: SnippetPresence(any: true, atStart: false, atEnd: false))))
    #expect(recordingPolisher.recorded.isEmpty)

    let cloudRewrite = await past.writeAgain(item, using: .cloud(geminiModel))
    #expect(
      cloudRewrite
        == .newVersion(
          PastDictations.NewVersion(
            id: item.id, current: "Old text",
            new: "Please send this to alex.rivera@example.com tomorrow.",
            snippets: SnippetPresence(any: true, atStart: false, atEnd: false))))
    let sent = try #require(recordingPolisher.recorded.first?.text)
    #expect(sent.contains("EWSNIP"))
    #expect(!sent.contains("alex.rivera@example.com"))
  }

  @Test func refreshEnforcesRetentionExpiryAcrossRepeatedCallsInSameInstance() async throws {
    let settingsStore = AudioRetentionSettingsStore(rootURL: folder)
    try settingsStore.write(AudioRetentionSettings(retention: .sevenDays))
    let clock = Mutex(Date(timeIntervalSince1970: 1_700_000_000))
    let dynamicStore = DictationStore(
      rootURL: folder.appending(path: "Dictations"),
      staleAfter: 0,
      retentionIntervalProvider: { settingsStore.retentionInterval },
      now: { clock.withLock { $0 } }
    )
    let claim = try dynamicStore.begin(owner: DictationOwner(kind: .keyboard), language: "en_GB")
    try dynamicStore.appendAudio(Data(count: 64_000), claim: claim)
    try dynamicStore.finishCapture(claim: claim)
    try dynamicStore.fail(reason: "transcriptionFailed", claim: claim)

    let past = PastDictations(
      history: DictationHistory(store: dynamicStore), speech: FakeSpeech([]),
      cleanup: SpeechCleanup { [] }, polisher: polisher)

    // First refresh: 7-day retention keeps the recording and computes 7-day expiry.
    await past.refresh()
    let initial = try #require(past.all?.first)
    #expect(initial.id == claim.recordID)
    #expect(initial.audioExpiresAt == initial.record.updatedAt.addingTimeInterval(7 * 86_400))

    // Advance 2 days: still kept under 7 days on second refresh, then purged once switched to 1 day.
    clock.withLock { $0 = $0.addingTimeInterval(2 * 86_400) }
    await past.refresh()
    #expect(past.all?.map(\.id) == [claim.recordID])

    try settingsStore.write(AudioRetentionSettings(retention: .oneDay))
    await past.refresh()
    #expect(past.all?.isEmpty == true)
    #expect(try dynamicStore.record(id: claim.recordID) == nil)
  }

  @Test func writingAgainRejectsBlankPolishAndKeepsExistingHistoryText() async throws {
    try dictated("um we all met tuesday", "Older text.")
    let past = await past()
    let item = try #require(past.all?.first)
    polisher.succeed("   \n")
    #expect(
      await past.writeAgain(item)
        == .problem(.polish(PolishProblem(provider: .claude, reason: .outputRejected))))
    #expect(past.all?.map(\.displayText) == ["Older text."])

    let blankOnDevice = FakeReadyOnDevice(isChosen: false, isReady: true, answer: "   \n")
    let onDevicePast = PastDictations(
      history: DictationHistory(store: store), speech: FakeSpeech([]),
      cleanup: SpeechCleanup { [] }, polisher: polisher, onDevice: blankOnDevice)
    await onDevicePast.refresh()
    let onDeviceItem = try #require(onDevicePast.all?.first)
    #expect(await onDevicePast.writeAgain(onDeviceItem, using: .onDevice) == .same)
    #expect(onDevicePast.all?.map(\.displayText) == ["Older text."])
  }
}
