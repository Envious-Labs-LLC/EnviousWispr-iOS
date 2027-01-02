import EnviousWisprCore
import Foundation
import Synchronization
import Testing

@testable import EnviousWisprDictation

/// Answers when the test says so.
final class FakePolisher: TextPolishing {
  /// Given the words it was asked about, so that a test can answer before it is asked.
  private typealias Answer = @Sendable (String) -> CloudPolishResult
  private let chosen: Mutex<CloudPolishModel?>
  private let asked = Mutex<[String]>([])
  /// One for each time it is asked: a cancelled wait ends its stream for good.
  private let answers = (0..<2).map { _ in AsyncStream.makeStream(of: Answer.self) }
  var texts: [String] { asked.withLock { $0 } }
  var chosenModel: CloudPolishModel? { chosen.withLock { $0 } }

  init(_ provider: CloudPolishProvider? = .claude) {
    chosen = Mutex(provider.flatMap { CloudPolishModel.choices(for: $0).first })
  }

  func choose(_ model: CloudPolishModel?) { chosen.withLock { $0 = model } }

  func polish(
    _ text: String, with model: CloudPolishModel, locale: Locale
  ) async -> CloudPolishResult {
    let time = asked.withLock {
      $0.append(text)
      return $0.count - 1
    }
    for await answer in answers[time].stream { return answer(text) }
    return CloudPolishResult(text: text, didPolish: false, fallbackReason: .cancelled)
  }

  func succeed(_ text: String, time: Int = 0) {
    answers[time].continuation.yield { _ in CloudPolishResult(text: text, didPolish: true) }
  }

  /// Hands back the words it was asked about, whenever that is.
  func fail(_ reason: CloudPolishFallbackReason) {
    answers[0].continuation.yield {
      CloudPolishResult(text: $0, didPolish: false, fallbackReason: reason)
    }
  }
}

/// Never answers by itself and does not stop when told to, like a Keychain that is stuck.
final class StuckPolisher: TextPolishing {
  let chosenModel = CloudPolishModel.choices(for: .claude).first
  private let (questions, question) = AsyncStream.makeStream(
    of: CheckedContinuation<Void, Never>.self)

  func polish(
    _ text: String, with model: CloudPolishModel, locale: Locale
  ) async -> CloudPolishResult {
    await withCheckedContinuation { _ = question.yield($0) }
    return CloudPolishResult(text: "Too late.", didPolish: true)
  }

  /// Answers after all, once it was asked.
  func letGo() async { for await waiting in questions { return waiting.resume() } }
}

@MainActor final class PolishedDictationTests {
  let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  let microphone = FakeMicrophone()
  let polisher = FakePolisher()
  var typed: [String] = []
  var hasField = true
  lazy var journal = DictationJournal(store: store, owner: .keyboard)
  lazy var session = session(polisher)

  var store: DictationStore { DictationStore(rootURL: folder, staleAfter: 0) }
  /// Everything saved, in the order it was said.
  var saved: [DictationHistoryItem] {
    get throws { try DictationHistory(store: store).items().reversed() }
  }

  isolated deinit { try? FileManager.default.removeItem(at: folder) }

  func session(
    _ polisher: any TextPolishing,
    // test-fixture-timer: the pause the app itself makes
    pause: @escaping DictationSession.Pause = { try await Task.sleep(for: $0) }
  ) -> DictationSession {
    let session = DictationSession(
      microphone: microphone,
      speech: FakeSpeech(.success("We all met tuesday."), .success("Again and again and again.")),
      polisher: polisher, journal: journal, pause: pause)
    session.deliver = { [weak self] text, _ in
      guard let self, hasField else { return false }
      typed.append(text)
      return true
    }
    return session
  }

  func dictate() {
    session.start(locale: Locale(identifier: "en_US"))
    microphone.speak()
    session.finish()
    microphone.send(.stopped)
  }

  /// Cleanup off changes what polish gets, not which dictations are sent to it.
  @Test(arguments: [
    // Three words once cleanup has had them, whether or not it may.
    ("Um, call me tomorrow.", [String]()),
    ("It costs twenty five dollars.", [String]()),
    ("Um, please call me tomorrow.", ["Um, please call me tomorrow."]),
  ])
  func withCleanupOffOnlyLongEnoughWordsAreSent(heard: String, sent: [String]) async {
    session = DictationSession(
      microphone: microphone, speech: FakeSpeech(.success(heard)),
      cleanup: SpeechCleanup(isOn: { false }), polisher: polisher, journal: journal)
    session.deliver = { [weak self] text, _ in
      self?.typed.append(text)
      return true
    }
    dictate()
    if !sent.isEmpty {
      #expect(await eventually { self.session.phase == .polishing })
      polisher.succeed("Please call me tomorrow.")
    }
    #expect(await eventually { self.session.phase == .idle })
    #expect(polisher.texts == sent)
    #expect(typed == [sent.isEmpty ? heard : "Please call me tomorrow."])
  }

  @Test func polishedWordsAreTyped() async throws {
    dictate()
    #expect(await eventually { self.session.phase == .polishing })
    #expect(typed.isEmpty)
    polisher.succeed("We met on Tuesday.")
    #expect(await eventually { self.session.phase == .idle })
    #expect(polisher.texts == ["We all met tuesday."])
    #expect(typed == ["We met on Tuesday."])
    #expect(session.polishProblem == nil)
    await journal.settled()
    #expect(try saved.map(\.record.rawText) == ["We all met tuesday."])
    #expect(try saved.map(\.displayText) == ["We met on Tuesday."])
  }

  @Test func theWordsAreTypedWhenPolishIsStuck() async throws {
    let stuck = StuckPolisher()
    let pause = ManualPause()
    session = session(stuck, pause: { try await pause($0) })
    dictate()
    #expect(await eventually { self.session.phase == .polishing })
    #expect(typed.isEmpty)
    pause.elapse(DictationSession.Limits().polish)
    #expect(await eventually { self.session.phase == .idle })
    #expect(typed == ["We all met tuesday."])
    #expect(session.polishProblem?.reason == .timedOut)
    await stuck.letGo()
    await journal.settled()
    #expect(typed == ["We all met tuesday."])
    #expect(try saved.map(\.displayText) == ["We all met tuesday."])
  }

  @Test func aStuckPolishDoesNotHoldUpTheNextDictation() async {
    let stuck = StuckPolisher()
    session = session(stuck, pause: { try await ManualPause()($0) })
    dictate()
    #expect(await eventually { self.session.phase == .polishing })
    session.cancel()
    #expect(session.phase == .idle)
    session.start(locale: Locale(identifier: "en_US"))
    #expect(session.isRecording)
    await stuck.letGo()
    #expect(typed.isEmpty)
  }

  /// The last two are how a company refuses a model it switched off.
  @Test(arguments: [CloudPolishFallbackReason.apiKeyRejected, .modelUnavailable, .badRequest])
  func theWordsAreTypedAnywayWhenPolishFails(reason: CloudPolishFallbackReason) async throws {
    dictate()
    polisher.fail(reason)
    #expect(await eventually { self.session.phase == .idle })
    #expect(typed == ["We all met tuesday."])
    #expect(session.polishProblem?.reason == reason)
    #expect(session.polishProblem?.source == .company(.claude))

    dictate()
    #expect(session.polishProblem == nil, "the next dictation starts with a clean slate")
  }

  @Test func theReasonWaitsWithTheWords() async {
    dictate()
    #expect(await eventually { self.session.phase == .polishing })
    hasField = false
    polisher.fail(.timedOut)
    #expect(await eventually { self.session.waitingText == "We all met tuesday." })
    #expect(session.polishProblem == nil, "nothing has been typed yet")
    await session.recover()
    session.insertWaitingText { text, _ in typed.append(text) }
    #expect(typed == ["We all met tuesday."])
    #expect(session.polishProblem?.reason == .timedOut)
  }

  @Test func theReasonStaysWithTheWordsItIsAbout() async {
    hasField = false
    dictate()
    polisher.fail(.timedOut)
    #expect(await eventually { self.session.waitingText != nil })
    dictate()
    polisher.succeed("Again and again.", time: 1)
    #expect(await eventually { self.session.waitingText == "Again and again." })
    await session.recover()
    session.insertWaitingText { text, _ in typed.append(text) }
    #expect(typed == ["Again and again."])
    #expect(session.polishProblem == nil, "the older words' reason is not said about these")
  }

  @Test func theAppSaysWhyWordsItLeavesToTheKeyboardWereNotPolished() async throws {
    journal = DictationJournal(store: store, owner: .app)
    hasField = false
    dictate()
    polisher.fail(.timedOut)
    #expect(await eventually { self.session.waitingText != nil })
    #expect(session.leaveWaitingTextToTheKeyboard()?.reason == .timedOut)
    dictate()
    polisher.succeed("Again and again.", time: 1)
    #expect(await eventually { self.session.waitingText == "Again and again." })
    #expect(session.leaveWaitingTextToTheKeyboard() == nil)
    await journal.settled()
    #expect(try saved.map(\.status) == [.delivered, .readyToInsert])
  }

  @Test func theKeyboardGetsWordsOfTheAppOnlyOnceTheyArePolished() async throws {
    journal = DictationJournal(store: store, owner: .app)
    let keyboard = DictationJournal(store: store, owner: .keyboard)
    hasField = false
    dictate()
    #expect(await eventually { self.session.phase == .polishing })
    await journal.settled()
    #expect(await keyboard.leftovers(besides: []).texts.isEmpty)
    polisher.succeed("We met on Tuesday.")
    #expect(await eventually { self.session.phase == .idle })
    #expect(await keyboard.leftovers(besides: []).texts.map(\.words.text) == ["We met on Tuesday."])
  }

  @Test func theReasonGoesWithWordsNobodyWants() async {
    hasField = false
    dictate()
    polisher.fail(.timedOut)
    #expect(await eventually { self.session.waitingText != nil })
    session.forgetWaitingText()
    #expect(session.polishProblem == nil)
    dictate()
    polisher.succeed("Again and again.", time: 1)
    #expect(await eventually { self.session.waitingText == "Again and again." })
    session.insertWaitingText { text, _ in typed.append(text) }
    #expect(session.polishProblem == nil)
  }

  @Test func withPolishOffNothingIsSent() async {
    let off = FakePolisher(nil)
    session = session(off)
    dictate()
    #expect(await eventually { self.session.phase == .idle })
    #expect(typed == ["We all met tuesday."])
    #expect(off.texts.isEmpty)
  }

  @Test(arguments: [CloudPolishProvider?.none, .openAI], [CloudPolishProvider?.none, .gemini])
  func onlyWhatWasChosenAtTheStartMayGetTheWords(
    before: CloudPolishProvider?, after: CloudPolishProvider?
  ) async {
    let changed = FakePolisher(before)
    session = session(changed)
    session.start(locale: Locale(identifier: "en_US"))
    microphone.speak()
    changed.choose(after.flatMap { CloudPolishModel.choices(for: $0).first })
    session.finish()
    microphone.send(.stopped)
    #expect(await eventually { self.session.phase == .idle })
    #expect(typed == ["We all met tuesday."])
    #expect(changed.texts.isEmpty)
  }

  @Test func aRecordingFromAnotherKeyboardIsNeverSent() async throws {
    let microphone = FakeMicrophone()
    let otherJournal = DictationJournal(store: store, owner: .keyboard)
    let other = DictationSession(
      microphone: microphone, speech: FakeSpeech(), journal: otherJournal)
    other.start(locale: Locale(identifier: "en_US"))
    microphone.speak()
    await otherJournal.settled()

    // Polish is on here, and has been used.
    session.start(locale: Locale(identifier: "en_US"))
    session.cancel()
    await session.recover()
    #expect(await eventually { self.session.waitingText == "We all met tuesday." })
    #expect(polisher.texts.isEmpty)
  }

  @Test func cancellingWhilePolishingTypesNothing() async throws {
    dictate()
    #expect(await eventually { self.session.phase == .polishing })
    session.cancel()
    #expect(session.phase == .idle)

    dictate()
    #expect(await eventually { self.session.phase == .polishing })
    polisher.succeed("Again!", time: 1)
    #expect(await eventually { self.session.phase == .idle })
    #expect(typed == ["Again!"])
    await journal.settled()
    #expect(try saved.map(\.displayText) == ["Again!"])
  }

  @Test func aKeyboardClosedWhilePolishingLeavesTheWords() async throws {
    dictate()
    #expect(await eventually { self.session.phase == .polishing })
    await journal.settled()

    let next = DictationSession(
      microphone: FakeMicrophone(), speech: FakeSpeech(),
      journal: DictationJournal(store: store, owner: .keyboard))
    await next.recover()
    #expect(next.waitingText == "We all met tuesday.")
  }

  @Test func wordsPolishedAfterTheFieldIsGoneWaitPolished() async throws {
    hasField = false
    dictate()
    polisher.succeed("We met on Tuesday.")
    #expect(await eventually { self.session.waitingText == "We met on Tuesday." })
    #expect(session.phase == .idle)
    await journal.settled()
    #expect(try saved.map(\.displayText) == ["We met on Tuesday."])
  }
}

struct PolishSettingsTests {
  @Test func rememberAModelForEachCompany() throws {
    let name = "polish-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let settings = PolishSettings(defaults: defaults)
    #expect(settings.provider == nil)
    settings.provider = .openAI
    #expect(settings.chosenModel == nil, "no model is chosen for anyone")

    let model = CloudPolishModel(
      provider: .openAI, id: "gone-from-the-list", thinkingMode: .openAIEffort("none"))
    settings.choose(model, for: .openAI)
    settings.allow(true, for: .openAI)
    #expect(PolishSettings(defaults: defaults).chosenModel == model)
    settings.provider = .claude
    #expect(settings.chosenModel == nil)
    settings.provider = .openAI
    #expect(settings.chosenModel == model)
    settings.choose(nil, for: .openAI)
    #expect(settings.chosenModel == nil)
    settings.provider = nil
    #expect(settings.provider == nil)
  }

  @Test func nothingIsSentToACompanyWithoutAYesForThatCompany() throws {
    let name = "polish-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let settings = PolishSettings(defaults: defaults)
    let openAI = try #require(CloudPolishModel.choices(for: .openAI).first)
    let claude = try #require(CloudPolishModel.choices(for: .claude).first)
    settings.choose(openAI, for: .openAI)
    settings.choose(claude, for: .claude)
    settings.provider = .openAI
    #expect(settings.chosenModel == nil, "a model alone sends nothing")

    settings.allow(true, for: .openAI)
    #expect(PolishSettings(defaults: defaults).chosenModel == openAI)
    settings.provider = .claude
    #expect(settings.chosenModel == nil, "a yes for one company is not a yes for another")
    settings.allow(true, for: .claude)
    #expect(settings.chosenModel == claude)

    settings.allow(false, for: .claude)
    #expect(settings.chosenModel == nil)
    settings.provider = .openAI
    #expect(settings.chosenModel == openAI)
  }

  /// As after an update: the key and the model are saved, and nobody was asked.
  @Test func aCallerThatSkipsTheQuestionSendsNothing() async throws {
    let model = try #require(CloudPolishModel.choices(for: .openAI).first)
    let result = await AIPolish(appGroup: "polish-\(UUID().uuidString)").polish(
      "so we should meet on Tuesday", with: model, locale: Locale(identifier: "en_US"))
    #expect(!result.didPolish)
    #expect(result.text == "so we should meet on Tuesday")
    #expect(result.fallbackReason == .cancelled)
  }

  /// The table of the saved choice: a company is polishing until EG-1 takes over, and from then on
  /// it is only remembered. The keyboard reads `chosenModel`.
  @Test func whileEG1IsOnNoCompanyModelIsChosen() throws {
    let name = "polish-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let settings = PolishSettings(defaults: defaults)
    let model = try #require(CloudPolishModel.choices(for: .openAI).first)
    settings.provider = .openAI
    settings.choose(model, for: .openAI)
    settings.allow(true, for: .openAI)
    #expect(settings.onDevice == nil)

    settings.save(provider: .openAI, onDevice: .waiting)
    #expect(settings.chosenModel == model)

    settings.save(provider: .openAI, onDevice: .on)
    #expect(settings.chosenModel == nil)
    #expect(PolishSettings(defaults: defaults).chosenModel == nil)
    #expect(settings.provider == .openAI)

    // The page writes the saved company back as it loads. That is not a choice.
    settings.provider = .openAI
    #expect(settings.onDevice == .on)

    // Choosing another company, or Off, also leaves EG-1.
    for other in [CloudPolishProvider.claude, nil] {
      settings.save(provider: .openAI, onDevice: .on)
      settings.provider = other
      #expect(settings.onDevice == nil)
      #expect(settings.provider == other)
    }
  }

  /// The bytes the app saved for models since taken off the list.
  @Test(arguments: [
    (
      #"{"id":"gpt-4.1-mini","isRecommended":false,"provider":"openAI","temperature":0}"#,
      CloudPolishModel(provider: .openAI, id: "gpt-4.1-mini", temperature: 0)
    ),
    (
      #"{"id":"gpt-5.6-terra","isRecommended":false,"provider":"openAI","thinkingMode":{"openAIEffort":{"_0":"none"}}}"#,
      CloudPolishModel(provider: .openAI, id: "gpt-5.6-terra", thinkingMode: .openAIEffort("none"))
    ),
    (
      #"{"id":"gemini-2.5-flash","isRecommended":false,"provider":"gemini","temperature":0,"thinkingMode":{"geminiBudget":{"_0":0}}}"#,
      CloudPolishModel(
        provider: .gemini, id: "gemini-2.5-flash", thinkingMode: .geminiBudget(0), temperature: 0)
    ),
    (
      #"{"id":"claude-sonnet-5","isRecommended":false,"provider":"claude","thinkingMode":{"claudeDisabled":{}}}"#,
      CloudPolishModel(provider: .claude, id: "claude-sonnet-5", thinkingMode: .claudeDisabled)
    ),
  ])
  func aModelThatLeftTheListIsStillTheOneSent(saved: String, model: CloudPolishModel) throws {
    #expect(try chosen(from: saved, for: model.provider) == model)
  }

  @Test func aModelStillListedIsSentWithTheSettingsOfToday() throws {
    let saved =
      #"{"id":"gemini-3.8-flash","isRecommended":true,"provider":"gemini","temperature":0,"thinkingMode":{"geminiLevel":{"_0":"low"}}}"#
    let model = try #require(try chosen(from: saved, for: .gemini))
    #expect(model.id == "gemini-3.8-flash")
    #expect(model.temperature == nil)
    #expect(model.thinkingMode == .geminiLevel("low"))
  }

  /// What is sent when these bytes are what the app saved.
  private func chosen(
    from saved: String, for provider: CloudPolishProvider
  ) throws -> CloudPolishModel? {
    let name = "polish-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set(Data(saved.utf8), forKey: "polish.model.\(provider.rawValue)")
    let settings = PolishSettings(defaults: defaults)
    settings.provider = provider
    settings.allow(true, for: provider)
    return settings.chosenModel
  }

  @Test(arguments: [
    ("Yeah.", "en", false), ("On my way", "en", false), ("I am on my way", "en", true),
    ("はい、わかりました。", "ja", true), ("はい。", "ja", false), ("Estoy de camino ya", "es_MX", true),
  ])
  func veryShortTextIsNotSent(text: String, language: String, isSent: Bool) {
    #expect(AIPolish.isLongEnough(text, locale: Locale(identifier: language)) == isSent)
  }

  @Test(arguments: [
    (CloudPolishFallbackReason?.none, false), (.cancelled, false), (.outputRejected, false),
    (.timedOut, true), (.apiKeyMissing, true),
  ])
  func onlyProblemsWorthTellingAreTold(reason: CloudPolishFallbackReason?, isTold: Bool) {
    let result = CloudPolishResult(text: "", didPolish: reason == nil, fallbackReason: reason)
    #expect((PolishProblem(source: .company(.gemini), result: result) != nil) == isTold)
  }

  @Test(arguments: [
    (CloudPolishFallbackReason?.none, false), (.cancelled, false), (.outputRejected, false),
    (.timedOut, true), (.modelUnavailable, true), (.badRequest, false),
  ])
  func ofTheModelOnThisIPhoneOnlySlowOrNotReadyIsTold(
    reason: CloudPolishFallbackReason?, isTold: Bool
  ) {
    let result = CloudPolishResult(text: "", didPolish: reason == nil, fallbackReason: reason)
    #expect((PolishProblem(source: .thisIPhone, result: result) != nil) == isTold)
  }

  @Test func modelsHaveReadableNames() {
    let names = CloudPolishProvider.allCases.flatMap(CloudPolishModel.choices).map(\.displayName)
    #expect(names.prefix(3) == ["GPT-6 Luna", "GPT-5.6 Luna", "GPT-6.1 Terra"])
    #expect(names.contains("Gemini 3.5 Flash Lite"))
    #expect(names.suffix(3) == ["Claude Haiku 5.5", "Claude Sonnet 5.6", "Claude Sonnet 5.5"])
    #expect(
      CloudPolishModel(provider: .selfHosted, id: "qwen3:8b").displayName == "qwen3:8b"
    )
    #expect(
      CloudPolishModel(provider: .selfHosted, id: "meta-llama/Llama-3.3-70B-Instruct").displayName
        == "meta-llama/Llama-3.3-70B-Instruct"
    )
  }

  @Test func selfHostedRequiresValidEndpointAndResetsConsentOnOriginOrStyleChange() throws {
    let name = "polish-sh-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let settings = PolishSettings(defaults: defaults)
    let model = CloudPolishModel(
      provider: .selfHosted, id: "qwen3:8b", supportsThinking: true)

    settings.choose(model, for: .selfHosted)
    settings.allow(true, for: .selfHosted)
    settings.provider = .selfHosted
    #expect(settings.chosenModel == nil, "cannot polish without a valid endpoint")

    settings.selfHostedAPIStyle = .ollama
    settings.selfHostedEndpoint = URL(string: "https://llm.example.com/ollama/")
    #expect(!settings.isAllowed(.selfHosted), "setting an endpoint resets prior consent")
    #expect(settings.selfHostedEndpoint?.absoluteString == "https://llm.example.com/ollama")

    settings.allow(true, for: .selfHosted)
    #expect(settings.chosenModel == model)

    // Same origin (port 443 explicit vs implicit) keeps consent.
    settings.selfHostedEndpoint = URL(string: "https://llm.example.com:443/ollama")
    #expect(settings.isAllowed(.selfHosted))

    // Changing port resets consent.
    settings.selfHostedEndpoint = URL(string: "https://llm.example.com:8443/ollama")
    #expect(!settings.isAllowed(.selfHosted))
    #expect(settings.chosenModel == nil)

    settings.allow(true, for: .selfHosted)
    #expect(settings.chosenModel == model)

    // Changing API style resets consent.
    settings.selfHostedAPIStyle = .openAICompatible
    #expect(!settings.isAllowed(.selfHosted))
    #expect(settings.chosenModel == nil)
  }
}

private final class StubOnDevicePolisher: OnDevicePolishing {
  @MainActor var isChosen: Bool { true }
  private let transform: @Sendable (String) -> CloudPolishResult

  init(transform: @escaping @Sendable (String) -> CloudPolishResult) {
    self.transform = transform
  }

  func polish(_ text: String, locale: Locale) async -> CloudPolishResult {
    transform(text)
  }
}

private final class StubCloudPolisher: TextPolishing {
  let chosenModel: CloudPolishModel? = CloudPolishModel.choices(for: .claude).first
  private let prompts = Mutex<[String]>([])
  private let transform: @Sendable (String) -> CloudPolishResult

  var sentPrompts: [String] { prompts.withLock { $0 } }

  init(transform: @escaping @Sendable (String) -> CloudPolishResult) {
    self.transform = transform
  }

  func polish(
    _ text: String, with model: CloudPolishModel, locale: Locale
  ) async -> CloudPolishResult {
    prompts.withLock { $0.append(text) }
    return transform(text)
  }
}

@MainActor
struct PolishEmojiPreservationTests {
  @Test func transcriptResolvingPolishRestoresDroppedEmojiBeforeSnippetFinalization() async throws {
    let vocab = SnippetVocabulary(
      snippets: [Snippet(trigger: "my email", expansion: "alex@example.com")],
      keyword: "backslash"
    )
    let cleanup = SpeechCleanup(
      ownWords: { [] },
      isOn: { true },
      snippets: { vocab },
      now: { .current() }
    )
    let transcript = await cleanup.clean(
      "Hey 👋 please send it to backslash my email today 🚀",
      locale: Locale(identifier: "en_US")
    )
    let sentinel = try #require(transcript.snippetRecords.first).sentinel
    #expect(transcript.textForPolish.contains(sentinel))
    #expect(!transcript.textForPolish.contains("alex@example.com"))

    // Model strips both emoji while keeping the sentinel intact.
    let strippedPolish = transcript.textForPolish
      .replacingOccurrences(of: "👋 ", with: "")
      .replacingOccurrences(of: " 🚀", with: ".")
    let resolved = transcript.resolvingPolish(
      CloudPolishResult(text: strippedPolish, didPolish: true)
    )
    #expect(resolved.didPolish)
    #expect(resolved.text.contains("👋"))
    #expect(resolved.text.contains("🚀"))
    #expect(resolved.text.contains("alex@example.com"))
    #expect(!resolved.text.contains("EWSNIP"))
  }

  @Test func transcriptResolvingPolishLeavesBlankOutputUnchangedWhenPlainAndRejectsSnippetDrop()
    async
  {
    let plain = await SpeechCleanup().clean(
      "Great job today 🎉",
      locale: Locale(identifier: "en_US")
    )
    let blankResult = plain.resolvingPolish(CloudPolishResult(text: "   \n", didPolish: true))
    #expect(blankResult.text == "   \n")
    #expect(blankResult.didPolish)

    let notPolished = plain.resolvingPolish(
      CloudPolishResult(text: "Great job today.", didPolish: false, fallbackReason: .timedOut)
    )
    #expect(notPolished.text == "Great job today.")
    #expect(!notPolished.didPolish)
    #expect(notPolished.fallbackReason == .timedOut)

    // Snippet sentinel dropped without a valid take-back cue -> outputRejected, keeping snippet + emoji.
    let vocab = SnippetVocabulary(
      snippets: [Snippet(trigger: "my email", expansion: "alex@example.com")],
      keyword: "backslash"
    )
    let withSnippet = await SpeechCleanup(
      ownWords: { [] },
      isOn: { true },
      snippets: { vocab },
      now: { .current() }
    ).clean("Hey 👋 email backslash my email", locale: Locale(identifier: "en_US"))
    let rejected = withSnippet.resolvingPolish(
      CloudPolishResult(text: "   \n", didPolish: true)
    )
    #expect(!rejected.didPolish)
    #expect(rejected.fallbackReason == .outputRejected)
    #expect(rejected.text == "Hey 👋 email alex@example.com")
    #expect(!rejected.text.contains("EWSNIP"))
  }

  @Test func transcriptResolvingPolishExcludesTakenBackEmojiWhileKeepingSurvivingEmoji() async {
    let cleanup = SpeechCleanup()

    let pureTakeBack = await cleanup.clean(
      "That’s a terrible idea 👎. Scratch that, we should do it.",
      locale: Locale(identifier: "en_US")
    )
    let pureResolved = pureTakeBack.resolvingPolish(
      CloudPolishResult(text: "We should do it.", didPolish: true)
    )
    #expect(pureResolved.text == "We should do it.")

    let mixedTakeBack = await cleanup.clean(
      "Great job 🎉! That’s a terrible idea 👎. Scratch that, we should do it 🚀.",
      locale: Locale(identifier: "en_US")
    )
    let mixedResolved = mixedTakeBack.resolvingPolish(
      CloudPolishResult(text: "Great job! We should do it.", didPolish: true)
    )
    #expect(mixedResolved.text == "Great job 🎉! We should do it 🚀.")

    let partialKeptEmojiBeforeComma = await cleanup.clean(
      "Thanks team 🙏, please send the old draft, scratch that, please send the new draft.",
      locale: Locale(identifier: "en_US")
    )
    let partialKeptResolved = partialKeptEmojiBeforeComma.resolvingPolish(
      CloudPolishResult(text: "Thanks team, please send the new draft.", didPolish: true)
    )
    #expect(partialKeptResolved.text == "Thanks team 🙏, please send the new draft.")

    let partialCutEmojiAfterComma = await cleanup.clean(
      "Thanks team, 👎 please send the old draft, scratch that, please send the new draft.",
      locale: Locale(identifier: "en_US")
    )
    let partialCutResolved = partialCutEmojiAfterComma.resolvingPolish(
      CloudPolishResult(text: "Thanks team, please send the new draft.", didPolish: true)
    )
    #expect(partialCutResolved.text == "Thanks team, please send the new draft.")
  }

  @Test func transcriptResolvingPolishStripsSuppressedSnippetEndingBeforeEmojiRestore() async throws
  {
    let vocab = SnippetVocabulary(
      snippets: [Snippet(trigger: "thanks", expansion: "Thanks again!")],
      keyword: "backslash"
    )
    let cleanup = SpeechCleanup(
      ownWords: { [] },
      isOn: { true },
      snippets: { vocab },
      now: { .current() }
    )
    let transcript = await cleanup.clean(
      "backslash thanks 🙏",
      locale: Locale(identifier: "en_US")
    )
    let sentinel = try #require(transcript.snippetRecords.first).sentinel
    // Model drops 🙏 and appends a sentence stop right after the sentinel.
    let resolved = transcript.resolvingPolish(
      CloudPolishResult(text: "\(sentinel).", didPolish: true)
    )
    #expect(resolved.didPolish)
    #expect(resolved.text == "Thanks again! 🙏")
  }

  @Test func dictationSessionRestoresEmojiDroppedByCloudAndOnDevicePolishWithSnippets() async throws
  {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = DictationStore(rootURL: folder, staleAfter: 0)
    let vocab = SnippetVocabulary(
      snippets: [Snippet(trigger: "my email", expansion: "alex@example.com")],
      keyword: "backslash"
    )
    let cleanup = SpeechCleanup(
      ownWords: { [] },
      isOn: { true },
      snippets: { vocab },
      now: { .current() }
    )

    // 1. Cloud polisher path drops emoji while keeping EWSNIP sentinel.
    let cloudMic = FakeMicrophone()
    let cloudPolisher = StubCloudPolisher { masked in
      CloudPolishResult(
        text: masked.replacingOccurrences(of: "👋 ", with: "").replacingOccurrences(
          of: " 🚀", with: "."),
        didPolish: true
      )
    }
    let cloudSession = DictationSession(
      microphone: cloudMic,
      speech: FakeSpeech(.success("Hello 👋 please email backslash my email today 🚀")),
      cleanup: cleanup,
      polisher: cloudPolisher,
      journal: DictationJournal(store: store, owner: .keyboard)
    )
    var cloudDelivered: [String] = []
    cloudSession.deliver = { text, _ in
      cloudDelivered.append(text)
      return true
    }
    cloudSession.start(locale: Locale(identifier: "en_US"))
    cloudMic.speak()
    cloudSession.finish()
    cloudMic.send(.stopped)
    #expect(await eventually { cloudSession.phase == .idle })
    let sentToCloud = try #require(cloudPolisher.sentPrompts.first)
    #expect(sentToCloud.contains("EWSNIP"))
    let cloudOut = try #require(cloudDelivered.first)
    #expect(cloudOut.contains("👋"))
    #expect(cloudOut.contains("🚀"))
    #expect(cloudOut.contains("alex@example.com"))
    #expect(!cloudOut.contains("EWSNIP"))

    // 2. On-device EG-1 polisher path drops emoji while keeping EWSNIP sentinel.
    let eg1Mic = FakeMicrophone()
    let eg1Polisher = StubOnDevicePolisher { masked in
      CloudPolishResult(
        text: masked.replacingOccurrences(of: "👋 ", with: "").replacingOccurrences(
          of: " 🚀", with: "."),
        didPolish: true
      )
    }
    let eg1Session = DictationSession(
      microphone: eg1Mic,
      speech: FakeSpeech(.success("Hello 👋 please email backslash my email today 🚀")),
      cleanup: cleanup,
      polisher: nil,
      onDevice: eg1Polisher,
      journal: DictationJournal(store: store, owner: .app)
    )
    var eg1Delivered: [String] = []
    eg1Session.deliver = { text, _ in
      eg1Delivered.append(text)
      return true
    }
    eg1Session.start(locale: Locale(identifier: "en_US"))
    eg1Mic.speak()
    eg1Session.finish()
    eg1Mic.send(.stopped)
    #expect(await eventually { eg1Session.phase == .idle })
    let eg1Out = try #require(eg1Delivered.first)
    #expect(eg1Out.contains("👋"))
    #expect(eg1Out.contains("🚀"))
    #expect(eg1Out.contains("alex@example.com"))
    #expect(!eg1Out.contains("EWSNIP"))
  }

  @Test func pastDictationsWriteAgainRestoresDroppedEmoji() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = DictationStore(rootURL: folder, staleAfter: 0)
    let claim = try store.begin(owner: DictationOwner(kind: .app), language: "en_US")
    try store.finishCapture(claim: claim)
    try store.finishDelivery(
      claim: claim,
      raw: "We shipped the update 🚀 today",
      final: "We shipped the update today."
    )

    let eg1 = StubOnDevicePolisher { _ in
      CloudPolishResult(text: "We shipped the update today!", didPolish: true)
    }
    let past = PastDictations(
      history: DictationHistory(store: store),
      speech: FakeSpeech([]),
      cleanup: SpeechCleanup(),
      polisher: FakePolisher(nil),
      onDevice: eg1
    )
    await past.refresh()
    let item = try #require(past.all?.first { $0.id == claim.recordID })
    guard case .newVersion(let version) = await past.writeAgain(item) else {
      Issue.record("Expected newVersion from PastDictations.writeAgain")
      return
    }
    #expect(version.new == "We shipped the update 🚀 today!")
  }
}
