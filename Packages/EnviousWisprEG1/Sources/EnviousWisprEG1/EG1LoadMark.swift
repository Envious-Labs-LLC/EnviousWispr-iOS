import Foundation

/// Written before the keyboard loads the model and taken away after. A mark whose writer is gone
/// says that iOS closed the keyboard at it. After the second time, EG-1 stays off in the keyboard
/// for that build of the app.
struct EG1LoadMark: Sendable {
  let folder: URL
  let build: String

  private static let most = 2

  private struct Deaths: Codable {
    var build: String
    var count: Int
  }

  /// Locked for as long as its writer lives and polishes, so a keyboard in another app's process
  /// cannot take a polish going on for one that died.
  struct Held {
    fileprivate let file: CInt
    fileprivate let path: String

    func release() {
      unlink(path)
      close(file)
    }
  }

  private var loading: String { folder.appending(path: "loading").path }
  private var deaths: URL { folder.appending(path: "deaths.json") }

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
    let file = open(loading, O_RDWR)
    guard file >= 0 else { return }
    defer { close(file) }
    guard flock(file, LOCK_EX | LOCK_NB) == 0 else { return }
    let new = Deaths(build: build, count: count + 1)
    try? JSONEncoder().encode(new).write(to: deaths, options: .atomic)
    unlink(loading)
  }

  /// Nil when the mark cannot be written, or another keyboard is polishing: then there is no
  /// polish here.
  func hold() -> Held? {
    settle()
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = open(loading, O_RDWR | O_CREAT | O_EXCL, 0o600)
    guard file >= 0 else { return nil }
    guard flock(file, LOCK_EX | LOCK_NB) == 0 else {
      close(file)
      return nil
    }
    return Held(file: file, path: loading)
  }
}
