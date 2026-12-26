import Foundation

/// The last dictation typed, and how one tap takes it back without removing anything else: each
/// piece iOS shows before the cursor is checked against what was typed before it is deleted.
/// It carries what the person said, so it is kept in memory only and never written down.
public struct TakeBack: Equatable, Sendable {
  /// The text around the cursor.
  public struct Reading: Equatable, Sendable {
    public let field: UUID?
    public let before: String
    public let after: String
    public let hasSelection: Bool

    public init(field: UUID?, before: String, after: String, hasSelection: Bool) {
      self.field = field
      self.before = before
      self.after = after
      self.hasSelection = hasSelection
    }
  }

  private let field: UUID
  /// As typed, with the space that came before them.
  private let words: [Character]
  /// What stood around the cursor before the words.
  private let before: [Character]
  private let after: [Character]
  /// A space typed after the words, ahead of text that followed them, and still there.
  private var separator: Bool
  /// How many of the words are still in the field.
  private var left: Int

  /// Nil when there is no saying which text is the words: no field, or the text before the cursor
  /// already ended with them, as it would if the box had refused them.
  public init?(words: String, separator: Bool, before: String, after: String, field: UUID?) {
    let words = Array(words)
    let before = Array(before)
    guard let field, !words.isEmpty,
      !Self.couldRead(words, on: before, partOf: words, fewerThan: words.count)
    else { return nil }
    self.field = field
    self.words = words
    self.before = before
    self.after = Array(after)
    self.separator = separator
    left = words.count
  }

  /// Nothing of the words is left in the field.
  public var isDone: Bool { left == 0 && !separator }

  /// Something has been taken back.
  public var hasStarted: Bool { left < words.count }

  /// A reading keeps only the end of a long text, some 500 characters of it. This many, all of
  /// them the end of the words, show them as well.
  static let longReading = 100

  /// Whether the keyboard's own reading right after typing shows the words.
  public func isShown(in reading: Reading) -> Bool {
    let shown = Array(reading.before)
    return reading.field == field && !reading.hasSelection
      && (shown.ends(with: words) || shown.count >= Self.longReading && words.ends(with: shown))
  }

  /// Whether what iOS has just reported still has the cursor right after the words. A report that
  /// does not takes the offer away.
  public func fits(_ reading: Reading) -> Bool {
    guard reading.field == field, !reading.hasSelection, !reading.before.isEmpty else {
      return false
    }
    var before = Array(reading.before)
    let now = Array(reading.after)
    guard separator else { return Self.agree(after, now) && Self.oneEnds(before, words) }
    // The space typed behind the words is ahead of the cursor, and iOS may show it alone.
    if now.first == " " { return Self.oneEnds(before, words) }
    // Or the report is from before the cursor stepped back over it, as Safari sends one.
    return before.popLast() == " " && Self.agree(after, now) && Self.oneEnds(before, words)
  }

  /// How many characters to delete now, given what iOS reports around the cursor: what it shows
  /// before the cursor has to be the end of what is left of the words, or end with all of that.
  /// Nil when it shows anything else, and then nothing is to be deleted.
  ///
  /// With a space typed after the words, this is the answer from one step on, past that space.
  public mutating func take(_ reading: Reading) -> Int? {
    guard reading.field == field, !reading.hasSelection, Self.agree(after, Array(reading.after))
    else { return nil }
    var shown = Array(reading.before)
    if separator {
      guard shown.popLast() == " " else { return nil }
    }
    guard !shown.isEmpty, left > 0 else { return nil }
    let rest = Array(words[..<left])
    let count: Int
    if rest.ends(with: shown) {
      count = shown.count
    } else if shown.ends(with: rest) {
      // What stands before the words must be what stood there before them.
      guard Self.oneEnds(Array(shown.dropLast(left)), before) else { return nil }
      count = left
    } else {
      return nil
    }
    // Never what could have stood there already. A box may take only the first part of what is
    // typed, or nothing, and then the same words further back are the person's own.
    guard !Self.couldRead(shown, on: before, partOf: words, fewerThan: count) else { return nil }
    let deletes = count + (separator ? 1 : 0)
    left -= count
    separator = false
    return deletes
  }

  /// Whether asking iOS, which moves the cursor one on, took it into other text, so that it has
  /// to go back. `asked` is the keyboard's reading before the step, `answer` what iOS reported.
  public static func moved(from asked: Reading, to answer: Reading?) -> Bool {
    if !asked.after.isEmpty { return true }
    guard let answer else { return false }
    if !answer.after.isEmpty { return true }
    // Onto an empty next line: what was there, then the line break just crossed. From the start
    // of an empty line at the end of the text iOS shows a line break too, having moved nothing.
    guard let last = asked.before.last, !last.isNewline else { return false }
    return answer.before.last?.isNewline == true
      && oneEnds(Array(answer.before.dropLast()), Array(asked.before))
  }

  /// Whether `shown` could be read with fewer than `count` characters of `words`, the first of
  /// them or none, typed after `before`.
  private static func couldRead(
    _ shown: [Character], on before: [Character], partOf words: [Character], fewerThan count: Int
  ) -> Bool {
    (0..<count).contains { typed in
      shown.ends(with: words[..<typed]) && before.ends(with: shown.dropLast(typed))
    }
  }

  /// What follows the cursor, which iOS shows only up to the end of a sentence.
  private static func agree(_ before: [Character], _ now: [Character]) -> Bool {
    guard !before.isEmpty, !now.isEmpty else { return before.isEmpty && now.isEmpty }
    return before.starts(with: now) || now.starts(with: before)
  }

  private static func oneEnds(_ one: [Character], _ other: [Character]) -> Bool {
    one.ends(with: other) || other.ends(with: one)
  }
}

extension Array where Element == Character {
  fileprivate func ends<Tail: Collection<Character>>(with tail: Tail) -> Bool {
    count >= tail.count && suffix(tail.count).elementsEqual(tail)
  }
}
