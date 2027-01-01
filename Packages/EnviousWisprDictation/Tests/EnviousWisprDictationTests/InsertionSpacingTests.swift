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
      ("你好。", "再见。", "再见。"),
      ("こんにちは", "元気ですか", "元気ですか"),
      ("สวัสดี", "ครับ", "ครับ"),
      ("안녕하세요.", "반갑습니다.", " 반갑습니다."),
      ("你好", "Hello", " Hello"),
      ("Hi.", "\nThanks,\nAlex Rivera", "\nThanks,\nAlex Rivera"),
      ("Hi.", "  indented", "  indented"),
    ] as [(String?, String, String)])
  func joins(before: String?, text: String, expected: String) {
    #expect(InsertionSpacing.text(text, after: before) == expected)
  }

  @Test(
    arguments: [
      ("open", ".gitignore", true, " .gitignore"),
      ("open", ".env", true, " .env"),
      ("open", ".eslintrc.json", true, " .eslintrc.json"),
      ("open ", ".gitignore", true, ".gitignore"),
      ("open", ".gitignore", false, ".gitignore"),
      ("open", "...", false, "..."),
    ] as [(String?, String, Bool, String)])
  func joinsLeadingDotfiles(
    before: String?, text: String, leadingDotIsPartOfWord: Bool, expected: String
  ) {
    #expect(
      InsertionSpacing.text(
        text, after: before, leadingDotIsPartOfWord: leadingDotIsPartOfWord) == expected)
  }
}
