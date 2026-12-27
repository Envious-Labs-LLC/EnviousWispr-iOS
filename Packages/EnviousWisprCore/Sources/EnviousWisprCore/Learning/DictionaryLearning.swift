import Foundation

/// Puts a correction into the person's dictionary, and takes it out again on Undo. All of it
/// stays in files on this iPhone. The keyboard needs Full Access to write them.
public struct DictionaryLearning: Sendable {
  /// What was saved, with what Undo needs to put back.
  public struct Learned: Sendable {
    public let word: String
    /// True when the word was in the dictionary already and only what is heard for it was added.
    public var wasThere: Bool { previous != nil }
    let id: UUID
    let previous: CustomWordRecord?
    let key: String
  }

  /// What the learning remembers besides the dictionary.
  private struct Memory: Codable {
    /// Fixes of one real name into another, seen once. The second time they are learned.
    var seenOnce: [String] = []
    var undone: [String: Int] = [:]
  }

  private static let mostRemembered = 200
  private static let undosThatBlock = 2

  private let store: CustomDictionaryStore
  private var memoryURL: URL {
    store.fileURL.deletingLastPathComponent().appendingPathComponent("learning.json")
  }

  public init(store: CustomDictionaryStore) {
    self.store = store
  }

  /// Nil when nothing was saved.
  public func learn(_ correction: Correction) -> Learned? {
    let key = "\(correction.heard)\t\(correction.right)".lowercased()
    var memory = readMemory()
    guard memory.undone[key, default: 0] < Self.undosThatBlock else { return nil }
    let heard = correction.heard.lowercased().split(separator: " ").map(String.init)
    // Mark made Maria may be a change of mind, not a mishearing.
    if heard.allSatisfy(InverseTextNormalizer.firstNames.contains),
      !memory.seenOnce.contains(key)
    {
      memory.seenOnce = (memory.seenOnce + [key]).suffix(Self.mostRemembered)
      write(memory)
      return nil
    }
    guard let records = try? store.readRecords() else { return nil }
    let existing = records.first {
      $0.word.caseInsensitiveCompare(correction.right) == .orderedSame
    }
    let alias = self.alias(for: correction, among: records)
    if let existing {
      guard let alias, !existing.aliases.contains(where: { $0.lowercased() == alias.lowercased() }),
        (try? store.update(
          id: existing.id, word: existing.word, aliases: existing.aliases + [alias],
          caseSensitive: existing.caseSensitive)) != nil
      else { return nil }
      return Learned(word: existing.word, id: existing.id, previous: existing, key: key)
    }
    guard
      let record = try? store.add(
        word: correction.right, aliases: alias.map { [$0] } ?? [], learned: true)
    else { return nil }
    return Learned(word: record.word, id: record.id, previous: nil, key: key)
  }

  /// False when the dictionary could not be put back.
  public func undo(_ learned: Learned) -> Bool {
    var memory = readMemory()
    memory.undone[learned.key, default: 0] += 1
    if memory.undone.count > Self.mostRemembered { memory.undone = [learned.key: 1] }
    write(memory)
    do {
      if let previous = learned.previous {
        _ = try store.update(
          id: previous.id, word: previous.word, aliases: previous.aliases,
          caseSensitive: previous.caseSensitive)
      } else {
        try store.remove(id: learned.id)
      }
      return true
    } catch {
      return false
    }
  }

  /// What to replace with the word from now on. A single ordinary word, as cloud heard for Claude,
  /// is never one: it would be replaced every time it is said. Nor is a single first name, or
  /// Christine would be written Christina from then on.
  private func alias(for correction: Correction, among records: [CustomWordRecord]) -> String? {
    let heard = correction.heard
    guard heard.caseInsensitiveCompare(correction.right) != .orderedSame,
      heard.contains(" ")
        || (OrdinaryEnglishWords.shared?.contains(heard) == false
          && !InverseTextNormalizer.firstNames.contains(heard.lowercased())),
      !records.contains(where: { $0.word.caseInsensitiveCompare(heard) == .orderedSame })
    else { return nil }
    return heard
  }

  private func readMemory() -> Memory {
    guard let data = try? Data(contentsOf: memoryURL) else { return Memory() }
    return (try? JSONDecoder().decode(Memory.self, from: data)) ?? Memory()
  }

  private func write(_ memory: Memory) {
    try? DurableFileIO.prepareDirectory(at: memoryURL.deletingLastPathComponent())
    try? DurableFileIO.writeJSONAtomically(memory, to: memoryURL, tempPrefix: ".learning")
  }
}
