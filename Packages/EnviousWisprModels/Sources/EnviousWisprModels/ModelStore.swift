import CryptoKit
import Foundation

/// Where a model lies on the iPhone, and what is there.
///
/// Its folder holds all of it, is left out of iPhone backups, and goes as a whole on removal:
/// - `<revision>/`: the finished model. It gets this name only once every file has passed.
/// - `<revision>.part/`: the download. A file gets its own name only once it has passed.
/// - `prepared-<revision>-…/`: the working copy the engine writes. Not ours, but it goes with its
///   model.
///
/// After an app update an earlier model may lie beside the new one's download, until that works.
struct ModelStore: Sendable {
  let model: Model
  let root: URL

  enum Marker: String {
    case paused
    /// The person allowed cellular data for this download.
    case cellular
    case failed
    /// The app started it, for a new model: nobody tapped.
    case automatic
  }

  var ready: URL { root.appending(path: model.revision, directoryHint: .isDirectory) }
  var part: URL { root.appending(path: "\(model.revision).part", directoryHint: .isDirectory) }

  func passed(_ file: Model.File) -> URL { part.appending(path: file.name) }
  func arrived(_ file: Model.File) -> URL { part.appending(path: "\(file.name).unchecked") }
  private func resume(_ file: Model.File) -> URL { part.appending(path: "\(file.name).resume") }
  private func resumeBytes(_ file: Model.File) -> URL {
    part.appending(path: "\(file.name).resume-bytes")
  }
  private func url(of marker: Marker) -> URL { part.appending(path: marker.rawValue) }

  func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

  /// The model must be readable while the iPhone is locked, after its first unlock: a dictation
  /// started by the Action button uses it there.
  private static var protection: [FileAttributeKey: Any] {
    [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
  }

  /// Takes over a file iOS has just handed back, in the background too.
  func takeIn(_ handedBack: URL, as file: Model.File) throws {
    delete(arrived(file))
    try FileManager.default.moveItem(at: handedBack, to: arrived(file))
    protect(arrived(file))
  }

  /// A moved file keeps the protection it had where it was, so each one is set where it lands.
  private func protect(_ url: URL) {
    try? FileManager.default.setAttributes(Self.protection, ofItemAtPath: url.path)
  }

  /// All the files at their listed sizes. Their fingerprints were checked before the folder got its
  /// name, and are not checked again.
  var isReady: Bool { isWhole(ready) }

  /// The newest earlier model that is all here.
  var earlierReady: URL? { model.folders(in: root).dropFirst().first(where: isWhole) }

  private func isWhole(_ folder: URL) -> Bool {
    model.files.allSatisfy { Self.size(of: folder.appending(path: $0.name)) == $0.bytes }
  }

  /// A finished folder with a file of the wrong size is thrown away, with the working copy made
  /// from it. True when it was.
  @discardableResult func discardBrokenModel() -> Bool {
    guard exists(ready), !isReady else { return false }
    delete(ready)
    deleteStrayCopies()
    return true
  }

  /// What older models left, but for the one still in use, goes before the new one needs the space.
  /// True when there was something.
  @discardableResult func deleteOldRevisions() -> Bool {
    let old = oldRevisions
    old.forEach(delete)
    deleteStrayCopies()
    return !old.isEmpty
  }

  /// An older model's download that the person had paused.
  var hasOldPause: Bool {
    oldRevisions.contains { exists($0.appending(path: Marker.paused.rawValue)) }
  }

  /// The earlier model, once the new one works.
  func deleteEarlier() {
    guard isReady else { return }
    model.folders(in: root).dropFirst().forEach(delete)
    deleteStrayCopies()
  }

  private var oldRevisions: [URL] {
    let kept = [ready, part, earlierReady].compactMap { $0?.lastPathComponent }
    return contents(of: root).filter {
      var isFolder: ObjCBool = false
      FileManager.default.fileExists(atPath: $0.path, isDirectory: &isFolder)
      let name = $0.lastPathComponent
      return isFolder.boolValue && !kept.contains(name) && !name.hasPrefix(Self.copyPrefix)
    }
  }

  private static let copyPrefix = "prepared-"

  /// Working copies of a model that is no longer here.
  private func deleteStrayCopies() {
    let models = [ready, earlierReady].compactMap(\.self).filter(exists)
      .map { "\(Self.copyPrefix)\($0.lastPathComponent)-" }
    contents(of: root).filter { copy in
      let name = copy.lastPathComponent
      return name.hasPrefix(Self.copyPrefix) && !models.contains(where: name.hasPrefix)
    }.forEach(delete)
  }

  /// Makes the folder for a download and leaves the whole model out of iPhone backups.
  func makePartFolder() throws {
    try FileManager.default.createDirectory(at: part, withIntermediateDirectories: true)
    protect(root)
    protect(part)
    leaveOutOfBackups()
  }

  func leaveOutOfBackups() {
    var folder = root
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? folder.setResourceValues(values)
  }

  // MARK: What a download remembers

  func has(_ marker: Marker) -> Bool { exists(url(of: marker)) }

  func value(of marker: Marker) -> String? {
    try? String(contentsOf: url(of: marker), encoding: .utf8)
  }

  func set(_ marker: Marker, _ value: String = "") {
    try? Data(value.utf8).write(to: url(of: marker), options: .atomic)
  }

  func clear(_ marker: Marker) { delete(url(of: marker)) }

  /// What iOS needs to go on from where a file stopped, and how far that was.
  func saveResume(_ data: Data?, bytes: Int64, for file: Model.File) {
    guard let data else {
      forgetResume(of: file)
      return
    }
    try? data.write(to: resume(file), options: .atomic)
    try? Data(String(bytes).utf8).write(to: resumeBytes(file), options: .atomic)
  }

  func resumeData(of file: Model.File) -> Data? { try? Data(contentsOf: resume(file)) }

  func savedBytes(of file: Model.File) -> Int64 {
    (try? String(contentsOf: resumeBytes(file), encoding: .utf8)).flatMap { Int64($0) } ?? 0
  }

  func forgetResume(of file: Model.File) {
    delete(resume(file))
    delete(resumeBytes(file))
  }

  // MARK: Finishing and removing

  /// Gives the download its finished name. That name is the record that every file passed.
  func finish() throws {
    let names = Set(model.files.map(\.name))
    contents(of: part).filter { !names.contains($0.lastPathComponent) }.forEach(delete)
    delete(ready)
    try FileManager.default.moveItem(at: part, to: ready)
  }

  /// Renamed first, so that a removal cut short is never read as a model that is there. Returns
  /// what is left to delete.
  func setAside() -> URL {
    let aside = root.deletingLastPathComponent()
      .appending(path: "\(root.lastPathComponent).removing-\(UUID().uuidString)")
    do {
      try FileManager.default.moveItem(at: root, to: aside)
      return aside
    } catch {
      return root
    }
  }

  /// What a removal cut short left behind.
  func deleteLeftovers() {
    let prefix = "\(root.lastPathComponent).removing-"
    contents(of: root.deletingLastPathComponent())
      .filter { $0.lastPathComponent.hasPrefix(prefix) }
      .forEach(delete)
  }

  /// The space the model really takes: the engine's working copy is mostly holes.
  var bytesOnDisk: Int64 {
    let key = URLResourceKey.totalFileAllocatedSizeKey
    guard
      let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [key])
    else { return 0 }
    var total: Int64 = 0
    for case let file as URL in files {
      total += Int64((try? file.resourceValues(forKeys: [key]))?.totalFileAllocatedSize ?? 0)
    }
    return total
  }

  func delete(_ url: URL) { try? FileManager.default.removeItem(at: url) }

  private func contents(of folder: URL) -> [URL] {
    (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
      ?? []
  }

  static func size(of file: URL) -> Int64? {
    (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int64
  }

  /// True when the file has the listed size and fingerprint. It is read in pieces, so that the big
  /// one never has to fit in memory, and away from the main thread.
  @concurrent static func matches(_ url: URL, _ file: Model.File) async -> Bool {
    guard size(of: url) == file.bytes, let handle = try? FileHandle(forReadingFrom: url) else {
      return false
    }
    defer { try? handle.close() }
    var hasher = SHA256()
    var hasMore = true
    while hasMore {
      hasMore = autoreleasepool {
        guard let piece = try? handle.read(upToCount: 1 << 20), !piece.isEmpty else { return false }
        hasher.update(data: piece)
        return true
      }
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined() == file.sha256
  }
}
