import Foundation

/// Immutable work handed to the strip's serial queue. UIKit dictionaries, user defaults
/// and the live word buffer stay on the main actor. Space builds the same snapshot and
/// runs it synchronously; it never waits for, or consumes, an in-flight strip result.
nonisolated struct SuggestionSearch: Sendable {
  var decoder: TypingDecoder?
  var keys: TypingDecoder.Keys?
  var taps: [CGPoint]
  var token: String
  var previous: String?
  var valid: Bool
  var vocabularySpellings: Set<String>
  var model: TypingDecoderModel?
  var offensive: OffensiveWords
  var ownTerms: [String]

  struct Result: Sendable {
    var decision: TypingDecoder.Decision?
    var completions: [String]
  }

  func run() -> Result {
    Result(decision: decision, completions: completions)
  }

  /// The typing model's completions of the word being typed, the likeliest first.
  private var completions: [String] {
    guard let model, token.count <= 6 else { return [] }
    return model.completions(of: token.lowercased(), after: previous, allowing: allows)
  }

  func allows(_ word: String) -> Bool {
    !offensive.blocks(word, after: previous)
      || ownTerms.contains { $0.caseInsensitiveCompare(word) == .orderedSame }
  }

  /// What the taps read as, or nil where they can't be read.
  var decision: TypingDecoder.Decision? {
    guard var decoder, let keys, token.count >= 2, taps.count == token.count,
      !token.contains("'")
    else { return nil }
    let lower = token.lowercased()
    if token != lower { decoder.parameters.contextualValidMargin = decoder.parameters.validMargin }
    /// One of your own words in capitals, read for a word typed without them: only offered.
    func ownCapitals(_ word: String) -> Bool {
      word.dropFirst().contains(where: \.isUppercase)
        && !token.dropFirst().contains(where: \.isUppercase)
        && !vocabularySpellings.contains(word)
    }
    var result = decoder.decide(
      taps: taps, typed: lower, previous: previous, literalIsValid: valid, keys: keys)
    if let replacement = result?.replacement, ownCapitals(replacement) {
      let readings = result?.readings ?? []
      result?.replacement = readings.lazy.map(\.text).first {
        !ownCapitals($0)
          && decoder.replaces(
            with: $0, taps: taps, typed: lower, previous: previous, literalIsValid: valid,
            keys: keys
          ) == true
      }
    }
    return result
  }
}

/// Generations are protected by a lock on both sides of the queue. Superseded queued
/// searches are skipped before decoding; a running search can finish but cannot publish.
nonisolated final class SuggestionWorker: @unchecked Sendable {
  enum Execution: Sendable { case background, immediate }
  let queue = DispatchQueue(label: "EnviousWisprKeyboardKit.suggestions", qos: .userInitiated)
  private let lock = NSLock()
  private var generation: UInt64 = 0
  let execution: Execution

  init(execution: Execution = .background) { self.execution = execution }

  @discardableResult
  func invalidate() -> UInt64 {
    lock.lock()
    defer { lock.unlock() }
    generation += 1
    return generation
  }

  func isCurrent(_ value: UInt64) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return generation == value
  }

  @MainActor
  func submit<T: Sendable>(
    _ work: @escaping @Sendable () -> T,
    completion: @escaping @MainActor @Sendable (T) -> Void
  ) {
    let ticket = invalidate()
    if execution == .immediate {
      completion(work())
      return
    }
    queue.async { [self] in
      guard isCurrent(ticket) else { return }
      let result = work()
      guard isCurrent(ticket) else { return }
      Task { @MainActor [self] in
        guard isCurrent(ticket) else { return }
        completion(result)
      }
    }
  }
}

/// Tracks the suggestion strip's published context and any tail pills (`index >= 1`) carried
/// visually while an async `SuggestionWorker` search is in flight. Keeps slots 1–2 and dividers
/// from blanking/flashing on mid-word keystrokes while rejecting stale tail taps until fresh
/// results publish.
@MainActor
struct SuggestionStripState {
  private var contextPrefix: String?
  private var layoutRevision = -1
  private var staleTail: [KeyboardSuggestion] = []

  mutating func clear(contextPrefix: String?, layoutRevision: Int) {
    staleTail = []
    self.contextPrefix = contextPrefix
    self.layoutRevision = layoutRevision
  }

  mutating func recordFresh(before: String?, layoutRevision: Int) {
    let prefix: String
    if let before, let token = AutocorrectEngine.currentToken(in: before), before.hasSuffix(token) {
      prefix = String(before.dropLast(token.count))
    } else {
      prefix = before ?? ""
    }
    clear(contextPrefix: prefix, layoutRevision: layoutRevision)
  }

  mutating func carriedTail(
    before: String?,
    token: String,
    current: [KeyboardSuggestion],
    layoutRevision: Int,
    display: ([KeyboardSuggestion]) -> [KeyboardSuggestion]
  ) -> [KeyboardSuggestion] {
    let prefix = before.flatMap { $0.hasSuffix(token) ? String($0.dropLast(token.count)) : nil }
    let previousTail = Array(
      current.dropFirst().prefix(2).filter {
        switch $0.kind {
        case .primary, .secondary, .nextWord, .emoji: true
        case .keepLiteral, .revert, .swiped: false
        }
      })
    let sameContext =
      prefix != nil
      && contextPrefix == prefix
      && self.layoutRevision == layoutRevision
    for item in display(previousTail) where !staleTail.contains(item) {
      staleTail.append(item)
    }
    contextPrefix = prefix
    self.layoutRevision = layoutRevision
    return sameContext ? previousTail : []
  }

  func rejects(_ suggestion: KeyboardSuggestion) -> Bool {
    guard !staleTail.isEmpty else { return false }
    switch suggestion.kind {
    case .keepLiteral, .revert, .swiped: return false
    case .primary, .secondary, .nextWord, .emoji: return staleTail.contains(suggestion)
    }
  }
}
