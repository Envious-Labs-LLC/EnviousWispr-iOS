import Foundation
import Speech

/// The languages this iPhone can turn into text, and the download that makes one ready. Only the
/// app downloads; the keyboard never does.
public protocol SpeechLanguageSource: Sendable {
  func supported() async -> [Locale]
  /// The one of those that `locale` is heard as. Nil when this iPhone cannot write it.
  func heard(as locale: Locale) async -> Locale?
  /// Those of `supported` that can be written with the files on the iPhone.
  func downloaded() async -> Set<String>
  /// Those of `downloaded` that have the files of the best engine for them.
  func complete() async -> Set<String>
  /// Where this one stands. It is also kept reserved for this process, so that it can be used.
  func readiness(of locale: Locale) async -> SpeechLanguage.Readiness
  /// Downloads Apple's files, saying how far it got, from 0 to 1. Apple keeps only a few
  /// languages for a program, so one that is not in `keeping` may be let go.
  func download(
    _ locale: Locale, keeping: [Locale], progress: @escaping @Sendable (Double) -> Void
  ) async throws
}

extension SpeechLanguageSource {
  public func complete() async -> Set<String> { await downloaded() }
}

/// Apple's own list and downloads.
public struct AppleLanguages: SpeechLanguageSource {
  /// What Apple's two engines say. `speech` is the better one.
  struct Engines: Sendable {
    var speechSupported: [Locale]
    var speechInstalled: [Locale]
    var dictationInstalled: [Locale]
  }

  private let engines: @Sendable () async -> Engines

  public init() {
    self.init {
      let hasSpeech = SpeechTranscriber.isAvailable
      return await Engines(
        speechSupported: hasSpeech ? SpeechTranscriber.supportedLocales : [],
        speechInstalled: hasSpeech ? SpeechTranscriber.installedLocales : [],
        dictationInstalled: DictationTranscriber.installedLocales)
    }
  }

  init(engines: @escaping @Sendable () async -> Engines) { self.engines = engines }

  public func supported() async -> [Locale] {
    let speech = SpeechTranscriber.isAvailable ? await SpeechTranscriber.supportedLocales : []
    let known = Set(speech.map(\.bcp47))
    return await speech
      + DictationTranscriber.supportedLocales.filter { !known.contains($0.bcp47) }
  }

  public func heard(as locale: Locale) async -> Locale? {
    await AppleSpeech.Engine.best(for: locale)?.module.selectedLocales.first
  }

  /// Either engine's files are enough, as for `AppleSpeech.Engine.ready`. Reserves none.
  public func downloaded() async -> Set<String> {
    let engines = await engines()
    return Set((engines.speechInstalled + engines.dictationInstalled).map(\.bcp47))
  }

  /// Reserves none.
  public func complete() async -> Set<String> {
    let engines = await engines()
    let speech = Set(engines.speechSupported.map(\.bcp47))
    let installed =
      engines.speechInstalled + engines.dictationInstalled.filter { !speech.contains($0.bcp47) }
    return Set(installed.map(\.bcp47))
  }

  public func readiness(of locale: Locale) async -> SpeechLanguage.Readiness {
    await SpeechLanguage.readiness(of: locale)
  }

  public func download(
    _ locale: Locale, keeping: [Locale], progress: @escaping @Sendable (Double) -> Void
  ) async throws {
    guard let engine = await AppleSpeech.Engine.best(for: locale) else {
      throw SpeechFailure.languageNotSupported
    }
    await makeRoom(for: engine.module.selectedLocales, keeping: keeping)
    guard
      let request = try await AssetInventory.assetInstallationRequest(
        supporting: [engine.module])
    else { return }
    let watching = Task {
      while !Task.isCancelled {
        progress(request.progress.fractionCompleted)
        try await Task.sleep(for: .milliseconds(200))
      }
    }
    defer { watching.cancel() }
    try await request.downloadAndInstall()
  }

  /// A download fails when Apple's limit of reserved languages is reached.
  private func makeRoom(for wanted: [Locale], keeping: [Locale]) async {
    let reserved = await AssetInventory.reservedLocales
    guard reserved.count >= AssetInventory.maximumReservedLocales,
      !wanted.contains(where: { locale in reserved.contains { $0.bcp47 == locale.bcp47 } })
    else { return }
    let kept = Set(keeping.map(\.bcp47))
    if let other = reserved.first(where: { !kept.contains($0.bcp47) }) {
      await AssetInventory.release(reservedLocale: other)
    }
  }
}
