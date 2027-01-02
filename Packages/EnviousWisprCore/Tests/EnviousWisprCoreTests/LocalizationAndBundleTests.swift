import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("LocalizationAndBundle")
struct LocalizationAndBundleTests {
  private static let targetLocales = ["de", "fr", "es"]
  private static let protectedTokens = [
    "EnviousWispr",
    "Envious Labs",
    "EG-1 Micro",
    "EG-1",
    "OpenAI",
    "Gemini",
    "Claude",
    "Ollama",
    "Siobhan",
    "Shivon",
    "MNN",
  ]

  private static var packagesRoot: URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
  }

  private static let catalogPaths: [(package: String, relativePath: String)] = [
    (
      "EnviousWisprCore",
      "EnviousWisprCore/Sources/EnviousWisprCore/Resources/Localizable.xcstrings"
    ),
    (
      "EnviousWisprDictation",
      "EnviousWisprDictation/Sources/EnviousWisprDictation/Resources/Localizable.xcstrings"
    ),
    (
      "EnviousWisprKeyboardKit",
      "EnviousWisprKeyboardKit/Sources/EnviousWisprKeyboardKit/Data/Localizable.xcstrings"
    ),
  ]

  @Test("all three package xcstrings catalogs parse with 100% DE/FR/ES coverage and hygiene")
  func packageCatalogsAreCompleteAndClean() throws {
    let root = Self.packagesRoot
    for (packageName, relativePath) in Self.catalogPaths {
      let url = root.appendingPathComponent(relativePath)
      #expect(
        FileManager.default.fileExists(atPath: url.path),
        "Missing catalog for \(packageName) at \(url.path)"
      )
      let data = try Data(contentsOf: url)
      let catalog = try JSONDecoder().decode(XCStringsCatalog.self, from: data)
      #expect(catalog.sourceLanguage == "en", "Unexpected sourceLanguage in \(packageName)")
      #expect(catalog.version == "1.0", "Unexpected version in \(packageName)")
      #expect(!catalog.strings.isEmpty, "Catalog for \(packageName) must not be empty")

      for (key, entry) in catalog.strings {
        #expect(!key.isEmpty, "Empty key in \(packageName)")
        #expect(
          !Self.containsProhibitedDash(key),
          "Prohibited dash in key '\(key)' (\(packageName))"
        )
        let expectedSpecifiers = Self.formatSpecifiers(in: key)
        let localizations = entry.localizations ?? [:]

        for locale in Self.targetLocales {
          let localization = try #require(
            localizations[locale],
            "Missing '\(locale)' localization for '\(key)' in \(packageName)"
          )
          let leafValues = localization.leafValues
          #expect(
            !leafValues.isEmpty,
            "No translated leaf values for '\(key)' [\(locale)] in \(packageName)"
          )

          for unit in leafValues {
            #expect(
              unit.state == "translated",
              "Expected state=translated for '\(key)' [\(locale)] in \(packageName), got \(unit.state ?? "nil")"
            )
            let value = unit.value.trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(
              !value.isEmpty,
              "Empty translation for '\(key)' [\(locale)] in \(packageName)"
            )
            #expect(
              !Self.containsProhibitedDash(unit.value),
              "Prohibited dash in '\(key)' [\(locale)] = '\(unit.value)' (\(packageName))"
            )
            #expect(
              Self.formatSpecifiers(in: unit.value) == expectedSpecifiers,
              "Format specifier mismatch for '\(key)' [\(locale)] in \(packageName): expected \(expectedSpecifiers), got \(Self.formatSpecifiers(in: unit.value))"
            )
            for token in Self.protectedTokens where key.contains(token) {
              #expect(
                unit.value.contains(token),
                "Protected token '\(token)' altered in '\(key)' [\(locale)] = '\(unit.value)'"
              )
            }
          }
        }
      }
    }
  }

  @Test("EnviousWisprCore Bundle.module resolves EN, DE, FR, and ES strings at runtime")
  func coreBundleResolvesTranslationsAtRuntime() throws {
    let cases: [(key: String, en: String, de: String, fr: String, es: String)] = [
      ("Bug report", "Bug report", "Fehlerbericht", "Rapport de bug", "Informe de error"),
      (
        "Feature request",
        "Feature request",
        "Funktionswunsch",
        "Demande de fonctionnalité",
        "Solicitud de función"
      ),
      ("General", "General", "Allgemein", "Général", "General"),
      ("Tech", "Tech", "Technik", "Technologie", "Tecnología"),
      ("Medical", "Medical", "Medizin", "Médecine", "Medicina"),
      ("Legal", "Legal", "Recht", "Juridique", "Legal"),
      ("Brands", "Brands", "Marken", "Marques", "Marcas"),
      ("Names", "Names", "Namen", "Noms", "Nombres"),
      (
        "That file did not come from EnviousWispr.",
        "That file did not come from EnviousWispr.",
        "Diese Datei stammt nicht von EnviousWispr.",
        "Ce fichier ne provient pas d’EnviousWispr.",
        "Ese archivo no proviene de EnviousWispr."
      ),
      (
        "That file is not an EnviousWispr snippets file.",
        "That file is not an EnviousWispr snippets file.",
        "Diese Datei ist keine Textbaustein-Datei von EnviousWispr.",
        "Ce fichier n’est pas un fichier d’extraits de texte EnviousWispr.",
        "Ese archivo no es un archivo de fragmentos de texto de EnviousWispr."
      ),
      (
        "That's about a page you didn't type.",
        "That's about a page you didn't type.",
        "Das ist etwa eine Seite, die du nicht tippen musstest.",
        "C’est environ une page que vous n’avez pas eu à taper.",
        "Es más o menos una página que no has tenido que teclear."
      ),
    ]

    for item in cases {
      let key = String.LocalizationValue(item.key)
      #expect(Self.resolve(key, languageCode: "en") == item.en)
      #expect(Self.resolve(key, languageCode: "de") == item.de)
      #expect(Self.resolve(key, languageCode: "fr") == item.fr)
      #expect(Self.resolve(key, languageCode: "es") == item.es)
    }

    // Interpolated runtime lookups for both %@ and %lld specifiers.
    #expect(
      Self.resolve("That CSV has a quoting problem on line \(4).", languageCode: "de")
        == "In der CSV gibt es in Zeile 4 ein Problem mit Anführungszeichen."
    )
    #expect(
      Self.resolve("Category: \("Fehlerbericht")", languageCode: "de")
        == "Kategorie: Fehlerbericht"
    )
    #expect(
      Self.resolve(
        "That list has more than \("5000") words. Try importing a smaller batch.",
        languageCode: "es"
      ) == "Esa lista tiene más de 5000 palabras. Intenta importar un lote más pequeño."
    )
    #expect(
      Self.resolve("That's about \(3) pages you didn't type.", languageCode: "de")
        == "Das sind etwa 3 Seiten, die du nicht tippen musstest."
    )
    #expect(
      Self.resolve("That's about \(3) pages you didn't type.", languageCode: "fr")
        == "Ce sont environ 3 pages que vous n’avez pas eu à taper."
    )
    #expect(
      Self.resolve("That's about \(3) pages you didn't type.", languageCode: "es")
        == "Son unas 3 páginas que no has tenido que teclear."
    )
  }

  private static func resolve(
    _ key: String.LocalizationValue,
    languageCode: String
  ) -> String {
    String(
      localized: LocalizedStringResource(
        key,
        locale: Locale(identifier: languageCode),
        bundle: .atURL(Bundle.module.bundleURL)
      )
    )
  }

  private static func containsProhibitedDash(_ string: String) -> Bool {
    string.unicodeScalars.contains { $0.value == 0x2013 || $0.value == 0x2014 }
  }

  private static func formatSpecifiers(in string: String) -> [String] {
    // Matches printf-style specifiers such as %@, %1$@, %lld, %1$lld, %d, %.2f.
    let pattern = #"%(?:(\d+)\$)?[-+# 0]*\d*(?:\.\d+)?(?:ll|l|h|hh|z|t|j)?[@dDuUxXoOfFeEgGaAcCsSp]"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    let range = NSRange(string.startIndex..<string.endIndex, in: string)
    let matches = regex.matches(in: string, range: range)
    var indexed: [(index: Int, type: String)] = []
    for (offset, match) in matches.enumerated() {
      guard let fullRange = Range(match.range, in: string) else { continue }
      let raw = String(string[fullRange])
      let type = Self.stripPositionalPrefix(from: raw)
      let pos: Int
      if match.range(at: 1).location != NSNotFound,
        let posRange = Range(match.range(at: 1), in: string),
        let parsed = Int(string[posRange])
      {
        pos = parsed
      } else {
        pos = offset + 1
      }
      indexed.append((pos, type))
    }
    return indexed.sorted { $0.index < $1.index }.map(\.type)
  }

  private static func stripPositionalPrefix(from specifier: String) -> String {
    guard let dollar = specifier.firstIndex(of: "$") else { return specifier }
    return "%" + specifier[specifier.index(after: dollar)...]
  }
}

private struct XCStringsCatalog: Decodable {
  let sourceLanguage: String
  let version: String
  let strings: [String: Entry]

  struct Entry: Decodable {
    let localizations: [String: Localization]?
  }

  struct Localization: Decodable {
    let stringUnit: StringUnit?
    let variations: Variations?

    var leafValues: [StringUnit] {
      if let stringUnit {
        return [stringUnit]
      }
      if let plural = variations?.plural {
        return ["one", "other"].compactMap { plural[$0]?.stringUnit }
          + plural.filter { $0.key != "one" && $0.key != "other" }.compactMap(\.value.stringUnit)
      }
      return []
    }
  }

  struct Variations: Decodable {
    let plural: [String: PluralForm]?
  }

  struct PluralForm: Decodable {
    let stringUnit: StringUnit?
  }

  struct StringUnit: Decodable {
    let state: String?
    let value: String
  }
}
