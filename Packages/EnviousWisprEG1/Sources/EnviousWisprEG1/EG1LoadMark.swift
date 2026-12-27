import Foundation

/// Written before the keyboard loads the model, and taken away after it or when the keyboard leaves
/// the screen. A mark another process left behind says that iOS closed that keyboard at it. After the
/// second time, EG-1 stays off in the keyboard for that build of the app.
///
/// Nothing is locked: iOS ends a process it suspends while it holds a lock on a shared file.
struct EG1LoadMark: Sendable {
  let folder: URL
  let build: String
  /// Tells this keyboard's own marks from those of one that is gone.
  var process = Self.thisProcess

  private static let thisProcess = UUID().uuidString
  private static let most = 2

  private struct Deaths: Codable {
    var build: String
    var count: Int
  }

  struct Held {
    fileprivate let mark: EG1LoadMark
    fileprivate let text: String

    /// Only its own: a later polish may have written another.
    func release() {
      if mark.written == text { try? FileManager.default.removeItem(at: mark.loading) }
    }
  }

  private var loading: URL { folder.appending(path: "loading") }
  private var deaths: URL { folder.appending(path: "deaths.json") }
  private var written: String? { try? String(contentsOf: loading, encoding: .utf8) }
  private var isOurs: Bool { written?.hasPrefix(process + " ") == true }

  private var count: Int {
    guard let data = try? Data(contentsOf: deaths),
      let saved = try? JSONDecoder().decode(Deaths.self, from: data), saved.build == build
    else { return 0 }
    return saved.count
  }

  /// Also counts a keyboard that was closed since the last look.
  var isOff: Bool {
    settle()
    return count >= Self.most
  }

  func settle() {
    guard FileManager.default.fileExists(atPath: loading.path), !isOurs else { return }
    let new = Deaths(build: build, count: count + 1)
    try? JSONEncoder().encode(new).write(to: deaths, options: .atomic)
    try? FileManager.default.removeItem(at: loading)
  }

  /// The keyboard is leaving the screen: whatever iOS does to it now is not for the model.
  func leave() {
    if isOurs { try? FileManager.default.removeItem(at: loading) }
  }

  /// Nil when the mark cannot be written, or a polish of this keyboard holds it: then there is no
  /// polish here.
  func hold() -> Held? {
    settle()
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let text = "\(process) \(UUID().uuidString)"
    guard (try? Data(text.utf8).write(to: loading, options: .withoutOverwriting)) != nil else {
      return nil
    }
    return Held(mark: self, text: text)
  }
}
