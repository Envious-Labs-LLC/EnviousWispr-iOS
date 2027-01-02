import Foundation
import Synchronization
import Testing

@testable import EnviousWisprDictation

private let english = Locale(identifier: "en-US")
private let british = Locale(identifier: "en-GB")
private let spanish = Locale(identifier: "es-ES")
private let german = Locale(identifier: "de-DE")

/// A set of saved settings of its own for one test, gone when the test ends.
private final class Saved {
  let name = "language-tests-\(UUID().uuidString)"
  let defaults: UserDefaults

  init() throws { defaults = try #require(UserDefaults(suiteName: name)) }

  deinit { defaults.removePersistentDomain(forName: name) }

  func choice(iPhone: Locale = english) -> SpeechChoice {
    SpeechChoice(defaults: defaults, preferred: iPhone)
  }
}

struct SpeechChoiceTests {
  private let saved: Saved

  init() throws { saved = try Saved() }

  @Test func followsTheIPhoneUntilSomethingIsPicked() {
    #expect(saved.choice(iPhone: spanish).current.bcp47 == "es-ES")
    #expect(saved.choice(iPhone: german).current.bcp47 == "de-DE")
    #expect(saved.choice().languages.isEmpty)
  }

  /// A language set for the app alone may not reach the keyboard's process.
  @Test func theKeyboardListensInTheLanguageTheAppShows() {
    saved.choice(iPhone: spanish).noteIPhoneLanguage()
    let keyboard = saved.choice(iPhone: english)
    #expect(keyboard.current.bcp47 == "es-ES")
  }

  @Test func perAppOverridePreservesExistingIPhoneLanguage() {
    saved.choice(iPhone: spanish).noteIPhoneLanguage()
    let french = Locale(identifier: "fr-FR")
    let appWithOverride = SpeechChoice(
      defaults: saved.defaults,
      preferred: french,
      hasPerAppLanguageOverride: { true },
      globalPreferredLanguage: { english }
    )
    appWithOverride.noteIPhoneLanguage()
    #expect(appWithOverride.iPhoneLanguage.bcp47 == "es-ES")
    #expect(saved.choice(iPhone: french).current.bcp47 == "es-ES")
  }

  @Test func perAppOverrideSeedsFreshInstallFromGlobalLanguage() {
    let french = Locale(identifier: "fr-FR")
    let appWithOverride = SpeechChoice(
      defaults: saved.defaults,
      preferred: french,
      hasPerAppLanguageOverride: { true },
      globalPreferredLanguage: { spanish }
    )
    appWithOverride.noteIPhoneLanguage()
    #expect(appWithOverride.iPhoneLanguage.bcp47 == "es-ES")
    #expect(saved.choice(iPhone: french).current.bcp47 == "es-ES")
  }

  @Test func perAppOverrideLeavesUnwrittenWhenGlobalLanguageUnavailable() {
    let french = Locale(identifier: "fr-FR")
    let appWithOverride = SpeechChoice(
      defaults: saved.defaults,
      preferred: french,
      hasPerAppLanguageOverride: { true },
      globalPreferredLanguage: { nil }
    )
    appWithOverride.noteIPhoneLanguage()
    #expect(saved.defaults.string(forKey: "speech.iPhoneLanguage") == nil)
    #expect(appWithOverride.iPhoneLanguage.bcp47 == "fr-FR")
  }

  @Test func defaultOverrideCheckIgnoresGlobalDomainFallback() {
    // Only argument/app-persistent/current-app CFPreferences trigger true; NSGlobalDomain alone does not.
    let hasArgumentOverride =
      UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["AppleLanguages"]
      != nil
    let hasBundleOverride =
      Bundle.main.bundleIdentifier.flatMap {
        UserDefaults.standard.persistentDomain(forName: $0)?["AppleLanguages"]
      } != nil
    let hasCFPrefOverride =
      CFPreferencesCopyValue(
        "AppleLanguages" as CFString,
        kCFPreferencesCurrentApplication,
        kCFPreferencesCurrentUser,
        kCFPreferencesAnyHost
      ) != nil
    #expect(
      SpeechChoice.defaultHasPerAppLanguageOverride()
        == (hasArgumentOverride || hasBundleOverride || hasCFPrefOverride)
    )
  }

  @Test func aSecondLanguageStaysBesideTheFirst() {
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    #expect(choice.languages.map(\.bcp47) == ["en-US", "es-ES"])
    #expect(choice.current.bcp47 == "es-ES")
    choice.use(english, beside: english)
    #expect(choice.languages.map(\.bcp47) == ["en-US", "es-ES"], "the order does not change")
    #expect(choice.current.bcp47 == "en-US")
  }

  @Test func holdsThreeAndNoMore() {
    let choice = saved.choice()
    for locale in [spanish, german, british] { choice.use(locale, beside: english) }
    #expect(choice.languages.map(\.bcp47) == ["en-US", "es-ES", "de-DE"])
    #expect(choice.current.bcp47 == "de-DE")
  }

  @Test func withOnlyTheIPhonesLanguageLeftItFollowsTheIPhoneAgain() {
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    choice.remove(spanish, iPhone: english)
    #expect(choice.languages.isEmpty)
    #expect(saved.choice(iPhone: german).current.bcp47 == "de-DE")
  }

  @Test func removingTheLanguageInUseUsesAnother() {
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    choice.use(german)
    choice.remove(german, iPhone: english)
    #expect(choice.current.bcp47 == "en-US")
    #expect(choice.languages.map(\.bcp47) == ["en-US", "es-ES"])
  }
}

struct LanguageSwitchTests {
  private func button(
    _ current: Locale, _ languages: [Locale], downloaded: [Locale]? = nil
  ) -> LanguageSwitch? {
    LanguageSwitch(
      current: current, languages: languages,
      downloaded: Set((downloaded ?? languages).map(\.bcp47)))
  }

  @Test func oneLanguageNeedsNoButton() {
    #expect(button(english, [english]) == nil)
    #expect(button(english, []) == nil)
  }

  @Test func showsTheLanguageInItsOwnWordsAndSaysItInTheApps() throws {
    let button = try #require(button(spanish, [english, spanish]))
    #expect(button.title == "Español")
    #expect(button.spokenName == "Language: Spanish")
    #expect(button.next.bcp47 == "en-US")
  }

  @Test func namesTheRegionOnlyWhenTwoShareALanguage() {
    let languages = [english, british, spanish]
    #expect(button(english, languages)?.title == "English (US)")
    #expect(button(british, languages)?.title == "English (UK)")
    #expect(button(british, languages)?.spokenName == "Language: English, United Kingdom")
    #expect(button(spanish, languages)?.title == "Español")
  }

  @Test func localizesSpokenNameAcrossSupportedAppLocales() throws {
    let languages = [english, british, spanish]
    let deSingle = try #require(
      LanguageSwitch(
        current: spanish,
        languages: [english, spanish],
        downloaded: ["en-US", "es-ES"],
        appLocale: Locale(identifier: "de")
      )
    )
    #expect(deSingle.title == "Español")
    #expect(deSingle.spokenName == "Sprache: Spanisch")

    let deRegion = try #require(
      LanguageSwitch(
        current: british,
        languages: languages,
        downloaded: Set(languages.map(\.bcp47)),
        appLocale: Locale(identifier: "de")
      )
    )
    #expect(deRegion.title == "English (UK)")
    #expect(deRegion.spokenName == "Sprache: Englisch, Vereinigtes Königreich")

    let frSingle = try #require(
      LanguageSwitch(
        current: spanish,
        languages: [english, spanish],
        downloaded: ["en-US", "es-ES"],
        appLocale: Locale(identifier: "fr")
      )
    )
    #expect(frSingle.spokenName == "Langue\u{00a0}: espagnol")

    let esSingle = try #require(
      LanguageSwitch(
        current: german,
        languages: [english, german],
        downloaded: ["en-US", "de-DE"],
        appLocale: Locale(identifier: "es")
      )
    )
    #expect(esSingle.spokenName == "Idioma: alemán")
  }

  @Test func goesRoundThoseOnTheIPhone() {
    let languages = [english, spanish, german]
    #expect(button(english, languages)?.next.bcp47 == "es-ES")
    #expect(button(german, languages)?.next.bcp47 == "en-US")
    #expect(button(english, languages, downloaded: [english, german])?.next.bcp47 == "de-DE")
    #expect(button(english, languages, downloaded: [english]) == nil)
  }
}

struct DownloadProblemTests {
  @Test(
    arguments: [
      (NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet), .offline),
      (NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError), .noSpace),
      (
        NSError(
          domain: "Apple", code: 1,
          userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
          ]), .noSpace
      ),
      (NSError(domain: "Apple", code: 1), .other),
    ] as [(NSError, DownloadProblem)])
  func saysWhy(error: NSError, expected: DownloadProblem) {
    #expect(DownloadProblem(error, isOnline: true) == expected)
  }

  @Test func anUnknownFailureWithoutANetworkIsTheNetwork() {
    #expect(DownloadProblem(NSError(domain: "Apple", code: 1), isOnline: false) == .offline)
  }
}

struct AppleLanguagesTests {
  /// Both engines know German, but only the older one has its files here.
  private let apple = AppleLanguages {
    AppleLanguages.Engines(
      speechSupported: [english, german], speechInstalled: [english],
      dictationInstalled: [german, spanish])
  }

  @Test func theKeyboardSwitchesToALanguageThatOnlyTheOlderEngineHas() async {
    let button = LanguageSwitch(
      current: english, languages: [english, german], downloaded: await apple.downloaded())
    #expect(button?.next.bcp47 == "de-DE")
  }

  @Test func aLanguageIsCompleteWithTheFilesOfItsBestEngine() async {
    #expect(await apple.complete() == ["en-US", "es-ES"])
  }
}

/// Apple's side, told what to do by each test.
private final class FakeLanguages: SpeechLanguageSource {
  private struct State {
    var downloaded: Set<String>
    var arriving: Set<String> = []
    var failure: NSError?
    var failures: [String: NSError] = [:]
    var downloads: [String] = []
    var says: [@Sendable (Double) -> Void] = []
  }
  private let state: Mutex<State>
  private let pause: ManualPause?
  /// Holds back Apple's answer about which files are there.
  private let answer: ManualPause?
  private let all = [english, british, spanish, german]
  /// Only an older engine has the files of these.
  private let older: Set<String>

  var downloads: [String] { state.withLock { $0.downloads } }

  init(
    downloaded: [Locale] = [english], older: [Locale] = [], pause: ManualPause? = nil,
    answer: ManualPause? = nil
  ) {
    state = Mutex(State(downloaded: Set(downloaded.map(\.bcp47))))
    self.older = Set(older.map(\.bcp47))
    self.pause = pause
    self.answer = answer
  }

  func fail(with error: NSError?) { state.withLock { $0.failure = error } }
  func fail(_ locale: Locale, with error: NSError?) {
    state.withLock { $0.failures[locale.bcp47] = error }
  }
  func begin(_ locale: Locale) { state.withLock { _ = $0.arriving.insert(locale.bcp47) } }
  func arrive(_ locale: Locale) { state.withLock { _ = $0.downloaded.insert(locale.bcp47) } }
  func lose(_ locale: Locale) { state.withLock { _ = $0.downloaded.remove(locale.bcp47) } }

  /// How far a download, the first being 0, says it got.
  func move(_ download: Int, to fraction: Double) {
    state.withLock { $0.says[download] }(fraction)
  }

  func supported() async -> [Locale] { all }

  func heard(as locale: Locale) async -> Locale? {
    all.first { $0.bcp47 == locale.bcp47 }
      ?? all.first { $0.language.languageCode == locale.language.languageCode }
  }

  func downloaded() async -> Set<String> { await complete().union(older) }

  func complete() async -> Set<String> {
    try? await answer?(.seconds(1))
    return state.withLock { $0.downloaded }
  }

  func readiness(of locale: Locale) async -> SpeechLanguage.Readiness {
    state.withLock { state in
      if state.downloaded.contains(locale.bcp47) { return .ready }
      return state.arriving.contains(locale.bcp47) ? .downloading : .needsDownload
    }
  }

  func download(
    _ locale: Locale, keeping: [Locale], progress: @escaping @Sendable (Double) -> Void
  ) async throws {
    state.withLock {
      $0.downloads.append(locale.bcp47)
      $0.says.append(progress)
    }
    progress(0.5)
    try await pause?(.seconds(1))
    if let failure = state.withLock({ $0.failures[locale.bcp47] ?? $0.failure }) {
      throw failure
    }
    arrive(locale)
  }
}

@MainActor struct LanguageListTests {
  private let saved: Saved

  init() throws { saved = try Saved() }

  private func list(_ source: FakeLanguages, iPhone: Locale = english) -> LanguageList {
    LanguageList(choice: saved.choice(iPhone: iPhone), source: source, isOnline: { true })
  }

  private func list(
    _ source: FakeLanguages, iPhone: Locale = english, clock: ManualClock, isOnline: Bool = true
  ) -> LanguageList {
    LanguageList(
      choice: saved.choice(iPhone: iPhone), source: source, isOnline: { isOnline },
      pause: { try await clock.pause(for: $0) })
  }

  @Test func asksForNothingWhenTheIPhonesLanguageIsThere() async {
    let list = list(FakeLanguages())
    await list.refresh()
    #expect(list.need == .nothing)
    #expect(list.yours.map(\.bcp47) == ["en-US"])
    #expect(!list.canRemove)
  }

  /// Apple can take seconds to answer after a start, and the page was empty until then.
  @Test func showsWhatWasPickedBeforeAppleAnswersAndLetsItGo() async {
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    choice.use(german)
    let list = list(FakeLanguages())
    #expect(!list.hasRead)
    #expect(list.yours.map(\.bcp47) == ["en-US", "es-ES", "de-DE"])
    #expect(list.current.bcp47 == "de-DE")
    await list.remove(german)
    #expect(list.hasRead)
    #expect(list.yours.map(\.bcp47) == ["en-US", "es-ES"])
  }

  @Test func aPickIsHeardAtOnceBeforeAppleAnswers() async {
    saved.choice().use(spanish, beside: english)
    let source = FakeLanguages(downloaded: [english, spanish])
    let list = list(source)
    #expect(await list.use(english))
    #expect(saved.choice().current.bcp47 == "en-US")
    #expect(source.downloads.isEmpty)
  }

  /// Apple can take seconds to answer after a start, and the button to switch was missing.
  @Test func offersTheOtherPickedLanguageUntilAppleSaysItIsGone() async {
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    choice.use(english)
    let answer = ManualPause()
    // Apple threw the Spanish files away.
    let list = list(FakeLanguages(answer: answer))
    func button() -> LanguageSwitch? {
      LanguageSwitch(current: choice.current, languages: choice.languages, downloaded: list.usable)
    }
    let reading = Task { await list.refresh() }
    #expect(button()?.next.bcp47 == "es-ES")
    #expect(list.usable == ["en-US", "es-ES"], "nothing that was never picked")
    answer.elapse(.seconds(1))
    await reading.value
    #expect(button() == nil)
    #expect(list.need(of: spanish) == .download)
  }

  @Test func offersTheFilesOfTheBestEngineBesideThoseOfAnOlderOne() async {
    let list = list(FakeLanguages(older: [german]))
    await list.refresh()
    #expect(list.need(of: german) == .download)
  }

  /// Apple hears Canadian English as another English here.
  @Test func theLastPickCanGoBeforeAppleAnswers() async {
    saved.choice().use(spanish, beside: english)
    let list = list(FakeLanguages(), iPhone: Locale(identifier: "en-CA"))
    await list.remove(spanish)
    #expect(list.yours.map(\.bcp47) == ["en-US"])
    #expect(saved.choice().languages.isEmpty, "it follows the iPhone again")
  }

  /// The app was closed after a removal, before Apple had named the iPhone's language.
  @Test func theIPhonesLanguageAloneIsNoLongerAPickAfterAStart() async {
    saved.choice().add(english)
    let list = list(FakeLanguages())
    await list.refresh()
    #expect(saved.choice().languages.isEmpty)
    #expect(list.yours.map(\.bcp47) == ["en-US"])
    #expect(!list.canRemove)
  }

  @Test func asksToDownloadTheIPhonesLanguage() async {
    let source = FakeLanguages()
    let list = list(source, iPhone: spanish)
    await list.refresh()
    #expect(list.need == .download)
    #expect(list.current.bcp47 == "es-ES")
    #expect(await list.download(spanish))
    #expect(list.need == .nothing)
    #expect(saved.choice().languages.isEmpty, "the iPhone's language alone is not a pick")
  }

  @Test func showsTheLanguageTheKeyboardSwitchedTo() async {
    saved.choice().use(spanish, beside: english)
    let list = list(FakeLanguages(downloaded: [english, spanish]))
    await list.refresh()
    #expect(list.current.bcp47 == "es-ES")
    // The keyboard writes the same settings from its own process.
    saved.choice().use(english)
    list.reread()
    #expect(list.current.bcp47 == "en-US")
  }

  @Test func offersTheListWhenAppleCannotWriteTheIPhonesLanguage() async {
    let list = list(FakeLanguages(), iPhone: Locale(identifier: "tlh"))
    await list.refresh()
    #expect(list.need == .unsupported)
    #expect(await list.use(english))
    #expect(list.need == .nothing)
    #expect(list.yours.map(\.bcp47) == ["en-US"])
  }

  @Test func showsHowFarADownloadGot() async {
    let pause = ManualPause()
    let list = list(FakeLanguages(pause: pause), iPhone: spanish)
    await list.refresh()
    let done = Task { await list.download(spanish) }
    #expect(await eventually { list.need == .downloading(0.5) })
    pause.elapse(.seconds(1))
    #expect(await done.value)
    #expect(list.need == .nothing)
  }

  /// The first setup showed a bare spinner for as long as Apple took.
  @Test func saysThatAppleTakesLongToAnswerUntilItDoes() async {
    let (clock, answer) = (ManualClock(), ManualPause())
    let list = list(FakeLanguages(answer: answer), clock: clock)
    let reading = Task { await list.refresh() }
    #expect(await eventually { clock.begun[.seconds(10)] == 1 })
    clock.advance(by: .seconds(9))
    #expect(!list.isAnswerLate)
    clock.advance(by: .seconds(1))
    #expect(await eventually { list.isAnswerLate })
    #expect(!list.hasRead)
    answer.elapse(.seconds(1))
    await reading.value
    #expect(list.hasRead)
    #expect(!list.isAnswerLate)
  }

  /// The bar stayed where it was, with nothing to tap.
  @Test func aDownloadThatStandsStillCanBeTriedAgain() async throws {
    let (clock, pause) = (ManualClock(), ManualPause())
    let source = FakeLanguages(pause: pause)
    let list = list(source, iPhone: spanish, clock: clock)
    await list.refresh()
    let first = Task { await list.download(spanish) }
    // From the start, and again from the half that it says at once.
    #expect(await eventually { clock.begun[.seconds(30)] == 2 })
    #expect(list.need == .downloading(0.5))
    clock.advance(by: .seconds(30))
    // Without it the first never ends, and neither would this test.
    try #require(await eventually { list.need == .failed(.stalled) })
    let second = Task { await list.download(spanish) }
    #expect(await first.value == false)
    #expect(await eventually { list.need == .downloading(0.5) })
    // The one given up has no say in how far the new one is.
    source.move(0, to: 0.9)
    source.move(1, to: 0.6)
    #expect(await eventually { list.need == .downloading(0.6) })
    pause.elapse(.seconds(1))
    #expect(await second.value)
    #expect(list.need == .nothing)
    #expect(source.downloads == ["es-ES", "es-ES"])
  }

  @Test func aSlowDownloadThatStillMovesIsLeftAlone() async {
    let (clock, pause) = (ManualClock(), ManualPause())
    let source = FakeLanguages(pause: pause)
    let list = list(source, iPhone: spanish, clock: clock)
    await list.refresh()
    let done = Task { await list.download(spanish) }
    #expect(await eventually { clock.begun[.seconds(30)] == 2 })
    for (count, fraction) in [(3, 0.6), (4, 0.7)] {
      clock.advance(by: .seconds(29))
      source.move(0, to: fraction)
      #expect(await eventually { clock.begun[.seconds(30)] == count })
      #expect(list.need == .downloading(fraction))
    }
    #expect(clock.ranOut == 0, "each move starts the wait again")
    // Saying the same again is not moving.
    clock.advance(by: .seconds(29))
    source.move(0, to: 0.7)
    clock.advance(by: .seconds(1))
    #expect(await eventually { list.need == .failed(.stalled) })
    // Apple went on after all, and nobody had to tap.
    source.move(0, to: 0.8)
    #expect(await eventually { list.need == .downloading(0.8) })
    pause.elapse(.seconds(1))
    #expect(await done.value)
    #expect(source.downloads == ["es-ES"])
  }

  @Test func aDownloadThatStandsStillWithoutANetworkSaysThat() async {
    let (clock, pause) = (ManualClock(), ManualPause())
    let source = FakeLanguages(pause: pause)
    let list = list(source, iPhone: spanish, clock: clock, isOnline: false)
    await list.refresh()
    let download = Task { await list.download(spanish) }
    #expect(await eventually { clock.begun[.seconds(30)] == 2 })
    clock.advance(by: .seconds(30))
    #expect(await eventually { list.need == .failed(.offline) })
    // Apple finished it, and only its list says so.
    source.arrive(spanish)
    await list.refresh()
    #expect(list.need == .nothing)
    pause.elapse(.seconds(1))
    #expect(await download.value)
  }

  /// The page said "Downloading from Apple" until the person left the app and came back.
  @Test func noticesWhenAppleFinishesADownloadItBeganByItself() async {
    let source = FakeLanguages(downloaded: [])
    source.begin(english)
    let pause = ManualPause()
    let list = LanguageList(
      choice: saved.choice(), source: source, isOnline: { true }, pause: pause.callAsFunction)
    await list.refresh()
    #expect(list.need == .downloading(nil))
    source.arrive(english)
    pause.elapse(.seconds(2))
    #expect(await eventually { list.need == .nothing })
  }

  @Test(arguments: [
    (NSURLErrorDomain, NSURLErrorNotConnectedToInternet, DownloadProblem.offline),
    (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError, DownloadProblem.noSpace),
    ("Apple", 1, DownloadProblem.other),
  ])
  func keepsSayingWhyUntilItWorks(domain: String, code: Int, problem: DownloadProblem) async {
    let source = FakeLanguages()
    let list = list(source, iPhone: spanish)
    await list.refresh()
    source.fail(with: NSError(domain: domain, code: code))
    #expect(await list.download(spanish) == false)
    #expect(list.need == .failed(problem))
    // Coming back to the app must not forget it while the files are still missing.
    await list.refresh()
    #expect(list.need == .failed(problem))
    source.arrive(spanish)
    await list.refresh()
    #expect(list.need == .nothing)
  }

  @Test func aLanguageThatDidNotDownloadIsNotPicked() async {
    let source = FakeLanguages()
    let list = list(source)
    await list.refresh()
    source.fail(with: NSError(domain: "Apple", code: 1))
    #expect(await list.use(spanish) == false)
    #expect(list.current.bcp47 == "en-US")
    #expect(list.problems["es-ES"] == .other)
    source.fail(with: nil)
    #expect(await list.use(spanish))
    #expect(list.current.bcp47 == "es-ES")
    #expect(list.yours.map(\.bcp47) == ["en-US", "es-ES"])
    #expect(list.problems.isEmpty)
    #expect(source.downloads == ["es-ES", "es-ES"])
  }

  @Test func aDownloadThatEndsAfterALaterTapOnlyAddsItsLanguage() async {
    let pause = ManualPause()
    let list = list(FakeLanguages(downloaded: [english, spanish], pause: pause))
    await list.refresh()
    let slow = Task { await list.use(german) }
    #expect(await eventually { list.need(of: german) == .downloading(0.5) })
    #expect(await list.use(spanish))
    pause.elapse(.seconds(1))
    #expect(await slow.value == false)
    #expect(list.current.bcp47 == "es-ES")
    #expect(list.yours.map(\.bcp47) == ["en-US", "es-ES", "de-DE"])
  }

  @Test func aSwitchOnTheKeyboardWinsOverADownloadThatEndsLater() async {
    let pause = ManualPause()
    saved.choice().use(spanish, beside: english)
    let list = list(FakeLanguages(downloaded: [english, spanish], pause: pause))
    await list.refresh()
    let slow = Task { await list.use(german) }
    #expect(await eventually { list.need(of: german) == .downloading(0.5) })
    // The keyboard writes the same settings from its own process.
    saved.choice().use(english)
    pause.elapse(.seconds(1))
    #expect(await slow.value == false)
    #expect(saved.choice().current.bcp47 == "en-US")
    #expect(saved.choice().languages.map(\.bcp47) == ["en-US", "es-ES", "de-DE"])
  }

  @Test func aSecondTapOnADownloadingLanguageStillPicksIt() async {
    let pause = ManualPause()
    let list = list(FakeLanguages(pause: pause))
    await list.refresh()
    let slow = Task { await list.use(german) }
    #expect(await eventually { list.need(of: german) == .downloading(0.5) })
    #expect(await list.use(german) == false)
    pause.elapse(.seconds(1))
    #expect(await slow.value)
    #expect(list.current.bcp47 == "de-DE")
  }

  @Test func aLanguageSwipedAwayWhileItDownloadsStaysAway() async {
    let pause = ManualPause()
    saved.choice().use(german, beside: english)
    let list = list(FakeLanguages(pause: pause))
    await list.refresh()
    let slow = Task { await list.use(german) }
    #expect(await eventually { list.need(of: german) == .downloading(0.5) })
    await list.remove(german)
    pause.elapse(.seconds(1))
    #expect(await slow.value == false)
    #expect(list.yours.map(\.bcp47) == ["en-US"])
    #expect(saved.choice().languages.isEmpty)
  }

  @Test func anotherLanguageTakesThePlaceOfOneAndIsListenedIn() async {
    let list = listOfThree(FakeLanguages(downloaded: [english, spanish, german, british]))
    await list.refresh()
    #expect(await list.use(british, insteadOf: spanish))
    #expect(list.yours.map(\.bcp47) == ["en-US", "en-GB", "de-DE"])
    #expect(list.current.bcp47 == "en-GB")
  }

  @Test func theOldLanguageStaysWhenTheNewOneDoesNotDownload() async {
    let source = FakeLanguages(downloaded: [english, spanish, german])
    let list = listOfThree(source)
    await list.refresh()
    source.fail(with: NSError(domain: "Apple", code: 1))
    #expect(await list.use(british, insteadOf: spanish) == false)
    #expect(list.yours.map(\.bcp47) == ["en-US", "es-ES", "de-DE"])
    #expect(list.current.bcp47 == "de-DE")
  }

  @Test(arguments: [
    // The one chosen meanwhile stays in use, unless it is the one that goes.
    (chosen: english, current: "en-US"), (chosen: spanish, current: "en-GB"),
  ])
  func aLaterChoiceWinsOverASlowReplacement(chosen: Locale, current: String) async {
    let pause = ManualPause()
    let list = listOfThree(FakeLanguages(downloaded: [english, spanish, german], pause: pause))
    await list.refresh()
    let slow = Task { await list.use(british, insteadOf: spanish) }
    #expect(await eventually { list.need(of: british) == .downloading(0.5) })
    #expect(list.yours.map(\.bcp47) == ["en-US", "es-ES", "de-DE"])
    #expect(await list.use(chosen))
    pause.elapse(.seconds(1))
    _ = await slow.value
    #expect(list.yours.map(\.bcp47) == ["en-US", "en-GB", "de-DE"])
    #expect(list.current.bcp47 == current)
  }

  @Test func theLastPlaceChosenForADownloadingLanguageIsTheOneItTakes() async {
    let pause = ManualPause()
    let list = listOfThree(FakeLanguages(downloaded: [english, spanish, german], pause: pause))
    await list.refresh()
    let slow = Task { await list.use(british, insteadOf: spanish) }
    #expect(await eventually { list.need(of: british) == .downloading(0.5) })
    #expect(await list.use(british, insteadOf: german) == false)
    pause.elapse(.seconds(1))
    #expect(await slow.value)
    #expect(list.yours.map(\.bcp47) == ["en-US", "es-ES", "en-GB"])
  }

  /// English, Spanish and German, listening in German.
  private func listOfThree(_ source: FakeLanguages) -> LanguageList {
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    choice.use(german)
    return list(source)
  }

  @Test func aLanguageAddedAgainDoesNotTakeOver() async {
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    choice.remove(spanish, iPhone: english)
    choice.add(spanish, beside: english)
    #expect(choice.current.bcp47 == "en-US")
  }

  @Test func saysSoWhenAppleThrewTheFilesAway() async {
    let source = FakeLanguages(downloaded: [english, spanish])
    let list = list(source)
    await list.refresh()
    #expect(await list.use(spanish))
    source.lose(spanish)
    await list.refresh()
    #expect(list.need == .download)
  }

  @Test func failedLanguagesTracksFailedAndExcludesDownloadedOrArriving() async {
    let source = FakeLanguages(downloaded: [english])
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    choice.use(german)
    let list = list(source)
    await list.refresh()

    source.fail(spanish, with: NSError(domain: "Apple", code: 1))
    source.fail(
      german, with: NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet))
    #expect(await list.download(spanish) == false)
    #expect(await list.download(german) == false)
    #expect(list.failedLanguages.map(\.bcp47) == ["es-ES", "de-DE"])

    // Arriving takes precedence over an older failure for the same locale.
    source.begin(spanish)
    await list.refresh()
    #expect(list.need(of: spanish) == .downloading(nil))
    #expect(list.failedLanguages.map(\.bcp47) == ["de-DE"])

    source.arrive(german)
    await list.refresh()
    #expect(list.failedLanguages.isEmpty)
  }

  @Test func retryFailedRecoversAllAndSupportsPartialRecovery() async {
    let source = FakeLanguages(downloaded: [english])
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    choice.use(german)
    let list = list(source)
    await list.refresh()

    let error = NSError(domain: "Apple", code: 1)
    source.fail(spanish, with: error)
    source.fail(german, with: error)
    #expect(await list.download(spanish) == false)
    #expect(await list.download(german) == false)
    #expect(list.failedLanguages.map(\.bcp47) == ["es-ES", "de-DE"])

    // Partial recovery: Spanish succeeds while German still fails.
    source.fail(spanish, with: nil)
    #expect(await list.retryFailed() == 1)
    #expect(list.need(of: spanish) == .nothing)
    #expect(list.failedLanguages.map(\.bcp47) == ["de-DE"])
    #expect(!list.isRetryingFailed)

    // Full recovery of remaining failed language.
    source.fail(german, with: nil)
    #expect(await list.retryFailed() == 1)
    #expect(list.failedLanguages.isEmpty)
    #expect(list.need(of: german) == .nothing)
    #expect(await list.retryFailed() == 0)
  }

  @Test func retryFailedGuardsConcurrentReentry() async {
    let pause = ManualPause()
    let source = FakeLanguages(downloaded: [english], pause: pause)
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    choice.use(german)
    let list = list(source)
    await list.refresh()

    source.fail(with: NSError(domain: "Apple", code: 1))
    let firstFail = Task { await list.download(spanish) }
    pause.elapse(.seconds(1))
    #expect(await firstFail.value == false)
    let secondFail = Task { await list.download(german) }
    pause.elapse(.seconds(1))
    #expect(await secondFail.value == false)
    #expect(list.failedLanguages.map(\.bcp47) == ["es-ES", "de-DE"])

    source.fail(with: nil)
    let retrying = Task { await list.retryFailed() }
    #expect(
      await eventually { list.isRetryingFailed && list.need(of: spanish) == .downloading(0.5) })
    #expect(await list.retryFailed() == 0)
    #expect(source.downloads == ["es-ES", "de-DE", "es-ES"])

    pause.elapse(.seconds(1))
    #expect(await eventually { list.need(of: german) == .downloading(0.5) })
    pause.elapse(.seconds(1))
    #expect(await retrying.value == 2)
    #expect(!list.isRetryingFailed)
    #expect(source.downloads == ["es-ES", "de-DE", "es-ES", "de-DE"])
  }

  @Test func retryFailedSkipsLocaleRemovedMidBatch() async {
    let pause = ManualPause()
    let source = FakeLanguages(downloaded: [english], pause: pause)
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    choice.use(german)
    let list = list(source)
    await list.refresh()

    source.fail(with: NSError(domain: "Apple", code: 1))
    let firstFail = Task { await list.download(spanish) }
    pause.elapse(.seconds(1))
    #expect(await firstFail.value == false)
    let secondFail = Task { await list.download(german) }
    pause.elapse(.seconds(1))
    #expect(await secondFail.value == false)

    source.fail(with: nil)
    let retrying = Task { await list.retryFailed() }
    #expect(
      await eventually { list.isRetryingFailed && list.need(of: spanish) == .downloading(0.5) })

    await list.remove(german)
    #expect(!list.yours.contains { $0.bcp47 == "de-DE" })
    pause.elapse(.seconds(1))
    #expect(await retrying.value == 1)
    #expect(source.downloads == ["es-ES", "de-DE", "es-ES"])
  }

  @Test func retryFailedDoesNotCountSupersededStalledDownloadAsRecovered() async throws {
    let (clock, pause) = (ManualClock(), ManualPause())
    let source = FakeLanguages(downloaded: [english], pause: pause)
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    let list = list(source, clock: clock)
    await list.refresh()

    source.fail(with: NSError(domain: "Apple", code: 1))
    let initial = Task { await list.download(spanish) }
    #expect(await eventually { clock.begun[.seconds(30)] == 2 })
    pause.elapse(.seconds(1))
    #expect(await initial.value == false)

    source.fail(with: nil)
    let retrying = Task { await list.retryFailed() }
    #expect(await eventually { list.isRetryingFailed && clock.begun[.seconds(30)] == 4 })
    clock.advance(by: .seconds(30))
    try #require(await eventually { list.need(of: spanish) == .failed(.stalled) })

    // Supersede the stalled retry with a fresh download that later fails.
    source.fail(with: NSError(domain: "Apple", code: 1))
    let replacement = Task { await list.download(spanish) }
    #expect(await eventually { clock.begun[.seconds(30)] == 6 })
    #expect(await retrying.value == 0)
    #expect(!list.isRetryingFailed)

    pause.elapse(.seconds(1))
    #expect(await replacement.value == false)
    #expect(list.need(of: spanish) == .failed(.other))
  }

  @Test func retryFailedStopsWhenTaskIsCancelled() async {
    let pause = ManualPause()
    let source = FakeLanguages(downloaded: [english], pause: pause)
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    choice.use(german)
    let list = list(source)
    await list.refresh()

    source.fail(with: NSError(domain: "Apple", code: 1))
    let firstFail = Task { await list.download(spanish) }
    pause.elapse(.seconds(1))
    #expect(await firstFail.value == false)
    let secondFail = Task { await list.download(german) }
    pause.elapse(.seconds(1))
    #expect(await secondFail.value == false)

    source.fail(with: nil)
    let retrying = Task { await list.retryFailed() }
    #expect(
      await eventually { list.isRetryingFailed && list.need(of: spanish) == .downloading(0.5) })
    retrying.cancel()

    #expect(await retrying.value == 0)
    #expect(!list.isRetryingFailed)
    #expect(source.downloads == ["es-ES", "de-DE", "es-ES"])
    #expect(list.failed.map(\.locale.bcp47) == ["es-ES", "de-DE"])
  }

  @Test(arguments: [true, false])
  func retryFailedSettlesWhenWatchdogMarksStalledOrOfflineAndAdvances(online: Bool) async throws {
    let expectedProblem: DownloadProblem = online ? .stalled : .offline
    let (clock, pause) = (ManualClock(), ManualPause())
    let source = FakeLanguages(downloaded: [english], pause: pause)
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    choice.use(german)
    let list = list(source, clock: clock, isOnline: online)
    await list.refresh()

    source.fail(with: NSError(domain: "Apple", code: 1))
    let firstFail = Task { await list.download(spanish) }
    #expect(await eventually { clock.begun[.seconds(30)] == 2 })
    pause.elapse(.seconds(1))
    #expect(await firstFail.value == false)
    let secondFail = Task { await list.download(german) }
    #expect(await eventually { clock.begun[.seconds(30)] == 4 })
    pause.elapse(.seconds(1))
    #expect(await secondFail.value == false)

    source.fail(with: nil)
    let retrying = Task { await list.retryFailed() }
    #expect(await eventually { list.isRetryingFailed && clock.begun[.seconds(30)] == 6 })

    clock.advance(by: .seconds(30))
    try #require(await eventually { list.need(of: spanish) == .failed(expectedProblem) })
    #expect(await eventually { clock.begun[.seconds(30)] == 8 })
    #expect(list.need(of: german) == .downloading(0.5))

    // Let Spanish's abandoned background task throw and German finish cleanly.
    source.fail(spanish, with: NSError(domain: "Apple", code: 1))
    pause.elapse(.seconds(1))
    pause.elapse(.seconds(1))

    #expect(await retrying.value == 1)
    #expect(!list.isRetryingFailed)
    #expect(list.need(of: german) == .nothing)
    #expect(list.failed.map(\.locale.bcp47) == ["es-ES"])
  }

  @Test func retryFailedSelectsLanguageTappedMidBatchAndIgnoresStaleTap() async {
    let pause = ManualPause()
    let source = FakeLanguages(downloaded: [english], pause: pause)
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    choice.use(german)
    let list = list(source)
    await list.refresh()
    #expect(list.current.bcp47 == "de-DE")

    // Pre-retry tap that failed must not hijack current later on retry.
    source.fail(spanish, with: NSError(domain: "Apple", code: 1))
    let failedUse = Task { await list.use(spanish) }
    pause.elapse(.seconds(1))
    #expect(await failedUse.value == false)
    #expect(list.current.bcp47 == "de-DE")

    source.fail(spanish, with: nil)
    let withoutNewTap = Task { await list.retryFailed() }
    pause.elapse(.seconds(1))
    #expect(await withoutNewTap.value == 1)
    #expect(list.current.bcp47 == "de-DE")

    // Now fail Spanish again, tap it mid-batch retry, and confirm it becomes current on finish.
    source.lose(spanish)
    await list.refresh()
    source.fail(spanish, with: NSError(domain: "Apple", code: 1))
    let failAgain = Task { await list.download(spanish) }
    pause.elapse(.seconds(1))
    #expect(await failAgain.value == false)

    source.fail(spanish, with: nil)
    let retrying = Task { await list.retryFailed() }
    #expect(
      await eventually { list.isRetryingFailed && list.need(of: spanish) == .downloading(0.5) })
    #expect(await list.use(spanish) == false)
    pause.elapse(.seconds(1))

    #expect(await retrying.value == 1)
    #expect(list.current.bcp47 == "es-ES")
  }

  @Test func retryFailedDoesNotCountWhenActiveLocaleIsRemovedMidDownload() async {
    let pause = ManualPause()
    let source = FakeLanguages(downloaded: [english], pause: pause)
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    let list = list(source)
    await list.refresh()

    source.fail(with: NSError(domain: "Apple", code: 1))
    let initialFail = Task { await list.download(spanish) }
    pause.elapse(.seconds(1))
    #expect(await initialFail.value == false)

    source.fail(with: nil)
    let retrying = Task { await list.retryFailed() }
    #expect(
      await eventually { list.isRetryingFailed && list.need(of: spanish) == .downloading(0.5) })

    await list.remove(spanish)
    #expect(await retrying.value == 0)
    #expect(!list.isRetryingFailed)
    #expect(!list.yours.contains { $0.bcp47 == "es-ES" })
  }

  @Test func retryFailedAppliesMidDownloadTapWhenStalledDownloadFinishesLate() async throws {
    let (clock, pause) = (ManualClock(), ManualPause())
    let source = FakeLanguages(downloaded: [english], pause: pause)
    let choice = saved.choice()
    choice.use(spanish, beside: english)
    choice.use(english)
    let list = list(source, clock: clock)
    await list.refresh()
    #expect(list.current.bcp47 == "en-US")

    source.fail(spanish, with: NSError(domain: "Apple", code: 1))
    let initialFail = Task { await list.download(spanish) }
    #expect(await eventually { clock.begun[.seconds(30)] == 2 })
    pause.elapse(.seconds(1))
    #expect(await initialFail.value == false)

    source.fail(spanish, with: nil)
    let retrying = Task { await list.retryFailed() }
    #expect(await eventually { list.isRetryingFailed && clock.begun[.seconds(30)] == 4 })
    #expect(list.need(of: spanish) == .downloading(0.5))

    // Tap Spanish while it is downloading, then stall the batch at 30 seconds.
    #expect(await list.use(spanish) == false)
    #expect(list.current.bcp47 == "en-US")
    clock.advance(by: .seconds(30))
    try #require(await eventually { list.need(of: spanish) == .failed(.stalled) })
    #expect(await retrying.value == 0)
    #expect(!list.isRetryingFailed)

    // Apple finishes Spanish late on its own: the mid-download tap must still take effect.
    pause.elapse(.seconds(1))
    #expect(await eventually { list.need(of: spanish) == .nothing })
    #expect(list.current.bcp47 == "es-ES")
  }
}
