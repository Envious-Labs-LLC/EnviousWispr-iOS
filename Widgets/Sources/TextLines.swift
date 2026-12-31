import CoreText
import UIKit

/// Text broken into the lines that fit a width. A widget cannot scroll, so it turns pages, and for
/// that it has to know where a page ends.
struct TextLines {
  let all: [String]

  init(_ text: String, font: UIFont, width: CGFloat) {
    var lines: [String] = []
    for paragraph in text.split(separator: "\n", omittingEmptySubsequences: false) {
      let paragraph = String(paragraph).trimmingCharacters(in: .whitespaces)
      guard !paragraph.isEmpty else {
        // One empty line between paragraphs is enough.
        if lines.last?.isEmpty == false { lines.append("") }
        continue
      }
      let letters = paragraph as NSString
      let setter = CTTypesetterCreateWithAttributedString(
        NSAttributedString(string: paragraph, attributes: [.font: font]))
      var start = 0
      while start < letters.length {
        let count = max(1, CTTypesetterSuggestLineBreak(setter, start, width))
        let line = letters.substring(with: NSRange(location: start, length: count))
        lines.append(line.trimmingCharacters(in: .whitespaces))
        start += count
      }
    }
    if lines.last?.isEmpty == true { lines.removeLast() }
    all = lines
  }

  /// Never without a page. None begins with an empty line.
  func pages(of count: Int) -> [[String]] {
    var pages: [[String]] = []
    var rest = all[...]
    while true {
      rest = rest.drop { $0.isEmpty }
      guard !rest.isEmpty else { return pages.isEmpty ? [[]] : pages }
      pages.append(Array(rest.prefix(count)))
      rest = rest.dropFirst(count)
    }
  }
}
