import Foundation

/// Supported fire-time snippet fill-ins (`{{date}}`, `{{time}}`, `{{day}}`, `{{month}}`, and
/// `{{year}}` on iOS). Unrecognized `{{...}}` tokens such as `{{clipboard}}` stay literal.
public enum SnippetPlaceholder: String, CaseIterable, Codable, Sendable {
  case date
  case time
  case day
  case month
  case year

  public var token: String { "{{\(rawValue)}}" }
}

/// Frozen locale, calendar, timezone, and timestamp captured once per dictation take.
public struct SnippetDynamicValues: Sendable, Equatable {
  public let now: Date
  public let locale: Locale
  public let timeZone: TimeZone

  public init(now: Date, locale: Locale, timeZone: TimeZone) {
    self.now = now
    self.locale = locale
    self.timeZone = timeZone
  }

  public static func current(now: Date = Date()) -> SnippetDynamicValues {
    SnippetDynamicValues(now: now, locale: .current, timeZone: .current)
  }
}

extension SnippetPlaceholder {
  private struct Span {
    let range: Range<String.Index>
    let placeholder: SnippetPlaceholder?
  }

  private static func spans(in text: String) -> [Span] {
    var result: [Span] = []
    var cursor = text.startIndex
    while let open = text.range(of: "{{", options: .literal, range: cursor..<text.endIndex) {
      guard
        let close = text.range(
          of: "}}", options: .literal, range: open.upperBound..<text.endIndex)
      else {
        break
      }
      let inner = text[open.upperBound..<close.lowerBound]
      let name = inner.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      result.append(
        Span(
          range: open.lowerBound..<close.upperBound,
          placeholder: SnippetPlaceholder(rawValue: name)
        ))
      cursor = close.upperBound
    }
    return result
  }

  public static func placeholders(in text: String) -> Set<SnippetPlaceholder> {
    Set(spans(in: text).compactMap(\.placeholder))
  }

  public static func carriesUnsupportedPlaceholder(_ text: String) -> Bool {
    spans(in: text).contains { $0.placeholder == nil }
  }

  /// The whole text in order: its supported fill-ins, and the stretches between them.
  static func pieces(
    of text: String
  ) -> [(text: Substring, placeholder: SnippetPlaceholder?)] {
    var pieces: [(text: Substring, placeholder: SnippetPlaceholder?)] = []
    var cursor = text.startIndex
    for span in spans(in: text) where span.placeholder != nil {
      pieces.append((text[cursor..<span.range.lowerBound], nil))
      pieces.append((text[span.range], span.placeholder))
      cursor = span.range.upperBound
    }
    pieces.append((text[cursor...], nil))
    return pieces
  }

  /// Resolves supported fill-ins in a single left-to-right pass without re-scanning replacements.
  public static func resolve(_ text: String, using values: SnippetDynamicValues) -> String {
    pieces(of: text).reduce(into: "") { out, piece in
      out += piece.placeholder.map { value(of: $0, using: values) } ?? String(piece.text)
    }
  }

  private static func value(
    of placeholder: SnippetPlaceholder,
    using values: SnippetDynamicValues
  ) -> String {
    switch placeholder {
    case .date:
      return values.now.formatted(
        Date.FormatStyle(
          date: .abbreviated,
          time: .omitted,
          locale: values.locale,
          calendar: values.locale.calendar,
          timeZone: values.timeZone
        ))
    case .time:
      return values.now.formatted(
        Date.FormatStyle(
          date: .omitted,
          time: .shortened,
          locale: values.locale,
          calendar: values.locale.calendar,
          timeZone: values.timeZone
        ))
    case .day:
      return values.now.formatted(
        Date.FormatStyle(
          date: nil,
          time: nil,
          locale: values.locale,
          calendar: values.locale.calendar,
          timeZone: values.timeZone
        ).weekday(.wide))
    case .month:
      return values.now.formatted(
        Date.FormatStyle(
          date: nil,
          time: nil,
          locale: values.locale,
          calendar: values.locale.calendar,
          timeZone: values.timeZone
        ).month(.wide))
    case .year:
      return values.now.formatted(
        Date.FormatStyle(
          date: nil,
          time: nil,
          locale: values.locale,
          calendar: values.locale.calendar,
          timeZone: values.timeZone
        ).year(.defaultDigits))
    }
  }
}
