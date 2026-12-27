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
}
