import Foundation

/// One snippet expansion owed after downstream cleanup and AI polish complete.
public struct SnippetExpansionRecord: Sendable, Equatable {
  public let sentinel: String
  public let expansion: String
  public let suppressFollowingSentenceEnding: Bool

  public init(
    sentinel: String,
    expansion: String,
    suppressFollowingSentenceEnding: Bool = false
  ) {
    self.sentinel = sentinel
    self.expansion = expansion
    self.suppressFollowingSentenceEnding = suppressFollowingSentenceEnding
  }
}

public struct SnippetExpansionOutcome: Sendable, Equatable {
  public let text: String
  public let records: [SnippetExpansionRecord]
  public let usedPlaceholders: Set<SnippetPlaceholder>
  public let isWholeDictation: Bool
  public let containsOnlySnippets: Bool

  public init(
    text: String,
    records: [SnippetExpansionRecord],
    usedPlaceholders: Set<SnippetPlaceholder>,
    isWholeDictation: Bool,
    containsOnlySnippets: Bool
  ) {
    self.text = text
    self.records = records
    self.usedPlaceholders = usedPlaceholders
    self.isWholeDictation = isWholeDictation
    self.containsOnlySnippets = containsOnlySnippets
  }

  public var didFire: Bool { !records.isEmpty }
}

/// Pure, `Sendable` voice-snippet matcher that masks fired snippets behind per-run sentinels.
public struct SnippetExpander: Sendable {
  public typealias CandidateSource = @Sendable () -> String

  static let prefix = "EWSNIP"

  private let candidateSource: CandidateSource

  public init(candidateSource: @escaping CandidateSource = SnippetExpander.randomCandidate) {
    self.candidateSource = candidateSource
  }

  public static let randomCandidate: CandidateSource = {
    var hex = ""
    for _ in 0..<4 {
      hex += String(format: "%08x", UInt32.random(in: UInt32.min...UInt32.max))
    }
    return prefix + hex
  }

  public func expand(
    _ text: String,
    using vocabulary: SnippetVocabulary,
    values: SnippetDynamicValues
  ) -> SnippetExpansionOutcome {
    guard vocabulary.canFire else {
      return SnippetExpansionOutcome(
        text: text,
        records: [],
        usedPlaceholders: [],
        isWholeDictation: false,
        containsOnlySnippets: false
      )
    }

    let keyword = SnippetText.normalize(vocabulary.keyword)
    let pieces = Self.split(text)
    let wordIndices = pieces.indices.filter { !pieces[$0].isWhitespaceRun }

    var out = pieces.first?.isWhitespaceRun == true ? pieces[0].text : ""
    var records: [SnippetExpansionRecord] = []
    var issued: Set<String> = []
    var usedPlaceholders: Set<SnippetPlaceholder> = []
    var matchedWordCount = 0

    lazy var resolvedExpansions: [String] = vocabulary.snippets.map {
      SnippetPlaceholder.resolve($0.expansion, using: values)
    }
    lazy var domainCanCollide: Bool = Self.domainCanCollide(
      rawInput: text,
      resolvedExpansions: resolvedExpansions
    )

    var cursor = 0
    while cursor < wordIndices.count {
      let pieceIndex = wordIndices[cursor]
      let token = pieces[pieceIndex].text

      guard
        SnippetText.normalize(token) == keyword,
        !SnippetText.endsSentence(token),
        let hit = Self.longestMatch(
          in: vocabulary.snippets,
          pieces: pieces,
          wordIndices: wordIndices,
          startingAt: cursor + 1
        )
      else {
        out += token
        if let gap = Self.whitespaceAfter(pieceIndex, in: pieces) {
          out += gap
        }
        cursor += 1
        continue
      }

      let lastWordIndex = wordIndices[cursor + hit.length]
      let lastToken = pieces[lastWordIndex].text
      let sentinel = mintSentinel(
        rawInput: text,
        resolvedExpansions: resolvedExpansions,
        alreadyIssued: issued,
        domainCanCollide: domainCanCollide
      )
      issued.insert(sentinel)

      let resolved = SnippetPlaceholder.resolve(hit.snippet.expansion, using: values)
      usedPlaceholders.formUnion(SnippetPlaceholder.placeholders(in: hit.snippet.expansion))

      let spansEntireDictation = (cursor == 0 && cursor + hit.length == wordIndices.count - 1)
      let trailing = Self.trailingToRestore(
        lastToken: lastToken,
        expansion: resolved,
        isWholeDictation: spansEntireDictation
      )

      records.append(
        SnippetExpansionRecord(
          sentinel: sentinel,
          expansion: resolved,
          suppressFollowingSentenceEnding: trailing.suppressed
        ))

      let firstTriggerToken = pieces[wordIndices[cursor + 1]].text
      out +=
        SnippetText.leadingPunctuation(token)
        + SnippetText.leadingPunctuation(firstTriggerToken)
        + sentinel
        + trailing.restored
      if let gap = Self.whitespaceAfter(lastWordIndex, in: pieces) {
        out += gap
      }

      let consumedTokens = hit.length + 1
      matchedWordCount += consumedTokens
      cursor += consumedTokens
    }

    let isWholeDictation =
      records.count == 1 && !wordIndices.isEmpty && matchedWordCount == wordIndices.count
    let containsOnlySnippets =
      !records.isEmpty && !wordIndices.isEmpty && matchedWordCount == wordIndices.count

    return SnippetExpansionOutcome(
      text: out,
      records: records,
      usedPlaceholders: usedPlaceholders,
      isWholeDictation: isWholeDictation,
      containsOnlySnippets: containsOnlySnippets
    )
  }

  static func trailingToRestore(
    lastToken: String,
    expansion: String,
    isWholeDictation: Bool
  ) -> (restored: String, suppressed: Bool) {
    let run = SnippetText.trailingPunctuation(lastToken)
    guard isWholeDictation || SnippetText.endsSentence(expansion) else {
      return (run, false)
    }
    return (SnippetText.droppingSentenceEndings(from: run), true)
  }

  static func domainCanCollide(rawInput: String, resolvedExpansions: [String]) -> Bool {
    rawInput.contains(prefix) || resolvedExpansions.contains { $0.contains(prefix) }
  }

  func mintSentinel(
    rawInput: String,
    resolvedExpansions: [String],
    alreadyIssued: Set<String>,
    domainCanCollide: Bool
  ) -> String {
    for _ in 0..<8 {
      let candidate = candidateSource()
      if alreadyIssued.contains(candidate) { continue }
      if domainCanCollide || !candidate.hasPrefix(Self.prefix) {
        if rawInput.contains(candidate) { continue }
        if resolvedExpansions.contains(where: { $0.contains(candidate) }) { continue }
      }
      return candidate
    }

    var suffix = 0
    while true {
      let candidate = "\(Self.prefix)fallback\(suffix)"
      let collides =
        alreadyIssued.contains(candidate)
        || (domainCanCollide
          && (rawInput.contains(candidate)
            || resolvedExpansions.contains(where: { $0.contains(candidate) })))
      if !collides {
        return candidate
      }
      suffix += 1
    }
  }

  // MARK: - Matching

  private struct Match {
    let snippet: Snippet
    let length: Int
  }

  private static func longestMatch(
    in snippets: [Snippet],
    pieces: [Piece],
    wordIndices: [Int],
    startingAt: Int
  ) -> Match? {
    var best: Match?
    for snippet in snippets {
      let tokens = snippet.triggerTokens
      guard !tokens.isEmpty, startingAt + tokens.count <= wordIndices.count else { continue }
      var matched = true
      for offset in tokens.indices {
        let piece = pieces[wordIndices[startingAt + offset]]
        if SnippetText.normalize(piece.text) != tokens[offset] {
          matched = false
          break
        }
        if offset < tokens.count - 1, SnippetText.endsSentence(piece.text) {
          matched = false
          break
        }
      }
      guard matched else { continue }
      if let currentBest = best {
        if tokens.count > currentBest.length {
          best = Match(snippet: snippet, length: tokens.count)
        }
      } else {
        best = Match(snippet: snippet, length: tokens.count)
      }
    }
    return best
  }

  // MARK: - Whitespace-preserving Tokenization

  private struct Piece {
    let text: String
    let isWhitespaceRun: Bool
  }

  private static func split(_ text: String) -> [Piece] {
    var pieces: [Piece] = []
    var current = ""
    var currentIsSpace: Bool?
    for character in text {
      let isSpace = character.isWhitespace
      if currentIsSpace == nil || currentIsSpace == isSpace {
        current.append(character)
        currentIsSpace = isSpace
      } else if let wasSpace = currentIsSpace {
        pieces.append(Piece(text: current, isWhitespaceRun: wasSpace))
        current = String(character)
        currentIsSpace = isSpace
      }
    }
    if let currentIsSpace, !current.isEmpty {
      pieces.append(Piece(text: current, isWhitespaceRun: currentIsSpace))
    }
    return pieces
  }

  private static func whitespaceAfter(_ index: Int, in pieces: [Piece]) -> String? {
    let next = index + 1
    guard next < pieces.count, pieces[next].isWhitespaceRun else { return nil }
    return pieces[next].text
  }
}
