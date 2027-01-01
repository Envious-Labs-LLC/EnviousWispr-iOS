import Foundation

public struct CustomWordsTransferEntry: Equatable, Hashable, Sendable {
  public let word: String
  public let aliases: [String]
  public let caseSensitive: Bool
  public let strictness: CustomWordMatchStrictness?

  public init(
    word: String,
    aliases: [String] = [],
    caseSensitive: Bool = false,
    strictness: CustomWordMatchStrictness? = nil
  ) {
    self.word = word
    self.aliases = aliases
    self.caseSensitive = caseSensitive
    self.strictness = strictness
  }
}

public struct CustomWordsImportResult: Equatable, Sendable {
  public let added: Int
  public let skippedExisting: Int

  public init(added: Int, skippedExisting: Int) {
    self.added = added
    self.skippedExisting = skippedExisting
  }
}

public enum CustomWordsTransferError: LocalizedError, Equatable, Sendable {
  case tooLarge(limit: Int)
  case unsupportedVersion(Int)
  case notAnEnviousWisprFile
  case malformed

  public var errorDescription: String? {
    switch self {
    case .tooLarge(let limit):
      return String(
        localized:
          "That list has more than \(String(limit)) words. Try importing a smaller batch."
      )
    case .unsupportedVersion(let version):
      return String(
        localized:
          "That file was exported by a newer version of EnviousWispr (format \(String(version))). Update the app, then try again."
      )
    case .notAnEnviousWisprFile:
      return String(localized: "That file did not come from EnviousWispr.")
    case .malformed:
      return String(localized: "That file is damaged and cannot be read.")
    }
  }
}

public struct PortableCustomWord: Codable, Equatable, Sendable {
  public let id: UUID
  public let canonical: String
  public let aliases: [String]
  public let category: String
  public let priority: Int
  public let forceReplace: Bool
  public let caseSensitive: Bool
  public let minSimilarityOverride: Double?
  public let learnedAliases: [String]?
  public let learnedAt: Date?

  public init(
    id: UUID = UUID(),
    canonical: String,
    aliases: [String] = [],
    category: String = "general",
    priority: Int = 0,
    forceReplace: Bool = false,
    caseSensitive: Bool = false,
    minSimilarityOverride: Double? = nil,
    learnedAliases: [String]? = nil,
    learnedAt: Date? = nil
  ) {
    self.id = id
    self.canonical = canonical
    self.aliases = aliases
    self.category = category
    self.priority = priority
    self.forceReplace = forceReplace
    self.caseSensitive = caseSensitive
    self.minSimilarityOverride = minSimilarityOverride
    self.learnedAliases = learnedAliases
    self.learnedAt = learnedAt
  }

  public init(_ record: CustomWordRecord) {
    self.init(
      id: record.id,
      canonical: record.word,
      aliases: record.aliases,
      category: "general",
      priority: 0,
      forceReplace: false,
      caseSensitive: record.caseSensitive,
      minSimilarityOverride: record.strictness?.similarityOverride,
      learnedAliases: nil,
      learnedAt: nil
    )
  }

  private enum CodingKeys: String, CodingKey {
    case id
    case canonical
    case aliases
    case category
    case priority
    case forceReplace
    case caseSensitive
    case minSimilarityOverride
    case learnedAliases
    case learnedAt
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
    self.canonical = try container.decode(String.self, forKey: .canonical)
    self.aliases = try container.decodeIfPresent([String].self, forKey: .aliases) ?? []
    self.category = try container.decodeIfPresent(String.self, forKey: .category) ?? "general"
    self.priority = try container.decodeIfPresent(Int.self, forKey: .priority) ?? 0
    self.forceReplace = try container.decodeIfPresent(Bool.self, forKey: .forceReplace) ?? false
    self.caseSensitive = try container.decodeIfPresent(Bool.self, forKey: .caseSensitive) ?? false
    self.minSimilarityOverride = try container.decodeIfPresent(
      Double.self,
      forKey: .minSimilarityOverride
    )
    self.learnedAliases = try container.decodeIfPresent([String].self, forKey: .learnedAliases)
    self.learnedAt = try? container.decodeIfPresent(Date.self, forKey: .learnedAt)
  }
}

public struct CustomWordsTransferDocument: Codable, Equatable, Sendable {
  public static let formatIdentifier = "com.enviouswispr.custom-words"
  public static let currentVersion = 1

  public let format: String
  public let version: Int
  public let words: [PortableCustomWord]

  public init(records: [CustomWordRecord]) {
    self.format = Self.formatIdentifier
    self.version = Self.currentVersion
    self.words = records.map(PortableCustomWord.init)
  }

  public init(words: [PortableCustomWord], version: Int = Self.currentVersion) {
    self.format = Self.formatIdentifier
    self.version = version
    self.words = words
  }

  private enum CodingKeys: String, CodingKey {
    case format
    case version
    case words
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.format =
      try container.decodeIfPresent(String.self, forKey: .format) ?? Self.formatIdentifier
    self.version = try container.decode(Int.self, forKey: .version)
    self.words = try container.decode([PortableCustomWord].self, forKey: .words)
  }
}

public enum CustomWordsTransfer {
  public static let maximumBytes = 2 * 1024 * 1024
  public static let maximumWords = 5_000

  public enum FormatHint: Sendable {
    case auto
    case json
    case csv
    case plainText
  }

  public struct ImportPreview: Equatable, Sendable {
    public let toAdd: [CustomWordsTransferEntry]
    public let duplicatesWithExisting: Int
    public let skippedEmptyOrInvalid: Int

    public init(
      toAdd: [CustomWordsTransferEntry],
      duplicatesWithExisting: Int,
      skippedEmptyOrInvalid: Int
    ) {
      self.toAdd = toAdd
      self.duplicatesWithExisting = duplicatesWithExisting
      self.skippedEmptyOrInvalid = skippedEmptyOrInvalid
    }
  }

  // MARK: - Export

  public static func exportJSON(records: [CustomWordRecord]) throws -> Data {
    let document = CustomWordsTransferDocument(records: records)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try encoder.encode(document)
  }

  public static func exportText(records: [CustomWordRecord]) -> String {
    records.map(\.word).joined(separator: "\n")
  }

  // MARK: - Import

  public static func parse(
    data: Data,
    existing: [CustomWordRecord] = [],
    hint: FormatHint = .auto
  ) throws -> ImportPreview {
    guard data.count <= maximumBytes else {
      throw CustomWordsTransferError.tooLarge(limit: maximumWords)
    }
    guard let text = String(data: data, encoding: .utf8) else {
      throw CustomWordsTransferError.malformed
    }
    return try parse(text: text, existing: existing, hint: hint)
  }

  public static func parse(
    text: String,
    existing: [CustomWordRecord] = [],
    hint: FormatHint = .auto
  ) throws -> ImportPreview {
    guard text.utf8.count <= maximumBytes else {
      throw CustomWordsTransferError.tooLarge(limit: maximumWords)
    }
    let normalized = stripLeadingBOM(text)
    let trimmed = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      return ImportPreview(toAdd: [], duplicatesWithExisting: 0, skippedEmptyOrInvalid: 0)
    }

    switch hint {
    case .json:
      return try parseJSON(Data(trimmed.utf8), existing: existing)
    case .csv:
      return try parseCSV(normalized, existing: existing)
    case .plainText:
      return try parsePlainText(normalized, existing: existing)
    case .auto:
      if trimmed.first == "{" || trimmed.first == "[" {
        return try parseJSON(Data(trimmed.utf8), existing: existing)
      }
      if looksLikeCSV(normalized) {
        return try parseCSV(normalized, existing: existing)
      }
      return try parsePlainText(normalized, existing: existing)
    }
  }

  // MARK: - JSON Parsing

  private struct NativeDictionaryEnvelope: Decodable {
    let schemaVersion: Int
    let words: [CustomWordRecord]
  }

  private static func parseJSON(
    _ data: Data,
    existing: [CustomWordRecord]
  ) throws -> ImportPreview {
    let jsonObject: Any
    do {
      jsonObject = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    } catch {
      throw CustomWordsTransferError.malformed
    }

    guard let dict = jsonObject as? [String: Any] else {
      throw CustomWordsTransferError.notAnEnviousWisprFile
    }

    if let format = dict["format"] as? String,
      format != CustomWordsTransferDocument.formatIdentifier
    {
      throw CustomWordsTransferError.notAnEnviousWisprFile
    }

    let claimsPortableFormat =
      (dict["format"] as? String) == CustomWordsTransferDocument.formatIdentifier

    if let rawVersion = dict["version"] {
      guard let version = rawVersion as? Int else {
        throw CustomWordsTransferError.malformed
      }
      guard version >= 1 else {
        throw CustomWordsTransferError.malformed
      }
      guard version <= CustomWordsTransferDocument.currentVersion else {
        throw CustomWordsTransferError.unsupportedVersion(version)
      }
      guard let rawWords = dict["words"] as? [[String: Any]] else {
        throw claimsPortableFormat
          ? CustomWordsTransferError.malformed
          : CustomWordsTransferError.notAnEnviousWisprFile
      }
      guard rawWords.count <= maximumWords else {
        throw CustomWordsTransferError.tooLarge(limit: maximumWords)
      }
      if rawWords.first?["canonical"] != nil || rawWords.isEmpty && claimsPortableFormat {
        let doc: CustomWordsTransferDocument
        do {
          doc = try JSONDecoder().decode(CustomWordsTransferDocument.self, from: data)
        } catch {
          throw CustomWordsTransferError.malformed
        }
        return try buildPreview(
          from: doc.words.map { word in
            RawCandidate(
              word: word.canonical,
              aliases: word.aliases,
              caseSensitive: word.caseSensitive,
              strictness: normalizedImportedStrictness(
                CustomWordMatchStrictness(similarityOverride: word.minSimilarityOverride)
              )
            )
          },
          existing: existing
        )
      } else {
        // Allow version: 1 with native CustomWordRecord entries (`word` key).
        let records: [CustomWordRecord]
        do {
          struct VersionedRecords: Decodable {
            let words: [CustomWordRecord]
          }
          records = try JSONDecoder().decode(VersionedRecords.self, from: data).words
        } catch {
          throw CustomWordsTransferError.malformed
        }
        return try buildPreview(
          from: records.map { record in
            RawCandidate(
              word: record.word,
              aliases: record.aliases,
              caseSensitive: record.caseSensitive,
              strictness: normalizedImportedStrictness(record.strictness)
            )
          },
          existing: existing
        )
      }
    }

    if let rawSchemaVersion = dict["schemaVersion"] {
      guard let schemaVersion = rawSchemaVersion as? Int else {
        throw CustomWordsTransferError.malformed
      }
      guard schemaVersion >= 1 else {
        throw CustomWordsTransferError.malformed
      }
      guard schemaVersion <= 1 else {
        throw CustomWordsTransferError.unsupportedVersion(schemaVersion)
      }
      if let rawWords = dict["words"] as? [Any], rawWords.count > maximumWords {
        throw CustomWordsTransferError.tooLarge(limit: maximumWords)
      }
      let native: NativeDictionaryEnvelope
      do {
        native = try JSONDecoder().decode(NativeDictionaryEnvelope.self, from: data)
      } catch {
        throw CustomWordsTransferError.malformed
      }
      return try buildPreview(
        from: native.words.map { record in
          RawCandidate(
            word: record.word,
            aliases: record.aliases,
            caseSensitive: record.caseSensitive,
            strictness: normalizedImportedStrictness(record.strictness)
          )
        },
        existing: existing
      )
    }

    throw claimsPortableFormat
      ? CustomWordsTransferError.malformed
      : CustomWordsTransferError.notAnEnviousWisprFile
  }

  // MARK: - CSV Parsing

  private enum CSVColumn: Equatable {
    case word
    case aliases
    case caseSensitive
    case strictness
    case ignore
  }

  private static func looksLikeCSV(_ text: String) -> Bool {
    let rows = parseCSVRows(text, maxRows: 5)
    guard let first = rows.first(where: { !isBlankRow($0) }) else {
      return false
    }
    if headerColumns(from: first) != nil {
      return true
    }
    // Without a header, treat as CSV only when quoting or typed columns (bool/strictness) appear.
    let nonEmptyRows = rows.filter { !isBlankRow($0) }
    if text.contains("\"") && nonEmptyRows.contains(where: { $0.count >= 2 }) {
      return true
    }
    return nonEmptyRows.contains { row in
      guard row.count >= 3 else { return false }
      let col2 = row[2].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      let col3 =
        row.count >= 4 ? row[3].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : ""
      let isBoolCol = ["true", "false", "1", "0", "yes", "no"].contains(col2)
      let isStrictnessCol = ["loose", "standard", "default", "strict"].contains(col3)
      return isBoolCol || isStrictnessCol
    }
  }

  private static func headerColumns(from row: [String]) -> [CSVColumn]? {
    guard !row.isEmpty else { return nil }
    let normalized = row.map {
      cleanControlCharacters($0)
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
    }
    guard normalized[0] == "word" || normalized[0] == "canonical" else {
      return nil
    }
    var mapping: [CSVColumn] = [.word]
    for column in normalized.dropFirst() {
      switch column {
      case "aliases", "alias", "heard_as", "heard as", "heardas":
        mapping.append(.aliases)
      case "casesensitive", "case_sensitive", "case sensitive":
        mapping.append(.caseSensitive)
      case "strictness", "match", "match_strictness", "match strictness", "minsimilarityoverride":
        mapping.append(.strictness)
      case "category", "priority", "forcereplace", "force_replace", "id":
        mapping.append(.ignore)
      default:
        return nil
      }
    }
    return mapping
  }

  private static func parseCSV(
    _ text: String,
    existing: [CustomWordRecord]
  ) throws -> ImportPreview {
    let rows = parseCSVRows(text, maxRows: maximumWords + 2)
    guard !rows.isEmpty else {
      return ImportPreview(toAdd: [], duplicatesWithExisting: 0, skippedEmptyOrInvalid: 0)
    }

    var startIndex = 0
    while startIndex < rows.count && isBlankRow(rows[startIndex]) {
      startIndex += 1
    }
    guard startIndex < rows.count else {
      return ImportPreview(toAdd: [], duplicatesWithExisting: 0, skippedEmptyOrInvalid: 0)
    }

    let columns: [CSVColumn]
    let dataStartIndex: Int
    if let detected = headerColumns(from: rows[startIndex]) {
      columns = detected
      dataStartIndex = startIndex + 1
    } else {
      columns = [.word, .aliases, .caseSensitive, .strictness]
      dataStartIndex = startIndex
    }

    let dataRows = rows[dataStartIndex...].filter { !isBlankRow($0) }
    guard dataRows.count <= maximumWords else {
      throw CustomWordsTransferError.tooLarge(limit: maximumWords)
    }

    var candidates: [RawCandidate] = []
    for row in dataRows {
      var word = ""
      var aliases: [String] = []
      var caseSensitive = false
      var strictness: CustomWordMatchStrictness?

      for (index, column) in columns.enumerated() where index < row.count {
        let cell = row[index]
        switch column {
        case .word:
          word = cell
        case .aliases:
          aliases.append(contentsOf: parseAliasList(cell))
        case .caseSensitive:
          caseSensitive = parseBool(cell)
        case .strictness:
          strictness = parseStrictness(cell)
        case .ignore:
          break
        }
      }
      candidates.append(
        RawCandidate(
          word: word,
          aliases: aliases,
          caseSensitive: caseSensitive,
          strictness: strictness
        )
      )
    }

    return try buildPreview(from: candidates, existing: existing)
  }

  private static func parseCSVRows(_ text: String, maxRows: Int) -> [[String]] {
    var rows: [[String]] = []
    var currentRow: [String] = []
    var currentField = ""
    var inQuotes = false

    let scalars = Array(text.unicodeScalars)
    var index = 0
    while index < scalars.count {
      let scalar = scalars[index]
      if inQuotes {
        if scalar == "\"" {
          if index + 1 < scalars.count && scalars[index + 1] == "\"" {
            currentField.unicodeScalars.append("\"")
            index += 2
            continue
          } else {
            inQuotes = false
          }
        } else {
          currentField.unicodeScalars.append(scalar)
        }
      } else {
        if scalar == "\"" && currentField.trimmingCharacters(in: .whitespaces).isEmpty {
          currentField.removeAll(keepingCapacity: true)
          inQuotes = true
        } else if scalar == "," {
          currentRow.append(currentField)
          currentField.removeAll(keepingCapacity: true)
        } else if scalar == "\r" || scalar == "\n" {
          if scalar == "\r" && index + 1 < scalars.count && scalars[index + 1] == "\n" {
            index += 1
          }
          currentRow.append(currentField)
          rows.append(currentRow)
          currentRow.removeAll(keepingCapacity: true)
          currentField.removeAll(keepingCapacity: true)
          if rows.count >= maxRows {
            return rows
          }
        } else {
          currentField.unicodeScalars.append(scalar)
        }
      }
      index += 1
    }

    if inQuotes || !currentField.isEmpty || !currentRow.isEmpty {
      currentRow.append(currentField)
      rows.append(currentRow)
    }
    return rows
  }

  // MARK: - Plain Text Parsing

  private static func parsePlainText(
    _ text: String,
    existing: [CustomWordRecord]
  ) throws -> ImportPreview {
    let separators = CharacterSet(charactersIn: ",\n\r\t")
    var candidates: [RawCandidate] = []
    var current = ""
    var invalidCount = 0

    func flushSegment() throws {
      defer { current.removeAll(keepingCapacity: true) }
      let rawTrimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !rawTrimmed.isEmpty else { return }
      let cleaned = cleanControlCharacters(rawTrimmed)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard !cleaned.isEmpty else {
        invalidCount += 1
        return
      }
      candidates.append(
        RawCandidate(word: cleaned, aliases: [], caseSensitive: false, strictness: nil)
      )
      if candidates.count > maximumWords {
        throw CustomWordsTransferError.tooLarge(limit: maximumWords)
      }
    }

    for scalar in text.unicodeScalars {
      if separators.contains(scalar) {
        try flushSegment()
      } else {
        current.unicodeScalars.append(scalar)
      }
    }
    try flushSegment()

    let preview = try buildPreview(from: candidates, existing: existing)
    return ImportPreview(
      toAdd: preview.toAdd,
      duplicatesWithExisting: preview.duplicatesWithExisting,
      skippedEmptyOrInvalid: preview.skippedEmptyOrInvalid + invalidCount
    )
  }

  // MARK: - Shared Normalization & Helpers

  private struct RawCandidate {
    let word: String
    let aliases: [String]
    let caseSensitive: Bool
    let strictness: CustomWordMatchStrictness?
  }

  private static func buildPreview(
    from candidates: [RawCandidate],
    existing: [CustomWordRecord]
  ) throws -> ImportPreview {
    let existingKeys = Set(existing.map { $0.word.lowercased() })
    var batchKeys = Set<String>()
    var toAdd: [CustomWordsTransferEntry] = []
    var duplicatesWithExisting = 0
    var skippedEmptyOrInvalid = 0

    for candidate in candidates {
      let cleanedWord = cleanControlCharacters(candidate.word)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard !cleanedWord.isEmpty else {
        skippedEmptyOrInvalid += 1
        continue
      }

      let wordKey = cleanedWord.lowercased()
      guard batchKeys.insert(wordKey).inserted else {
        continue
      }

      if toAdd.count + duplicatesWithExisting + 1 > maximumWords {
        throw CustomWordsTransferError.tooLarge(limit: maximumWords)
      }

      if existingKeys.contains(wordKey) {
        duplicatesWithExisting += 1
        continue
      }

      var aliasKeys: Set<String> = [wordKey]
      var cleanedAliases: [String] = []
      for alias in candidate.aliases {
        let cleanedAlias = cleanControlCharacters(alias)
          .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedAlias.isEmpty else { continue }
        let aliasKey = cleanedAlias.lowercased()
        guard aliasKeys.insert(aliasKey).inserted else { continue }
        cleanedAliases.append(cleanedAlias)
      }

      toAdd.append(
        CustomWordsTransferEntry(
          word: cleanedWord,
          aliases: cleanedAliases,
          caseSensitive: candidate.caseSensitive,
          strictness: normalizedImportedStrictness(candidate.strictness)
        )
      )
    }

    return ImportPreview(
      toAdd: toAdd,
      duplicatesWithExisting: duplicatesWithExisting,
      skippedEmptyOrInvalid: skippedEmptyOrInvalid
    )
  }

  private static func stripLeadingBOM(_ text: String) -> String {
    if text.hasPrefix("\u{FEFF}") {
      return String(text.dropFirst())
    }
    return text
  }

  private static func cleanControlCharacters(_ text: String) -> String {
    let filtered = text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
    return String(String.UnicodeScalarView(filtered))
  }

  private static func isBlankRow(_ row: [String]) -> Bool {
    row.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  }

  private static func parseAliasList(_ raw: String) -> [String] {
    let separators = CharacterSet(charactersIn: ",;\n\r")
    return raw.components(separatedBy: separators)
      .map { cleanControlCharacters($0).trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  private static func parseBool(_ raw: String) -> Bool {
    let lowered = cleanControlCharacters(raw)
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    return ["true", "1", "yes"].contains(lowered)
  }

  private static func parseStrictness(_ raw: String) -> CustomWordMatchStrictness? {
    let lowered = cleanControlCharacters(raw)
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    switch lowered {
    case "loose":
      return .loose
    case "strict":
      return .strict
    case "standard", "default", "":
      return nil
    default:
      if let value = Double(lowered) {
        return normalizedImportedStrictness(CustomWordMatchStrictness(similarityOverride: value))
      }
      return nil
    }
  }

  private static func normalizedImportedStrictness(
    _ strictness: CustomWordMatchStrictness?
  ) -> CustomWordMatchStrictness? {
    switch strictness {
    case .loose: .loose
    case .strict: .strict
    case .standard, nil: nil
    }
  }
}
