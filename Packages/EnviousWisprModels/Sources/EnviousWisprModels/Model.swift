import Foundation

/// A model the app can download: its files, where they are, and what they need on the iPhone.
public struct Model: Sendable, Equatable {
  public struct File: Sendable, Equatable {
    public let name: String
    public let bytes: Int64
    /// SHA-256 of the whole file, in lowercase hex.
    public let sha256: String

    public init(name: String, bytes: Int64, sha256: String) {
      self.name = name
      self.bytes = bytes
      self.sha256 = sha256
    }
  }

  /// The model's own folder under Application Support.
  public let folder: String
  /// Names the folder on the server and the finished folder on the iPhone. New files, new name.
  public let revision: String
  /// Older revisions with the same files in the same sizes, newest first, that this app runs as
  /// well: one of them stays in use until the new one works. A model that needs other words or
  /// another engine names none, and then the older one goes first.
  public let earlier: [String]
  public let server: URL
  public let files: [File]
  /// What the engine writes beside the model when it first loads it.
  public let workingCopyBytes: Int64
  /// Left over, so that a download never fills the iPhone to the brim.
  public let spareBytes: Int64

  public init(
    folder: String, revision: String, earlier: [String] = [], server: URL, files: [File],
    workingCopyBytes: Int64, spareBytes: Int64
  ) {
    self.folder = folder
    self.revision = revision
    self.earlier = earlier
    self.server = server
    self.files = files
    self.workingCopyBytes = workingCopyBytes
    self.spareBytes = spareBytes
  }

  public var downloadBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
  /// About what the model takes once it has run.
  public var installedBytes: Int64 { downloadBytes + workingCopyBytes }

  public func url(of file: File) -> URL {
    server.appending(path: revision).appending(path: file.name)
  }

  /// Where a finished model can be, the newest first, for one that only reads it.
  public func folders(in root: URL) -> [URL] {
    ([revision] + earlier).map { root.appending(path: $0, directoryHint: .isDirectory) }
  }

  /// Everything about this model lies here: the engine keeps its working copy in it too.
  public var root: URL {
    URL.applicationSupportDirectory.appending(path: "Models/\(folder)", directoryHint: .isDirectory)
  }

  /// Where `root` lies when the keyboard reads the model too: in the folder the app and the
  /// keyboard share.
  public func root(in shared: URL) -> URL {
    shared.appending(path: "Models/\(folder)", directoryHint: .isDirectory)
  }

  /// For the app, before anything looks for the model: moves what an earlier build downloaded
  /// into the shared folder and says where the model is from now on. It is a rename on one disk,
  /// so nothing is downloaded or copied again. When it cannot be done, the model stays where it
  /// was and the app works as before.
  public func home(sharedIn appGroup: String) -> URL {
    guard
      let shared = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroup)
    else { return root }
    return Self.move(root, to: root(in: shared)) {
      let store = ModelStore(model: self, root: $0)
      return store.isReady || store.earlierReady != nil
    }
  }

  static func move(_ old: URL, to new: URL, isWhole: (URL) -> Bool) -> URL {
    let files = FileManager.default
    if !files.fileExists(atPath: old.path) { return leftOutOfBackups(new) }
    do {
      try files.createDirectory(
        at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
      // Both only after a return to an earlier build, which downloaded it again. The newer
      // download wins, unless it was left unfinished and the one here is whole.
      if files.fileExists(atPath: new.path) {
        if isWhole(new), !isWhole(old) {
          try? files.removeItem(at: old)
          return leftOutOfBackups(new)
        }
        try files.removeItem(at: new)
      }
      try files.moveItem(at: old, to: new)
    } catch {
      return old
    }
    return leftOutOfBackups(new)
  }

  private static func leftOutOfBackups(_ folder: URL) -> URL {
    var url = folder
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    // Nothing is there before the first download, which leaves it out itself.
    try? url.setResourceValues(values)
    return folder
  }

  /// EG-1 Micro 1.1. Its files belong to this name: other files get another.
  public static let eg1Micro = Model(
    folder: "eg1-micro",
    revision: "eg1-micro-1.1-j3q-mnn-b32",
    earlier: ["eg1-micro-1.0-g3d-mnn-b32"],
    server: URL(string: "https://models.enviouswispr.com/eg1")!,
    files: [
      File(
        name: "config.json", bytes: 254,
        sha256: "062163f9685988f05c5c56c7a5e5883b15027fff74cd3020614d06addca54e74"),
      File(
        name: "llm_config.json", bytes: 4138,
        sha256: "849428542b980b4b031fd8861ecdb1c5af749e6fc74173a3bdc19f584a700340"),
      File(
        name: "llm.mnn", bytes: 2_603_920,
        sha256: "69ee0af7f37543358a366e024ff1c15107c3792719c802cc384f93abec390873"),
      File(
        name: "llm.mnn.weight", bytes: 597_498_250,
        sha256: "491bde3a77f933e0f4d2cbf9e8861bda12775b11b6658ea99c5d3c2e86f3f4ad"),
      File(
        name: "tokenizer.mtok", bytes: 7_337_120,
        sha256: "bdf181ec543983404765394d682a25ecb95360172fa7e91b1a2573e0b632c34b"),
    ],
    workingCopyBytes: 700_000_000,
    spareBytes: 100_000_000)
}
