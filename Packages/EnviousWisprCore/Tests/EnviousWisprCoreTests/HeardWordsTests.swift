import Testing

@testable import EnviousWisprCore

@Suite("Words struck through in what was heard")
struct HeardWordsTests {
  private func dropped(_ heard: String, _ written: String) -> [String] {
    HeardWords.dropped(from: heard, written: written).map { String(heard[$0]) }
  }

  @Test("Fillers that were taken out are struck, and capitals and punctuation are no change")
  func fillers() {
    #expect(
      dropped("um so we meet uh at noon", "So we meet at noon.") == ["um", "uh"])
    #expect(dropped("hello there", "Hello, there!") == [])
  }

  @Test("A self correction is struck in whole stretches")
  func selfCorrection() {
    #expect(
      dropped(
        "so i think we should we should meet on tuesday no wait wednesday at noon",
        "I think we should meet on Wednesday at noon.")
        == ["so", "we should", "tuesday no wait"])
  }

  @Test("A word that the writing only moved is not struck")
  func moved() {
    #expect(dropped("yesterday i called um sam", "I called Sam yesterday.") == ["um"])
  }

  @Test("After a rewrite nothing is struck")
  func fullRewrite() {
    #expect(
      dropped(
        "can you like maybe send me that thing from before",
        "Please forward the earlier document.") == [])
  }

  @Test("A language that writes without spaces is struck word by word")
  func withoutSpaces() {
    #expect(dropped("嗯我们明天见", "我们明天见。") == ["嗯"])
  }
}
