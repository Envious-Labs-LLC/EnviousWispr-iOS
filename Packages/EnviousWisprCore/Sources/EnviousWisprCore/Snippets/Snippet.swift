import Foundation

/// Literal comparison and sentence-punctuation normalization shared by `SnippetStore`,
/// `SnippetExpander`, `SnippetFinalizer`, and upcoming UI validation.
public enum SnippetText {
  static let leading: Set<Character> = ["(", "[", "{", "\"", "'", "\u{201C}", "\u{2018}"]

  public static let closing: Set<Character> = [")", "]", "}", "\"", "'", "\u{201D}", "\u{2019}"]

  public static let sentenceEnding: Set<Character> = [".", "!", "?", "。", "！", "？", "؟"]

  public static let trailing: Set<Character> =
    sentenceEnding.union(closing).union([",", ";", ":", "、", "，", "；", "：", "،", "؛"])

  public static func normalize(_ token: String) -> String {
    var trimmed = Substring(token.lowercased()).trimmingWhitespace()
    while let first = trimmed.first, leading.contains(first) {
      trimmed = trimmed.dropFirst()
    }
    while let last = trimmed.last, trailing.contains(last) {
      trimmed = trimmed.dropLast()
    }
    return String(trimmed.trimmingWhitespace())
  }

  /// True when the token ends with sentence-terminal punctuation, ignoring trailing whitespace
  /// and closing brackets or quotes.
  public static func endsSentence(_ token: String) -> Bool {
    var trimmed = Substring(token).trimmingWhitespace()
    while let last = trimmed.last, closing.contains(last) {
      trimmed = trimmed.dropLast()
    }
    guard let last = trimmed.last else { return false }
    return sentenceEnding.contains(last)
  }

  /// Maximal leading run of `trailing` punctuation characters at the start of `text`.
  public static func punctuationRunPrefix(of text: Substring) -> Substring {
    var end = text.startIndex
    while end < text.endIndex, trailing.contains(text[end]) {
      end = text.index(after: end)
    }
    return text[text.startIndex..<end]
  }

  public static func droppingSentenceEndings(from run: some StringProtocol) -> String {
    String(run.filter { !sentenceEnding.contains($0) })
  }

  public static func leadingPunctuation(_ token: String) -> String {
    var run: [Character] = []
    var remaining = Substring(token)
    while let first = remaining.first, leading.contains(first) {
      run.append(first)
      remaining = remaining.dropFirst()
    }
    return String(run)
  }

  public static func trailingPunctuation(_ token: String) -> String {
    var run: [Character] = []
    var remaining = Substring(token)
    while let last = remaining.last, trailing.contains(last) {
      run.append(last)
      remaining = remaining.dropLast()
    }
    return String(run.reversed())
  }
}

extension Substring {
  fileprivate func trimmingWhitespace() -> Substring {
    var slice = self
    while let first = slice.first, first.isWhitespace {
      slice = slice.dropFirst()
    }
    while let last = slice.last, last.isWhitespace {
      slice = slice.dropLast()
    }
    return slice
  }
}

/// One voice-triggered expansion stored in the shared App Group container.
public struct Snippet: Codable, Identifiable, Sendable, Hashable {
  public let id: UUID
  public var trigger: String
  public var expansion: String
  public var createdAt: Date

  public init(
    id: UUID = UUID(),
    trigger: String,
    expansion: String,
    createdAt: Date = Date()
  ) {
    self.id = id
    self.trigger = trigger
    self.expansion = expansion
    self.createdAt = createdAt
  }

  public var triggerTokens: [String] {
    trigger
      .split(whereSeparator: \.isWhitespace)
      .map { SnippetText.normalize(String($0)) }
      .filter { !$0.isEmpty }
  }

  public var collisionKey: String? {
    let tokens = triggerTokens
    return tokens.isEmpty ? nil : tokens.joined(separator: " ")
  }

  public func collidesWith(_ other: Snippet) -> Bool {
    guard let mine = collisionKey else { return false }
    return mine == other.collisionKey
  }
}

/// Immutable snapshot of the active snippets library used during dictation cleanup.
public struct SnippetVocabulary: Sendable, Equatable {
  public static let defaultKeyword = "backslash"
  public static let empty = SnippetVocabulary(snippets: [], keyword: "")

  public let snippets: [Snippet]
  public let keyword: String

  public init(snippets: [Snippet], keyword: String = SnippetVocabulary.defaultKeyword) {
    self.snippets = snippets
    self.keyword = keyword
  }

  public var canFire: Bool {
    !snippets.isEmpty && !SnippetText.normalize(keyword).isEmpty
  }
}
