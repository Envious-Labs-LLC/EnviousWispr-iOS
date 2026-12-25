import Testing

@testable import EnviousWisprDictation

struct InsertionSpacingTests {
  @Test(
    arguments: [
      (nil, "Hello", "Hello"),
      ("", "Hello", "Hello"),
      ("Hi.", "How are you?", " How are you?"),
      ("Hi. ", "How are you?", "How are you?"),
      ("line\n", "Next", "Next"),
      ("(", "aside", "aside"),
      ("wait", ", what", ", what"),
      ("word", "", ""),
    ] as [(String?, String, String)])
  func joins(before: String?, text: String, expected: String) {
    #expect(InsertionSpacing.text(text, after: before) == expected)
  }
}
