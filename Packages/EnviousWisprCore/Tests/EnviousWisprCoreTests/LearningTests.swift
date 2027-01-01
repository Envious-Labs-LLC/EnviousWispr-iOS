import Foundation
import Testing

@testable import EnviousWisprCore

struct LearningTests {
  private func found(_ dictated: String, _ now: String) -> [String] {
    CorrectionFinder(dictated: dictated, before: "Hi. ", after: "").find(in: "Hi. " + now)
      .corrections.map { "\($0.heard)>\($0.right)" }
  }

  @Test(arguments: [
    ("ask sarab about it", "ask Saurabh about it", "sarab>Saurabh"),
    ("I sent it to prianka today", "I sent it to Priyanka today", "prianka>Priyanka"),
    ("open the post hog page", "open the PostHog page", "post hog>PostHog"),
    ("push it to super base", "push it to Supabase", "super base>Supabase"),
    ("lunch with shivon", "lunch with Siobhan", "shivon>Siobhan"),
    ("shivon is here", "Siobhan is here", "shivon>Siobhan"),
    ("meet mark at five", "meet Maria at five", "mark>Maria"),
  ])
  func aFixedNameIsFound(dictated: String, fixed: String, expected: String) {
    #expect(found(dictated, fixed) == [expected])
  }

  @Test(arguments: [
    ("see you on tuesday", "see you on Thursday"),
    ("send it to priya today", "send it to Sarah today"),
    ("that was a good call", "that was a great call"),
    ("we need more time", "we need more money"),
    ("see you in paris", "see you in Paris"),
    ("the price is ten dollars", "the price is 10 dollars"),
    ("nice work everyone", "nice work team"),
    ("ask Saurabh about it", "ask Saur about it"),
    ("ok sounds good", "ok sounds good to me"),
    ("call the office", "something else entirely was written here"),
  ])
  func anythingElseIsLeftAlone(dictated: String, fixed: String) {
    #expect(found(dictated, fixed).isEmpty)
  }

  @Test func wordsAddedAfterAFixedNameAreNoPartOfIt() {
    #expect(
      !found("send it to Prianka", "send it to Priyanka too").contains("Prianka>Priyanka too"))
  }

  @Test func theNextSentenceIsNoPartOfAFixedName() {
    #expect(found("Send it to Prianka.", "Send it to Priyanka. OK.") == ["Prianka>Priyanka"])
  }

  @Test func aFirstNameIsNeverReplacedByItself() throws {
    let (learning, store) = learning()
    let correction = Correction(heard: "Christine", right: "Christina")
    _ = learning.learn(correction)
    _ = learning.learn(correction)
    #expect(try store.readRecords().first?.aliases == [])
  }

  @Test func aRetypedNameIsKeptFromAutocorrect() {
    let finder = CorrectionFinder(dictated: "book at zee omaras", before: "", after: "")
    #expect(finder.isRetype("Xiomaras"))
    #expect(!finder.isRetype("Books"))
    #expect(!finder.isRetype("xiomaras"))
  }

  private func learning() -> (DictionaryLearning, CustomDictionaryStore) {
    let store = CustomDictionaryStore(
      rootURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    return (DictionaryLearning(store: store), store)
  }

  @Test func aLearnedWordIsMarkedAndUndoTakesItOut() throws {
    let (learning, store) = learning()
    let correction = Correction(heard: "prianka", right: "Priyanka")
    let learned = try #require(learning.learn(correction))
    let record = try #require(try store.readRecords().first)
    #expect(record.word == "Priyanka" && record.aliases == ["prianka"] && record.learned == true)
    #expect(learning.undo(learned))
    #expect(try store.readRecords().isEmpty)
  }

  @Test func twoUndosBlockAFix() throws {
    let (learning, _) = learning()
    let correction = Correction(heard: "prianka", right: "Priyanka")
    for _ in 0..<2 { #expect(learning.undo(try #require(learning.learn(correction)))) }
    #expect(learning.learn(correction) == nil)
  }

  @Test func oneRealNameForAnotherWaitsForTheSecondTime() throws {
    let (learning, store) = learning()
    let correction = Correction(heard: "mark", right: "Maria")
    #expect(learning.learn(correction) == nil)
    #expect(learning.learn(correction) != nil)
    // An ordinary word is never replaced by itself from then on.
    #expect(try store.readRecords().first?.aliases == [])
  }

  @Test func undoPutsBackTheWordThatWasThere() throws {
    let (learning, store) = learning()
    _ = try store.add(word: "Siobhan")
    let learned = try #require(learning.learn(Correction(heard: "shivon", right: "Siobhan")))
    #expect(learned.wasThere)
    #expect(learning.undo(learned))
    let record = try #require(try store.readRecords().first)
    #expect(record.aliases.isEmpty && record.learned == nil)
  }

  @Test func memorySummaryAndClearMemoryReEnableBlockedFixesWithoutDeletingDictionary() throws {
    let (learning, store) = learning()
    let manual = try store.add(word: "Siobhan", aliases: ["shivon"])
    #expect(
      learning.memorySummary()
        == DictionaryLearning.MemorySummary(
          blockedCount: 0, pendingUndoCount: 0, seenOnceCount: 0))
    #expect(!learning.memorySummary().hasStoredMemory)

    // One Undo creates a pending Undo note that is already resettable via clearMemory().
    let singleUndoFix = Correction(heard: "prianka", right: "Priyanka")
    let singleLearned = try #require(learning.learn(singleUndoFix))
    #expect(learning.undo(singleLearned))
    #expect(
      learning.memorySummary()
        == DictionaryLearning.MemorySummary(
          blockedCount: 0, pendingUndoCount: 1, seenOnceCount: 0))
    #expect(learning.memorySummary().hasStoredMemory)

    try learning.clearMemory()
    #expect(
      learning.memorySummary()
        == DictionaryLearning.MemorySummary(
          blockedCount: 0, pendingUndoCount: 0, seenOnceCount: 0))
    #expect(!learning.memorySummary().hasStoredMemory)

    let blockedFix = Correction(heard: "prianka", right: "Priyanka")
    let first = try #require(learning.learn(blockedFix))
    #expect(learning.undo(first))
    #expect(
      learning.memorySummary()
        == DictionaryLearning.MemorySummary(
          blockedCount: 0, pendingUndoCount: 1, seenOnceCount: 0))
    #expect(learning.memorySummary().hasStoredMemory)

    let second = try #require(learning.learn(blockedFix))
    #expect(learning.undo(second))
    #expect(learning.learn(blockedFix) == nil)
    #expect(
      learning.memorySummary()
        == DictionaryLearning.MemorySummary(
          blockedCount: 1, pendingUndoCount: 0, seenOnceCount: 0))
    #expect(learning.memorySummary().hasStoredMemory)

    // First-name sighting increments seenOnceCount and sets hasStoredMemory.
    let nameFix = Correction(heard: "mark", right: "Maria")
    #expect(learning.learn(nameFix) == nil)
    #expect(
      learning.memorySummary()
        == DictionaryLearning.MemorySummary(
          blockedCount: 1, pendingUndoCount: 0, seenOnceCount: 1))

    // Also add an already-learned word that must survive clearMemory().
    let keptLearned = try #require(learning.learn(Correction(heard: "sarab", right: "Saurabh")))
    #expect(keptLearned.word == "Saurabh")

    try learning.clearMemory()

    #expect(
      learning.memorySummary()
        == DictionaryLearning.MemorySummary(
          blockedCount: 0, pendingUndoCount: 0, seenOnceCount: 0))
    #expect(!learning.memorySummary().hasStoredMemory)

    // Manual and already-learned words in custom-words.json stay untouched.
    let records = try store.readRecords()
    #expect(records.contains(where: { $0.id == manual.id && $0.aliases == ["shivon"] }))
    #expect(records.contains(where: { $0.word == "Saurabh" && $0.learned == true }))

    // Blocked fix can be learned again after clearMemory().
    let relearned = try #require(learning.learn(blockedFix))
    #expect(relearned.word == "Priyanka")

    // Seen-once pair was also cleared, so the next sighting waits for a second fix.
    #expect(learning.learn(nameFix) == nil)
    #expect(learning.learn(nameFix) != nil)
  }

  @Test func concurrentLearningUndoAndClearMemoryKeepMemoryValid() async throws {
    let rootURL = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: rootURL) }

    let store = CustomDictionaryStore(rootURL: rootURL, lockTimeout: 5.0)
    let learning = DictionaryLearning(store: store)

    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask {
        for index in 0..<25 {
          if let learned = learning.learn(
            Correction(heard: "hear\(index)", right: "Word\(index)"))
          {
            _ = learning.undo(learned)
          }
          _ = learning.learn(Correction(heard: "mark", right: "Maria"))
        }
      }
      group.addTask {
        for _ in 0..<15 {
          try learning.clearMemory()
          _ = learning.memorySummary()
        }
      }
      for try await _ in group {}
    }

    struct DecodedMemory: Decodable {
      let seenOnce: [String]
      let undone: [String: Int]
    }

    let summary = learning.memorySummary()
    #expect(
      summary.blockedCount >= 0 && summary.pendingUndoCount >= 0 && summary.seenOnceCount >= 0)
    let learningURL = rootURL.appendingPathComponent("learning.json")
    #expect(FileManager.default.fileExists(atPath: learningURL.path))
    let data = try Data(contentsOf: learningURL)
    let decoded = try JSONDecoder().decode(DecodedMemory.self, from: data)
    #expect(decoded.seenOnce.count >= 0 && decoded.undone.count >= 0)
  }
}
