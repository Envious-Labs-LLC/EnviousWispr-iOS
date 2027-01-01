import Foundation

/// Source and status filter for browsing saved dictation history.
public enum DictationHistoryFilter: String, CaseIterable, Equatable, Hashable, Sendable {
  case all
  case keyboard
  case app
  case needsAttention

  public func matches(_ item: DictationHistoryItem) -> Bool {
    switch self {
    case .all:
      true
    case .keyboard:
      item.record.owner.kind == .keyboard
    case .app:
      item.record.owner.kind == .app
    case .needsAttention:
      item.status == .failed
        || item.status == .interrupted
        || item.status == .deliveryUncertain
        || item.displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }

  public static func filter(
    _ items: [DictationHistoryItem],
    by filter: DictationHistoryFilter,
    query: String = ""
  ) -> [DictationHistoryItem] {
    let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return items.filter { item in
      guard filter.matches(item) else { return false }
      guard !trimmedQuery.isEmpty else { return true }
      if item.displayText.localizedStandardContains(trimmedQuery) {
        return true
      }
      if let rawText = item.record.rawText, rawText != item.displayText {
        return rawText.localizedStandardContains(trimmedQuery)
      }
      return false
    }
  }
}
