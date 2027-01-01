import EnviousWisprCore
import EnviousWisprDictation
import Foundation
import Synchronization
import Testing

@testable import EnviousWisprEG1

/// The engine as the choice sees it: it has a model or not, and preparing makes it ready.
private final class FakeEngine: EG1Running {
  private struct State {
    var folder: URL?
    var condition = EG1Condition.unprepared
    /// An earlier model's, which no preparation changes.
    var earlier: (folder: URL, condition: EG1Condition)?
    /// What the next preparation comes to.
    var outcome = EG1Condition.ready
    var preparations = 0
    var releases = 0
    var stops = 0
    var keepsFailing = false
  }
  private let state = Mutex(State())
  /// Runs in the middle of a preparation.
  private let during = Mutex<(@MainActor @Sendable () -> Void)?>(nil)

  var condition: EG1Condition { folder.map(condition(of:)) ?? .missing }
  var isReady: Bool { condition == .ready }
  var folder: URL? { state.withLock(\.folder) }
  var preparations: Int { state.withLock(\.preparations) }
  var releases: Int { state.withLock(\.releases) }
  var stops: Int { state.withLock(\.stops) }

  func set(_ condition: EG1Condition, next outcome: EG1Condition = .ready) {
    state.withLock {
      $0.condition = condition
      $0.outcome = outcome
    }
  }

  func setEarlier(_ folder: URL, _ condition: EG1Condition) {
    state.withLock { $0.earlier = (folder, condition) }
  }

  func condition(of model: URL) -> EG1Condition {
    state.withLock {
      if let earlier = $0.earlier, earlier.folder == model { return earlier.condition }
      return $0.condition
    }
  }

  /// Forgetting a failure brings the same one again.
  func keepFailing() { state.withLock { $0.keepsFailing = true } }

  func whilePreparing(_ work: @escaping @MainActor @Sendable () -> Void) {
    during.withLock { $0 = work }
  }

  func use(modelAt folder: URL?) { state.withLock { $0.folder = folder } }

  func prepare(modelAt folder: URL) async -> Bool {
    await during.withLock(\.self)?()
    return state.withLock {
      $0.preparations += 1
      // A removal in the middle leaves no model to be ready.
      guard $0.folder != nil else { return false }
      if $0.condition == .unprepared { $0.condition = $0.outcome }
      guard $0.condition == .ready else { return false }
      $0.folder = folder
      return true
    }
  }

  func forgetFailure(of model: URL) {
    state.withLock {
      if $0.condition == .failed { $0.condition = .unprepared }
      $0.outcome = $0.keepsFailing ? .failed : .ready
    }
  }

  func stop() { state.withLock { $0.stops += 1 } }

  func release() async {
    state.withLock {
      $0.folder = nil
      $0.releases += 1
    }
  }

  func polish(_ text: String, locale: Locale) async -> CloudPolishResult {
    isReady
      ? CloudPolishResult(text: "Polished here.", didPolish: true)
      : CloudPolishResult(text: text, didPolish: false, fallbackReason: .modelUnavailable)
  }
}

@MainActor private final class FakeFiles: EG1Files {
  var folder: URL?
  var earlier: URL?
  private(set) var fetches = 0
  private(set) var drops = 0
  private(set) var removals = 0
  /// Runs as a removal begins, before the engine lets go.
  var whenRemoving: () -> Void = {}

  func readyFolders() -> [URL] { [folder, earlier].compactMap(\.self) }
  func fetch() async { fetches += 1 }
  func dropEarlier() async {
    earlier = nil
    drops += 1
  }

  func remove(release: @escaping @Sendable () async -> Void) async {
    whenRemoving()
    await release()
    folder = nil
    earlier = nil
    removals += 1
  }
}

@MainActor private final class Phone {
  let name = "eg1-choice-\(UUID().uuidString)"
  let defaults: UserDefaults
  let settings: PolishSettings
  let engine = FakeEngine()
  let files = FakeFiles()
  let company: CloudPolishModel
  var isDictating = false
  /// Preparations being kept awake, and how many there have been.
  private(set) var awake = 0
  private(set) var wakes = 0
  static let model = URL(filePath: "/models/eg1", directoryHint: .isDirectory)
  static let earlier = URL(filePath: "/models/eg1-before", directoryHint: .isDirectory)

  init(company provider: CloudPolishProvider? = .claude) throws {
    defaults = try #require(UserDefaults(suiteName: name))
    settings = PolishSettings(defaults: defaults)
    company = try #require(CloudPolishModel.choices(for: .claude).first)
    settings.choose(company, for: .claude)
    settings.allow(true, for: .claude)
    settings.provider = provider
  }

  isolated deinit { defaults.removePersistentDomain(forName: name) }

  /// As a launch makes it.
  func choice() -> EG1Choice {
    EG1Choice(
      engine: engine, files: files, settings: settings,
      isDictating: { [unowned self] in isDictating },
      holdAwake: { [unowned self] in
        awake += 1
        wakes += 1
        return { [unowned self] in awake -= 1 }
      })
  }

  /// On, with the model of the app before its update.
  func hasEarlierModel() {
    settings.save(provider: .claude, onDevice: .on)
    files.earlier = Self.earlier
    engine.setEarlier(Self.earlier, .ready)
  }

  func downloaded(prepared: Bool = false) {
    files.folder = Self.model
    engine.set(prepared ? .ready : .unprepared)
  }
}

@MainActor struct ChoiceTests {
  private let locale = Locale(identifier: "en_US")

  @Test func choosingAReadyModelTurnsItOnAtOnce() async throws {
    let phone = try Phone()
    phone.downloaded(prepared: true)
    let choice = phone.choice()
    await choice.choose()
    #expect(choice.choice == .on)
    #expect(choice.isChosen)
    #expect(phone.settings.provider == .claude)
    #expect(phone.settings.chosenModel == nil)
    #expect(phone.files.fetches == 0)
    #expect(phone.engine.preparations == 0)
  }

  @Test func untilTheModelIsThereTheCompanyGoesOnPolishing() async throws {
    let phone = try Phone()
    let choice = phone.choice()
    await choice.choose()
    #expect(choice.choice == .waiting)
    #expect(!choice.isChosen)
    #expect(phone.settings.chosenModel == phone.company)
    #expect(phone.files.fetches == 1)
    #expect(phone.engine.preparations == 0)
  }

  /// After a restore or an update the files are gone, and choosing EG-1 again fetches them. It was
  /// on, so no company may have the words while they come.
  @Test func choosingItAgainWhileOnNeverHandsTheCompanyTheWords() async throws {
    let phone = try Phone()
    phone.settings.save(provider: .claude, onDevice: .on)
    let choice = phone.choice()
    await choice.choose()
    #expect(choice.choice == .on)
    #expect(phone.settings.chosenModel == nil)
    #expect(phone.files.fetches == 1)
  }

  @Test func whenTheDownloadIsThereItIsPreparedAndTakesOver() async throws {
    let phone = try Phone()
    let choice = phone.choice()
    await choice.choose()
    phone.downloaded()
    await choice.takeOver()
    #expect(phone.engine.folder == Phone.model)
    #expect(phone.engine.preparations == 1)
    #expect(choice.choice == .on)
    #expect(phone.settings.chosenModel == nil)
    #expect(!choice.isPreparing)
    #expect(phone.wakes == 1)
    #expect(phone.awake == 0)
  }

  @Test func nothingIsPreparedWhileADictationRuns() async throws {
    let phone = try Phone()
    let choice = phone.choice()
    await choice.choose()
    phone.downloaded()
    phone.isDictating = true
    await choice.takeOver()
    #expect(choice.choice == .waiting)
    #expect(phone.engine.preparations == 0)
    phone.isDictating = false
    await choice.takeOver()
    #expect(choice.choice == .on)
  }

  @Test func aDictationBegunWhileItPreparedHoldsTheTakeoverBack() async throws {
    let phone = try Phone()
    let choice = phone.choice()
    await choice.choose()
    phone.downloaded()
    phone.engine.whilePreparing { phone.isDictating = true }
    await choice.takeOver()
    #expect(choice.choice == .waiting)
    #expect(phone.settings.chosenModel == phone.company)
    phone.isDictating = false
    await choice.takeOver()
    #expect(choice.choice == .on)
    #expect(phone.engine.preparations == 1)
  }

  @Test(arguments: [CloudPolishProvider.claude, nil])
  func choosingSomethingElseStopsTheTakeover(other: CloudPolishProvider?) async throws {
    let phone = try Phone()
    let choice = phone.choice()
    await choice.choose()
    phone.downloaded()
    phone.engine.whilePreparing { choice.choose(other) }
    await choice.takeOver()
    #expect(choice.choice == nil)
    #expect(phone.settings.provider == other)
    #expect(phone.files.removals == 0, "the download stays")
  }

  @Test(arguments: [
    // Cancelled or removed while waiting: the company is still the choice.
    (false, CloudPolishProvider?.some(.claude)),
    // Removed while on: never silently back to a company.
    (true, nil),
  ])
  func removingSavesTheChoiceBeforeTheFilesAreTouched(
    isOn: Bool, left: CloudPolishProvider?
  ) async throws {
    let phone = try Phone()
    if isOn { phone.downloaded(prepared: true) }
    let choice = phone.choice()
    await choice.choose()
    var seen: (OnDeviceChoice?, CloudPolishProvider?)?
    phone.files.whenRemoving = { seen = (phone.settings.onDevice, phone.settings.provider) }
    await choice.remove()
    #expect(seen?.0 == nil)
    #expect(seen?.1 == left)
    #expect(choice.choice == nil)
    #expect(phone.settings.provider == left)
    #expect(phone.engine.releases == 1)
    #expect(phone.files.removals == 1)
  }

  @Test func removingWhatWasNotChosenChangesNoChoice() async throws {
    let phone = try Phone()
    phone.downloaded(prepared: true)
    await phone.choice().remove()
    #expect(phone.settings.provider == .claude)
    #expect(phone.settings.onDevice == nil)
    #expect(phone.files.removals == 1)
  }

  @Test func nothingIsPreparedUnlessEG1IsChosen() async throws {
    let phone = try Phone()
    phone.downloaded()
    await phone.choice().takeOver()
    #expect(phone.engine.preparations == 0)
    #expect(phone.settings.onDevice == nil)
  }

  /// The Action button launches the app with no screen: what was chosen and prepared polishes.
  @Test func aLaunchHandsTheModelToTheEngine() async throws {
    let phone = try Phone()
    phone.downloaded(prepared: true)
    phone.settings.save(provider: .claude, onDevice: .on)
    let choice = phone.choice()
    #expect(phone.engine.folder == Phone.model)
    #expect(choice.isChosen)
    #expect(await choice.polish("we all met tuesday", locale: locale).didPolish)
  }

  /// Settings come back from a backup, the model does not.
  @Test(arguments: [OnDeviceChoice.waiting, .on])
  func restoredWithoutTheModelTheChoiceStaysAndNothingStartsByItself(
    saved: OnDeviceChoice
  ) async throws {
    let phone = try Phone()
    phone.settings.save(provider: .claude, onDevice: saved)
    let choice = phone.choice()
    await choice.takeOver()
    #expect(choice.choice == saved)
    #expect(phone.files.fetches == 0)
    // On: tidied text with a reason, and no company. Waiting: the company that was already chosen.
    #expect(phone.settings.chosenModel == (saved == .on ? nil : phone.company))
    let result = await choice.polish("we all met tuesday", locale: locale)
    #expect(result.fallbackReason == .modelUnavailable)
    #expect(result.text == "we all met tuesday")
  }

  /// After an app update the model from before goes on until the new one has answered.
  @Test func anUpdateTakesOverOnlyOnceItWorks() async throws {
    let phone = try Phone()
    phone.hasEarlierModel()
    let choice = phone.choice()
    await choice.takeOver()
    #expect(phone.engine.folder == Phone.earlier)
    #expect(phone.engine.preparations == 0)
    #expect(phone.files.earlier != nil)

    phone.downloaded()
    choice.filesChanged()
    #expect(phone.engine.folder == Phone.earlier, "not before the new one is ready")
    #expect(await choice.polish("we all met tuesday", locale: locale).didPolish)
    // Nothing is made ready beside a dictation.
    phone.isDictating = true
    await choice.takeOver()
    #expect(phone.engine.folder == Phone.earlier)
    phone.isDictating = false

    var usedMeanwhile: [URL?] = []
    phone.engine.whilePreparing { usedMeanwhile.append(phone.engine.folder) }
    await choice.takeOver()
    #expect(usedMeanwhile == [Phone.earlier])
    #expect(phone.engine.folder == Phone.model)
    #expect(phone.engine.preparations == 1)
    #expect(phone.files.earlier == nil)
    #expect(choice.isChosen)
    #expect(choice.trouble == nil)
    #expect(phone.files.fetches == 0)
  }

  /// The app was ended after the new one was ready and before the old one went.
  @Test func anEarlierModelLeftBehindGoesAtTheNextLaunch() async throws {
    let phone = try Phone()
    phone.hasEarlierModel()
    phone.downloaded(prepared: true)
    let choice = phone.choice()
    #expect(phone.engine.folder == Phone.model)
    await choice.takeOver()
    #expect(phone.engine.preparations == 0)
    #expect(phone.files.earlier == nil)
  }

  /// Its copy cannot be made, or a memory warning ended it.
  @Test(arguments: [EG1Condition.failed, .unprepared])
  func anUpdateThatCannotStartLeavesTheOldModelPolishing(_ outcome: EG1Condition) async throws {
    let phone = try Phone()
    phone.hasEarlierModel()
    phone.downloaded()
    phone.engine.set(.unprepared, next: outcome)
    let choice = phone.choice()
    await choice.takeOver()
    #expect(phone.engine.folder == Phone.earlier)
    #expect(phone.files.earlier != nil)
    #expect(choice.trouble == nil)
    #expect(choice.updateCouldNotStart == (outcome == .failed))
    #expect(await choice.polish("we all met tuesday", locale: locale).didPolish)

    // A failure waits for the person. The other is tried again by itself.
    await choice.takeOver()
    #expect(phone.engine.preparations == (outcome == .failed ? 1 : 2))
    #expect(phone.choice().updateCouldNotStart == (outcome == .failed))

    phone.engine.set(outcome)
    await choice.tryAgain()
    #expect(phone.engine.folder == Phone.model)
    #expect(!choice.updateCouldNotStart)
    #expect(phone.files.earlier == nil)
  }

  @Test func onAfterAnUpdateItIsPreparedAgainAndStaysOn() async throws {
    let phone = try Phone()
    phone.downloaded()
    phone.settings.save(provider: .claude, onDevice: .on)
    let choice = phone.choice()
    await choice.takeOver()
    #expect(phone.engine.preparations == 1)
    #expect(choice.choice == .on)
    #expect(phone.files.drops == 1, "what it takes up is read again")
    await choice.takeOver()
    #expect(phone.files.drops == 1)
  }

  @Test func aCopyThatCannotBeMadeIsSaidAndCanBeTriedAgain() async throws {
    let phone = try Phone()
    let choice = phone.choice()
    await choice.choose()
    phone.downloaded()
    phone.engine.set(.unprepared, next: .failed)
    await choice.takeOver()
    #expect(choice.couldNotStart)
    #expect(choice.choice == .waiting)
    #expect(phone.settings.chosenModel == phone.company)
    await choice.tryAgain()
    #expect(!choice.couldNotStart)
    #expect(choice.choice == .on)
    #expect(phone.engine.preparations == 2)
  }

  /// The page said "Getting EG-1 ready" although nothing was going on any more.
  @Test func aPreparationThatAMemoryWarningEndedCanBeTriedAgain() async throws {
    let phone = try Phone()
    let choice = phone.choice()
    await choice.choose()
    phone.downloaded()
    phone.engine.set(.unprepared, next: .unprepared)
    await choice.takeOver()
    #expect(!choice.isPreparing)
    #expect(choice.trouble == .keyPolishes(.claude))
    #expect(choice.choice == .waiting)
    // Coming back to the app tries again by itself, and the page says that it does.
    phone.engine.set(.unprepared)
    var said: [EG1Choice.Trouble?] = []
    phone.engine.whilePreparing { said.append(choice.trouble) }
    await choice.takeOver()
    #expect(said == [nil])
    #expect(choice.trouble == nil)
    #expect(choice.choice == .on)
  }

  @Test func aModelRemovedWhileItWasPreparedIsNoTrouble() async throws {
    let phone = try Phone()
    let choice = phone.choice()
    await choice.choose()
    phone.downloaded()
    phone.engine.whilePreparing {
      phone.files.folder = nil
      phone.engine.use(modelAt: nil)
    }
    await choice.takeOver()
    #expect(choice.trouble == nil)
  }

  @Test func aLaunchAlreadyKnowsThatTheCopyFailed() throws {
    let phone = try Phone()
    phone.downloaded()
    phone.engine.set(.failed)
    #expect(phone.choice().couldNotStart)
  }

  @Test func aMemoryWarningLetsGoOfTheModelAndKeepsTheChoice() async throws {
    let phone = try Phone()
    phone.downloaded(prepared: true)
    let choice = phone.choice()
    await choice.choose()
    choice.memoryWarning()
    #expect(phone.engine.stops == 1)
    #expect(choice.choice == .on)
  }

  @Test(arguments: [CloudPolishProvider.claude, nil])
  func choosingSomethingElseWhileItIsOnLeavesIt(other: CloudPolishProvider?) async throws {
    let phone = try Phone()
    phone.downloaded(prepared: true)
    let choice = phone.choice()
    await choice.choose()
    #expect(choice.isChosen)
    #expect(phone.settings.chosenModel == nil)
    choice.choose(other)
    #expect(choice.choice == nil)
    #expect(phone.engine.stops == 1)
    #expect(phone.settings.chosenModel == (other == nil ? nil : phone.company))
    // Its files stay: chosen again, it needs no download.
    await choice.choose()
    #expect(choice.isChosen)
    #expect(phone.files.fetches == 0)
  }

  @Test(arguments: [CloudPolishProvider.openAI, nil])
  func choosingAwayFromWaitingEG1StopsEngineWithoutRemovingFiles(
    other: CloudPolishProvider?
  ) async throws {
    let phone = try Phone()
    let choice = phone.choice()
    await choice.choose()
    #expect(choice.choice == .waiting)
    choice.choose(other)
    #expect(choice.choice == nil)
    #expect(phone.engine.stops == 1)
    #expect(phone.files.removals == 0)
  }

  @Test(arguments: [CloudPolishProvider.claude, .openAI, nil])
  func choosingCloudOrOffWhenEG1WasNotChosenDoesNotStopEngine(
    other: CloudPolishProvider?
  ) throws {
    let phone = try Phone(company: .openAI)
    let choice = phone.choice()
    #expect(choice.choice == nil)
    choice.choose(other)
    #expect(phone.engine.stops == 0)
  }

  @Test(arguments: [CloudPolishProvider.openAI, nil])
  func choosingAwayFromAlwaysKeepEG1UnloadsRealEngineImmediately(
    other: CloudPolishProvider?
  ) async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let modelDir = root.appending(path: "revision-1")
    try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
    for name in EG1Folders.modelFiles {
      try Data(name.utf8).write(to: modelDir.appending(path: name))
    }

    let gone = AsyncStream.makeStream(of: Void.self)
    final class ProofModel: EG1Model {
      private let gone: AsyncStream<Void>.Continuation
      private var answerText = ""
      init(gone: AsyncStream<Void>.Continuation) { self.gone = gone }
      deinit { gone.yield() }
      func start(system: String, user: String, maxTokens: Int) -> Bool {
        answerText = EG1Engine.testText
        return true
      }
      func step() -> EG1Step { .stopped }
      var answer: String { answerText }
    }

    let folders = EG1Folders(cacheRoot: root, key: "test")
    let continuation = gone.continuation
    let engine = EG1Engine(
      folders: folders,
      loader: { _, prepared in
        FileManager.default.createFile(
          atPath: prepared.appending(path: "weights.static").path, contents: Data("copy".utf8))
        return ProofModel(gone: continuation)
      },
      idleDuration: { nil },
      allowsKeepLoaded: true)
    let polish = EG1Polish(engine: engine)
    let phone = try Phone()
    phone.files.folder = modelDir
    let choice = EG1Choice(
      engine: polish, files: phone.files, settings: phone.settings,
      isDictating: { phone.isDictating })

    await choice.choose()
    #expect(choice.choice == .on)
    #expect(await engine.isLoaded)

    var unloaded = gone.stream.makeAsyncIterator()
    // The load that only wrote the copy.
    await unloaded.next()

    let giveUp = Task {
      try await Task.sleep(for: .seconds(30))  // deadline-fallback: bounds the wait below
      continuation.finish()
    }
    defer { giveUp.cancel() }

    choice.choose(other)
    #expect(choice.choice == nil)
    #expect(await unloaded.next() != nil)
    #expect(await !engine.isLoaded)
  }

  /// Its copy cannot be made: what polished before goes on, the page says which, a second try says
  /// it again, and it can be removed.
  @Test(arguments: [CloudPolishProvider.claude, nil])
  func aCopyThatKeepsFailingLeavesTheKeyPolishingAndCanBeRemoved(
    key: CloudPolishProvider?
  ) async throws {
    let phone = try Phone(company: key)
    phone.downloaded()
    phone.engine.set(.unprepared, next: .failed)
    phone.engine.keepFailing()
    let choice = phone.choice()
    #expect(choice.trouble == nil)
    await choice.choose()
    let left: EG1Choice.Trouble = key.map(EG1Choice.Trouble.keyPolishes) ?? .tidiedOnly
    #expect(choice.choice == .waiting)
    #expect(choice.trouble == left)
    #expect(phone.settings.chosenModel == (key == nil ? nil : phone.company))
    await choice.tryAgain()
    #expect(phone.engine.preparations == 2)
    #expect(choice.trouble == left)
    await choice.remove()
    #expect(choice.trouble == nil)
    #expect(!choice.couldNotStart)
    #expect(choice.choice == nil)
    #expect(phone.files.removals == 1)
    #expect(phone.settings.chosenModel == (key == nil ? nil : phone.company))
  }

  /// Once it is on, no company gets the words, also when it can no longer start.
  @Test func onceOnAFailureNeverHandsTheWordsToTheKey() async throws {
    let phone = try Phone()
    phone.downloaded(prepared: true)
    let choice = phone.choice()
    await choice.choose()
    #expect(choice.isChosen)
    phone.engine.set(.unprepared, next: .failed)
    await choice.takeOver()
    #expect(choice.isChosen)
    #expect(choice.trouble == .tidiedOnly)
    #expect(phone.settings.chosenModel == nil)
  }
}
