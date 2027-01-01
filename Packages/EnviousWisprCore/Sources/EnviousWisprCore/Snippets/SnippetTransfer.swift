import Foundation

public enum SnippetTransferLimits {
  public static let maxBytes = 2 * 1024 * 1024
  public static let maxCount = 2_000
  public static let maxJSONBytes = 64 * 1024 * 1024
  public static let maxJSONSnippets = 100_000
}

public enum SnippetTransferError: Error, LocalizedError, Equatable, Sendable {
  case tooLarge
  case notAnEnviousWisprSnippetsFile
  case unsupportedVersion(Int)
  case malformed
  case malformedCSV(line: Int)
  case emptyInput

  public var errorDescription: String? {
    switch self {
    case .tooLarge:
      return String(localized: "That is too large to import here.")
    case .notAnEnviousWisprSnippetsFile:
      return String(localized: "That file is not an EnviousWispr snippets file.")
    case .unsupportedVersion(let version):
      return String(
        localized:
          "That file was exported by a newer version of EnviousWispr (format \(version)). Update the app, then try again."
      )
    case .malformed:
      return String(localized: "That file could not be read.")
    case .malformedCSV(let line):
      return String(localized: "That CSV has a quoting problem on line \(line).")
    case .emptyInput:
      return String(localized: "Paste or choose a file with at least one snippet.")
    }
  }
}

/// JSON export and import document matching Mac `SnippetsTransferDocument` (`version: 1`).
public struct SnippetTransferDocument: Codable, Sendable, Equatable {
  public let version: Int
  /// Exported for Mac parity; NEVER applied when importing into iOS.
  public let keyword: String
  public let snippets: [Snippet]

  public init(
    version: Int = 1,
    keyword: String = SnippetVocabulary.defaultKeyword,
    snippets: [Snippet]
  ) {
    self.version = version
    self.keyword = keyword
    self.snippets = snippets
  }

  private struct Header: Decodable {
    let version: Int
    let snippets: [AnyDecodable]
  }

  private struct AnyDecodable: Decodable {}

  public static func isJSON(_ data: Data) -> Bool {
    (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil
  }

  public static func looksLikeOurs(_ data: Data) -> Bool {
    guard let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    else { return false }
    return (json as? [String: Any])?["snippets"] != nil
  }

  public init(data: Data) throws {
    let header: Header
    do {
      header = try JSONDecoder().decode(Header.self, from: data)
    } catch {
      if Self.isJSON(data) {
        throw Self.looksLikeOurs(data)
          ? SnippetTransferError.malformed
          : SnippetTransferError.notAnEnviousWisprSnippetsFile
      }
      throw SnippetTransferError.malformed
    }
    guard header.version >= 1 else { throw SnippetTransferError.malformed }
    guard header.version <= 1 else { throw SnippetTransferError.unsupportedVersion(header.version) }
    guard header.snippets.count <= SnippetTransferLimits.maxJSONSnippets else {
      throw SnippetTransferError.tooLarge
    }
    do {
      self = try JSONDecoder().decode(SnippetTransferDocument.self, from: data)
    } catch {
      throw SnippetTransferError.malformed
    }
  }
}

public struct SnippetTransferEntry: Sendable, Equatable {
  public let trigger: String
  public let expansion: String

  public init(trigger: String, expansion: String) {
    self.trigger = trigger
    self.expansion = expansion
  }

  public var collisionKey: String? {
    Snippet(trigger: trigger, expansion: expansion).collisionKey
  }

  public func collidesWith(_ snippet: Snippet) -> Bool {
    Snippet(trigger: trigger, expansion: expansion).collidesWith(snippet)
  }
}

public struct SnippetTransferParseResult: Sendable, Equatable {
  public let entries: [SnippetTransferEntry]
  public let skippedCount: Int

  public init(entries: [SnippetTransferEntry], skippedCount: Int) {
    self.entries = entries
    self.skippedCount = skippedCount
  }
}

public struct SnippetTransferImportPreview: Sendable, Equatable {
  public let entries: [SnippetTransferEntry]
  public let newCount: Int
  public let duplicateCount: Int
  public let skippedCount: Int

  public init(
    entries: [SnippetTransferEntry],
    newCount: Int,
    duplicateCount: Int,
    skippedCount: Int
  ) {
    self.entries = entries
    self.newCount = newCount
    self.duplicateCount = duplicateCount
    self.skippedCount = skippedCount
  }

  public var totalImportableCount: Int { newCount + duplicateCount }
}

public enum SnippetTransfer {
  public enum FormatHint: String, CaseIterable, Sendable {
    case auto
    case json
    case csv
    case plainText
  }

  public static func exportJSON(
    snippets: [Snippet],
    keyword: String = SnippetVocabulary.defaultKeyword
  ) throws -> Data {
    let cleaned = SnippetText.normalize(keyword)
    let exportKeyword = cleaned.isEmpty ? SnippetVocabulary.defaultKeyword : cleaned
    let document = SnippetTransferDocument(version: 1, keyword: exportKeyword, snippets: snippets)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try encoder.encode(document)
  }

  public static func parse(data: Data, format: FormatHint = .auto) throws
    -> SnippetTransferParseResult
  {
    let byteLimit =
      (format == .csv || format == .plainText)
      ? SnippetTransferLimits.maxBytes
      : SnippetTransferLimits.maxJSONBytes
    guard data.count <= byteLimit else {
      throw SnippetTransferError.tooLarge
    }
    guard let text = decodeText(from: data) else {
      throw SnippetTransferError.malformed
    }
    return try parse(text: text, format: format)
  }

  public static func parse(text: String, format: FormatHint = .auto) throws
    -> SnippetTransferParseResult
  {
    let normalized = stripLeadingBOM(from: text)
    let trimmed = stripLeadingBOM(from: normalized.trimmingCharacters(in: .whitespacesAndNewlines))
    guard !trimmed.isEmpty else {
      throw SnippetTransferError.emptyInput
    }

    let isAutoJSON =
      format == .auto
      && (trimmed.hasPrefix("{") || trimmed.hasPrefix("["))
      && SnippetTransferDocument.isJSON(Data(trimmed.utf8))

    if format == .json || isAutoJSON {
      let jsonData = Data(trimmed.utf8)
      guard jsonData.count <= SnippetTransferLimits.maxJSONBytes else {
        throw SnippetTransferError.tooLarge
      }
      let document = try SnippetTransferDocument(data: jsonData)
      return try normalizeAndDeduplicate(
        document.snippets.map { ($0.trigger, $0.expansion) },
        initialSkipped: 0,
        maxEntries: SnippetTransferLimits.maxJSONSnippets
      )
    }

    guard normalized.utf8.count <= SnippetTransferLimits.maxBytes else {
      throw SnippetTransferError.tooLarge
    }

    let rawLines = normalized.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    let trimmedLines = rawLines.map { String($0).trimmingCharacters(in: .whitespaces) }

    let useCSV: Bool
    switch format {
    case .csv:
      useCSV = true
    case .plainText:
      useCSV = false
    case .auto:
      useCSV = shouldParseAsCSV(trimmedLines: trimmedLines)
    case .json:
      useCSV = false
    }

    if useCSV {
      let parsed = try parseCSV(normalized)
      return try normalizeAndDeduplicate(
        parsed.pairs,
        initialSkipped: parsed.skipped,
        maxEntries: SnippetTransferLimits.maxCount
      )
    } else {
      let parsed = try parsePlainLines(trimmedLines)
      return try normalizeAndDeduplicate(
        parsed.pairs,
        initialSkipped: parsed.skipped,
        maxEntries: SnippetTransferLimits.maxCount
      )
    }
  }

  public static func preview(
    _ result: SnippetTransferParseResult,
    against existing: [Snippet]
  ) -> SnippetTransferImportPreview {
    let existingKeys = Set(existing.compactMap(\.collisionKey))
    var deduplicated: [SnippetTransferEntry] = []
    deduplicated.reserveCapacity(result.entries.count)
    var seenKeys: Set<String> = []
    seenKeys.reserveCapacity(result.entries.count)
    var extraSkipped = 0
    var duplicateCount = 0
    var newCount = 0

    for entry in result.entries {
      let candidate = Snippet(trigger: entry.trigger, expansion: entry.expansion)
      guard let key = candidate.collisionKey,
        !entry.expansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else {
        extraSkipped += 1
        continue
      }
      guard seenKeys.insert(key).inserted else {
        extraSkipped += 1
        continue
      }
      deduplicated.append(entry)
      if existingKeys.contains(key) {
        duplicateCount += 1
      } else {
        newCount += 1
      }
    }

    return SnippetTransferImportPreview(
      entries: deduplicated,
      newCount: newCount,
      duplicateCount: duplicateCount,
      skippedCount: result.skippedCount + extraSkipped
    )
  }

  // MARK: - Private Helpers

  private static func stripLeadingBOM(from text: String) -> String {
    var slice = Substring(text)
    while slice.first == "\u{FEFF}" {
      slice = slice.dropFirst()
    }
    return String(slice)
  }

  private static func decodeText(from data: Data) -> String? {
    if data.starts(with: [0xEF, 0xBB, 0xBF]) {
      return String(data: data.dropFirst(3), encoding: .utf8)
    }
    if data.starts(with: [0xFE, 0xFF]) {
      return String(data: data.dropFirst(2), encoding: .utf16BigEndian)
    }
    if data.starts(with: [0xFF, 0xFE]) {
      return String(data: data.dropFirst(2), encoding: .utf16LittleEndian)
    }
    return String(data: data, encoding: .utf8)
  }

  private static func normalizeAndDeduplicate(
    _ rawPairs: [(String, String)],
    initialSkipped: Int,
    maxEntries: Int
  ) throws -> SnippetTransferParseResult {
    var entries: [SnippetTransferEntry] = []
    entries.reserveCapacity(min(rawPairs.count, maxEntries))
    var seenKeys: Set<String> = []
    seenKeys.reserveCapacity(min(rawPairs.count, maxEntries))
    var skipped = initialSkipped

    for (rawTrigger, rawExpansion) in rawPairs {
      let trigger = rawTrigger.trimmingCharacters(in: .whitespacesAndNewlines)
      let probe = Snippet(trigger: trigger, expansion: rawExpansion)
      guard let key = probe.collisionKey,
        !rawExpansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else {
        skipped += 1
        continue
      }
      guard seenKeys.insert(key).inserted else {
        skipped += 1
        continue
      }
      entries.append(SnippetTransferEntry(trigger: trigger, expansion: rawExpansion))
      if entries.count > maxEntries {
        throw SnippetTransferError.tooLarge
      }
    }

    return SnippetTransferParseResult(entries: entries, skippedCount: skipped)
  }

  private static func shouldParseAsCSV(trimmedLines: [String]) -> Bool {
    let nonEmpty = trimmedLines.filter { !$0.isEmpty }
    guard let first = nonEmpty.first else { return false }

    if let firstCSV = try? scanCSVRecords(first).first, isCSVHeader(firstCSV) {
      return true
    }

    for line in nonEmpty {
      if line.hasPrefix("\"") && !leadingQuotedHasExplicitPlainSeparator(line) {
        return true
      }
      if hasQuotedFieldAfterComma(line) {
        return true
      }
    }

    let hasPlainSeparator = nonEmpty.contains { $0.contains("\t") || $0.contains("=>") }
    if hasPlainSeparator {
      return false
    }
    return nonEmpty.contains { $0.contains(",") }
  }

  private static func leadingQuotedHasExplicitPlainSeparator(_ line: String) -> Bool {
    guard let close = closingQuoteIndex(in: line) else { return false }
    let tail = line[line.index(after: close)...].drop(while: { $0 == " " })
    return tail.hasPrefix("\t") || tail.hasPrefix("=>")
  }

  private static func hasQuotedFieldAfterComma(_ line: String) -> Bool {
    guard let commaQuote = line.range(of: ",\"") else { return false }
    for separator in ["\t", "=>"] {
      if let sepRange = line.range(of: separator), sepRange.lowerBound < commaQuote.lowerBound {
        return false
      }
    }
    return true
  }

  private static func closingQuoteIndex(in line: String) -> String.Index? {
    guard line.first == "\"" else { return nil }
    var index = line.index(after: line.startIndex)
    while index < line.endIndex {
      if line[index] == "\"" {
        let next = line.index(after: index)
        if next < line.endIndex && line[next] == "\"" {
          index = line.index(after: next)
          continue
        }
        return index
      }
      index = line.index(after: index)
    }
    return nil
  }

  private static func isCSVHeader(_ record: [String]) -> Bool {
    guard record.count >= 2 else { return false }
    let left = record[0].trimmingCharacters(in: .whitespaces).lowercased()
    let right = record[1].trimmingCharacters(in: .whitespaces).lowercased()
    return ["trigger", "name", "snippet"].contains(left)
      && ["expansion", "text"].contains(right)
  }

  private static func isPlainHeader(left: String, right: String) -> Bool {
    let l = strippingDoubleQuotes(left.trimmingCharacters(in: .whitespaces)).lowercased()
    let r = strippingDoubleQuotes(right.trimmingCharacters(in: .whitespaces)).lowercased()
    return ["trigger", "name", "snippet"].contains(l)
      && (r == "expansion" || r == "text")
  }

  private static func strippingDoubleQuotes(_ value: String) -> String {
    guard value.count >= 2, value.first == "\"", value.last == "\"" else { return value }
    return String(value.dropFirst().dropLast()).replacingOccurrences(of: "\"\"", with: "\"")
  }

  private static func parsePlainLines(_ lines: [String]) throws -> (
    pairs: [(String, String)], skipped: Int
  ) {
    var pairs: [(String, String)] = []
    var skipped = 0
    var sawFirst = false

    for line in lines where !line.isEmpty {
      guard let (rawLeft, rawRight) = splitPlainLine(line) else {
        sawFirst = true
        skipped += 1
        continue
      }
      if !sawFirst {
        sawFirst = true
        if isPlainHeader(left: rawLeft, right: rawRight) {
          continue
        }
      }
      let trigger = strippingDoubleQuotes(rawLeft.trimmingCharacters(in: .whitespaces))
      let expansion = strippingDoubleQuotes(rawRight.trimmingCharacters(in: .whitespaces))
      pairs.append((trigger, expansion))
      if pairs.count > SnippetTransferLimits.maxCount * 2 {
        throw SnippetTransferError.tooLarge
      }
    }

    return (pairs, skipped)
  }

  private static func splitPlainLine(_ line: String) -> (String, String)? {
    if let close = closingQuoteIndex(in: line) {
      let left = String(line[...close])
      let rest = line[line.index(after: close)...].drop(while: { $0 == " " })
      if rest.hasPrefix("\t") {
        return (left, String(rest.dropFirst()))
      }
      if rest.hasPrefix("=>") {
        return (left, String(rest.dropFirst(2)))
      }
    }

    let tabRange = line.range(of: "\t")
    let arrowRange = line.range(of: "=>")
    let chosen: Range<String.Index>?
    switch (tabRange, arrowRange) {
    case (.some(let tab), .some(let arrow)):
      chosen = tab.lowerBound <= arrow.lowerBound ? tab : arrow
    case (.some(let tab), .none):
      chosen = tab
    case (.none, .some(let arrow)):
      chosen = arrow
    case (.none, .none):
      chosen = nil
    }
    guard let chosen else { return nil }
    return (String(line[..<chosen.lowerBound]), String(line[chosen.upperBound...]))
  }

  private enum CSVState {
    case fieldStart
    case unquoted
    case quoted
    case quoteInQuoted
  }

  private static func scanCSVRecords(
    _ text: String,
    onRecord: ([String], _ explicit: Bool) throws -> Void
  ) throws {
    var record: [String] = []
    var field = ""
    var explicit = false
    var state = CSVState.fieldStart
    var line = 1
    var recordStartLine = 1
    var scalars = text.unicodeScalars.makeIterator()
    var pending = scalars.next()

    func endField() {
      record.append(field)
      field = ""
    }

    func endRecord() throws {
      endField()
      let finished = record
      let wasExplicit = explicit
      record = []
      explicit = false
      recordStartLine = line
      try onRecord(finished, wasExplicit)
    }

    func consumeLFAfterCR() {
      if pending == "\n" {
        pending = scalars.next()
      }
    }

    while let c = pending {
      pending = scalars.next()
      switch state {
      case .fieldStart, .unquoted:
        if c == "\"" && state == .fieldStart {
          explicit = true
          state = .quoted
        } else if c == "," {
          explicit = true
          endField()
          state = .fieldStart
        } else if c == "\r" {
          consumeLFAfterCR()
          line += 1
          try endRecord()
          state = .fieldStart
        } else if c == "\n" {
          line += 1
          try endRecord()
          state = .fieldStart
        } else {
          field.unicodeScalars.append(c)
          state = .unquoted
        }
      case .quoted:
        if c == "\"" {
          state = .quoteInQuoted
        } else {
          field.unicodeScalars.append(c)
          if c == "\r" {
            line += 1
            if pending == "\n" {
              field.unicodeScalars.append("\n")
              pending = scalars.next()
            }
          } else if c == "\n" {
            line += 1
          }
        }
      case .quoteInQuoted:
        if c == "\"" {
          field.unicodeScalars.append("\"")
          state = .quoted
        } else if c == "," {
          endField()
          state = .fieldStart
        } else if c == "\r" {
          consumeLFAfterCR()
          line += 1
          try endRecord()
          state = .fieldStart
        } else if c == "\n" {
          line += 1
          try endRecord()
          state = .fieldStart
        } else {
          throw SnippetTransferError.malformedCSV(line: recordStartLine)
        }
      }
    }

    if state == .quoted {
      throw SnippetTransferError.malformedCSV(line: recordStartLine)
    }
    if state != .fieldStart || !record.isEmpty || !field.isEmpty || explicit {
      try endRecord()
    }
  }

  private static func scanCSVRecords(_ text: String) throws -> [[String]] {
    var records: [[String]] = []
    try scanCSVRecords(text) { fields, _ in
      records.append(fields)
    }
    return records
  }

  private static func parseCSV(_ text: String) throws -> (pairs: [(String, String)], skipped: Int) {
    var pairs: [(String, String)] = []
    var skipped = 0
    var first = true

    try scanCSVRecords(text) { record, explicit in
      if !explicit && record.count == 1
        && record[0].trimmingCharacters(in: .whitespaces).isEmpty
      {
        return
      }
      if first {
        first = false
        if isCSVHeader(record) {
          return
        }
      }
      guard record.count >= 2 else {
        skipped += 1
        return
      }
      pairs.append((record[0], record[1]))
      if pairs.count > SnippetTransferLimits.maxCount * 2 {
        throw SnippetTransferError.tooLarge
      }
    }

    return (pairs, skipped)
  }
}
