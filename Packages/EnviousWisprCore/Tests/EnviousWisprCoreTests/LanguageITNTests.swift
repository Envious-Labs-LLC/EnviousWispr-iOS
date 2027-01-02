import CryptoKit
import Foundation
import Testing

@testable import EnviousWisprCore

extension TextCleanupSharedCacheTests {
  @Suite("Non-English Deterministic ITN Parity", .serialized)
  struct LanguageITNTests {

    private let engine = InverseTextNormalizer()

    private func bytes(_ text: String) -> [UInt8] { Array(text.utf8) }

    // MARK: - Registry & Metadata Pins

    @Test("Production registry contains exactly the 9 vetted non-English languages")
    func productionRegistryMembers() throws {
      #expect(LanguageRuleRegistry.production.count == 9)
      for code in ["de", "nl", "fr", "es", "it", "pt", "pl", "sv", "uk"] {
        let ruleSet = try #require(
          LanguageRuleRegistry.production.ruleSet(forLanguage: code),
          "Expected ruleSet for \(code)")
        #expect(ruleSet.baseCode == code)
      }
      #expect(LanguageRuleRegistry.production.ruleSet(forLanguage: "de-DE")?.baseCode == "de")
      #expect(LanguageRuleRegistry.production.ruleSet(forLanguage: "pt_BR")?.baseCode == "pt")
      #expect(LanguageRuleRegistry.production.ruleSet(forLanguage: "nl-NL")?.baseCode == "nl")
      #expect(LanguageRuleRegistry.production.ruleSet(forLanguage: "sv-SE")?.baseCode == "sv")

      for refused in ["en", "EN", "en-US", "en_GB", "und", "", " ", "fi", "ja", "zh"] {
        #expect(LanguageRuleRegistry.production.ruleSet(forLanguage: refused) == nil)
      }

      let nb = try #require(LanguageRuleSet(language: "nb"))
      let no = try #require(LanguageRuleSet(language: "no"))
      #expect(throws: LanguageRuleRegistry.RegistryError.duplicate(baseCode: "no")) {
        _ = try LanguageRuleRegistry([nb, no])
      }
    }

    @Test(
      "Bundled phone-number-metadata.json resolves, matches pinned SHA-256, and Package.resolved pins 5.0.11"
    )
    func bundledMetadataAndPin() throws {
      let url = try #require(
        LanguagePhoneMetadata.bundledMetadataURLForDiagnostics,
        "phone-number-metadata.json did not ship in EnviousWisprCore resource bundle")
      let digest = SHA256.hash(data: try Data(contentsOf: url))
        .map { String(format: "%02x", $0) }.joined()
      #expect(digest == "76d69e03de3b98f8c365c80236e5786726aa48be93551f4ea9bbc8df62be1944")

      let resolvedURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Package.resolved")
      let resolved = try #require(
        JSONSerialization.jsonObject(with: Data(contentsOf: resolvedURL)) as? [String: Any])
      let pins = try #require(resolved["pins"] as? [[String: Any]])
      let pin = try #require(pins.first { ($0["identity"] as? String) == "phonenumberkit" })
      let state = try #require(pin["state"] as? [String: Any])
      #expect(state["version"] as? String == "5.0.11")
      #expect(state["revision"] as? String == "faf1703e6fc71c699e911ff0e306c58ad7c756c0")
    }

    // MARK: - Lazy Caching & Memory Release

    @Test("LanguagePassCatalog and LanguagePhoneMetadata build lazily and release on forgetCache()")
    func lazyBuildAndForgetCache() throws {
      LanguagePassCatalog.forgetCache()
      LanguagePhoneMetadata.shared.forgetCache()
      #expect(LanguagePassCatalog.cachedLanguageCount == 0)
      #expect(LanguagePhoneMetadata.shared.isLoaded == false)

      // English normalization never populates non-English pass caches or phone metadata.
      #expect(engine.normalize("twenty three dollars") == "$23")
      #expect(LanguagePassCatalog.cachedLanguageCount == 0)
      #expect(LanguagePhoneMetadata.shared.isLoaded == false)

      // Touching German loads only German; phone metadata stays unloaded until a phone candidate runs.
      let de = try #require(LanguageRuleRegistry.production.ruleSet(forLanguage: "de"))
      #expect(
        engine.normalize(
          "Wir treffen uns um halb vier, 48 Prozent.", language: de, homeRegion: "DE")
          == "Wir treffen uns um halb vier, 48%.")
      #expect(
        engine.normalize("Wir treffen uns um halb vier.", language: de, homeRegion: "DE")
          == "Wir treffen uns um 3:30.")
      #expect(LanguagePassCatalog.isCached(baseCode: "de"))
      #expect(LanguagePassCatalog.isCached(baseCode: "fr") == false)
      #expect(LanguagePassCatalog.isCached(baseCode: "nl") == false)
      #expect(LanguagePassCatalog.cachedLanguageCount == 1)
      #expect(LanguagePhoneMetadata.shared.isLoaded == false)

      // A phone candidate loads phone metadata lazily.
      #expect(
        engine.normalize(
          "Ruf mich unter plus 49 176 9087654 an.", language: de, homeRegion: "DE")
          == "Ruf mich unter +49 176 9087654 an.")
      #expect(LanguagePhoneMetadata.shared.isLoaded)

      LanguagePassCatalog.forgetCache()
      LanguagePhoneMetadata.shared.forgetCache()
      #expect(LanguagePassCatalog.cachedLanguageCount == 0)
      #expect(LanguagePhoneMetadata.shared.isLoaded == false)

      // Re-loading after forgetCache() still works deterministically.
      let fr = try #require(LanguageRuleRegistry.production.ruleSet(forLanguage: "fr"))
      #expect(
        engine.normalize("Je passerai vers 8h moins le quart.", language: fr)
          == "Je passerai vers 7h45.")
      #expect(LanguagePassCatalog.isCached(baseCode: "fr"))
      #expect(LanguagePassCatalog.isCached(baseCode: "de") == false)
    }

    @Test(
      "Phone metadata validates, refuses invalid/dropped-digit numbers, and supports forgetCache()")
    func phoneMetadataValidationAndForget() async {
      let metadata = LanguagePhoneMetadata.shared
      metadata.forgetCache()
      #expect(metadata.isLoaded == false)

      if case .valid(let number) = metadata.international(digits: "491769087654") {
        #expect(number.formatted == "+49 176 9087654")
        #expect(number.countryCode == "49")
      } else {
        Issue.record("Expected valid German mobile number")
      }
      #expect(metadata.isLoaded)

      #expect(metadata.international(digits: "4402070313000") == .invalid(.digitsChanged))
      #expect(metadata.international(digits: "49176") == .invalid(.notANumber))
      #expect(metadata.international(digits: "+491769087654") == .invalid(.notDigits))
      #expect(metadata.isAssignedCallingCode("49") == true)
      #expect(metadata.isAssignedCallingCode("999") == false)

      let missing = LanguagePhoneMetadata(loadMetadata: {
        throw LanguagePhoneMetadata.LoadError.missing
      })
      if case .unavailable = missing.international(digits: "491769087654") {
      } else {
        Issue.record("Expected unavailable for missing metadata")
      }

      metadata.forgetCache()
      #expect(metadata.isLoaded == false)

      // Concurrent access reloads safely.
      await withTaskGroup(of: Bool.self) { group in
        for _ in 0..<24 {
          group.addTask {
            if case .valid(let num) = metadata.international(digits: "33612345678") {
              return num.formatted == "+33 6 12 34 56 78"
            }
            return false
          }
        }
        for await ok in group { #expect(ok) }
      }
    }

    // MARK: - All 9 Languages End-to-End

    @Test("German (de): number style, phone prefix, and clock idioms")
    func germanITN() throws {
      let de = try #require(LanguageRuleRegistry.production.ruleSet(forLanguage: "de-DE"))

      let cases: [(String, String)] = [
        ("Die Zustimmung sank auf 48 Prozent.", "Die Zustimmung sank auf 48%."),
        ("Die Quote liegt bei 3,5 Prozent.", "Die Quote liegt bei 3,5%."),
        ("Postleitzahl 50.667 Köln.", "Postleitzahl 50667 Köln."),
        (
          "Meine Adresse ist Hauptstraße 12 10.115 Berlin.",
          "Meine Adresse ist Hauptstraße 12 10115 Berlin."
        ),
        ("Ruf mich unter plus 49 176 9087654 an.", "Ruf mich unter +49 176 9087654 an."),
        ("Wir treffen uns um halb vier.", "Wir treffen uns um 3:30."),
        ("Der Zug kommt gegen viertel nach drei.", "Der Zug kommt gegen 3:15."),
        ("Ich bin um 5 nach halb 8 da.", "Ich bin um 7:35 da."),
      ]
      for (input, expected) in cases {
        #expect(
          bytes(engine.normalize(input, language: de, homeRegion: "DE")) == bytes(expected),
          "\(input)")
      }

      let unchanged = [
        "Die Stadt hat 10.115 Einwohner.",
        "Es waren 1.200.000 Besucher.",
        "Das sind 2 plus 2.",
        "Morgen wird es plus 20 Grad.",
        "Wir essen um halb eins.",
        "Das dauert eine halbe Stunde.",
        "Das Glas ist halb voll.",
      ]
      for text in unchanged {
        #expect(
          bytes(engine.normalize(text, language: de, homeRegion: "DE")) == bytes(text), "\(text)")
      }
    }

    @Test("Dutch (nl): signed phone and minute-first clock idioms")
    func dutchITN() throws {
      let nl = try #require(LanguageRuleRegistry.production.ruleSet(forLanguage: "nl-NL"))

      let cases: [(String, String)] = [
        ("Mijn nummer is plus 31 6 12 34 56 78.", "Mijn nummer is +31 6 12345678."),
        ("En ik heb die om half vier.", "En ik heb die om 3.30."),
        ("Het is kwart over tien.", "Het is 10.15."),
        ("Oké, het is nu 10 voor half 2.", "Oké, het is nu 1.20."),
      ]
      for (input, expected) in cases {
        #expect(
          bytes(engine.normalize(input, language: nl, homeRegion: "NL")) == bytes(expected),
          "\(input)")
      }

      let unchanged = [
        "Het is vijf voor twaalf voor het klimaat.",
        "Morgen wordt het plus 20 graden.",
        "Reken uit: een plus 31 612 345 678.",
        "We zien elkaar om 5 over een week.",
      ]
      for text in unchanged {
        #expect(
          bytes(engine.normalize(text, language: nl, homeRegion: "NL")) == bytes(text), "\(text)")
      }
    }

    @Test("Romance languages (fr, es, it, pt): signed phone and hour-first clock idioms")
    func romanceITN() throws {
      let cases: [(String, String, String)] = [
        (
          "fr", "Vous pouvez me joindre au plus 33 612 34 56 78.",
          "Vous pouvez me joindre au +33 6 12 34 56 78."
        ),
        ("fr", "Je passerai vers 8h moins le quart.", "Je passerai vers 7h45."),
        ("fr", "Nous déjeunerons à midi et quart.", "Nous déjeunerons à 12h15."),
        ("es", "Mi número es mas 34 612 34 56 78.", "Mi número es +34 612 34 56 78."),
        ("es", "Nos vemos a las 8 y cuarto.", "Nos vemos a las 8:15."),
        ("es", "En Lima quedamos a un cuarto para las 8.", "En Lima quedamos a las 7:45."),
        ("it", "Chiamami al più 39 347 1234567.", "Chiamami al +39 347 123 4567."),
        ("it", "Ci vediamo alle 7 e mezza!", "Ci vediamo alle 7:30!"),
        ("it", "Pranziamo all'una e mezza.", "Pranziamo all'1:30."),
        ("it", "Pranziamo all’1 e mezza.", "Pranziamo all’1:30."),
        ("it", "Pranziamo all'1 e mezza.", "Pranziamo all'1:30."),
        ("it", "Arrivo dall’1 e un quarto.", "Arrivo dall’1:15."),
        ("it", "All’1 e mezza.", "All’1:30."),
        ("it", "Ci vediamo alle 13 e mezza.", "Ci vediamo alle 13:30."),
        ("pt", "Ligue para mais 351 912 345 678.", "Ligue para +351 912 345 678."),
        ("pt", "A reunião começa às sete e meia.", "A reunião começa às 7h30."),
        ("pt", "O autocarro passa às 20 para as 4.", "O autocarro passa às 3h40."),
      ]
      for (code, input, expected) in cases {
        let ruleSet = try #require(LanguageRuleRegistry.production.ruleSet(forLanguage: code))
        #expect(
          bytes(engine.normalize(input, language: ruleSet, homeRegion: code.uppercased()))
            == bytes(expected),
          "\(code): \(input)")
      }

      let unchanged: [(String, String)] = [
        ("fr", "Il y a plus de 30 personnes."),
        ("es", "Quedamos a la una menos cuarto."),
        ("it", "Servono più 5 euro."),
        ("pt", "Precisamos de mais 1.000.000 reais."),
      ]
      for (code, text) in unchanged {
        let ruleSet = try #require(LanguageRuleRegistry.production.ruleSet(forLanguage: code))
        #expect(
          bytes(engine.normalize(text, language: ruleSet, homeRegion: code.uppercased()))
            == bytes(text),
          "\(code): \(text)")
      }
    }

    @Test("Polish, Swedish, and Ukrainian (pl, sv, uk): signed phone path")
    func nordicAndSlavicITN() throws {
      let cases: [(String, String, String)] = [
        ("pl", "Mój numer to plus 48 612 345 678.", "Mój numer to +48 61 234 56 78."),
        ("pl", "Zadzwoń na plus 48 501 234 567.", "Zadzwoń na +48 501 234 567."),
        ("sv", "Mitt nummer är plus 46 70 123 45 67.", "Mitt nummer är +46 70 123 45 67."),
        ("uk", "Мій номер плюс 380 67 123 45 67.", "Мій номер +380 67 123 4567."),
      ]
      for (code, input, expected) in cases {
        let ruleSet = try #require(LanguageRuleRegistry.production.ruleSet(forLanguage: code))
        #expect(
          bytes(engine.normalize(input, language: ruleSet, homeRegion: code.uppercased()))
            == bytes(expected),
          "\(code): \(input)")
      }

      let unchanged: [(String, String)] = [
        ("pl", "To kosztuje plus 48 501 234 567 PLN."),
        ("pl", "Dwa plus dwa to 4."),
        ("sv", "I morgon blir det plus 20 grader."),
        ("uk", "Завтра буде плюс 20 градусів."),
      ]
      for (code, text) in unchanged {
        let ruleSet = try #require(LanguageRuleRegistry.production.ruleSet(forLanguage: code))
        #expect(
          bytes(engine.normalize(text, language: ruleSet, homeRegion: code.uppercased()))
            == bytes(text),
          "\(code): \(text)")
      }
    }

    // MARK: - Never Reaches English Lexicon

    @Test("Non-English takes never invoke English normalize(...) rules")
    func nonEnglishNeverCallsEnglishNormalize() throws {
      let de = try #require(LanguageRuleRegistry.production.ruleSet(forLanguage: "de"))
      let pl = try #require(LanguageRuleRegistry.production.ruleSet(forLanguage: "pl"))
      let es = try #require(LanguageRuleRegistry.production.ruleSet(forLanguage: "es"))

      let germanAm = "Ruf mich bitte um 7 am Abend an."
      #expect(engine.normalize(germanAm, language: de) == germanAm)
      // English control changes "7 am" to "7:00 AM".
      #expect(engine.normalize(germanAm) != germanAm)

      let englishNumbers = "the code is two zero three and twenty three"
      #expect(engine.normalize(englishNumbers, language: de) == englishNumbers)
      #expect(engine.normalize(englishNumbers, language: es) == englishNumbers)
      #expect(engine.normalize(englishNumbers, language: pl) == englishNumbers)
      #expect(engine.normalize(englishNumbers) != englishNumbers)

      // Polish demonstrative "ten" + English phrase stays untouched.
      let polishTen = "ten dom ma twenty three pokoje"
      #expect(engine.normalize(polishTen, language: pl) == polishTen)

      // Neutral code conversion still works without touching English numbers.
      #expect(
        engine.normalize("Frage B Bindestrich 2, Code zwei null drei", language: de)
          == "Frage B-2, Code zwei null drei")

      // Decomposed Unicode and whitespace return byte-identical on no-op.
      let raw = "  Ruhe\u{0301} bitte,\r\num sieben am Abend.\n  "
      #expect(bytes(engine.normalize(raw, language: de)) == bytes(raw))
    }

    // MARK: - SavedEmailAddress & savedAddresses Recovery

    @Test(
      "SavedEmailAddress parses, extracts initials, detects mishearings, and recovers addresses across routes"
    )
    func savedEmailAddressAndRecovery() throws {
      #expect(
        SavedEmailAddress("Priya.N+news@Mail.Northwind.co.uk")?.address
          == "priya.n+news@mail.northwind.co.uk")
      #expect(SavedEmailAddress("lena_w at north-wind.com")?.address == "lena_w@north-wind.com")
      #expect(
        SavedEmailAddress("lena at the rate of northwind.com")?.address == "lena@northwind.com")
      #expect(SavedEmailAddress("meet at noon") == nil)
      #expect(SavedEmailAddress("léna@northwind.com") == nil)

      let priya = try #require(SavedEmailAddress("pshaw@northwind.com"))
      #expect(priya.withInitial(asSaid: "Priya Shaw at northwind.com") == priya)

      let older = try #require(SavedEmailAddress("mria@northwind.com"))
      let canonical = try #require(SavedEmailAddress("maria@northwind.com"))
      #expect(older.looksLikeMishearing(of: canonical))

      let saved: Set<String> = ["john.obrien@gmail.com", "lucia@verbena.com"]
      let de = try #require(LanguageRuleRegistry.production.ruleSet(forLanguage: "de"))
      let es = try #require(LanguageRuleRegistry.production.ruleSet(forLanguage: "es"))

      #expect(
        engine.normalize(
          "Schreib an John O'Brien at gmail dot com.", language: de, savedAddresses: saved)
          == "Schreib an john.obrien@gmail.com.")
      #expect(
        engine.normalize("Mándalo a lucia.verbena.com.", language: es, savedAddresses: saved)
          == "Mándalo a lucia@verbena.com.")
      #expect(
        engine.normalizeLanguageNeutral("Mándalo a lucia.verbena.com.", savedAddresses: saved)
          == "Mándalo a lucia@verbena.com.")
      // Without savedAddresses, the ambiguous dotted company name stays untouched.
      #expect(
        engine.normalize("Mándalo a lucia.verbena.com.", language: es)
          == "Mándalo a lucia.verbena.com.")
    }

    // MARK: - TextCleanup End-to-End Integration & Memory Release

    @Test(
      "TextCleanup routes non-English takes through LanguageRuleRegistry, restores saved addresses, and evicts on rest()"
    )
    func textCleanupNonEnglishSavedAddressesAndRest() {
      TextCleanup.rest()
      #expect(LanguagePassCatalog.cachedLanguageCount == 0)
      #expect(LanguagePhoneMetadata.shared.isLoaded == false)

      let dictionary = [
        CustomWordEntry(word: "john.obrien@gmail.com"),
        CustomWordEntry(word: "lucia@verbena.com"),
      ]
      let ignoredPack = [CustomWordEntry(word: "packonly at verbena.com")]

      // German end-to-end through TextCleanup.clean / cleanWithMetadata.
      let german = TextCleanup(
        dictionary: dictionary,
        packWords: ignoredPack,
        options: TextCleanupOptions(language: "de-DE")
      )
      #expect(german.clean("Wir treffen uns um halb vier.") == "Wir treffen uns um 3:30.")
      #expect(
        german.clean("Ruf mich unter plus 49 176 9087654 an.")
          == "Ruf mich unter +49 176 9087654 an.")
      #expect(
        german.clean("Schreib an John O'Brien at gmail dot com.")
          == "Schreib an john.obrien@gmail.com.")
      // Non-English never invokes English rules.
      #expect(
        german.clean("Ruf mich bitte um 7 am Abend an.") == "Ruf mich bitte um 7 am Abend an.")

      #expect(LanguagePassCatalog.isCached(baseCode: "de"))
      #expect(LanguagePhoneMetadata.shared.isLoaded)

      // Spanish end-to-end with spoken punctuation + savedAddresses recovery.
      let spanish = TextCleanup(
        dictionary: dictionary,
        packWords: ignoredPack,
        options: TextCleanupOptions(language: "es-ES", spokenPunctuation: true)
      )
      let spanishResult = spanish.cleanWithMetadata(
        "Nos vemos a las 8 y cuarto. Mándalo a lucia.verbena.com.")
      #expect(spanishResult.text == "Nos vemos a las 8:15. Mándalo a lucia@verbena.com.")
      #expect(spanishResult.spokenFinalFullStop == false)

      // packWords must never populate savedAddresses.
      #expect(spanish.clean("Mándalo a packonly.verbena.com.") == "Mándalo a packonly.verbena.com.")

      // normalizeText: false skips language passes.
      let germanNoITN = TextCleanup(
        dictionary: dictionary,
        options: TextCleanupOptions(language: "de-DE", normalizeText: false)
      )
      #expect(germanNoITN.clean("Wir treffen uns um halb vier.") == "Wir treffen uns um halb vier.")

      // Unmapped non-English language falls back to neutralSubset without English rules.
      let russian = TextCleanup(
        dictionary: dictionary,
        options: TextCleanupOptions(language: "ru-RU")
      )
      #expect(russian.clean("twenty three lucia.verbena.com") == "twenty three lucia@verbena.com")

      // English route uses savedAddresses from user dictionary only (uncued sentence).
      let english = TextCleanup(
        dictionary: dictionary,
        packWords: ignoredPack,
        options: TextCleanupOptions(language: "en-US")
      )
      #expect(
        english.clean("Write to John O'Brien at gmail dot com.")
          == "Write to john.obrien@gmail.com.")
      #expect(english.clean("See lucia.verbena.com.") == "See lucia@verbena.com.")
      #expect(english.clean("See packonly.verbena.com.") == "See packonly.verbena.com.")

      // TextCleanup.rest() evicts both LanguagePassCatalog and LanguagePhoneMetadata caches.
      TextCleanup.rest()
      #expect(LanguagePassCatalog.cachedLanguageCount == 0)
      #expect(LanguagePhoneMetadata.shared.isLoaded == false)
    }
  }
}
