import Foundation

/// Supported batch history export formats.
public enum HistoryExportFormat: String, CaseIterable, Equatable, Hashable, Sendable {
  case markdown
  case plainText

  public var fileExtension: String {
    switch self {
    case .markdown: "md"
    case .plainText: "txt"
    }
  }
}

/// Pure, text-only exporter for dictation history items. Never touches audio files or API keys.
public enum HistoryExporter {
  public static let unwrittenPlaceholder = "[Not turned into text yet]"

  public static func export(
    _ items: [DictationHistoryItem],
    format: HistoryExportFormat,
    locale: Locale = .current,
    timeZone: TimeZone = .current
  ) -> Data? {
    guard let text = exportText(items, format: format, locale: locale, timeZone: timeZone) else {
      return nil
    }
    return Data(text.utf8)
  }

  public static func exportText(
    _ items: [DictationHistoryItem],
    format: HistoryExportFormat,
    locale: Locale = .current,
    timeZone: TimeZone = .current
  ) -> String? {
    guard !items.isEmpty else { return nil }

    var calendar = locale.calendar
    calendar.locale = locale
    calendar.timeZone = timeZone

    let sorted = items.enumerated()
      .sorted { lhs, rhs in
        if lhs.element.record.createdAt != rhs.element.record.createdAt {
          return lhs.element.record.createdAt > rhs.element.record.createdAt
        }
        return lhs.offset < rhs.offset
      }
      .map(\.element)

    var dayGroups: [[DictationHistoryItem]] = []
    for item in sorted {
      if let lastDate = dayGroups.last?.last?.record.createdAt,
        calendar.isDate(lastDate, inSameDayAs: item.record.createdAt)
      {
        dayGroups[dayGroups.count - 1].append(item)
      } else {
        dayGroups.append([item])
      }
    }

    let dayFormat = Date.FormatStyle(
      date: .long,
      time: .omitted,
      locale: locale,
      calendar: calendar,
      timeZone: timeZone
    )
    let timeFormat = Date.FormatStyle(
      date: .omitted,
      time: .shortened,
      locale: locale,
      calendar: calendar,
      timeZone: timeZone
    )

    var sections: [String] = []
    sections.reserveCapacity(dayGroups.count + 1)
    sections.append(format == .markdown ? "# EnviousWispr History" : "EnviousWispr History")

    for group in dayGroups {
      guard let representativeDate = group.first?.record.createdAt else { continue }
      let dayHeading = representativeDate.formatted(dayFormat)
      var lines: [String] = [format == .markdown ? "## \(dayHeading)" : dayHeading]

      for item in group {
        let timeLabel = item.record.createdAt.formatted(timeFormat)
        let sourceLabel = sourceName(for: item.record.sourceKind ?? item.record.owner.kind)
        let body = bodyText(for: item)

        switch format {
        case .markdown:
          let fence = String(
            repeating: "`",
            count: max(3, maxConsecutiveBackticks(in: body) + 1)
          )
          let indented = body.replacingOccurrences(of: "\n", with: "\n  ")
          lines.append(
            "- **\(timeLabel)** (\(sourceLabel))\n  \(fence)text\n  \(indented)\n  \(fence)"
          )
        case .plainText:
          lines.append("\(timeLabel) (\(sourceLabel))\n\(body)")
        }
      }

      sections.append(lines.joined(separator: "\n\n"))
    }

    return sections.joined(separator: "\n\n") + "\n"
  }

  private static func sourceName(for kind: DictationActorKind) -> String {
    switch kind {
    case .app: "App"
    case .keyboard: "Keyboard"
    }
  }

  private static func bodyText(for item: DictationHistoryItem) -> String {
    let trimmed = item.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      return unwrittenPlaceholder
    }
    return
      trimmed
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
  }

  private static func maxConsecutiveBackticks(in text: String) -> Int {
    var best = 0
    var current = 0
    for character in text {
      if character == "`" {
        current += 1
        if current > best { best = current }
      } else {
        current = 0
      }
    }
    return best
  }
}
