import Foundation

/// Lightweight dictation phase shared between the app and the Control Center `DictateControl`
/// widget via the App Group container. Contains zero dictated words or audio.
struct DictationControlState: Codable, Equatable, Sendable {
  enum Phase: String, Codable, Equatable, Sendable {
    case idle
    case starting
    case listening
    case writing
  }

  struct Presentation: Equatable, Sendable {
    let title: String
    let symbol: String
    let isActive: Bool

    static let idle = DictationControlState.presentation(for: .idle)
  }

  var phase: Phase
  var updatedAt: Date

  init(phase: Phase = .idle, updatedAt: Date = .distantPast) {
    self.phase = phase
    self.updatedAt = updatedAt
  }

  static let idle = DictationControlState(phase: .idle, updatedAt: .distantPast)
  static let kind = "com.enviouswispr.ios.dictate"
  static let listeningExpiryInterval: TimeInterval = DictationActivity.longest + 60
  static let writingExpiryInterval: TimeInterval = 300

  static let folder = FileManager.default
    .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
    .appending(path: "DictationControl")
  static let file = folder?.appending(path: "state.json")

  /// Falls back to `.idle` when an active phase has outlived the longest possible dictation, so an
  /// OS-terminated app never leaves Control Center stuck showing Stop or Writing.
  func effectivePhase(at now: Date = .now) -> Phase {
    switch phase {
    case .idle:
      return .idle
    case .starting, .listening:
      return now.timeIntervalSince(updatedAt) > Self.listeningExpiryInterval ? .idle : phase
    case .writing:
      return now.timeIntervalSince(updatedAt) > Self.writingExpiryInterval ? .idle : phase
    }
  }

  func presentation(at now: Date = .now) -> Presentation {
    Self.presentation(for: effectivePhase(at: now))
  }

  static func presentation(for phase: Phase) -> Presentation {
    switch phase {
    case .idle:
      Presentation(title: String(localized: "Dictate"), symbol: "mic.fill", isActive: false)
    case .starting:
      Presentation(title: String(localized: "Starting"), symbol: "mic.fill", isActive: true)
    case .listening:
      Presentation(title: String(localized: "Stop"), symbol: "stop.fill", isActive: true)
    case .writing:
      Presentation(title: String(localized: "Writing"), symbol: "ellipsis", isActive: true)
    }
  }

  static func read(from file: URL? = Self.file) -> DictationControlState {
    guard let file, let data = try? Data(contentsOf: file) else { return .idle }
    return (try? JSONDecoder().decode(DictationControlState.self, from: data)) ?? .idle
  }

  func write(to file: URL? = Self.file) throws {
    guard var file else { return }
    var directory = file.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? directory.setResourceValues(values)
    let data = try JSONEncoder().encode(self)
    try data.write(
      to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    try? file.setResourceValues(values)
  }
}
