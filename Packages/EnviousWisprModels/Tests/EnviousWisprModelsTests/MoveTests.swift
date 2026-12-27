import Foundation
import Testing

@testable import EnviousWisprModels

struct MoveTests {
  private let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  private var old: URL { base.appending(path: "app/Models/eg1-micro", directoryHint: .isDirectory) }
  private var new: URL {
    base.appending(path: "shared/Models/eg1-micro", directoryHint: .isDirectory)
  }

  private func put(_ text: String, in folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(text.utf8).write(to: folder.appending(path: "file"))
  }

  private func read(_ folder: URL) -> String? {
    try? String(contentsOf: folder.appending(path: "file"), encoding: .utf8)
  }

  private func isWhole(_ folder: URL) -> Bool { read(folder) != nil && read(folder) != "part" }

  @Test func anUnfinishedDownloadByAnEarlierBuildDoesNotReplaceAWholeModel() throws {
    try put("model", in: new)
    try put("part", in: old)
    #expect(Model.move(old, to: new, isWhole: isWhole) == new)
    #expect(read(new) == "model")
    #expect(!FileManager.default.fileExists(atPath: old.path))
  }

  @Test func anEarlierDownloadIsMovedAndLeftOutOfBackups() throws {
    try put("model", in: old)
    #expect(Model.move(old, to: new, isWhole: isWhole) == new)
    #expect(read(new) == "model")
    #expect(!FileManager.default.fileExists(atPath: old.path))
    let values = try new.resourceValues(forKeys: [.isExcludedFromBackupKey])
    #expect(values.isExcludedFromBackup == true)
    // The next launch finds nothing left to do.
    #expect(Model.move(old, to: new, isWhole: isWhole) == new)
    #expect(read(new) == "model")
  }

  @Test func aNewerDownloadByAnEarlierBuildWins() throws {
    try put("older", in: new)
    try put("newer", in: old)
    #expect(Model.move(old, to: new, isWhole: isWhole) == new)
    #expect(read(new) == "newer")
  }

  @Test func whenItCannotBeMovedItStaysWhereItWas() throws {
    try put("model", in: old)
    // A file where the shared folder's parent should be.
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    try Data().write(to: base.appending(path: "shared"))
    #expect(Model.move(old, to: new, isWhole: isWhole) == old)
    #expect(read(old) == "model")
  }
}
