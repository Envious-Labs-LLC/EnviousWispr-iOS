import Foundation

/// What a tap on a Lock Screen voice note widget does.
enum VoiceNoteLockScreenAction: Equatable, Sendable {
  case record
  case finish
  case stay
}

/// Pure presentation state for `.accessoryCircular` and `.accessoryRectangular` Lock Screen
/// voice note widgets, shared with tests so every stage and fallback can be verified directly.
struct VoiceNoteLockScreen: Equatable, Sendable {
  let action: VoiceNoteLockScreenAction
  let circularSymbol: String
  let circularWord: String
  let circularAccessibilityLabel: String
  let rectangularTitle: String
  let rectangularDetail: String?
  let listeningSince: Date?
  let isEnding: Bool
  let savedNote: VoiceNote.Note?
  let showsSavedBadge: Bool
  let isSensitive: Bool

  static let defaultTitleLimit = 60
  static let defaultDetailLimit = 80
  static let emptyPrompt = "Tap to record a voice note"

  static func presentation(
    for stage: VoiceNote.Stage,
    notes: [VoiceNote.Note]
  ) -> VoiceNoteLockScreen {
    let newestNote = notes.first { summarizedTitle($0.text) != nil }

    switch stage {
    case .ready:
      if let note = newestNote, let title = summarizedTitle(note.text) {
        return VoiceNoteLockScreen(
          action: .record,
          circularSymbol: "mic.fill",
          circularWord: "Record",
          circularAccessibilityLabel: "Record a voice note",
          rectangularTitle: title,
          rectangularDetail: nil,
          listeningSince: nil,
          isEnding: false,
          savedNote: note,
          showsSavedBadge: false,
          isSensitive: true
        )
      }
      return VoiceNoteLockScreen(
        action: .record,
        circularSymbol: "mic.fill",
        circularWord: "Record",
        circularAccessibilityLabel: "Record a voice note",
        rectangularTitle: "Voice note",
        rectangularDetail: emptyPrompt,
        listeningSince: nil,
        isEnding: false,
        savedNote: nil,
        showsSavedBadge: false,
        isSensitive: false
      )

    case .starting:
      return VoiceNoteLockScreen(
        action: .stay,
        circularSymbol: "mic.fill",
        circularWord: "Starting",
        circularAccessibilityLabel: "Starting voice note",
        rectangularTitle: "Starting",
        rectangularDetail: "Getting microphone ready",
        listeningSince: nil,
        isEnding: false,
        savedNote: nil,
        showsSavedBadge: false,
        isSensitive: true
      )

    case .listening(let since, let isEnding, let words, _):
      return VoiceNoteLockScreen(
        action: .finish,
        circularSymbol: "stop.fill",
        circularWord: "Stop",
        circularAccessibilityLabel: "Finish the note",
        rectangularTitle: isEnding ? "Ending soon" : "Listening",
        rectangularDetail: summarizedTitle(words) ?? "Tap to finish",
        listeningSince: since,
        isEnding: isEnding,
        savedNote: nil,
        showsSavedBadge: false,
        isSensitive: true
      )

    case .writing(_, let words):
      return VoiceNoteLockScreen(
        action: .stay,
        circularSymbol: "text.bubble",
        circularWord: "Writing",
        circularAccessibilityLabel: "Writing voice note",
        rectangularTitle: "Writing...",
        rectangularDetail: summarizedTitle(words) ?? "Tidying up your note",
        listeningSince: nil,
        isEnding: false,
        savedNote: nil,
        showsSavedBadge: false,
        isSensitive: true
      )

    case .saved:
      if let note = newestNote, let title = summarizedTitle(note.text) {
        return VoiceNoteLockScreen(
          action: .record,
          circularSymbol: "checkmark",
          circularWord: "Saved",
          circularAccessibilityLabel: "Voice note saved. Record another",
          rectangularTitle: title,
          rectangularDetail: nil,
          listeningSince: nil,
          isEnding: false,
          savedNote: note,
          showsSavedBadge: true,
          isSensitive: true
        )
      }
      return VoiceNoteLockScreen(
        action: .record,
        circularSymbol: "checkmark",
        circularWord: "Saved",
        circularAccessibilityLabel: "Voice note saved. Record another",
        rectangularTitle: "Saved",
        rectangularDetail: emptyPrompt,
        listeningSince: nil,
        isEnding: false,
        savedNote: nil,
        showsSavedBadge: true,
        isSensitive: true
      )

    case .failed(_, let message, let canRetry):
      return VoiceNoteLockScreen(
        action: .record,
        circularSymbol: canRetry ? "arrow.clockwise" : "mic.fill",
        circularWord: canRetry ? "Retry" : "Record",
        circularAccessibilityLabel: canRetry ? "Try voice note again" : "Record a voice note",
        rectangularTitle: canRetry ? "Try again" : "Could not save",
        rectangularDetail: collapsed(message, maxLength: defaultDetailLimit) ?? emptyPrompt,
        listeningSince: nil,
        isEnding: false,
        savedNote: nil,
        showsSavedBadge: false,
        isSensitive: true
      )

    case .unsaved:
      return VoiceNoteLockScreen(
        action: .record,
        circularSymbol: "doc.on.clipboard",
        circularWord: "Record",
        circularAccessibilityLabel: "Record a voice note",
        rectangularTitle: "Copied note",
        rectangularDetail: "Could not save. Copied to clipboard.",
        listeningSince: nil,
        isEnding: false,
        savedNote: nil,
        showsSavedBadge: false,
        isSensitive: true
      )
    }
  }

  /// Extracts a compact single-line title from the first sentence, collapsing whitespace and
  /// skipping common abbreviations, initials, and numbered-list prefixes before truncating cleanly
  /// if the sentence exceeds `maxLength`.
  static func summarizedTitle(_ text: String, maxLength: Int = defaultTitleLimit) -> String? {
    let normalized = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard !normalized.isEmpty else { return nil }
    var sentenceEnd = normalized.endIndex
    normalized.enumerateSubstrings(
      in: normalized.startIndex..., options: [.bySentences, .substringNotRequired]
    ) { _, range, _, stop in
      sentenceEnd = range.upperBound
      let prefix = String(normalized[..<sentenceEnd]).trimmingCharacters(in: .whitespaces)
      if !continuesSentence(prefix) {
        stop = true
      }
    }
    let firstSentence = String(normalized[..<sentenceEnd]).trimmingCharacters(in: .whitespaces)
    let base = firstSentence.isEmpty ? normalized : firstSentence
    return truncate(base, maxLength: maxLength)
  }

  private static let abbreviations: Set<String> = [
    "dr.", "mr.", "mrs.", "ms.", "prof.", "sr.", "jr.", "st.", "vs.", "etc.", "e.g.", "i.e.",
    "a.m.", "p.m.", "fig.", "no.",
  ]

  private static func continuesSentence(_ prefix: String) -> Bool {
    guard let lastToken = prefix.split(whereSeparator: \.isWhitespace).last else { return false }
    let lower = lastToken.lowercased()
    if abbreviations.contains(lower) { return true }
    // Numbered list item prefix at the start of the text, e.g. "1. Buy milk".
    if prefix == lastToken, lower.hasSuffix("."), lower.count > 1,
      lower.dropLast().allSatisfy(\.isNumber)
    {
      return true
    }
    // Single-letter initials (e.g. "J.") or multi-dot initials (e.g. "U.S.").
    if lower.count == 2, lower.hasSuffix("."), lower.first?.isLetter == true { return true }
    if lower.hasSuffix("."), lower.contains(".") {
      let parts = lower.dropLast().split(separator: ".", omittingEmptySubsequences: false)
      if parts.count >= 2, parts.allSatisfy({ $0.count == 1 && $0.first?.isLetter == true }) {
        return true
      }
    }
    return false
  }

  private static func collapsed(_ text: String, maxLength: Int) -> String? {
    let normalized = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard !normalized.isEmpty else { return nil }
    return truncate(normalized, maxLength: maxLength)
  }

  private static func truncate(_ text: String, maxLength: Int) -> String {
    guard maxLength > 3, text.count > maxLength else {
      return String(text.prefix(max(0, maxLength)))
    }
    let budget = maxLength - 3
    let sliceLimit = min(text.count, budget + 1)
    let prefix = text[..<text.index(text.startIndex, offsetBy: sliceLimit)]
    let minimumStub = min(budget, max(8, maxLength / 3))
    if let lastSpace = prefix.lastIndex(where: \.isWhitespace), lastSpace > prefix.startIndex {
      let candidate = String(prefix[..<lastSpace]).trimmingCharacters(in: .whitespaces)
      if candidate.count >= minimumStub, candidate.count <= budget {
        return candidate + "..."
      }
    }
    return String(text.prefix(budget)).trimmingCharacters(in: .whitespaces) + "..."
  }
}
