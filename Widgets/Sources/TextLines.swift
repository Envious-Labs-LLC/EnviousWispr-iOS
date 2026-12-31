import CoreText
import UIKit

/// Text broken into the lines that fit a width. A widget cannot scroll, so it turns pages, and for
/// that it has to know where a page ends.
struct TextLines {
  struct Line {
    /// With the space or the end of the paragraph after it, so that lines put together read as the
    /// text does.
    let text: String
    /// Its paragraph is Arabic, for example.
    var runsFromRight = false

    /// To be drawn by itself. A line that begins with a name in another script would else take that
    /// one's direction.
    var alone: String {
      (runsFromRight ? "\u{200F}" : "\u{200E}")
        + text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    fileprivate var isBlank: Bool { text.allSatisfy(\.isWhitespace) }
  }

  let all: [Line]

  init(_ text: String, font: UIFont, width: CGFloat) {
    var lines: [Line] = []
    for paragraph in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let paragraph = String(paragraph).trimmingCharacters(in: .whitespaces)
      guard !paragraph.isEmpty else {
        // One empty line between paragraphs is enough.
        if lines.last?.isBlank == false { lines.append(Line(text: "\n")) }
        continue
      }
      let letters = paragraph as NSString
      let setter = CTTypesetterCreateWithAttributedString(
        NSAttributedString(string: paragraph, attributes: [.font: font]))
      let whole = CTTypesetterCreateLine(setter, CFRange(location: 0, length: 0))
      let runsFromRight = CTLineGetOffsetForStringIndex(whole, 0, nil) > 0
      var start = 0
      while start < letters.length {
        let count = max(1, CTTypesetterSuggestLineBreak(setter, start, width))
        let text = letters.substring(with: NSRange(location: start, length: count))
        start += count
        let isLast = start >= letters.length
        lines.append(Line(text: isLast ? text + "\n" : text, runsFromRight: runsFromRight))
      }
    }
    if lines.last?.isBlank == true { lines.removeLast() }
    all = lines
  }

  /// Never without a page. None begins with an empty line.
  func pages(of count: Int) -> [[Line]] {
    var pages: [[Line]] = []
    var rest = all[...]
    while true {
      rest = rest.drop { $0.isBlank }
      guard !rest.isEmpty else { return pages.isEmpty ? [[]] : pages }
      pages.append(Array(rest.prefix(count)))
      rest = rest.dropFirst(count)
    }
  }
}

extension Collection where Element == TextLines.Line {
  /// What they say, as the text has it.
  var spoken: String { map(\.text).joined() }
}
