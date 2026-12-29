import EnviousWisprCore
import Foundation

/// Whether an answer may replace what was dictated. These are the Mac app's checks on EG-1,
/// but for a short answer to words taken back.
enum EG1Checks {
  enum Refusal: String, Error { case empty, tooLong, tooShort, answeredAQuestion, lostASymbol }

  /// The answer to type, or nil when the words stay as they were.
  static func checked(_ answer: String, of text: String) -> String? {
    try? result(answer, of: text).get()
  }

  /// The answer to type, or why the words stay as they were.
  static func result(_ answer: String, of text: String) -> Result<String, Refusal> {
    let polished =
      answer.replacingOccurrences(
        of: "</?transcript>", with: "", options: [.regularExpression, .caseInsensitive]
      )
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .strippingLLMPreamble(dictation: text)
    guard !polished.isEmpty else { return .failure(.empty) }
    guard polished.count <= max(text.count * 3, 200) else { return .failure(.tooLong) }
    let words = text.split(whereSeparator: \.isWhitespace).count
    if words >= 10, polished.split(whereSeparator: \.isWhitespace).count < (words * 2 + 4) / 5,
      !SpokenTakeBack.explains(polished, of: text)
    {
      return .failure(.tooShort)
    }
    // A question that comes back as a statement was answered, not edited, unless the person broke
    // off asking it: "Can somebody call the, never mind, come in through the lobby."
    if looksLikeQuestion(text), !looksLikeQuestion(polished),
      !SpokenTakeBack.explains(polished, of: text, leftUnfinished: true)
    {
      return .failure(.answeredAQuestion)
    }
    // Every dictated /command or \path survives, as often as it was said.
    let kept = symbolTokens(in: polished)
    for (token, count) in symbolTokens(in: text) where kept[token, default: 0] < count {
      return .failure(.lostASymbol)
    }
    return .success(polished)
  }

  private static func symbolTokens(in text: String) -> [String: Int] {
    let pattern = #/[/\\]+[^\s/\\,.;:!?)\]}"'‘’“”«»`*]+/#
    return text.matches(of: pattern).reduce(into: [:]) { counts, match in
      counts[match.output.lowercased(), default: 0] += 1
    }
  }

  private static func looksLikeQuestion(_ text: String) -> Bool {
    if text.contains("?") || text.contains("\u{FF1F}") { return true }
    let fillers: Set = ["um", "uh", "so", "like", "well", "okay", "ok"]
    let words = text.lowercased()
      .split(whereSeparator: \.isWhitespace)
      .map(String.init)
      .drop { fillers.contains($0.trimmingCharacters(in: .punctuationCharacters)) }
    guard let first = words.first else { return false }
    let auxiliaries: Set = [
      "should", "can", "do", "does", "did", "is", "are", "could", "would", "has", "have", "will",
    ]
    if auxiliaries.contains(first) { return true }
    // "How do we" asks. "How we handle this" does not.
    if ["how", "what", "where", "when", "who", "why"].contains(first) {
      let second = words.dropFirst().first ?? ""
      if auxiliaries.contains(second) || ["many", "much", "long", "often"].contains(second) {
        return true
      }
    }
    let start = words.prefix(5).joined(separator: " ")
    return [
      "i was wondering if", "i'm wondering if", "wondering if", "whether we should",
      "do you know if", "is there a", "are we",
    ].contains { start.hasPrefix($0) }
  }
}
