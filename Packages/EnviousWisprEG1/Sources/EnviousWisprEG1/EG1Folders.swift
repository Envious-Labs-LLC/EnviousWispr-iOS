import Foundation

/// What became of the model on this iPhone.
public enum EG1Condition: Equatable, Sendable {
  /// The model is not all there.
  case missing
  case unprepared
  case ready
  /// Its copy answered wrongly, or could not be made.
  case failed
}

/// The copy of the model that MNN makes to run it, and the marks saying what became of it. The
/// model's own folder belongs to whoever downloaded it. Only the `prepared-*` folders are ours.
struct EG1Folders: Sendable {
  let cacheRoot: URL
  /// Names the engine, its settings and the chip: a copy made for one is noise to another.
  let key: String

  typealias State = EG1Condition

  static let modelFiles = [
    "config.json", "llm.mnn", "llm.mnn.weight", "llm_config.json", "tokenizer.mtok",
  ]

  /// What the model and its copy weighed when the mark was written.
  fileprivate struct Mark: Codable {
    var model: [String: Int]
    var prepared: [String: Int]
  }

  /// Prepared mark metadata ready for an atomic write inside an external lock.
  struct PreparedMark: Sendable {
    fileprivate let mark: Mark
    fileprivate let name: String
    fileprivate let folder: URL
  }

  private static let readyMark = "ready.json"
  private static let failedMark = "failed.json"
  /// Readable while the iPhone is locked, as the Action button dictates then too.
  private static let protection = FileProtectionType.completeUntilFirstUserAuthentication

  func prepared(for model: URL) -> URL {
    cacheRoot.appending(
      path: "prepared-\(model.lastPathComponent)-\(key)", directoryHint: .isDirectory)
  }

  func state(for model: URL) -> State {
    guard let weights = weights(of: model) else { return .missing }
    let folder = prepared(for: model)
    if let mark = read(Self.readyMark, in: folder), mark.model == weights, !mark.prepared.isEmpty,
      mark.prepared.allSatisfy({ size(of: folder.appending(path: $0.key)) == $0.value })
    {
      return .ready
    }
    return read(Self.failedMark, in: folder)?.model == weights ? .failed : .unprepared
  }

  /// An empty folder for a new copy. Every older copy goes first: each is as large as the model.
  func startOver(for model: URL) throws -> URL {
    removeCopies()
    var folder = prepared(for: model)
    let attributes: [FileAttributeKey: Any] = [.protectionKey: Self.protection]
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: attributes)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try folder.setResourceValues(values)
    return folder
  }

  func prepareReadyMark(for model: URL) throws -> PreparedMark {
    let folder = prepared(for: model)
    var sizes: [String: Int] = [:]
    for name in try FileManager.default.contentsOfDirectory(atPath: folder.path)
    where name != Self.readyMark && name != Self.failedMark {
      let file = folder.appending(path: name)
      try FileManager.default.setAttributes(
        [.protectionKey: Self.protection], ofItemAtPath: file.path)
      sizes[name] = size(of: file)
    }
    return PreparedMark(
      mark: Mark(model: weights(of: model) ?? [:], prepared: sizes),
      name: Self.readyMark,
      folder: folder)
  }

  func prepareFailedMark(for model: URL) throws -> PreparedMark {
    let folder = try startOver(for: model)
    return PreparedMark(
      mark: Mark(model: weights(of: model) ?? [:], prepared: [:]),
      name: Self.failedMark,
      folder: folder)
  }

  func commitMark(_ prepared: PreparedMark) throws {
    try write(prepared.mark, prepared.name, in: prepared.folder)
  }

  func markReady(for model: URL) throws {
    try commitMark(try prepareReadyMark(for: model))
  }

  func markFailed(for model: URL) throws {
    try commitMark(try prepareFailedMark(for: model))
  }

  /// For a person who tries again: a copy that failed is made once more.
  func forgetFailure(for model: URL) {
    try? FileManager.default.removeItem(
      at: prepared(for: model).appending(path: Self.failedMark))
  }

  /// For a person who tries again: a copy that failed is made once more.
  func forgetFailure(for model: URL) {
    try? FileManager.default.removeItem(
      at: prepared(for: model).appending(path: Self.failedMark))
  }

  /// For a copy that no longer loads, so that it is made again.
  func unmark(for model: URL) {
    try? FileManager.default.removeItem(
      at: prepared(for: model).appending(path: Self.readyMark))
  }

  private func removeCopies() {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: cacheRoot.path)) ?? []
    for name in names where name.hasPrefix("prepared-") {
      try? FileManager.default.removeItem(at: cacheRoot.appending(path: name))
    }
  }

  private func weights(of model: URL) -> [String: Int]? {
    var sizes: [String: Int] = [:]
    for name in Self.modelFiles {
      guard let size = size(of: model.appending(path: name)), size > 0 else { return nil }
      sizes[name] = size
    }
    return sizes
  }

  private func size(of file: URL) -> Int? {
    let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
    return (attributes?[.size] as? NSNumber)?.intValue
  }

  private func read(_ mark: String, in folder: URL) -> Mark? {
    guard let data = try? Data(contentsOf: folder.appending(path: mark)) else { return nil }
    return try? JSONDecoder().decode(Mark.self, from: data)
  }

  private func write(_ mark: Mark, _ name: String, in folder: URL) throws {
    try JSONEncoder().encode(mark).write(
      to: folder.appending(path: name),
      options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }
}
