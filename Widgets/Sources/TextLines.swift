import CoreText
import UIKit

/// Text broken into the lines that fit a width. A widget cannot scroll, so it turns pages, and for
/// that it has to know where a page ends.
struct TextLines {
  /// Each with the space or the end of the paragraph after it, so that put together they read as the
  /// text does.
  let all: [String]

  init(_ text: String, font: UIFont, width: CGFloat) {
    var lines: [String] = []
    for paragraph in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let paragraph = String(paragraph).trimmingCharacters(in: .whitespaces)
      guard !paragraph.isEmpty else {
        // One empty line between paragraphs is enough.
        if lines.last?.isBlank == false { lines.append("\n") }
        continue
      }
      let letters = paragraph as NSString
      let setter = CTTypesetterCreateWithAttributedString(
        NSAttributedString(string: paragraph, attributes: [.font: font]))
      // Arabic runs from the right, also in a line that begins with an English name.
      let whole = CTTypesetterCreateLine(setter, CFRange(location: 0, length: 0))
      let mark = CTLineGetOffsetForStringIndex(whole, 0, nil) > 0 ? "\u{200F}" : ""
      var start = 0
      while start < letters.length {
        let count = max(1, CTTypesetterSuggestLineBreak(setter, start, width))
        lines.append(mark + letters.substring(with: NSRange(location: start, length: count)))
        start += count
      }
      lines[lines.count - 1] += "\n"
    }
    if lines.last?.isBlank == true { lines.removeLast() }
    all = lines
  }

  /// Never without a page. None begins with an empty line.
  func pages(of count: Int) -> [[String]] {
    var pages: [[String]] = []
    var rest = all[...]
    while true {
      rest = rest.drop { $0.isBlank }
      guard !rest.isEmpty else { return pages.isEmpty ? [[]] : pages }
      pages.append(Array(rest.prefix(count)))
      rest = rest.dropFirst(count)
    }
  }
}

extension String {
  fileprivate var isBlank: Bool { allSatisfy(\.isWhitespace) }
}
