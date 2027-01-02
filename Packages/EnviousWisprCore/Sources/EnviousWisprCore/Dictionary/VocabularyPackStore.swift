import Foundation
import Synchronization
import os

/// Bundled domain vocabulary packs that stay off until the user enables them.
public enum VocabularyPackID: String, CaseIterable, Codable, Identifiable, Sendable {
  case tech
  case medical
  case legal
  case brands
  case names

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .tech:
      String(localized: "Tech", bundle: .module)
    case .medical:
      String(localized: "Medical", bundle: .module)
    case .legal:
      String(localized: "Legal", bundle: .module)
    case .brands:
      String(localized: "Brands", bundle: .module)
    case .names:
      String(localized: "Names", bundle: .module)
    }
  }

  public var summary: String {
    switch self {
    case .tech:
      String(localized: "Developer tools, frameworks, and cloud terms.", bundle: .module)
    case .medical:
      String(localized: "Clinical terms, procedures, and medications.", bundle: .module)
    case .legal:
      String(localized: "Legal terms, filings, and statutes.", bundle: .module)
    case .brands:
      String(localized: "Companies, apps, and product names.", bundle: .module)
    case .names:
      String(localized: "First names and surnames.", bundle: .module)
    }
  }

  public var symbol: String {
    switch self {
    case .tech:
      "cpu"
    case .medical:
      "cross.case"
    case .legal:
      "scale.3d"
    case .brands:
      "tag"
    case .names:
      "person.2"
    }
  }

  public var exampleTerms: [String] {
    switch self {
    case .tech:
      ["AngularJS", "Dockerfile", "OpenAI"]
    case .medical:
      ["acetaminophen", "amoxicillin", "echocardiogram"]
    case .legal:
      ["appellate", "subpoena", "tortfeasor"]
    case .brands:
      ["adidas", "Anker", "Bluesky"]
    case .names:
      ["Adeline", "Brielle", "Farooq"]
    }
  }
}

/// Lazy-loading, fail-open reader for bundled domain vocabulary packs.
/// Disabled packs are never decoded.
public final class VocabularyPackStore: Sendable {
  private static let logger = Logger(
    subsystem: "com.enviouswispr",
    category: "VocabularyPackStore"
  )
  private static let sharedCache = Mutex<[VocabularyPackID: [CustomWordEntry]]>([:])

  private let bundle: Bundle
  private let usesSharedCache: Bool
  private let instanceCache = Mutex<[VocabularyPackID: [CustomWordEntry]]>([:])

  public init() {
    self.bundle = .module
    self.usesSharedCache = true
  }

  package init(bundle: Bundle) {
    self.bundle = bundle
    self.usesSharedCache = (bundle === Bundle.module)
  }

  /// Releases all decoded pack entries from memory.
  public static func clearCache() {
    sharedCache.withLock { $0.removeAll() }
  }

  package static var cachedPackCount: Int {
    sharedCache.withLock { $0.count }
  }

  /// Returns all pack IDs whose bundled JSON file exists without decoding any pack.
  public func availablePackIDs() -> [VocabularyPackID] {
    VocabularyPackID.allCases.filter { resourceURL(for: $0) != nil }
  }

  /// Loads and caches a single pack on demand. Returns an empty array on missing or corrupt data.
  public func entries(for id: VocabularyPackID) -> [CustomWordEntry] {
    let cached =
      if usesSharedCache {
        Self.sharedCache.withLock { $0[id] }
      } else {
        instanceCache.withLock { $0[id] }
      }
    if let cached {
      return cached
    }

    guard let decoded = decodeEntries(for: id) else {
      return []
    }
    if usesSharedCache {
      Self.sharedCache.withLock { $0[id] = decoded }
    } else {
      instanceCache.withLock { $0[id] = decoded }
    }
    return decoded
  }

  /// Loads only the requested packs. Returns immediately with no I/O when `ids` is empty.
  public func entries(for ids: Set<VocabularyPackID>) -> [CustomWordEntry] {
    guard !ids.isEmpty else { return [] }
    var result: [CustomWordEntry] = []
    for id in VocabularyPackID.allCases where ids.contains(id) {
      result.append(contentsOf: entries(for: id))
    }
    return result
  }

  private func resourceURL(for id: VocabularyPackID) -> URL? {
    bundle.url(forResource: "pack-\(id.rawValue)", withExtension: "json")
      ?? bundle.url(forResource: id.rawValue, withExtension: "json", subdirectory: "Packs")
  }

  private func decodeEntries(for id: VocabularyPackID) -> [CustomWordEntry]? {
    guard let url = resourceURL(for: id) else {
      Self.logger.error("Vocabulary pack '\(id.rawValue, privacy: .public)' not found in bundle")
      return nil
    }
    do {
      let data = try Data(contentsOf: url)
      let raw = try JSONDecoder().decode([String: [String]].self, from: data)
      return raw.keys
        .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        .compactMap { canonical -> CustomWordEntry? in
          let trimmed = canonical.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !trimmed.isEmpty else { return nil }
          let aliases = (raw[canonical] ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
          return CustomWordEntry(word: trimmed, aliases: aliases, caseSensitive: false)
        }
    } catch {
      Self.logger.error(
        "Vocabulary pack '\(id.rawValue, privacy: .public)' failed to decode: \(error.localizedDescription, privacy: .public)"
      )
      return nil
    }
  }
}
