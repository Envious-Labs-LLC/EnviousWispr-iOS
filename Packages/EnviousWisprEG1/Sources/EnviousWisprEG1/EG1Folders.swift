import Foundation

/// What became of the model on this iPhone.
public enum EG1Condition: Equatable, Sendable {
  /// The model is not all there.
  case missing
  case unprepared
  case ready
  /// Its copy answered wrongly, could not be made, or iOS closed the app while it was being made.
  case failed
}

/// The copy of the model that MNN makes to run it, and the marks saying what became of it. The
/// model's own folder belongs to whoever downloaded it. Only the `prepared-*` folders are ours.
struct EG1Folders: Sendable {
  let cacheRoot: URL
  /// Names the engine, its settings and the chip: a copy made for one is noise to another.
  let key: String
  /// Tells a try going on now from one that the app was closed in.
  let launch = UUID()
  /// False where the copy is only read, as in the keyboard: only the app may call it bad.
  var ownsMarks = true

  typealias State = EG1Condition

  static let modelFiles = [
    "config.json", "llm.mnn", "llm.mnn.weight", "llm_config.json", "tokenizer.mtok",
  ]

  /// What the model and its copy weighed when the mark was written.
  fileprivate struct Mark: Codable {
    var model: [String: Int]
    var prepared: [String: Int]
    /// The launch that is trying. Only in the mark of a try.
    var launch: UUID?
  }

  /// Prepared mark metadata ready for an atomic write inside an external lock.
  struct PreparedMark: Sendable {
    fileprivate let mark: Mark
    fileprivate let name: String
    fileprivate let folder: URL
  }

  private static let readyMark = "ready.json"
  private static let failedMark = "failed.json"
  /// There while a copy is being made. Making one takes the most memory of all, and iOS may close
  /// the app for it without a word: left over from an earlier launch, it is a try that failed.
  private static let tryingMark = "trying.json"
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
    if read(Self.failedMark, in: folder)?.model == weights { return .failed }
    if let trying = read(Self.tryingMark, in: folder), trying.model == weights,
      trying.launch != launch
    {
      return .failed
    }
    return .unprepared
  }

  /// An empty folder with the mark of a try. `endTry` takes the mark away again.
  func beginTry(for model: URL) throws -> URL {
    let folder = try startOver(for: model)
    try write(
      Mark(model: weights(of: model) ?? [:], prepared: [:], launch: launch), Self.tryingMark,
      in: folder)
    return folder
  }

  /// However the try ended, the app is still there to say so.
  func endTry(for model: URL) {
    try? FileManager.default.removeItem(at: prepared(for: model).appending(path: Self.tryingMark))
  }

  /// An empty folder for a new copy. Every other copy goes first, as each is as large as the model,
  /// but for the one that an earlier model still answers from until this one can.
  func startOver(for model: URL) throws -> URL {
    removeCopies(for: model)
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
    where ![Self.readyMark, Self.failedMark, Self.tryingMark].contains(name) {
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
    for mark in [Self.failedMark, Self.tryingMark] {
      try? FileManager.default.removeItem(at: prepared(for: model).appending(path: mark))
    }
  }

  /// For a copy that no longer loads, so that it is made again.
  func unmark(for model: URL) {
    try? FileManager.default.removeItem(
      at: prepared(for: model).appending(path: Self.readyMark))
  }

  private func removeCopies(for model: URL) {
    let files = FileManager.default
    let beside = model.deletingLastPathComponent()
    let kept = ((try? files.contentsOfDirectory(atPath: beside.path)) ?? [])
      .map { beside.appending(path: $0, directoryHint: .isDirectory) }
      .filter { $0.lastPathComponent != model.lastPathComponent && state(for: $0) == .ready }
      .map { prepared(for: $0).lastPathComponent }
    let names = (try? files.contentsOfDirectory(atPath: cacheRoot.path)) ?? []
    for name in names where name.hasPrefix("prepared-") && !kept.contains(name) {
      try? files.removeItem(at: cacheRoot.appending(path: name))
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
