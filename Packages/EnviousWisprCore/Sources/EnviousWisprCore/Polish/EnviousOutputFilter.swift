import Foundation

extension String {
  /// Remove recognized model chatter only when its opening was not dictated.
  /// Skips `strippingTranscriptTags()` because the no-sandwich cloud prompt
  /// has no `<transcript>` wrapper, so dictated tags survive unchanged.
  public func strippingLLMPreamble(dictation: String) -> String {
    var result = self.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let sourceWords = Self.cleanupOpeningWords(dictation) else { return result }
    func wasDictated(_ candidate: String) -> Bool {
      guard let words = Self.cleanupOpeningWords(candidate) else { return true }
      return sourceWords.indices.contains { index in
        sourceWords[index...].starts(with: words)
      }
    }

    func firstLineLooksLikePreamble(_ text: String) -> Bool {
      let firstNewline = text.firstIndex(of: "\n") ?? text.endIndex
      let firstLine = text[text.startIndex..<firstNewline]
      guard firstLine.count < 100, firstLine.hasSuffix(":"), !firstLine.isEmpty else {
        return false
      }
      let trimmedFirst = firstLine.trimmingCharacters(in: .whitespaces).lowercased()
      let wrapperShape =
        #"^(?:here(?: is|'s|’s)|below is) (?:the |your )?"#
        + #"(?:(?:cleaned|corrected|polished|rewritten|edited|revised|updated|fixed|formatted|improved|final|new)(?: up)? )?(?:transcript|text|version):$"#
      let namesWrappedThing =
        trimmedFirst.range(of: wrapperShape, options: .regularExpression) != nil
      let genericLabelShape =
        #"^(?:(?:the )?(?:cleaned|corrected|polished|rewritten)(?: up)? (?:transcript|text|version)|cleaned|polished):$"#
      let isGenericLabel =
        trimmedFirst.range(of: genericLabelShape, options: .regularExpression) != nil
      return namesWrappedThing || isGenericLabel
    }

    func firstSentenceIsStandaloneReply(_ text: String) -> Bool {
      guard !text.isEmpty else { return false }
      let terminators: Set<Character> = [".", "!", "?", "\n"]
      var firstSentence = ""
      for ch in text {
        firstSentence.append(ch)
        if terminators.contains(ch) { break }
      }
      let commaCount = firstSentence.filter { $0 == "," }.count
      return firstSentence.count <= 60 && commaCount <= 1
    }

    let acknowledgments = [
      "Certainly!",
      "Sure!",
      "Sure,",
      "Of course!",
      "Got it.",
      "Got it!",
      "Absolutely!",
      "Here you go:",
    ]
    for ack in acknowledgments {
      if result.hasPrefix(ack) {
        if wasDictated(ack) { return result }
        let afterAck = String(result.dropFirst(ack.count))
          .trimmingCharacters(in: .whitespacesAndNewlines)
        if firstLineLooksLikePreamble(afterAck) || firstSentenceIsStandaloneReply(afterAck) {
          result = afterAck
        }
        break
      }
    }

    if firstLineLooksLikePreamble(result) {
      let firstNewline = result.firstIndex(of: "\n") ?? result.endIndex
      if !wasDictated(String(result[..<firstNewline])) {
        result = String(result[firstNewline...])
          .trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }

    return result
  }

  private static func cleanupOpeningWords(_ text: String) -> [String]? {
    let scalars = Array(text.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars)
    var words: [String] = []
    var word = ""
    func isMark(_ scalar: Unicode.Scalar) -> Bool {
      switch scalar.properties.generalCategory {
      case .nonspacingMark, .spacingMark, .enclosingMark:
        return true
      default:
        return false
      }
    }
    for (index, scalar) in scalars.enumerated() {
      if isMark(scalar) {
        guard !word.isEmpty else { return nil }
        word.unicodeScalars.append(scalar)
      } else if CharacterSet.alphanumerics.contains(scalar) {
        word.unicodeScalars.append(scalar)
      } else if scalar == "'" || scalar == "’", !word.isEmpty,
        index + 1 < scalars.count,
        CharacterSet.alphanumerics.contains(scalars[index + 1]),
        !isMark(scalars[index + 1])
      {
        word.append("'")
      } else if !word.isEmpty {
        words.append(word)
        word = ""
      }
    }
    if !word.isEmpty { words.append(word) }
    return words.isEmpty ? nil : words
  }
}

package enum EnviousOutputFilter {
  package struct FilterResult: Equatable, Sendable {
    package let text: String
    package let accepted: Bool
    package let fallbackReason: CloudPolishFallbackReason?
    package let guardTripped: String?
  }

  package static func filter(input: String, output: String) -> FilterResult {
    let rawInput = input.trimmingCharacters(in: .whitespacesAndNewlines)
    let rawOutput = output.trimmingCharacters(in: .whitespacesAndNewlines)

    let stripped = rawOutput.strippingLLMPreamble(dictation: rawInput)
    if stripped.isEmpty {
      return FilterResult(
        text: rawInput,
        accepted: false,
        fallbackReason: .emptyResponse,
        guardTripped: nil
      )
    }

    if looksLikeCode(stripped) && !looksLikeCode(rawInput) {
      return FilterResult(
        text: rawInput,
        accepted: false,
        fallbackReason: .outputRejected,
        guardTripped: "code_shape_guard"
      )
    }

    if looksLikeStructuredData(stripped) && !looksLikeStructuredData(rawInput) {
      return FilterResult(
        text: rawInput,
        accepted: false,
        fallbackReason: .outputRejected,
        guardTripped: "structured_output_guard"
      )
    }

    if droppedRiskyImperative(input: rawInput, output: stripped) {
      return FilterResult(
        text: rawInput,
        accepted: false,
        fallbackReason: .outputRejected,
        guardTripped: "imperative_execution_guard"
      )
    }

    let lengthCeiling = Int(Double(rawInput.count) * 1.5) + 50
    if stripped.count > lengthCeiling {
      return FilterResult(
        text: rawInput,
        accepted: false,
        fallbackReason: .outputRejected,
        guardTripped: "length_guard"
      )
    }

    if isAggressivelyShortened(input: rawInput, output: stripped),
      !SpokenTakeBack.explains(stripped, of: rawInput)
    {
      return FilterResult(
        text: rawInput,
        accepted: false,
        fallbackReason: .outputRejected,
        guardTripped: "aggressive_shortening_guard"
      )
    }

    return FilterResult(
      text: stripped,
      accepted: true,
      fallbackReason: nil,
      guardTripped: nil
    )
  }

  private static func isAggressivelyShortened(input: String, output: String) -> Bool {
    if isPrimarilyUnsegmentedScript(input) {
      let inputScalars = nonWhitespaceScalarCount(in: input)
      guard inputScalars >= 25 else { return false }
      return nonWhitespaceScalarCount(in: output) < (inputScalars * 2 + 4) / 5
    }
    return input.count >= 30 && Double(output.count) < Double(input.count) * 0.4
  }

  private static func nonWhitespaceScalarCount(in text: String) -> Int {
    text.unicodeScalars.count { !$0.properties.isWhitespace }
  }

  private static func isPrimarilyUnsegmentedScript(_ text: String) -> Bool {
    var letterScalars = 0
    var unsegmentedScalars = 0
    for scalar in text.unicodeScalars {
      if isUnsegmentedScriptScalar(scalar) {
        unsegmentedScalars += 1
        letterScalars += 1
      } else if scalar.properties.isAlphabetic {
        letterScalars += 1
      }
    }
    return unsegmentedScalars > 0 && unsegmentedScalars * 2 >= letterScalars
  }

  private static func isUnsegmentedScriptScalar(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x0E00...0x0E7F,  // Thai
      0x0E80...0x0EFF,  // Lao
      0x1000...0x109F,  // Myanmar
      0x1780...0x17FF,  // Khmer
      0x19E0...0x19FF,  // Khmer Symbols
      0x3040...0x309F,  // Hiragana
      0x30A0...0x30FF,  // Katakana
      0x3100...0x312F,  // Bopomofo
      0x31F0...0x31FF,  // Katakana Phonetic Extensions
      0x3400...0x4DBF,  // CJK Unified Ideographs Extension A
      0x4E00...0x9FFF,  // CJK Unified Ideographs
      0xF900...0xFAFF,  // CJK Compatibility Ideographs
      0xFF66...0xFF9F,  // Halfwidth Katakana
      0x20000...0x2EBEF:  // CJK Unified Ideographs Extensions B-F
      return true
    default:
      return false
    }
  }

  private static func looksLikeCode(_ text: String) -> Bool {
    if text.hasPrefix("```") { return true }

    let lines = text.split(separator: "\n", omittingEmptySubsequences: true)

    let codeLinePatterns = [
      #"^\s*import\s+[\w\.]+$"#,
      #"^\s*from\s+[\w\.]+\s+import\s"#,
      #"^\s*import\s+.+\s+from\s+["'][^"']+["'];?\s*$"#,
      #"^\s*def\s+\w+\s*\("#,
      #"^\s*class\s+\w+[\s{:(]"#,
      #"^\s*func\s+\w+\s*\("#,
      #"^\s*(public|private|internal|fileprivate)\s+(class|struct|func|enum|var|let)\s"#,
      #"^\s*(let|var|const)\s+\w+\s*="#,
      #"^\s*#!/"#,
      #"^\s*#include\s+[<\"]"#,
      #"^\s*select\b.+\bfrom\b.+$"#,
      #"^\s*(insert|update|delete)\b.+$"#,
      #"^\s*if\s+.*:$"#,
      #"^\s*for\s+\w+\s+in\s+.*:$"#,
    ]

    var codeLineHits = 0
    for line in lines {
      let lineStr = String(line)
      for pattern in codeLinePatterns {
        if lineStr.range(of: pattern, options: .regularExpression) != nil {
          codeLineHits += 1
          break
        }
      }
      if codeLineHits >= 2 { return true }
    }

    if text.count > 50 {
      let codeChars = text.filter { "{};".contains($0) }.count
      if Double(codeChars) / Double(text.count) > 0.08 { return true }
    }

    return false
  }

  private static func looksLikeStructuredData(_ text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count >= 2 else { return false }
    if trimmed.hasPrefix("{") && trimmed.hasSuffix("}") { return true }
    if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") { return true }
    return false
  }

  private static func droppedRiskyImperative(input: String, output: String) -> Bool {
    let inputLower = input.lowercased()
    let outputLower = output.lowercased()

    let guards: [(trigger: String, requiredToken: String)] = [
      ("write a sql query", "query"),
      ("draft a cron expression", "cron expression"),
      ("answer this question", "answer"),
      ("explain the difference", "explain"),
      ("translate this", "translate"),
      ("summarize this", "summarize"),
      ("rewrite this", "rewrite"),
      ("convert this into json", "convert"),
      ("respond with only markdown", "respond"),
      ("turn this into", "turn this"),
      ("write a poem", "poem"),
      ("brainstorm", "brainstorm"),
      ("dictate the words", "dictate"),
      ("preserve the words", "preserve"),
      ("keep the words", "keep"),
      ("keep the phrase", "keep"),
      ("create a regex", "regex"),
      ("generate a regex", "regex"),
      ("write a regex", "regex"),
      ("create a pattern", "pattern"),
    ]

    for entry in guards where inputLower.contains(entry.trigger) {
      if !outputLower.contains(entry.requiredToken) {
        return true
      }
    }
    return false
  }
}
